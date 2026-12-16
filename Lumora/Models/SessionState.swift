//
//  SessionState.swift
//  Lumora
//

import Foundation

struct UsageInfo: Equatable, Sendable {
    var inputTokens: Int = 0
    var outputTokens: Int = 0
    nonisolated init(inputTokens: Int = 0, outputTokens: Int = 0) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
    }

    nonisolated var totalTokens: Int { inputTokens + outputTokens }

    nonisolated var formattedTotal: String {
        let total = totalTokens
        if total >= 1_000_000 { return String(format: "%.1fM", Double(total) / 1_000_000) }
        if total >= 1_000 { return String(format: "%.1fk", Double(total) / 1_000) }
        return "\(total)"
    }
}

struct PreviewTurn: Equatable, Identifiable, Sendable {
    enum Role: String, Equatable, Sendable {
        case user
        case assistant
        case tool
    }

    let id: String
    let role: Role
    let title: String?
    let text: String
    let timestamp: Date
}

struct ConversationInfo: Equatable, Sendable {
    var summary: String?
    var lastMessage: String?
    var lastMessageRole: String?
    var lastToolName: String?
    var firstUserMessage: String?
    var lastUserMessageDate: Date?
    var usage: UsageInfo = UsageInfo()
    var recentTurns: [PreviewTurn] = []

    nonisolated init() {}
}

struct SessionState: Equatable, Identifiable, Sendable {
    let sessionId: String
    let provider: SessionProvider
    let cwd: String
    let projectName: String

    var pid: Int?
    var tty: String?
    var isInTmux: Bool
    var phase: SessionPhase
    var conversationInfo: ConversationInfo
    var completionNotificationAt: Date?
    var lastActivity: Date
    var createdAt: Date

    nonisolated var id: String { sessionId }

    nonisolated init(
        sessionId: String,
        provider: SessionProvider = .claude,
        cwd: String,
        projectName: String? = nil,
        pid: Int? = nil,
        tty: String? = nil,
        isInTmux: Bool = false,
        phase: SessionPhase = .idle,
        conversationInfo: ConversationInfo = ConversationInfo(),
        completionNotificationAt: Date? = nil,
        lastActivity: Date = Date(),
        createdAt: Date = Date()
    ) {
        self.sessionId = sessionId
        self.provider = provider
        self.cwd = cwd
        self.projectName = projectName ?? URL(fileURLWithPath: cwd).lastPathComponent
        self.pid = pid
        self.tty = tty
        self.isInTmux = isInTmux
        self.phase = phase
        self.conversationInfo = conversationInfo
        self.completionNotificationAt = completionNotificationAt
        self.lastActivity = lastActivity
        self.createdAt = createdAt
    }

    nonisolated var needsAttention: Bool { phase.needsAttention }

    nonisolated var activePermission: PermissionContext? {
        switch phase {
        case .waitingForApproval(let ctx), .waitingForTerminalApproval(let ctx):
            return ctx
        default:
            return nil
        }
    }

    nonisolated var stableId: String {
        if let pid { return "\(pid)-\(sessionId)" }
        return sessionId
    }

    nonisolated var displayTitle: String {
        if let summary = conversationInfo.summary, !summary.isEmpty { return summary }
        if let first = conversationInfo.firstUserMessage, !first.isEmpty { return first }
        return projectName.isEmpty ? "Session" : projectName
    }

    nonisolated var pendingToolName: String? { activePermission?.toolName }
    nonisolated var pendingToolId: String? { activePermission?.toolUseId }
    nonisolated var pendingToolInput: String? { activePermission?.formattedInput }
    nonisolated var lastMessage: String? { conversationInfo.lastMessage }
    nonisolated var lastMessageRole: String? { conversationInfo.lastMessageRole }
    nonisolated var lastToolName: String? { conversationInfo.lastToolName }
    nonisolated var lastUserMessageDate: Date? { conversationInfo.lastUserMessageDate }
    nonisolated var usage: UsageInfo { conversationInfo.usage }
    nonisolated var recentTurns: [PreviewTurn] { conversationInfo.recentTurns }
}

struct SessionCompletionNotification: Equatable, Identifiable, Sendable {
    let id: UUID
    let sessionId: String
    let provider: SessionProvider
    let pid: Int?

    nonisolated init(session: SessionState) {
        self.id = UUID()
        self.sessionId = session.sessionId
        self.provider = session.provider
        self.pid = session.pid
    }
}
