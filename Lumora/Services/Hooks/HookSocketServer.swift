//
//  HookSocketServer.swift
//  Lumora
//
//  High-efficiency Unix domain socket server (/tmp/lumora.sock) normalizing
//  real-time events from all 10 AI coding agents into a single HookEvent stream
//  with bounded payload protection and synchronous permission responses.
//

import Foundation
import os.log

private nonisolated let logger = Logger(subsystem: "com.conbenksl.lumora", category: "Hooks")

nonisolated struct HookEvent: Codable, Sendable {
    let provider: String?
    let sessionId: String
    let cwd: String
    let event: String
    let status: String
    let pid: Int?
    let tty: String?
    let tool: String?
    let toolInput: [String: AnyCodable]?
    let toolUseId: String?
    let notificationType: String?
    let message: String?

    enum CodingKeys: String, CodingKey {
        case provider
        case sessionId = "session_id"
        case cwd, event, status, pid, tty, tool
        case toolInput = "tool_input"
        case toolUseId = "tool_use_id"
        case notificationType = "notification_type"
        case message
    }

    nonisolated var expectsResponse: Bool {
        event == "PermissionRequest" && status == "waiting_for_approval"
    }

    nonisolated var resolvedPhase: SessionPhase {
        if event == "PreCompact" || status == "compacting" { return .compacting }
        if event == "SessionEnd" || status == "ended" { return .ended }
        if expectsResponse {
            if let tool, tool.lowercased().contains("askuserquestion") { return .waitingForInput }
            return .waitingForApproval(PermissionContext(
                toolUseId: toolUseId ?? UUID().uuidString,
                toolName: tool ?? "Tool",
                toolInput: toolInput,
                receivedAt: Date()
            ))
        }
        switch status {
        case "waiting_for_input": return .waitingForInput
        case "running_tool", "processing", "starting": return .processing
        default: return .idle
        }
    }
}

private nonisolated struct HookResponse: Codable {
    let decision: String
    let reason: String?
}

private struct PendingPermission {
    let sessionId: String
    let toolUseId: String
    let clientSocket: Int32
}

