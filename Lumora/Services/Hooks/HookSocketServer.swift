//
//  HookSocketServer.swift
//  Lumora
//
//  Non-blocking Unix domain socket server (/tmp/lumora.sock) with single-pass JSON
//  decoding, reusable read buffer, cancel-handler FD lifecycle, EAGAIN-safe writes,
//  and immutable permission request IDs.
//

import Darwin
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

    var expectsResponse: Bool { event == "PermissionRequest" && status == "waiting_for_approval" }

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
    var closeOnCancel = true
    var onCancelComplete: (() -> Void)?

    init(fd: Int32) { self.fd = fd }
}

private nonisolated struct PendingPermission {
    let requestId: String
    let sessionId: String
    let clientSocket: Int32
    let expiryTimer: DispatchSourceTimer
}

nonisolated final class HookSocketServer: @unchecked Sendable {
    static let shared = HookSocketServer()
    static let socketPath = "/tmp/lumora.sock"
    private static let maxPayloadBytes = 512 * 1024
    private static let readTimeoutMs = 1000
    private static let permissionTimeoutSeconds = 300

    private var serverSocket: Int32 = -1
    private var didBindSocket = false
    private var acceptSource: DispatchSourceRead?
    private let queue = DispatchQueue(label: "com.conbenksl.lumora.socket", qos: .userInitiated)
    private var readScratch = [UInt8](repeating: 0, count: 16_384)
    private var activeReads: [Int32: ClientConnection] = [:]
    private var pendingPermissions: [String: PendingPermission] = [:]
    private var onEvent: (@Sendable (SessionEvent) -> Void)?
    private var onActivity: (@Sendable (LiveActivityPayload) -> Void)?
    private var onQuota: (@Sendable (ProviderQuotaPayload) -> Void)?

    private static let sharedEncoder = JSONEncoder()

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
            if self.didBindSocket {
                unlink(Self.socketPath)
                self.didBindSocket = false
            }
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
            completion?(self.writeResponse(pending: pending, decision: decision, reason: reason))
        }
    }

    func cancelPendingPermissions(sessionId: String) {
        queue.async { [weak self] in self?.cancelPendingPermissionsOnQueue(sessionId: sessionId) }
    }

    func cancelPendingPermission(toolUseId: String) {
        queue.async { [weak self] in
            guard let self, let p = self.pendingPermissions.removeValue(forKey: toolUseId) else { return }
            self.closePending(p)
        }
    }

    private func cancelPendingPermissionsOnQueue(sessionId: String) {
        let keys = pendingPermissions.compactMap { $0.value.sessionId == sessionId ? $0.key : nil }
        for key in keys {
            if let p = pendingPermissions.removeValue(forKey: key) { closePending(p) }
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
        let maxSunPath = MemoryLayout.size(ofValue: addr.sun_path)
        Self.socketPath.withCString { ptr in
            withUnsafeMutablePointer(to: &addr.sun_path.0) { _ = strlcpy($0, ptr, maxSunPath) }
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
        didBindSocket = true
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
        timer.setEventHandler { [weak self] in self?.completeClientRead(conn) }
        conn.timeoutTimer = timer
        timer.resume()

        let reader = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        reader.setEventHandler { [weak self] in self?.readAvailable(conn) }
        reader.setCancelHandler {
            if conn.closeOnCancel {
                close(conn.fd)
            } else {
                conn.onCancelComplete?()
                conn.onCancelComplete = nil
            }
        }
        conn.readSource = reader
        reader.resume()
    }

    private func readAvailable(_ conn: ClientConnection) {
        guard !conn.closed else { return }
        while conn.data.count < Self.maxPayloadBytes {
            let maxRead = min(readScratch.count, Self.maxPayloadBytes - conn.data.count)
            let n = readScratch.withUnsafeMutableBytes { buf -> Int in
                guard let base = buf.baseAddress else { return -1 }
                return read(conn.fd, base, maxRead)
            }
            if n > 0 {
                conn.data.append(contentsOf: readScratch[0..<n])
                // Only attempt JSON parse once payload looks potentially closed ('}' or '\n')
                if let last = conn.data.last, (last == 0x0A || last == 0x7D),
                   let parsedObj = try? JSONSerialization.jsonObject(with: conn.data) as? [String: Any] {
                    completeClientRead(conn, preParsed: parsedObj)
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

    private func completeClientRead(_ conn: ClientConnection, preParsed: [String: Any]? = nil) {
        guard !conn.closed else { return }
        activeReads.removeValue(forKey: conn.fd)
        let payload = conn.data
        guard !payload.isEmpty,
              let obj = preParsed ?? (try? JSONSerialization.jsonObject(with: payload) as? [String: Any]) else {
            finishRead(conn, closeFD: true)
            return
        }

        if let activity = Self.decodeLiveActivity(fromObject: obj) {
            finishRead(conn, closeFD: true)
            onActivity?(activity)
            return
        }

        if let quota = SubscriptionQuotaParser.decodeSocketQuota(fromObject: obj) {
            finishRead(conn, closeFD: true)
            onQuota?(quota)
            return
        }

        guard let event = Self.decodeHookEvent(fromObject: obj) else {
            finishRead(conn, closeFD: true)
            return
        }

        if event.expectsResponse {
            // Transfer FD ownership to PendingPermission only after readSource finishes cancelling
            conn.onCancelComplete = { [weak self] in
                self?.registerPendingPermission(event, clientSocket: conn.fd)
            }
            finishRead(conn, closeFD: false)
        } else {
            finishRead(conn, closeFD: true)
            if event.event == "SessionEnd" || event.status == "ended" {
                cancelPendingPermissionsOnQueue(sessionId: event.sessionId)
            }
            onEvent?(.hook(event))
        }
    }

    private func finishRead(_ conn: ClientConnection, closeFD: Bool) {
        guard !conn.closed else { return }
        conn.closed = true
        conn.closeOnCancel = closeFD
        conn.timeoutTimer?.cancel()
        conn.timeoutTimer = nil
        if let src = conn.readSource {
            conn.readSource = nil
            src.cancel()
        } else if closeFD {
            close(conn.fd)
        }
    }

    private func registerPendingPermission(_ event: HookEvent, clientSocket: Int32) {
        let requestId = UUID().uuidString
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .seconds(Self.permissionTimeoutSeconds))
        timer.setEventHandler { [weak self] in
            guard let self, let expired = self.pendingPermissions.removeValue(forKey: requestId) else { return }
            self.closePending(expired)
            self.onEvent?(.permissionSocketFailed(sessionId: expired.sessionId, toolUseId: expired.requestId))
        }
        timer.resume()

        let pending = PendingPermission(requestId: requestId, sessionId: event.sessionId, clientSocket: clientSocket, expiryTimer: timer)
        if let old = pendingPermissions.updateValue(pending, forKey: requestId) { closePending(old) }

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
        guard let payload = try? Self.sharedEncoder.encode(HookResponse(decision: decision, reason: reason)) else { return false }
        let ok = payload.withUnsafeBytes { bytes -> Bool in
            guard let base = bytes.baseAddress else { return false }
            var written = 0
            while written < payload.count {
                let n = write(pending.clientSocket, base.advanced(by: written), payload.count - written)
                if n > 0 {
                    written += n
                } else if n < 0 && errno == EINTR {
                    continue
                } else if n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) {
                    var pfd = pollfd(fd: pending.clientSocket, events: Int16(POLLOUT), revents: 0)
                    let ready = poll(&pfd, 1, 500)
                    if ready <= 0 { return false }
                } else {
                    return false
                }
            }
            return true
        }
        if !ok {
            onEvent?(.permissionSocketFailed(sessionId: pending.sessionId, toolUseId: pending.requestId))
        }
        return ok
    }

    // MARK: - Single-Pass Multi-Provider Payload Normalization

    static func decodeLiveActivity(from data: Data) -> LiveActivityPayload? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return decodeLiveActivity(fromObject: obj)
    }

    static func decodeLiveActivity(fromObject obj: [String: Any]) -> LiveActivityPayload? {
        guard let rawType = (obj["type"] as? String)?.lowercased(),
              rawType == "activity" || rawType == "live_activity",
              let id = (obj["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty else { return nil }

        let status = LiveActivityStatus(rawValue: (obj["status"] as? String)?.lowercased() ?? "running") ?? .running
        let title = ((obj["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if status != .dismissed && title.isEmpty { return nil }

        let subtitle = (obj["subtitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let progress: Double?
        if let p = (obj["progress"] as? Double) ?? (obj["progress"] as? Int).map(Double.init) {
            progress = min(1.0, max(0.0, p > 1.0 ? p / 100.0 : p))
        } else {
            progress = nil
        }

        let ttl = (obj["ttl"] as? Double) ?? (obj["ttl_seconds"] as? Double)
            ?? (obj["ttl"] as? Int).map(Double.init) ?? (obj["ttl_seconds"] as? Int).map(Double.init)

        return LiveActivityPayload(
            type: rawType, id: id, title: title.isEmpty ? id : String(title.prefix(80)),
            subtitle: subtitle.flatMap { $0.isEmpty ? nil : String($0.prefix(120)) },
            progress: progress, status: status, icon: obj["icon"] as? String, ttlSeconds: ttl
        )
    }

    static func decodeHookEvent(from data: Data) -> HookEvent? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return decodeHookEvent(fromObject: obj)
    }

    static func decodeHookEvent(fromObject obj: [String: Any]) -> HookEvent? {
        // 0. Standard Lumora HookEvent schema (single-pass dictionary decode — zero JSONDecoder reparse)
        if let sid = obj["session_id"] as? String, !sid.isEmpty,
           let cwd = obj["cwd"] as? String,
           let event = obj["event"] as? String,
           let status = obj["status"] as? String {
            let rawInput = obj["tool_input"] as? [String: Any]
            return HookEvent(
                provider: obj["provider"] as? String,
                sessionId: sid, cwd: cwd, event: event, status: status,
                pid: obj["pid"] as? Int, tty: obj["tty"] as? String,
                tool: obj["tool"] as? String,
                toolInput: rawInput?.mapValues(AnyCodable.init),
                toolUseId: obj["tool_use_id"] as? String,
                notificationType: obj["notification_type"] as? String,
                message: obj["message"] as? String
            )
        }

        let origin = (obj["origin"] as? String ?? "").lowercased()
        let home = PathFormatting.homeDirectoryPath

        // 1. OpenCode plugin payload
        if origin == "opencode" {
            let props = obj["properties"] as? [String: Any] ?? [:]
            let info = props["info"] as? [String: Any] ?? [:]
            let part = props["part"] as? [String: Any] ?? [:]
            guard let sid = (info["id"] as? String) ?? (props["sessionID"] as? String) ?? (part["sessionID"] as? String)
                ?? (obj["session_id"] as? String) ?? (obj["sessionId"] as? String), !sid.isEmpty else { return nil }
            let cwd = (info["directory"] as? String) ?? (obj["cwd"] as? String) ?? (obj["directory"] as? String) ?? home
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
            let cwd = (obj["cwd"] as? String) ?? (obj["workspace_roots"] as? [String])?.first ?? home
            let ev = (obj["hook_event_name"] as? String) ?? (obj["event"] as? String) ?? ""
            let (status, normEv): (String, String) = {
                switch ev {
                case "sessionEnd":         return ("ended", "SessionEnd")
                case "stop":               return ("waiting_for_input", "Stop")
                case "preCompact":         return ("compacting", "PreCompact")
                case "sessionStart":       return ("idle", "SessionStart")
                case "beforeSubmitPrompt": return ("processing", "UserPromptSubmit")
                default:                   return ("processing", ev)
                }
            }()
            return HookEvent(
                provider: "cursor", sessionId: "cursor:\(sid)", cwd: cwd, event: normEv, status: status,
                pid: nil, tty: nil, tool: obj["tool_name"] as? String, toolInput: nil,
                toolUseId: obj["tool_use_id"] as? String, notificationType: nil,
                message: (obj["prompt"] as? String) ?? (obj["command"] as? String)
            )
        }

        // 3. Codex native hook payload
        if origin == "codex" || obj["hook_event_name"] != nil {
            guard let sid = obj["session_id"] as? String, !sid.isEmpty else { return nil }
            let ev = (obj["hook_event_name"] as? String) ?? ""
            let status: String = (ev == "SessionEnd") ? "ended" : (ev == "Stop" ? "waiting_for_input" : (ev == "SessionStart" ? "idle" : "processing"))
            return HookEvent(
                provider: "codex", sessionId: "codex:\(sid)", cwd: (obj["cwd"] as? String) ?? home,
                event: ev, status: status, pid: obj["pid"] as? Int, tty: nil,
                tool: obj["tool_name"] as? String, toolInput: nil, toolUseId: obj["tool_use_id"] as? String,
                notificationType: nil, message: (obj["prompt"] as? String) ?? (obj["last_assistant_message"] as? String)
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
