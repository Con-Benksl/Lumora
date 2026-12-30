//
//  SessionState.swift
//  Lumora
//

import Foundation

struct UsageInfo: Equatable, Sendable {
    var inputTokens: Int = 0
    var outputTokens: Int = 0
    var cacheReadTokens: Int = 0
    var cacheCreationTokens: Int = 0
    var latestContextTokens: Int = 0
    var modelName: String? = nil

    nonisolated init(
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        cacheReadTokens: Int = 0,
        cacheCreationTokens: Int = 0,
        latestContextTokens: Int = 0,
        modelName: String? = nil
    ) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheCreationTokens = cacheCreationTokens
        self.latestContextTokens = latestContextTokens
        self.modelName = modelName
    }

    nonisolated var totalTokens: Int { inputTokens + outputTokens + cacheReadTokens + cacheCreationTokens }

    nonisolated var contextWindowLimit: Int {
        ModelPricing.contextWindowTokens(for: modelName)
    }

    nonisolated var contextFillRatio: Double {
        let limit = contextWindowLimit
        guard limit > 0, latestContextTokens > 0 else { return 0 }
        return min(1.0, Double(latestContextTokens) / Double(limit))
    }

    nonisolated var estimatedCostUSD: Double {
        ModelPricing.estimateCostUSD(
            model: modelName,
            inputTokens: inputTokens,
            outputTokens: outputTokens,
            cacheReadTokens: cacheReadTokens,
            cacheCreationTokens: cacheCreationTokens
        )
    }

    nonisolated var formattedTotal: String {
        Self.formatTokenCount(totalTokens)
    }

    nonisolated static func formatTokenCount(_ total: Int) -> String {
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
    var activePhaseStartedAt: Date?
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
        activePhaseStartedAt: Date? = nil,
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
        self.activePhaseStartedAt = activePhaseStartedAt ?? (phase.isActive ? lastActivity : nil)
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

    nonisolated func formattedElapsedDuration(referenceDate: Date = Date()) -> String? {
        guard phase.isActive, let started = activePhaseStartedAt else { return nil }
        let totalSeconds = max(0, Int(referenceDate.timeIntervalSince(started)))
        guard totalSeconds >= 1 else { return nil }
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 { return String(format: "%dh %02dm", hours, minutes) }
        if minutes > 0 { return String(format: "%dm %02ds", minutes, seconds) }
        return "\(seconds)s"
    }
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
