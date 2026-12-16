//
//  SessionProvider.swift
//  Lumora
//
//  Provider metadata for sessions.
//

import Foundation

nonisolated enum SessionProvider: String, Codable, Equatable, Sendable, CaseIterable {
    case antigravity
    case claude
    case codex
    case cursor
    case copilot
    case pi
    case opencode
    case gemini
    case windsurf
    case droid

    var displayName: String {
        switch self {
        case .antigravity: return "Antigravity"
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        case .cursor: return "Cursor"
        case .copilot: return "GitHub Copilot"
        case .pi: return "Pi Agent"
        case .opencode: return "OpenCode"
        case .gemini: return "Gemini CLI"
        case .windsurf: return "Windsurf"
        case .droid: return "Factory Droid"
        }
    }

    var systemImage: String {
        switch self {
        case .antigravity: return "sparkles"
        case .claude: return "circle.hexagongrid"
        case .codex: return "chevron.left.forwardslash.chevron.right"
        case .cursor: return "cube"
        case .copilot: return "paperplane.fill"
        case .pi: return "function"
        case .opencode: return "terminal"
        case .gemini: return "sparkle"
        case .windsurf: return "wind"
        case .droid: return "cpu"
        }
    }

    var defaultDirectoryName: String {
        switch self {
        case .antigravity: return ".gemini/config"
        case .claude: return ".claude"
        case .codex: return ".codex"
        case .cursor: return ".cursor"
        case .copilot: return ".copilot"
        case .pi: return ".pi/agent"
        case .opencode: return ".config/opencode"
        case .gemini: return ".gemini"
        case .windsurf: return ".codeium/windsurf"
        case .droid: return ".factory"
        }
    }

    /// Optional macOS app name to bring forward when focusing a GUI-hosted agent session.
    var macOSAppName: String? {
        switch self {
        case .antigravity: return "Antigravity"
        case .codex: return "ChatGPT"
        case .cursor: return "Cursor"
        case .windsurf: return "Windsurf"
        case .copilot: return "GitHub Copilot"
        default: return nil
        }
    }

    var needsHookPlaceholders: Bool {
        switch self {
        case .claude, .codex: return false
        default: return true
        }
    }
}
