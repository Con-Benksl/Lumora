//
//  SessionStore.swift
//  Lumora
//
//  Single source of truth for active AI coding sessions across
//  Claude Code, Codex, OpenCode, and Cursor.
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

    func session(for sessionId: String) -> SessionState? {
        sessions[sessionId]
    }

    func startPeriodicLivenessCheck() {
        guard livenessTask == nil else { return }
        livenessTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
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
        case .claudeHook(let hook):
            await handleClaude(hook)
        case .codex(let codex):
            handleCodex(codex)
        case .opencode(let opencode):
            handleOpencode(opencode)
        case .cursor(let cursor):
            handleCursor(cursor)
        case .permissionApproved(let sessionId, let toolUseId):
            if var s = sessions[sessionId], s.pendingToolId == toolUseId {
                s.phase = .processing
                s.lastActivity = Date()
                sessions[sessionId] = s
                publish()
            }
        case .permissionDenied(let sessionId, let toolUseId, _):
            if var s = sessions[sessionId], s.pendingToolId == toolUseId {
                s.phase = .processing
                s.lastActivity = Date()
                sessions[sessionId] = s
                publish()
            }
        case .permissionSocketFailed(let sessionId, let toolUseId):
            if var s = sessions[sessionId], let ctx = s.activePermission, ctx.toolUseId == toolUseId {
                s.phase = .waitingForTerminalApproval(ctx)
                s.lastActivity = Date()
                sessions[sessionId] = s
                publish()
            }
        case .sessionEnded(let sessionId):
            if sessions.removeValue(forKey: sessionId) != nil {
                publish()
            }
        case .refreshPreview(let sessionId):
            guard var s = sessions[sessionId], s.provider == .claude else { return }
            let parsed = ConversationParser.parse(sessionId: s.sessionId, cwd: s.cwd)
            if parsed.lastMessage != nil || parsed.summary != nil || !parsed.recentTurns.isEmpty {
                s.conversationInfo = parsed
                sessions[sessionId] = s
                publish()
            }
        }
    }

    // MARK: - Unified Hook Provider Handler (Claude + Antigravity / Copilot / Pi / Gemini / Windsurf / Droid)

    private func handleClaude(_ hook: HookEvent) async {
        if hook.event == "SessionEnd" || hook.status == "ended" {
            sessions.removeValue(forKey: hook.sessionId)
            publish()
            return
        }

        let provider = hook.provider.flatMap { SessionProvider(rawValue: $0.lowercased()) } ?? .claude
        let isNew = sessions[hook.sessionId] == nil
        var s = sessions[hook.sessionId] ?? SessionState(
            sessionId: hook.sessionId,
            provider: provider,
            cwd: hook.cwd,
            pid: hook.pid,
            tty: hook.tty,
            isInTmux: false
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
            let role: PreviewTurn.Role = (hook.event == "UserPromptSubmit" || hook.event == "PreInvocation" || hook.event == "BeforeAgent" || hook.event == "userPromptSubmitted") ? .user : .assistant
            s.conversationInfo.lastMessage = String(msg.prefix(160))
            s.conversationInfo.lastMessageRole = role.rawValue
            if role == .user {
                if s.conversationInfo.firstUserMessage == nil { s.conversationInfo.firstUserMessage = String(msg.prefix(80)) }
                s.conversationInfo.lastUserMessageDate = Date()
            }
            appendTurn(&s, role: role, title: nil, text: msg)
        }

        if hook.event == "Stop" || hook.status == "waiting_for_input" {
            HookSocketServer.shared.cancelPendingPermissions(sessionId: hook.sessionId)
            if prevPhase == .processing || prevPhase == .compacting {
                s.completionNotificationAt = Date()
                completionSubject.send(SessionCompletionNotification(session: s))
            }
        } else if hook.event == "PostToolUse", let id = hook.toolUseId {
            HookSocketServer.shared.cancelPendingPermission(toolUseId: id)
        }

        sessions[hook.sessionId] = s
        publish()

        if isNew, let pid = s.pid {
            let tree = ProcessTreeBuilder.shared.buildTree()
            let inTmux = ProcessTreeBuilder.shared.isInTmux(pid: pid, tree: tree)
            if var updated = sessions[hook.sessionId] {
                updated.isInTmux = inTmux
                sessions[hook.sessionId] = updated
                publish()
            }
        }

        if provider == .claude, (hook.event == "Stop" || hook.event == "UserPromptSubmit" || isNew) {
            let sid = hook.sessionId
            let cwd = hook.cwd
            let parsed = ConversationParser.parse(sessionId: sid, cwd: cwd)
            if var updated = sessions[sid], parsed.lastMessage != nil || parsed.summary != nil || !parsed.recentTurns.isEmpty {
                updated.conversationInfo = parsed
                sessions[sid] = updated
                publish()
            }
        }
    }

    // MARK: - Codex

    private func handleCodex(_ event: CodexSessionEvent) {
        switch event {
        case .sessionStart(let id, let cwd, _):
            upsert(id: id, provider: .codex, cwd: cwd) { $0.phase = .idle }
        case .sessionEnd(let id, _, _):
            sessions.removeValue(forKey: id)
            publish()
        case .userPromptSubmit(let id, let cwd, let prompt):
            upsert(id: id, provider: .codex, cwd: cwd) { s in
                s.phase = .processing
                if let prompt, !prompt.isEmpty {
                    if s.conversationInfo.firstUserMessage == nil { s.conversationInfo.firstUserMessage = String(prompt.prefix(80)) }
                    s.conversationInfo.lastUserMessageDate = Date()
                    s.conversationInfo.lastMessage = String(prompt.prefix(160))
                    s.conversationInfo.lastMessageRole = "user"
                    appendTurn(&s, role: .user, title: nil, text: prompt)
                }
            }
        case .preTool(let id, let cwd, let tool, _, _, let summary):
            upsert(id: id, provider: .codex, cwd: cwd) { s in
                s.phase = .processing
                s.conversationInfo.lastToolName = tool
                s.conversationInfo.lastMessage = summary ?? tool
                s.conversationInfo.lastMessageRole = "tool"
                appendTurn(&s, role: .tool, title: ToolKind.displayName(tool), text: summary ?? tool)
            }
        case .postTool(let id, let cwd, let tool, _, let summary, _, _):
            upsert(id: id, provider: .codex, cwd: cwd) { s in
                s.phase = .processing
                s.conversationInfo.lastToolName = tool
                if let summary { s.conversationInfo.lastMessage = summary }
            }
        case .permissionRequest(let id, let cwd, let tool, let toolUseId, let input, let summary):
            upsert(id: id, provider: .codex, cwd: cwd) { s in
                let codableInput = input.mapValues { AnyCodable($0) }
                let ctx = PermissionContext(
                    toolUseId: toolUseId ?? UUID().uuidString,
                    toolName: tool ?? "Tool",
                    toolInput: codableInput.isEmpty ? (summary.map { ["command": AnyCodable($0)] }) : codableInput,
                    receivedAt: Date()
                )
                s.phase = .waitingForTerminalApproval(ctx)
            }
        case .compactingStarted(let id, let cwd):
            upsert(id: id, provider: .codex, cwd: cwd) { $0.phase = .compacting }
        case .compactingFinished(let id, let cwd), .subagentStarted(let id, let cwd), .subagentStopped(let id, let cwd):
            upsert(id: id, provider: .codex, cwd: cwd) { $0.phase = .processing }
        case .stop(let id, let cwd):
            upsert(id: id, provider: .codex, cwd: cwd) { s in
                let wasWorking = s.phase == .processing || s.phase == .compacting
                s.phase = .waitingForInput
                if wasWorking { completionSubject.send(SessionCompletionNotification(session: s)) }
            }
        }
    }

    // MARK: - OpenCode

    private func handleOpencode(_ event: OpencodeSessionEvent) {
        switch event {
        case .sessionStart(let id, let cwd):
            upsert(id: id, provider: .opencode, cwd: cwd) { _ in }
        case .processingStarted(let id, let cwd):
            upsert(id: id, provider: .opencode, cwd: cwd) { $0.phase = .processing }
        case .waitingForUserInput(let id, let cwd):
            upsert(id: id, provider: .opencode, cwd: cwd) { $0.phase = .waitingForInput }
        case .userPrompt(let id, let cwd, let prompt):
            upsert(id: id, provider: .opencode, cwd: cwd) { s in
                s.phase = .processing
                if s.conversationInfo.firstUserMessage == nil { s.conversationInfo.firstUserMessage = String(prompt.prefix(80)) }
                s.conversationInfo.lastUserMessageDate = Date()
                s.conversationInfo.lastMessage = String(prompt.prefix(160))
                s.conversationInfo.lastMessageRole = "user"
                appendTurn(&s, role: .user, title: nil, text: prompt)
            }
        case .assistantText(let id, let cwd, let text):
            upsert(id: id, provider: .opencode, cwd: cwd) { s in
                s.phase = .processing
                s.conversationInfo.lastMessage = String(text.prefix(160))
                s.conversationInfo.lastMessageRole = "assistant"
                appendTurn(&s, role: .assistant, title: nil, text: text)
            }
        case .toolActivity(let id, let cwd, let tool, let summary):
            upsert(id: id, provider: .opencode, cwd: cwd) { s in
                s.phase = .processing
                s.conversationInfo.lastToolName = tool
                s.conversationInfo.lastMessage = summary ?? tool
                s.conversationInfo.lastMessageRole = "tool"
                appendTurn(&s, role: .tool, title: ToolKind.displayName(tool), text: summary ?? tool)
            }
        case .stop(let id, let cwd):
            upsert(id: id, provider: .opencode, cwd: cwd) { s in
                let wasWorking = s.phase == .processing
                s.phase = .waitingForInput
                if wasWorking { completionSubject.send(SessionCompletionNotification(session: s)) }
            }
        }
    }

    // MARK: - Cursor

    private func handleCursor(_ event: CursorSessionEvent) {
        switch event {
        case .sessionStart(let id, let cwd):
            upsert(id: id, provider: .cursor, cwd: cwd) { $0.phase = .idle }
        case .processingStarted(let id, let cwd):
            upsert(id: id, provider: .cursor, cwd: cwd) { $0.phase = .processing }
        case .compactingStarted(let id, let cwd):
            upsert(id: id, provider: .cursor, cwd: cwd) { $0.phase = .compacting }
        case .stop(let id, let cwd, _):
            upsert(id: id, provider: .cursor, cwd: cwd) { s in
                let wasWorking = s.phase == .processing || s.phase == .compacting
                s.phase = .waitingForInput
                s.completionNotificationAt = Date()
                if wasWorking { completionSubject.send(SessionCompletionNotification(session: s)) }
            }
        case .sessionEnd(let id):
            sessions.removeValue(forKey: id)
            publish()
        }
    }

    // MARK: - Helpers

    private func upsert(id: String, provider: SessionProvider, cwd: String, mutate: (inout SessionState) -> Void) {
        var session = sessions[id] ?? SessionState(sessionId: id, provider: provider, cwd: cwd)
        mutate(&session)
        session.lastActivity = Date()
        sessions[id] = session
        publish()
    }

    private func appendTurn(_ session: inout SessionState, role: PreviewTurn.Role, title: String?, text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        let clipped = String(cleaned.prefix(400))
        if let last = session.conversationInfo.recentTurns.last, last.role == role && last.title == title && last.text == clipped {
            return
        }
        session.conversationInfo.recentTurns.append(PreviewTurn(
            id: UUID().uuidString, role: role, title: title, text: clipped, timestamp: Date()
        ))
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
            } else if session.phase == .idle || session.phase == .waitingForInput,
                      now.timeIntervalSince(session.lastActivity) > 3600 * 4 {
                sessions.removeValue(forKey: id)
                changed = true
            }
        }
        if changed { publish() }
    }

    private func publish() {
        sessionsSubject.send(Array(sessions.values))
    }
}