nonisolated final class HookSocketServer: @unchecked Sendable {
    static let shared = HookSocketServer()
    static let socketPath = "/tmp/lumora.sock"
    private static let maxPayloadBytes = 512 * 1024

    private var serverSocket: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private let queue = DispatchQueue(label: "com.conbenksl.lumora.socket", qos: .userInitiated)
    private var pendingPermissions: [String: PendingPermission] = [:]
    private var recentToolUseIds: [String: [String]] = [:]
    private var onEvent: (@Sendable (SessionEvent) -> Void)?

    private init() {}

    func start(onEvent: @escaping @Sendable (SessionEvent) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            self.onEvent = onEvent
            self.startServer()
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.acceptSource?.cancel()
            self.acceptSource = nil
            if self.serverSocket >= 0 {
                close(self.serverSocket)
                self.serverSocket = -1
            }
            unlink(Self.socketPath)
            for item in self.pendingPermissions.values { close(item.clientSocket) }
            self.pendingPermissions.removeAll()
            self.recentToolUseIds.removeAll()
        }
    }

    func respondToPermission(toolUseId: String, decision: String, reason: String? = nil) {
        queue.async { [weak self] in
            guard let self, let pending = self.pendingPermissions.removeValue(forKey: toolUseId) else { return }
            self.writeResponse(pending: pending, decision: decision, reason: reason)
        }
    }

    func cancelPendingPermissions(sessionId: String) {
        queue.async { [weak self] in
            guard let self else { return }
            let keys = self.pendingPermissions.compactMap { $0.value.sessionId == sessionId ? $0.key : nil }
            for key in keys {
                if let p = self.pendingPermissions.removeValue(forKey: key) { close(p.clientSocket) }
            }
        }
    }

    func cancelPendingPermission(toolUseId: String) {
        queue.async { [weak self] in
            guard let self, let p = self.pendingPermissions.removeValue(forKey: toolUseId) else { return }
            close(p.clientSocket)
        }
    }

    // MARK: - Socket Lifecycle

    private func startServer() {
        guard serverSocket < 0 else { return }
        unlink(Self.socketPath)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        Self.socketPath.withCString { ptr in
            withUnsafeMutablePointer(to: &addr.sun_path.0) { _ = strcpy($0, ptr) }
        }

        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(fd, 128) == 0 else {
            close(fd)
            return
        }
        chmod(Self.socketPath, 0o600)
        serverSocket = fd
        logger.notice("Listening on \(Self.socketPath)")

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptNext() }
        source.setCancelHandler { [weak self] in
            if let s = self, s.serverSocket >= 0 {
                close(s.serverSocket)
                s.serverSocket = -1
            }
        }
        source.resume()
        acceptSource = source
    }

    private func acceptNext() {
        while true {
            var addr = sockaddr_un()
            var len = socklen_t(MemoryLayout<sockaddr_un>.size)
            let client = withUnsafeMutablePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { accept(serverSocket, $0, &len) }
            }
            if client < 0 { break }
            var noSigPipe: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
            handleClient(client)
        }
    }

    private func handleClient(_ clientSocket: Int32) {
        _ = fcntl(clientSocket, F_SETFL, fcntl(clientSocket, F_GETFL) | O_NONBLOCK)

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16384)
        var pfd = pollfd(fd: clientSocket, events: Int16(POLLIN), revents: 0)
        let deadline = Date().addingTimeInterval(0.35)

        while Date() < deadline && data.count < Self.maxPayloadBytes {
            let ready = poll(&pfd, 1, 35)
            if ready > 0 && (pfd.revents & Int16(POLLIN)) != 0 {
                let n = read(clientSocket, &buffer, buffer.count)
                if n > 0 { data.append(contentsOf: buffer[0..<n]) }
                else if n == 0 { break }
                else if errno != EAGAIN && errno != EWOULDBLOCK { break }
            } else if ready == 0, !data.isEmpty {
                break
            } else if ready < 0 {
                break
            }
        }

        guard !data.isEmpty, let event = Self.decodeHookEvent(from: data) else {
            close(clientSocket)
            return
        }

        dispatch(event, clientSocket: clientSocket)
    }

    private func dispatch(_ event: HookEvent, clientSocket: Int32) {
        if event.event == "PreToolUse", let id = event.toolUseId {
            recentToolUseIds[event.sessionId, default: []].append(id)
        } else if event.event == "SessionEnd" {
            recentToolUseIds.removeValue(forKey: event.sessionId)
        }

        if event.expectsResponse {
            var resolvedId = (event.toolUseId?.isEmpty == false) ? event.toolUseId : nil
            if resolvedId == nil, var list = recentToolUseIds[event.sessionId], !list.isEmpty {
                resolvedId = list.removeFirst()
                recentToolUseIds[event.sessionId] = list
            }
            guard let toolUseId = resolvedId else {
                close(clientSocket)
                onEvent?(.hook(event))
                return
            }

            let updated = HookEvent(
                provider: event.provider, sessionId: event.sessionId, cwd: event.cwd,
                event: event.event, status: event.status, pid: event.pid, tty: event.tty,
                tool: event.tool, toolInput: event.toolInput, toolUseId: toolUseId,
                notificationType: event.notificationType, message: event.message
            )
            pendingPermissions[toolUseId] = PendingPermission(
                sessionId: event.sessionId, toolUseId: toolUseId, clientSocket: clientSocket
            )
            onEvent?(.hook(updated))
            return
        }

        close(clientSocket)
        onEvent?(.hook(event))
    }

    private func writeResponse(pending: PendingPermission, decision: String, reason: String?) {
        defer { close(pending.clientSocket) }
        guard let payload = try? JSONEncoder().encode(HookResponse(decision: decision, reason: reason)) else { return }
        let ok = payload.withUnsafeBytes { bytes -> Bool in
            guard let base = bytes.baseAddress else { return false }
            return write(pending.clientSocket, base, payload.count) >= 0
        }
        if !ok {
            onEvent?(.permissionSocketFailed(sessionId: pending.sessionId, toolUseId: pending.toolUseId))
        }
    }

    // MARK: - Unified Multi-Provider Payload Normalization

    private static func decodeHookEvent(from data: Data) -> HookEvent? {
        if let standard = try? JSONDecoder().decode(HookEvent.self, from: data) {
            return standard
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        let origin = (obj["origin"] as? String ?? "").lowercased()

        // 1. OpenCode plugin payload
        if origin == "opencode" {
            let sid = (obj["session_id"] as? String) ?? (obj["sessionId"] as? String) ?? "opencode-main"
            let cwd = (obj["cwd"] as? String) ?? (obj["directory"] as? String) ?? NSHomeDirectory()
            let ev = (obj["event"] as? String) ?? (obj["type"] as? String) ?? ""
            let status: String
            switch ev {
            case "session.deleted", "session.ended": status = "ended"
            case "session.idle", "session.completed": status = "waiting_for_input"
            case "session.created": status = "idle"
            default: status = "processing"
            }
            return HookEvent(
                provider: "opencode", sessionId: "opencode:\(sid)", cwd: cwd,
                event: status == "ended" ? "SessionEnd" : ev, status: status,
                pid: nil, tty: nil, tool: obj["tool"] as? String, toolInput: nil,
                toolUseId: nil, notificationType: nil, message: obj["message"] as? String
            )
        }

        // 2. Cursor native hook payload
        if origin == "cursor" || obj["conversation_id"] != nil || obj["cursor_version"] != nil {
            let sid = (obj["conversation_id"] as? String) ?? (obj["session_id"] as? String) ?? "cursor-main"
            let roots = obj["workspace_roots"] as? [String]
            let cwd = (obj["cwd"] as? String) ?? roots?.first ?? NSHomeDirectory()
            let ev = (obj["hook_event_name"] as? String) ?? (obj["event"] as? String) ?? ""
            let status: String
            switch ev {
            case "sessionEnd": status = "ended"
            case "stop": status = "waiting_for_input"
            case "preCompact": status = "compacting"
            case "sessionStart": status = "idle"
            default: status = "processing"
            }
            return HookEvent(
                provider: "cursor", sessionId: "cursor:\(sid)", cwd: cwd,
                event: ev == "sessionEnd" ? "SessionEnd" : (ev == "stop" ? "Stop" : ev),
                status: status, pid: nil, tty: nil, tool: obj["tool_name"] as? String,
                toolInput: nil, toolUseId: nil, notificationType: nil,
                message: (obj["prompt"] as? String) ?? (obj["command"] as? String)
            )
        }

        // 3. Codex native hook payload
        if origin == "codex" || obj["hook_event_name"] != nil {
            let sid = (obj["session_id"] as? String) ?? "codex-main"
            let cwd = (obj["cwd"] as? String) ?? NSHomeDirectory()
            let ev = (obj["hook_event_name"] as? String) ?? ""
            let status: String
            switch ev {
            case "SessionEnd": status = "ended"
            case "Stop": status = "waiting_for_input"
            case "SessionStart": status = "idle"
            default: status = "processing"
            }
            return HookEvent(
                provider: "codex", sessionId: "codex:\(sid)", cwd: cwd,
                event: ev, status: status, pid: obj["pid"] as? Int, tty: nil,
                tool: obj["tool_name"] as? String, toolInput: nil,
                toolUseId: obj["tool_use_id"] as? String, notificationType: nil,
                message: (obj["prompt"] as? String) ?? (obj["last_assistant_message"] as? String)
            )
        }

        return nil
    }
}

// MARK: - AnyCodable

struct AnyCodable: Codable, @unchecked Sendable {
    nonisolated(unsafe) let value: Any

    nonisolated init(_ value: Any) { self.value = value }

    nonisolated init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { value = NSNull() }
        else if let v = try? c.decode(Bool.self) { value = v }
        else if let v = try? c.decode(Int.self) { value = v }
        else if let v = try? c.decode(Double.self) { value = v }
        else if let v = try? c.decode(String.self) { value = v }
        else if let v = try? c.decode([AnyCodable].self) { value = v.map(\.value) }
        else if let v = try? c.decode([String: AnyCodable].self) { value = v.mapValues(\.value) }
        else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported JSON value") }
    }

    nonisolated func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch value {
        case is NSNull: try c.encodeNil()
        case let v as Bool: try c.encode(v)
        case let v as Int: try c.encode(v)
        case let v as Double: try c.encode(v)
        case let v as String: try c.encode(v)
        case let v as [Any]: try c.encode(v.map(AnyCodable.init))
        case let v as [String: Any]: try c.encode(v.mapValues(AnyCodable.init))
        default: throw EncodingError.invalidValue(value, .init(codingPath: [], debugDescription: "Unsupported"))
        }
    }
}
