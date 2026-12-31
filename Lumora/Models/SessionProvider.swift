//
//  SessionProvider.swift
//  Lumora
//

import Foundation

nonisolated enum SessionProvider: String, Codable, Equatable, Sendable, CaseIterable {
    case antigravity, claude, codex, cursor, copilot, pi, opencode, gemini, windsurf, droid

    var displayName: String {
        switch self {
        case .antigravity: return "Antigravity"
        case .claude:      return "Claude Code"
        case .codex:       return "Codex"
        case .cursor:      return "Cursor"
        case .copilot:     return "GitHub Copilot"
        case .pi:          return "Pi Agent"
        case .opencode:    return "OpenCode"
        case .gemini:      return "Gemini CLI"
        case .windsurf:    return "Windsurf"
        case .droid:       return "Factory Droid"
        }
    }

    var systemImage: String {
        switch self {
        case .antigravity: return "sparkles"
        case .claude:      return "circle.hexagongrid"
        case .codex:       return "chevron.left.forwardslash.chevron.right"
        case .cursor:      return "cube"
        case .copilot:     return "paperplane.fill"
        case .pi:          return "function"
        case .opencode:    return "terminal"
        case .gemini:      return "sparkle"
        case .windsurf:    return "wind"
        case .droid:       return "cpu"
        }
    }

    var macOSAppName: String? {
        switch self {
        case .antigravity: return "Antigravity"
        case .codex:       return "ChatGPT"
        case .cursor:      return "Cursor"
        case .windsurf:    return "Windsurf"
        case .copilot:     return "GitHub Copilot"
        default:           return nil
        }
    }
}
