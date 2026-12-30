//
//  SessionStore.swift
//  Lumora
//
//  Single-pipeline actor store for all 10 AI coding agent providers, with
//  immutable permission ID matching, background Claude transcript parsing,
//  and stale-session expiry for hook-only (non-PID) agents.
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
                if s.activePhaseStartedAt == nil { s.activePhaseStartedAt = s.lastActivity }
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
            HookSocketServer.shared.cancelPendingPermissions(sessionId: sid)
            if sessions.removeValue(forKey: sid) != nil { publish() }
        case .refreshPreview(let sid):
            guard let s = sessions[sid], s.provider == .claude else { return }
            let cwd = s.cwd
            let parsed = await Task.detached(priority: .utility) {
                ConversationParser.parse(sessionId: sid, cwd: cwd)
            }.value
            if var updated = sessions[sid],
               parsed.lastMessage != nil || parsed.summary != nil || !parsed.recentTurns.isEmpty {
                updated.conversationInfo = parsed
                sessions[sid] = updated
                publish()
            }
        }
    }

    private func handleHook(_ hook: HookEvent) async {
        if hook.event == "SessionEnd" || hook.status == "ended" {
            HookSocketServer.shared.cancelPendingPermissions(sessionId: hook.sessionId)
            if sessions.removeValue(forKey: hook.sessionId) != nil { publish() }
            return
        }

        let provider = hook.provider.flatMap { SessionProvider(rawValue: $0.lowercased()) } ?? .claude
        let isNew = sessions.index(forKey: hook.sessionId) == nil
        var s = sessions[hook.sessionId] ?? SessionState(
            sessionId: hook.sessionId, provider: provider, cwd: hook.cwd, pid: hook.pid, tty: hook.tty
        )

        if let pid = hook.pid {
            s.pid = pid
            if !s.isInTmux { s.isInTmux = WindowFocusService.isInsideTmux(pid: pid) }
        }
        if let tty = hook.tty, !tty.isEmpty { s.tty = tty }
        let prevPhase = s.phase
        let nextPhase = hook.resolvedPhase
        let now = Date()
        s.phase = nextPhase
        s.lastActivity = now
        if nextPhase.isActive {
            if !prevPhase.isActive || s.activePhaseStartedAt == nil {
                s.activePhaseStartedAt = now
            }
        } else {
            s.activePhaseStartedAt = nil
        }

        let isUserPromptEvent = ["UserPromptSubmit", "beforeSubmitPrompt", "PreInvocation", "BeforeAgent", "userPromptSubmitted", "pre_user_prompt"].contains(hook.event)
        let isToolCallEvent = (hook.tool != nil) && (hook.event == "PreToolUse" || hook.status == "running_tool" || hook.event == "BeforeTool")
        if isNew || isUserPromptEvent || isToolCallEvent {
            LocalActivityLedger.shared.record(
                provider: provider,
                sessionId: hook.sessionId,
                projectName: s.projectName,
                isPrompt: isUserPromptEvent,
                isToolCall: isToolCallEvent,
                now: now
            )
        }

        if let tool = hook.tool {
            s.conversationInfo.lastToolName = tool
            let summary = PermissionContext(
                toolUseId: hook.toolUseId ?? "", toolName: tool, toolInput: hook.toolInput, receivedAt: Date()
            ).formattedInput ?? hook.message ?? "Running \(ToolKind.displayName(tool))"
            s.conversationInfo.lastMessage = String(summary.prefix(160))
            s.conversationInfo.lastMessageRole = "tool"
            appendTurn(&s, role: .tool, title: ToolKind.displayName(tool), text: summary)
        } else if let msg = hook.message, !msg.isEmpty {
            let isUser = ["UserPromptSubmit", "beforeSubmitPrompt", "PreInvocation", "BeforeAgent", "userPromptSubmitted", "pre_user_prompt"].contains(hook.event)
            let role: PreviewTurn.Role = isUser ? .user : .assistant
            s.conversationInfo.lastMessage = String(msg.prefix(160))
            s.conversationInfo.lastMessageRole = role.rawValue
            if isUser {
                if s.conversationInfo.firstUserMessage == nil { s.conversationInfo.firstUserMessage = String(msg.prefix(80)) }
                s.conversationInfo.lastUserMessageDate = Date()
            }
            appendTurn(&s, role: role, title: nil, text: msg)
        }

        if hook.event == "Stop" {
            HookSocketServer.shared.cancelPendingPermissions(sessionId: hook.sessionId)
            if prevPhase.isWorking && hook.status == "waiting_for_input" {
                s.completionNotificationAt = Date()
                completionSubject.send(SessionCompletionNotification(session: s))
            }
        } else if hook.event == "PostToolUse", let id = hook.toolUseId {
            HookSocketServer.shared.cancelPendingPermission(toolUseId: id)
        }

        sessions[hook.sessionId] = s
        publish()

        if provider == .claude, (hook.event == "Stop" || hook.event == "UserPromptSubmit" || isNew) {
            let sid = hook.sessionId, cwd = hook.cwd
            Task.detached(priority: .utility) { [weak self] in
                let parsed = ConversationParser.parse(sessionId: sid, cwd: cwd)
                guard parsed.lastMessage != nil || parsed.summary != nil || !parsed.recentTurns.isEmpty else { return }
                await self?.applyParsedPreview(sessionId: sid, info: parsed)
            }
        }
    }

    private func applyParsedPreview(sessionId: String, info: ConversationInfo) {
        guard var updated = sessions[sessionId] else { return }
        updated.conversationInfo = info
        sessions[sessionId] = updated
        publish()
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
        for (id, var session) in sessions {
            if let pid = session.pid, kill(pid_t(pid), 0) != 0 && errno == ESRCH {
                HookSocketServer.shared.cancelPendingPermissions(sessionId: id)
                sessions.removeValue(forKey: id)
                changed = true
            } else if session.pid == nil && session.phase.isWorking && now.timeIntervalSince(session.lastActivity) > 1200 {
                // Non-PID hook session with no events for 20 min (missed Stop): downgrade safely to idle
                session.phase = .idle
                sessions[id] = session
                changed = true
            } else if session.phase.isInactive && now.timeIntervalSince(session.lastActivity) > 3600 * 4 {
                HookSocketServer.shared.cancelPendingPermissions(sessionId: id)
                sessions.removeValue(forKey: id)
                changed = true
            }
        }
        if changed { publish() }
    }

    private func publish() { sessionsSubject.send(Array(sessions.values)) }
}
