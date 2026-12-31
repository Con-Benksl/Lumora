//
//  SessionPhase.swift
//  Lumora
//

import Foundation

nonisolated struct PermissionContext: Sendable, Equatable {
    let toolUseId: String
    let toolName: String
    let toolInput: [String: AnyCodable]?
    let receivedAt: Date

    private static let priorityKeys = ["command", "file_path", "path", "query", "pattern", "url"]

    var rawCommandOrPath: String? {
        guard let input = toolInput else { return nil }
        switch ToolKind.classify(toolName) {
        case .bash:
            if let cmd = input["command"]?.value as? String, !cmd.isEmpty { return cmd }
        case .write, .edit, .read:
            if let path = (input["file_path"]?.value as? String) ?? (input["path"]?.value as? String), !path.isEmpty {
                return path
            }
        default:
            break
        }
        for key in Self.priorityKeys {
            if let str = input[key]?.value as? String, !str.isEmpty { return str }
        }
        return nil
    }

    var riskAssessment: CommandRiskAssessment {
        CommandRiskAnalyzer.assess(permission: self)
    }

    var formattedInput: String? {
        let kind = ToolKind.classify(toolName)
        if let raw = rawCommandOrPath {
            if kind == .write || kind == .edit || kind == .read {
                let name = (raw as NSString).lastPathComponent
                if !name.isEmpty { return name }
            }
            return raw.count > 120 ? String(raw.prefix(120)) + "…" : raw
        }
        guard let input = toolInput else { return nil }
        for (k, v) in input where k != "description" {
            if let str = v.value as? String, !str.isEmpty {
                return str.count > 120 ? String(str.prefix(120)) + "…" : str
            }
        }
        return nil
    }

    static func == (lhs: PermissionContext, rhs: PermissionContext) -> Bool {
        lhs.toolUseId == rhs.toolUseId && lhs.toolName == rhs.toolName && lhs.receivedAt == rhs.receivedAt
    }
}

nonisolated enum SessionPhase: Sendable, Equatable {
    case idle
    case processing
    case waitingForInput
    case waitingForApproval(PermissionContext)
    case waitingForTerminalApproval(PermissionContext)
    case compacting
    case ended

    var isWaitingForApproval: Bool {
        if case .waitingForApproval = self { return true }
        return false
    }

    var isWaitingForTerminalApproval: Bool {
        if case .waitingForTerminalApproval = self { return true }
        return false
    }

    var needsAttention: Bool {
        switch self {
        case .waitingForApproval, .waitingForTerminalApproval, .waitingForInput: return true
        default: return false
        }
    }

    var isWorking: Bool {
        switch self {
        case .processing, .compacting: return true
        default: return false
        }
    }

    var isInactive: Bool {
        switch self {
        case .idle, .waitingForInput: return true
        default: return false
        }
    }

    var isActive: Bool {
        switch self {
        case .processing, .compacting, .waitingForApproval, .waitingForTerminalApproval: return true
        default: return false
        }
    }
}
