//
//  HookSocketServer.swift
//  Lumora
//
//  Non-blocking async Unix domain socket server (/tmp/lumora.sock) with
//  per-connection DispatchSource reads, immutable permission request IDs,
//  short-write loop, FD expiry reaper, and unified multi-agent decoding.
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

    var expectsResponse: Bool {
        event == "PermissionRequest" && status == "waiting_for_approval"
    }

    var resolvedPhase: SessionPhase {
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

private nonisolated final class ClientConnection {
    let fd: Int32
    var data = Data()
    var readSource: DispatchSourceRead?
    var timeoutTimer: DispatchSourceTimer?
    var closed = false

    init(fd: Int32) { self.fd = fd }
}

private nonisolated struct PendingPermission {
    let requestId: String
    let sessionId: String
    let clientSocket: Int32
    let createdAt: Date
    let expiryTimer: DispatchSourceTimer
}

nonisolated final class HookSocketServer: @unchecked Sendable {
    static let shared = HookSocketServer()
    static let socketPath = "/tmp/lumora.sock"
    private static let maxPayloadBytes = 512 * 1024
    private static let readTimeoutMs = 1000
    private static let permissionTimeoutSeconds = 300

    private var serverSocket: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private let queue = DispatchQueue(label: "com.conbenksl.lumora.socket", qos: .userInitiated)
    private var activeReads: [Int32: ClientConnection] = [:]
    private var pendingPermissions: [String: PendingPermission] = [:]
    private var onEvent: (@Sendable (SessionEvent) -> Void)?
    private var onActivity: (@Sendable (LiveActivityPayload) -> Void)?
    private var onQuota: (@Sendable (ProviderQuotaPayload) -> Void)?

    private init() {}

    func start(
        onEvent: @escaping @Sendable (SessionEvent) -> Void,
        onActivity: (@Sendable (LiveActivityPayload) -> Void)? = nil,
        onQuota: (@Sendable (ProviderQuotaPayload) -> Void)? = nil
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            self.onEvent = onEvent
            self.onActivity = onActivity
            self.onQuota = onQuota
            self.startServer()
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.acceptSource?.cancel()
            self.acceptSource = nil
            self.serverSocket = -1
            unlink(Self.socketPath)

            for conn in self.activeReads.values { self.finishRead(conn, closeFD: true) }
            self.activeReads.removeAll()
            for pending in self.pendingPermissions.values { self.closePending(pending) }
            self.pendingPermissions.removeAll()
        }
    }

    func respondToPermission(
        toolUseId: String,
        decision: String,
        reason: String? = nil,
        completion: (@Sendable (Bool) -> Void)? = nil
    ) {
        queue.async { [weak self] in
            guard let self, let pending = self.pendingPermissions.removeValue(forKey: toolUseId) else {
                completion?(false)
                return
            }
            let ok = self.writeResponse(pending: pending, decision: decision, reason: reason)
            completion?(ok)
        }
    }

    func cancelPendingPermissions(sessionId: String) {
        queue.async { [weak self] in
            guard let self else { return }
            let keys = self.pendingPermissions.compactMap { $0.value.sessionId == sessionId ? $0.key : nil }
            for key in keys {
                if let p = self.pendingPermissions.removeValue(forKey: key) { self.closePending(p) }
            }
        }
    }

    func cancelPendingPermission(toolUseId: String) {
        queue.async { [weak self] in
            guard let self, let p = self.pendingPermissions.removeValue(forKey: toolUseId) else { return }
            self.closePending(p)
        }
    }

    // MARK: - Socket Lifecycle

    private func startServer() {
        guard acceptSource == nil else { return }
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
        source.setEventHandler { [weak self] in self?.acceptNext(listenFD: fd) }
        source.setCancelHandler { close(fd) }
        source.resume()
        acceptSource = source
    }

    private func acceptNext(listenFD: Int32) {
        while true {
            var addr = sockaddr_un()
            var len = socklen_t(MemoryLayout<sockaddr_un>.size)
            let client = withUnsafeMutablePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { accept(listenFD, $0, &len) }
            }
            if client < 0 { break }
            var noSigPipe: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
            _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) | O_NONBLOCK)
            beginAsyncRead(fd: client)
        }
    }

    private func beginAsyncRead(fd: Int32) {
        let conn = ClientConnection(fd: fd)
        activeReads[fd] = conn

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(Self.readTimeoutMs))
        timer.setEventHandler { [weak self] in
            self?.completeClientRead(conn)
        }
        conn.timeoutTimer = timer
        timer.resume()

        let reader = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        reader.setEventHandler { [weak self] in
            self?.readAvailable(conn)
        }
        conn.readSource = reader
        reader.resume()
    }

    private func readAvailable(_ conn: ClientConnection) {
        guard !conn.closed else { return }
        var buf = [UInt8](repeating: 0, count: 16384)
        while conn.data.count < Self.maxPayloadBytes {
            let n = read(conn.fd, &buf, min(buf.count, Self.maxPayloadBytes - conn.data.count))
            if n > 0 {
                conn.data.append(contentsOf: buf[0..<n])
                // Complete immediately if newline-framed or valid standalone JSON object
                if conn.data.last == UInt8(ascii: "\n") || Self.isCompleteJSON(conn.data) {
                    completeClientRead(conn)
                    return
                }
            } else if n == 0 {
                completeClientRead(conn)
                return
            } else if errno == EAGAIN || errno == EWOULDBLOCK {
                return
            } else {
                completeClientRead(conn)
                return
            }
        }
        completeClientRead(conn)
    }

    private func completeClientRead(_ conn: ClientConnection) {
        guard !conn.closed else { return }
        activeReads.removeValue(forKey: conn.fd)
        let payload = conn.data
        guard !payload.isEmpty else {
            finishRead(conn, closeFD: true)
            return
        }

        if let activity = Self.decodeLiveActivity(from: payload) {
            finishRead(conn, closeFD: true)
            onActivity?(activity)
            return
        }

        if let quota = SubscriptionQuotaParser.decodeSocketQuota(from: payload) {
            finishRead(conn, closeFD: true)
            onQuota?(quota)
            return
        }

        guard let event = Self.decodeHookEvent(from: payload) else {
            finishRead(conn, closeFD: true)
            return
        }

        if event.expectsResponse {
            // Keep socket open for synchronous permission reply; stop read/timeout sources cleanly.
            finishRead(conn, closeFD: false)
            registerPendingPermission(event, clientSocket: conn.fd)
        } else {
            finishRead(conn, closeFD: true)
            if event.event == "SessionEnd" || event.status == "ended" {
                cancelPendingPermissions(sessionId: event.sessionId)
            }
            onEvent?(.hook(event))
        }
    }

    private func finishRead(_ conn: ClientConnection, closeFD: Bool) {
        guard !conn.closed else { return }
        conn.closed = true
        conn.timeoutTimer?.cancel()
        conn.timeoutTimer = nil
        conn.readSource?.cancel()
        conn.readSource = nil
        if closeFD { close(conn.fd) }
    }

    private func registerPendingPermission(_ event: HookEvent, clientSocket: Int32) {
        // Assign an immutable unique request ID per live socket connection so concurrent/sequential
        // PermissionRequest events can NEVER collide or approve the wrong request.
        let requestId = UUID().uuidString
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .seconds(Self.permissionTimeoutSeconds))
        timer.setEventHandler { [weak self] in
            guard let self, let expired = self.pendingPermissions.removeValue(forKey: requestId) else { return }
            self.closePending(expired)
            self.onEvent?(.permissionSocketFailed(sessionId: expired.sessionId, toolUseId: expired.requestId))
        }
        timer.resume()

        let pending = PendingPermission(
            requestId: requestId, sessionId: event.sessionId,
            clientSocket: clientSocket, createdAt: Date(), expiryTimer: timer
        )
        if let old = pendingPermissions.updateValue(pending, forKey: requestId) {
            closePending(old)
        }

        let bound = HookEvent(
            provider: event.provider, sessionId: event.sessionId, cwd: event.cwd,
            event: event.event, status: event.status, pid: event.pid, tty: event.tty,
            tool: event.tool, toolInput: event.toolInput, toolUseId: requestId,
            notificationType: event.notificationType, message: event.message
        )
        onEvent?(.hook(bound))
    }

    private func closePending(_ pending: PendingPermission) {
        pending.expiryTimer.cancel()
        close(pending.clientSocket)
    }

    private func writeResponse(pending: PendingPermission, decision: String, reason: String?) -> Bool {
        defer { closePending(pending) }
        guard let payload = try? JSONEncoder().encode(HookResponse(decision: decision, reason: reason)) else { return false }
        let ok = payload.withUnsafeBytes { bytes -> Bool in
            guard let base = bytes.baseAddress else { return false }
            var written = 0
            while written < payload.count {
                let n = write(pending.clientSocket, base.advanced(by: written), payload.count - written)
                if n > 0 { written += n }
                else if n < 0 && errno == EINTR { continue }
                else { return false }
            }
            return true
        }
        if !ok {
            onEvent?(.permissionSocketFailed(sessionId: pending.sessionId, toolUseId: pending.requestId))
        }
        return ok
    }

    // MARK: - Unified Multi-Provider Payload Normalization

    private static func isCompleteJSON(_ data: Data) -> Bool {
        guard data.count >= 2 else { return false }
        return (try? JSONSerialization.jsonObject(with: data)) is [String: Any]
    }

    /// Decodes a backward-compatible Live Activity JSON payload (`"type": "activity"` or `"live_activity"`).
    /// Returns `nil` for all standard 10-agent hook events so agent routing is untouched.
    static func decodeLiveActivity(from data: Data) -> LiveActivityPayload? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawType = (obj["type"] as? String)?.lowercased(),
              rawType == "activity" || rawType == "live_activity",
              let id = (obj["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty else { return nil }

        let statusRaw = (obj["status"] as? String)?.lowercased() ?? "running"
        let status = LiveActivityStatus(rawValue: statusRaw) ?? .running

        let title = ((obj["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if status != .dismissed && title.isEmpty { return nil }

        let subtitle = (obj["subtitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let progress: Double?
        if let p = obj["progress"] as? Double {
            progress = min(1.0, max(0.0, p))
        } else if let pInt = obj["progress"] as? Int {
            progress = min(1.0, max(0.0, Double(pInt) / (pInt > 1 ? 100.0 : 1.0)))
        } else {
            progress = nil
        }

        let ttl = (obj["ttl"] as? Double)
            ?? (obj["ttl_seconds"] as? Double)
            ?? (obj["ttl"] as? Int).map(Double.init)
            ?? (obj["ttl_seconds"] as? Int).map(Double.init)

        return LiveActivityPayload(
            type: rawType,
            id: id,
            title: title.isEmpty ? id : String(title.prefix(80)),
            subtitle: subtitle.flatMap { $0.isEmpty ? nil : String($0.prefix(120)) },
            progress: progress,
            status: status,
            icon: obj["icon"] as? String,
            ttlSeconds: ttl
        )
    }

    static func decodeHookEvent(from data: Data) -> HookEvent? {
        if let standard = try? JSONDecoder().decode(HookEvent.self, from: data),
           !standard.sessionId.isEmpty {
            return standard
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let origin = (obj["origin"] as? String ?? "").lowercased()

        // 1. OpenCode plugin payload (supports nested `properties` schema)
        if origin == "opencode" {
            let props = obj["properties"] as? [String: Any] ?? [:]
            let info = props["info"] as? [String: Any] ?? [:]
            let part = props["part"] as? [String: Any] ?? [:]
            let sid = (info["id"] as? String)
                ?? (props["sessionID"] as? String)
                ?? (part["sessionID"] as? String)
                ?? (obj["session_id"] as? String)
                ?? (obj["sessionId"] as? String)
            guard let sid, !sid.isEmpty else { return nil }
            let cwd = (info["directory"] as? String) ?? (obj["cwd"] as? String) ?? (obj["directory"] as? String) ?? NSHomeDirectory()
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
                event: status == "ended" ? "SessionEnd" : (status == "waiting_for_input" ? "Stop" : ev),
                status: status, pid: nil, tty: nil, tool: (part["tool"] as? String) ?? (obj["tool"] as? String),
                toolInput: nil, toolUseId: nil, notificationType: nil,
                message: (info["title"] as? String) ?? (obj["message"] as? String)
            )
        }

        // 2. Cursor native hook payload
        if origin == "cursor" || obj["conversation_id"] != nil || obj["cursor_version"] != nil {
            guard let sid = (obj["conversation_id"] as? String) ?? (obj["session_id"] as? String), !sid.isEmpty else { return nil }
            let roots = obj["workspace_roots"] as? [String]
            let cwd = (obj["cwd"] as? String) ?? roots?.first ?? NSHomeDirectory()
            let ev = (obj["hook_event_name"] as? String) ?? (obj["event"] as? String) ?? ""
            let status: String
            let normEv: String
            switch ev {
            case "sessionEnd": status = "ended"; normEv = "SessionEnd"
            case "stop": status = "waiting_for_input"; normEv = "Stop"
            case "preCompact": status = "compacting"; normEv = "PreCompact"
            case "sessionStart": status = "idle"; normEv = "SessionStart"
            case "beforeSubmitPrompt": status = "processing"; normEv = "UserPromptSubmit"
            default: status = "processing"; normEv = ev
            }
            return HookEvent(
                provider: "cursor", sessionId: "cursor:\(sid)", cwd: cwd,
                event: normEv, status: status, pid: nil, tty: nil,
                tool: obj["tool_name"] as? String, toolInput: nil,
                toolUseId: obj["tool_use_id"] as? String, notificationType: nil,
                message: (obj["prompt"] as? String) ?? (obj["command"] as? String)
            )
        }

        // 3. Codex native hook payload
        if origin == "codex" || obj["hook_event_name"] != nil {
            guard let sid = obj["session_id"] as? String, !sid.isEmpty else { return nil }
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

nonisolated struct AnyCodable: Codable, @unchecked Sendable {
    let value: Any
    init(_ value: Any) { self.value = value }

    init(from decoder: Decoder) throws {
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

    func encode(to encoder: Encoder) throws {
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
