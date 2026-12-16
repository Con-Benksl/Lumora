//
//  SessionStore.swift
//  Lumora
//
//  Single-pipeline actor store for all 10 AI coding agent providers.
//

import Combine
import Foundation

actor SessionStore {
    static let shared = SessionStore()

    private var sessions: [String: SessionState] = [:]
    private var livenessTask: Task<Void, Never>?

    private nonisolated(unsafe) let sessionsSubject = CurrentValueSubject<[SessionState], Never>([])
    private nonisolated(unsafe) let completionSubject = PassthroughSubject<SessionCompletionNotification, Never>()

    nonisolated var sessionsPublisher: AnyPublisher<[SessionState], Never> {
        sessionsSubject.eraseToAnyPublisher()
    }

    nonisolated var completionNotificationsPublisher: AnyPublisher<SessionCompletionNotification, Never> {
        completionSubject.eraseToAnyPublisher()
    }

    private init() {}

    func session(for sessionId: String) -> SessionState? { sessions[sessionId] }

    func startPeriodicLivenessCheck() {
        guard livenessTask == nil else { return }
        livenessTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                await self?.pruneDeadSessions()
            }
        }
    }

    func stopPeriodicLivenessCheck() {
        livenessTask?.cancel()
        livenessTask = nil
    }

    func process(_ event: SessionEvent) async {
        switch event {
        case .hook(let hook):
            await handleHook(hook)
        case .permissionApproved(let sid, let tid), .permissionDenied(let sid, let tid, _):
            if var s = sessions[sid], s.pendingToolId == tid {
                s.phase = .processing
                s.lastActivity = Date()
                sessions[sid] = s
                publish()
            }
        case .permissionSocketFailed(let sid, let tid):
            if var s = sessions[sid], let ctx = s.activePermission, ctx.toolUseId == tid {
                s.phase = .waitingForTerminalApproval(ctx)
                s.lastActivity = Date()
                sessions[sid] = s
                publish()
            }
        case .sessionEnded(let sid):
            if sessions.removeValue(forKey: sid) != nil { publish() }
        case .refreshPreview(let sid):
            guard var s = sessions[sid], s.provider == .claude else { return }
            let parsed = ConversationParser.parse(sessionId: s.sessionId, cwd: s.cwd)
            if parsed.lastMessage != nil || parsed.summary != nil || !parsed.recentTurns.isEmpty {
                s.conversationInfo = parsed
                sessions[sid] = s
                publish()
            }
        }
    }

    private func handleHook(_ hook: HookEvent) async {
        if hook.event == "SessionEnd" || hook.status == "ended" {
            if sessions.removeValue(forKey: hook.sessionId) != nil { publish() }
            return
        }

        let provider = hook.provider.flatMap { SessionProvider(rawValue: $0.lowercased()) } ?? .claude
        let isNew = sessions.index(forKey: hook.sessionId) == nil
        var s = sessions[hook.sessionId] ?? SessionState(
            sessionId: hook.sessionId, provider: provider, cwd: hook.cwd, pid: hook.pid, tty: hook.tty
        )

        if let pid = hook.pid { s.pid = pid }
        if let tty = hook.tty, !tty.isEmpty { s.tty = tty }
        let prevPhase = s.phase
        s.phase = hook.resolvedPhase
        s.lastActivity = Date()

        if let tool = hook.tool {
            s.conversationInfo.lastToolName = tool
            let summary = PermissionContext(
                toolUseId: hook.toolUseId ?? "", toolName: tool, toolInput: hook.toolInput, receivedAt: Date()
            ).formattedInput ?? hook.message ?? "Running \(ToolKind.displayName(tool))"
            s.conversationInfo.lastMessage = String(summary.prefix(160))
            s.conversationInfo.lastMessageRole = "tool"
            appendTurn(&s, role: .tool, title: ToolKind.displayName(tool), text: summary)
        } else if let msg = hook.message, !msg.isEmpty {
            let isUser = ["UserPromptSubmit", "PreInvocation", "BeforeAgent", "userPromptSubmitted"].contains(hook.event)
            let role: PreviewTurn.Role = isUser ? .user : .assistant
            s.conversationInfo.lastMessage = String(msg.prefix(160))
            s.conversationInfo.lastMessageRole = role.rawValue
            if isUser {
                if s.conversationInfo.firstUserMessage == nil { s.conversationInfo.firstUserMessage = String(msg.prefix(80)) }
                s.conversationInfo.lastUserMessageDate = Date()
            }
            appendTurn(&s, role: role, title: nil, text: msg)
        }

        if hook.event == "Stop" || hook.status == "waiting_for_input" {
            HookSocketServer.shared.cancelPendingPermissions(sessionId: hook.sessionId)
            if prevPhase.isWorking {
                s.completionNotificationAt = Date()
                completionSubject.send(SessionCompletionNotification(session: s))
            }
        } else if hook.event == "PostToolUse", let id = hook.toolUseId {
            HookSocketServer.shared.cancelPendingPermission(toolUseId: id)
        }

        sessions[hook.sessionId] = s
        publish()

        if provider == .claude, (hook.event == "Stop" || hook.event == "UserPromptSubmit" || isNew) {
            let parsed = ConversationParser.parse(sessionId: hook.sessionId, cwd: hook.cwd)
            if var updated = sessions[hook.sessionId],
               parsed.lastMessage != nil || parsed.summary != nil || !parsed.recentTurns.isEmpty {
                updated.conversationInfo = parsed
                sessions[hook.sessionId] = updated
                publish()
            }
        }
    }

    private func appendTurn(_ session: inout SessionState, role: PreviewTurn.Role, title: String?, text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        let clipped = String(cleaned.prefix(400))
        if let last = session.conversationInfo.recentTurns.last,
           last.role == role && last.title == title && last.text == clipped { return }
        session.conversationInfo.recentTurns.append(
            PreviewTurn(id: UUID().uuidString, role: role, title: title, text: clipped, timestamp: Date())
        )
        if session.conversationInfo.recentTurns.count > 12 {
            session.conversationInfo.recentTurns.removeFirst(session.conversationInfo.recentTurns.count - 12)
        }
    }

    private func pruneDeadSessions() {
        let now = Date()
        var changed = false
        for (id, session) in sessions {
            if let pid = session.pid, kill(pid_t(pid), 0) != 0 && errno == ESRCH {
                sessions.removeValue(forKey: id)
                changed = true
            } else if session.phase.isInactive, now.timeIntervalSince(session.lastActivity) > 3600 * 4 {
                sessions.removeValue(forKey: id)
                changed = true
            }
        }
        if changed { publish() }
    }

    private func publish() { sessionsSubject.send(Array(sessions.values)) }
}
