//
//  SessionListOrganizer.swift
//  Lumora
//
//  Deterministic pure-Swift sorting, attention filtering, and project/subagent
//  grouping for concurrent AI coding agent sessions.
//

import Foundation

nonisolated enum SessionFilterMode: String, CaseIterable, Equatable, Sendable {
    case all
    case attentionOnly
}

struct SessionProjectGroup: Equatable, Identifiable, Sendable {
    let id: String
    let projectName: String
    let sessions: [SessionState]

    nonisolated var leadSession: SessionState { sessions[0] }
    nonisolated var hasPendingApproval: Bool { sessions.contains { $0.phase.isWaitingForApproval || $0.phase.isWaitingForTerminalApproval } }
    nonisolated var workingCount: Int { sessions.filter { $0.phase.isWorking }.count }
    nonisolated var attentionCount: Int { sessions.filter { $0.needsAttention || $0.phase.isWorking }.count }
}

nonisolated enum SessionListOrganizer {
    static func phasePriority(_ phase: SessionPhase) -> Int {
        switch phase {
        case .waitingForApproval, .waitingForTerminalApproval: return 0
        case .processing, .compacting: return 1
        case .waitingForInput: return 2
        case .idle, .ended: return 3
        }
    }

    static func sort(_ sessions: [SessionState]) -> [SessionState] {
        sessions.sorted { a, b in
            let pa = phasePriority(a.phase)
            let pb = phasePriority(b.phase)
            if pa != pb { return pa < pb }
            let da = a.lastUserMessageDate ?? a.lastActivity
            let db = b.lastUserMessageDate ?? b.lastActivity
            if da != db { return da > db }
            return a.sessionId < b.sessionId
        }
    }

    static func filter(_ sessions: [SessionState], mode: SessionFilterMode) -> [SessionState] {
        let sorted = sort(sessions)
        switch mode {
        case .all:
            return sorted
        case .attentionOnly:
            return sorted.filter { $0.needsAttention || $0.phase.isWorking }
        }
    }

    static func groupByProject(_ sessions: [SessionState]) -> [SessionProjectGroup] {
        let sorted = sort(sessions)
        var order: [String] = []
        var buckets: [String: [SessionState]] = [:]
        var names: [String: String] = [:]

        for session in sorted {
            let key = normalizedProjectKey(cwd: session.cwd, fallbackName: session.projectName)
            if buckets[key] == nil {
                order.append(key)
                names[key] = session.projectName.isEmpty ? "Session" : session.projectName
            }
            buckets[key, default: []].append(session)
        }

        return order.compactMap { key in
            guard let items = buckets[key], !items.isEmpty else { return nil }
            return SessionProjectGroup(id: key, projectName: names[key] ?? key, sessions: items)
        }
    }

    static func shouldShowDenseControls(for sessions: [SessionState]) -> Bool {
        sessions.count >= 4
    }

    static func hasMultiSessionProject(in sessions: [SessionState]) -> Bool {
        var counts: [String: Int] = [:]
        for s in sessions {
            let key = normalizedProjectKey(cwd: s.cwd, fallbackName: s.projectName)
            let next = (counts[key] ?? 0) + 1
            if next >= 2 { return true }
            counts[key] = next
        }
        return false
    }

    private static func normalizedProjectKey(cwd: String, fallbackName: String) -> String {
        let trimmed = cwd.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return URL(fileURLWithPath: trimmed).standardizedFileURL.path
        }
        return fallbackName.lowercased()
    }
}
