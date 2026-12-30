//
//  SessionPhase.swift
//  Lumora
//

import Foundation

struct PermissionContext: Sendable {
    let toolUseId: String
    let toolName: String
    let toolInput: [String: AnyCodable]?
    let receivedAt: Date

    nonisolated var rawCommandOrPath: String? {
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
        for key in ["command", "file_path", "path", "query", "pattern", "url"] {
            if let str = input[key]?.value as? String, !str.isEmpty { return str }
        }
        return nil
    }

    nonisolated var riskAssessment: CommandRiskAssessment {
        CommandRiskAnalyzer.assess(permission: self)
    }

    nonisolated var formattedInput: String? {
        guard let input = toolInput else { return nil }
        switch ToolKind.classify(toolName) {
        case .bash:
            if let cmd = input["command"]?.value as? String {
                return cmd.count > 120 ? String(cmd.prefix(120)) + "…" : cmd
            }
        case .write, .edit, .read:
            if let path = (input["file_path"]?.value as? String) ?? (input["path"]?.value as? String) {
                return URL(fileURLWithPath: path).lastPathComponent
            }
        default:
            break
        }
        for key in ["command", "file_path", "path", "query", "pattern", "url"] {
            if let str = input[key]?.value as? String, !str.isEmpty {
                return str.count > 120 ? String(str.prefix(120)) + "…" : str
            }
        }
        for (k, v) in input where k != "description" {
            if let str = v.value as? String, !str.isEmpty {
                return str.count > 120 ? String(str.prefix(120)) + "…" : str
            }
        }
        return nil
    }
}

extension PermissionContext: Equatable {
    nonisolated static func == (lhs: PermissionContext, rhs: PermissionContext) -> Bool {
        lhs.toolUseId == rhs.toolUseId && lhs.toolName == rhs.toolName && lhs.receivedAt == rhs.receivedAt
    }
}

enum SessionPhase: Sendable, Equatable {
    case idle
    case processing
    case waitingForInput
    case waitingForApproval(PermissionContext)
    case waitingForTerminalApproval(PermissionContext)
    case compacting
    case ended

    nonisolated var isWaitingForApproval: Bool {
        if case .waitingForApproval = self { return true }
        return false
    }

    nonisolated var isWaitingForTerminalApproval: Bool {
        if case .waitingForTerminalApproval = self { return true }
        return false
    }

    nonisolated var isWaitingForInput: Bool {
        if case .waitingForInput = self { return true }
        return false
    }

    nonisolated var needsAttention: Bool {
        switch self {
        case .waitingForApproval, .waitingForTerminalApproval, .waitingForInput:
            return true
        default:
            return false
        }
    }

    nonisolated var isWorking: Bool {
        switch self {
        case .processing, .compacting: return true
        default: return false
        }
    }

    nonisolated var isInactive: Bool {
        switch self {
        case .idle, .waitingForInput: return true
        default: return false
        }
    }

    nonisolated var isActive: Bool {
        switch self {
        case .processing, .compacting, .waitingForApproval, .waitingForTerminalApproval:
            return true
        default:
            return false
        }
    }

    nonisolated var approvalToolUseId: String? {
        switch self {
        case .waitingForApproval(let ctx), .waitingForTerminalApproval(let ctx):
            return ctx.toolUseId
        default:
            return nil
        }
    }
}
