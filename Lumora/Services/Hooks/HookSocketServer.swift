//
//  HookSocketServer.swift
//  Lumora
//
//  Unix domain socket server (/tmp/lumora.sock) for real-time AI agent hooks
//  with synchronous request/response permission approvals.
//

import Foundation
import os.log

private let logger = Logger(subsystem: "com.conbenksl.lumora", category: "Hooks")

struct HookEvent: Codable, Sendable {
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
        if event == "PermissionRequest" && status == "waiting_for_approval" {
            if ToolKind.classify(tool) == .askUserQuestion { return .waitingForInput }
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

struct HookResponse: Codable {
    let decision: String
    let reason: String?
}

private struct PendingPermission {
    let sessionId: String
    let toolUseId: String
    let clientSocket: Int32
    let receivedAt: Date
}

final class HookSocketServer: @unchecked Sendable {
    static let shared = HookSocketServer()
    static let socketPath = "/tmp/lumora.sock"

    private var serverSocket: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private let queue = DispatchQueue(label: "com.conbenksl.lumora.socket", qos: .userInitiated)

    private var pendingPermissions: [String: PendingPermission] = [:]
    private var recentToolUseIds: [String: [String]] = [:]
    private let lock = NSLock()

    private var onEvent: (@Sendable (SessionEvent) -> Void)?

    private init() {}

    nonisolated func start(onEvent: @escaping @Sendable (SessionEvent) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            self.onEvent = onEvent
            self.startServer()
        }
    }

    nonisolated func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.acceptSource?.cancel()
            self.acceptSource = nil
            if self.serverSocket >= 0 {
                close(self.serverSocket)
                self.serverSocket = -1
            }
            unlink(Self.socketPath)
            self.lock.lock()
            let pending = self.pendingPermissions.values
            self.pendingPermissions.removeAll()
            self.lock.unlock()
            for item in pending { close(item.clientSocket) }
        }
    }

    nonisolated func respondToPermission(toolUseId: String, decision: String, reason: String? = nil) {
        queue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let pending = self.pendingPermissions.removeValue(forKey: toolUseId)
            self.lock.unlock()
            guard let pending else { return }
            self.writeResponse(pending: pending, decision: decision, reason: reason)
        }
    }

    nonisolated func cancelPendingPermissions(sessionId: String) {
        queue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let matches = self.pendingPermissions.filter { $0.value.sessionId == sessionId }
            for key in matches.keys { self.pendingPermissions.removeValue(forKey: key) }
            self.lock.unlock()
            for pending in matches.values { close(pending.clientSocket) }
        }
    }

    nonisolated func cancelPendingPermission(toolUseId: String) {
        queue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let pending = self.pendingPermissions.removeValue(forKey: toolUseId)
            self.lock.unlock()
            if let pending { close(pending.clientSocket) }
        }
    }

    // MARK: - Socket Lifecycle

    private nonisolated func startServer() {
        guard serverSocket < 0 else { return }
        unlink(Self.socketPath)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }

        let flags = fcntl(fd, F_GETFL)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        Self.socketPath.withCString { ptr in
            withUnsafeMutablePointer(to: &addr.sun_path.0) { dest in
                _ = strcpy(dest, ptr)
            }
        }

        let bound = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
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

    private nonisolated func acceptNext() {
        while true {
            var addr = sockaddr_un()
            var len = socklen_t(MemoryLayout<sockaddr_un>.size)
            let client = withUnsafeMutablePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    accept(serverSocket, sockPtr, &len)
                }
            }
            if client < 0 { break }
            var noSigPipe: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
            handleClient(client)
        }
    }

    private nonisolated func handleClient(_ clientSocket: Int32) {
        let flags = fcntl(clientSocket, F_GETFL)
        _ = fcntl(clientSocket, F_SETFL, flags | O_NONBLOCK)

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        var pfd = pollfd(fd: clientSocket, events: Int16(POLLIN), revents: 0)
        let deadline = Date().addingTimeInterval(0.4)

        while Date() < deadline {
            let ready = poll(&pfd, 1, 40)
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

        guard !data.isEmpty else {
            close(clientSocket)
            return
        }

        let decoder = JSONDecoder()

        if let cursor = try? decoder.decode(CursorHookEnvelope.self, from: data), cursor.isCursorPayload {
            close(clientSocket)
            if let event = CursorHookAdapter.adapt(cursor) {
                onEvent?(.cursor(event))
            }
            return
        }

        if let codex = try? decoder.decode(CodexHookEnvelope.self, from: data), codex.isCodexPayload {
            close(clientSocket)
            if let event = CodexHookAdapter.adapt(codex) {
                onEvent?(.codex(event))
            }
            return
        }

        if let opencode = try? decoder.decode(OpencodeHookEnvelope.self, from: data),
           opencode.origin.lowercased() == "opencode" {
            close(clientSocket)
            for event in OpencodeHookAdapter.shared.adapt(opencode) {
                onEvent?(.opencode(event))
            }
            return
        }

        if let claude = try? decoder.decode(HookEvent.self, from: data) {
            handleClaude(claude, clientSocket: clientSocket)
            return
        }

        close(clientSocket)
    }

    private nonisolated func handleClaude(_ event: HookEvent, clientSocket: Int32) {
        if event.event == "PreToolUse", let id = event.toolUseId {
            lock.lock()
            recentToolUseIds[event.sessionId, default: []].append(id)
            lock.unlock()
        } else if event.event == "SessionEnd" {
            lock.lock()
            recentToolUseIds.removeValue(forKey: event.sessionId)
            lock.unlock()
        }

        if event.expectsResponse {
            let resolvedId: String? = {
                if let id = event.toolUseId, !id.isEmpty { return id }
                lock.lock()
                defer { lock.unlock() }
                if var list = recentToolUseIds[event.sessionId], !list.isEmpty {
                    let first = list.removeFirst()
                    recentToolUseIds[event.sessionId] = list
                    return first
                }
                return nil
            }()

            guard let toolUseId = resolvedId else {
                close(clientSocket)
                onEvent?(.claudeHook(event))
                return
            }

            let updated = HookEvent(
                provider: event.provider,
                sessionId: event.sessionId, cwd: event.cwd, event: event.event,
                status: event.status, pid: event.pid, tty: event.tty, tool: event.tool,
                toolInput: event.toolInput, toolUseId: toolUseId,
                notificationType: event.notificationType, message: event.message
            )
            lock.lock()
            pendingPermissions[toolUseId] = PendingPermission(
                sessionId: event.sessionId, toolUseId: toolUseId,
                clientSocket: clientSocket, receivedAt: Date()
            )
            lock.unlock()
            onEvent?(.claudeHook(updated))
            return
        }

        close(clientSocket)
        onEvent?(.claudeHook(event))
    }

    private nonisolated func writeResponse(pending: PendingPermission, decision: String, reason: String?) {
        defer { close(pending.clientSocket) }
        guard let payload = try? JSONEncoder().encode(HookResponse(decision: decision, reason: reason)) else {
            return
        }
        let ok = payload.withUnsafeBytes { bytes -> Bool in
            guard let base = bytes.baseAddress else { return false }
            return write(pending.clientSocket, base, payload.count) >= 0
        }
        if !ok {
            onEvent?(.permissionSocketFailed(sessionId: pending.sessionId, toolUseId: pending.toolUseId))
        }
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
