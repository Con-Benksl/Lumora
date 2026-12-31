//
//  SessionStore.swift
//  Lumora
//
//  FIFO-serialized actor store for all 10 AI coding agent providers, with
//  immutable permission ID matching, PID tmux caching, generation-guarded
//  transcript parsing, and stale-session expiry.
//

import Combine
import Foundation

actor SessionStore {
    static let shared = SessionStore()

    private static let userPromptEvents: Set<String> = [
        "UserPromptSubmit", "beforeSubmitPrompt", "PreInvocation",
        "BeforeAgent", "userPromptSubmitted", "pre_user_prompt"
    ]
    private static let turnCompleteEvents: Set<String> = [
        "Stop", "PostInvocation", "AfterAgent", "agentStop", "post_cascade_response"
    ]

    private var sessions: [String: SessionState] = [:]
    private var tmuxPidCache: [Int: Bool] = [:]
    private var previewGeneration: [String: UInt64] = [:]
    private var livenessTask: Task<Void, Never>?

    private nonisolated let eventContinuation: AsyncStream<SessionEvent>.Continuation
    private nonisolated(unsafe) let sessionsSubject = CurrentValueSubject<[SessionState], Never>([])
    private nonisolated(unsafe) let completionSubject = PassthroughSubject<SessionCompletionNotification, Never>()

    nonisolated var sessionsPublisher: AnyPublisher<[SessionState], Never> {
        sessionsSubject.eraseToAnyPublisher()
    }

    nonisolated var completionNotificationsPublisher: AnyPublisher<SessionCompletionNotification, Never> {
        completionSubject.eraseToAnyPublisher()
    }

    private init() {
        let (stream, continuation) = AsyncStream<SessionEvent>.makeStream()
        self.eventContinuation = continuation
        Task.detached(priority: .userInitiated) {
            for await event in stream {
                await SessionStore.shared.process(event)
            }
        }
    }

    /// Strictly FIFO event enqueue (eliminates out-of-order Task scheduling races).
    nonisolated func enqueue(_ event: SessionEvent) {
        eventContinuation.yield(event)
    }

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
            removeSession(id: sid)
        case .refreshPreview(let sid):
            guard let s = sessions[sid], s.provider == .claude else { return }
            let gen = bumpPreviewGeneration(for: sid)
            let cwd = s.cwd
            let parsed = await Task.detached(priority: .utility) {
                ConversationParser.parse(sessionId: sid, cwd: cwd)
            }.value
            applyParsedPreview(sessionId: sid, generation: gen, info: parsed)
        }
    }

    private func handleHook(_ hook: HookEvent) async {
        if hook.event == "SessionEnd" || hook.status == "ended" {
            removeSession(id: hook.sessionId)
            return
        }

        let provider = hook.provider.flatMap { SessionProvider(rawValue: $0.lowercased()) } ?? .claude
        let isNew = sessions.index(forKey: hook.sessionId) == nil
        var s = sessions[hook.sessionId] ?? SessionState(
            sessionId: hook.sessionId, provider: provider, cwd: hook.cwd, pid: hook.pid, tty: hook.tty
        )

        if let pid = hook.pid, pid > 1 {
            s.pid = pid
            if let cached = tmuxPidCache[pid] {
                s.isInTmux = cached
            } else {
                let inTmux = WindowFocusService.isInsideTmux(pid: pid)
                tmuxPidCache[pid] = inTmux
                s.isInTmux = inTmux
            }
        }
        if let tty = hook.tty, !tty.isEmpty { s.tty = tty }

        let prevPhase = s.phase
        let nextPhase = hook.resolvedPhase
        let now = Date()
        s.phase = nextPhase
        s.lastActivity = now
        if nextPhase.isActive {
            if !prevPhase.isActive || s.activePhaseStartedAt == nil { s.activePhaseStartedAt = now }
        } else {
            s.activePhaseStartedAt = nil
        }

        let isUserPromptEvent = Self.userPromptEvents.contains(hook.event)
        let isToolCallEvent = (hook.tool != nil) && (hook.event == "PreToolUse" || hook.status == "running_tool" || hook.event == "BeforeTool")
        let isTurnCompleteEvent = Self.turnCompleteEvents.contains(hook.event)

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
        if isUserPromptEvent || isToolCallEvent || isTurnCompleteEvent {
            Task { @MainActor in
                SubscriptionQuotaStore.shared.notifyAgentActivity(provider: provider, isTurnComplete: isTurnCompleteEvent)
            }
        }

        if let tool = hook.tool {
            let summary = PermissionContext(
                toolUseId: hook.toolUseId ?? "", toolName: tool, toolInput: hook.toolInput, receivedAt: now
            ).formattedInput ?? hook.message ?? "Running \(ToolKind.displayName(tool))"
            s.conversationInfo.lastMessage = String(summary.prefix(160))
            appendTurn(&s, role: .tool, title: ToolKind.displayName(tool), text: summary, now: now)
            _ = bumpPreviewGeneration(for: hook.sessionId)
        } else if let msg = hook.message, !msg.isEmpty {
            let role: PreviewTurn.Role = isUserPromptEvent ? .user : .assistant
            s.conversationInfo.lastMessage = String(msg.prefix(160))
            if isUserPromptEvent {
                if s.conversationInfo.firstUserMessage == nil { s.conversationInfo.firstUserMessage = String(msg.prefix(80)) }
                s.conversationInfo.lastUserMessageDate = now
            }
            appendTurn(&s, role: role, title: nil, text: msg, now: now)
            _ = bumpPreviewGeneration(for: hook.sessionId)
        }

        if isTurnCompleteEvent {
            HookSocketServer.shared.cancelPendingPermissions(sessionId: hook.sessionId)
            if prevPhase.isWorking && hook.status == "waiting_for_input" {
                s.completionNotificationAt = now
                completionSubject.send(SessionCompletionNotification(session: s))
            }
        } else if hook.event == "PostToolUse", let id = hook.toolUseId {
            HookSocketServer.shared.cancelPendingPermission(toolUseId: id)
        }

        sessions[hook.sessionId] = s
        publish()

        if provider == .claude, (hook.event == "Stop" || hook.event == "UserPromptSubmit" || isNew) {
            let sid = hook.sessionId, cwd = hook.cwd
            let gen = bumpPreviewGeneration(for: sid)
            Task.detached(priority: .utility) { [weak self] in
                let parsed = ConversationParser.parse(sessionId: sid, cwd: cwd)
                await self?.applyParsedPreview(sessionId: sid, generation: gen, info: parsed)
            }
        }
    }

    private func bumpPreviewGeneration(for sessionId: String) -> UInt64 {
        let next = (previewGeneration[sessionId] ?? 0) &+ 1
        previewGeneration[sessionId] = next
        return next
    }

    private func applyParsedPreview(sessionId: String, generation: UInt64, info: ConversationInfo) {
        guard previewGeneration[sessionId] == generation,
              info.lastMessage != nil || info.summary != nil || !info.recentTurns.isEmpty,
              var updated = sessions[sessionId] else { return }
        updated.conversationInfo = info
        sessions[sessionId] = updated
        publish()
    }

    private func removeSession(id: String) {
        HookSocketServer.shared.cancelPendingPermissions(sessionId: id)
        previewGeneration.removeValue(forKey: id)
        if let removed = sessions.removeValue(forKey: id) {
            if let pid = removed.pid { tmuxPidCache.removeValue(forKey: pid) }
            publish()
        }
    }

    private func appendTurn(_ session: inout SessionState, role: PreviewTurn.Role, title: String?, text: String, now: Date) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        let clipped = String(cleaned.prefix(400))
        if let last = session.conversationInfo.recentTurns.last,
           last.role == role && last.title == title && last.text == clipped { return }
        session.conversationInfo.recentTurns.append(
            PreviewTurn(id: UUID().uuidString, role: role, title: title, text: clipped, timestamp: now)
        )
        if session.conversationInfo.recentTurns.count > 12 {
            session.conversationInfo.recentTurns.removeFirst(session.conversationInfo.recentTurns.count - 12)
        }
    }

    private func pruneDeadSessions() {
        let now = Date()
        var toRemove: [String] = []
        var toIdle: [String] = []

        for (id, session) in sessions {
            if let pid = session.pid, pid > 1, kill(pid_t(pid), 0) != 0 && errno == ESRCH {
                toRemove.append(id)
            } else if session.pid == nil && session.phase.isWorking && now.timeIntervalSince(session.lastActivity) > 1200 {
                toIdle.append(id)
            } else if session.phase.isInactive && now.timeIntervalSince(session.lastActivity) > 3600 * 4 {
                toRemove.append(id)
            }
        }

        guard !toRemove.isEmpty || !toIdle.isEmpty else { return }
        for id in toIdle {
            if var s = sessions[id] {
                s.phase = .idle
                s.activePhaseStartedAt = nil
                sessions[id] = s
            }
        }
        for id in toRemove {
            HookSocketServer.shared.cancelPendingPermissions(sessionId: id)
            previewGeneration.removeValue(forKey: id)
            if let removed = sessions.removeValue(forKey: id), let pid = removed.pid {
                tmuxPidCache.removeValue(forKey: pid)
            }
        }
        publish()
    }

    private func publish() { sessionsSubject.send(Array(sessions.values)) }
}
