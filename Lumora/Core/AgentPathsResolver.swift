import Foundation

nonisolated struct AgentPathsResolver {

    static func directory(for provider: SessionProvider) -> URL {
        switch provider {
        case .claude:
            return ClaudePaths.claudeDir
        case .antigravity:
            return homeDir.appendingPathComponent(".gemini/config")
        case .codex:
            return homeDir.appendingPathComponent(".codex")
        case .cursor:
            return homeDir.appendingPathComponent(".cursor")
        case .copilot:
            return homeDir.appendingPathComponent(".copilot")
        case .pi:
            return homeDir.appendingPathComponent(".pi/agent")
        case .opencode:
            return homeDir.appendingPathComponent(".config/opencode")
        case .gemini:
            return homeDir.appendingPathComponent(".gemini")
        case .windsurf:
            return homeDir.appendingPathComponent(".codeium/windsurf")
        case .droid:
            return homeDir.appendingPathComponent(".factory")
        }
    }

    static func hooksDirectory(for provider: SessionProvider) -> URL {
        switch provider {
        case .claude:
            return ClaudePaths.hooksDir
        case .pi:
            return directory(for: .pi).appendingPathComponent("extensions")
        default:
            return directory(for: provider).appendingPathComponent("hooks")
        }
    }

    static func isInstalled(_ provider: SessionProvider) -> Bool {
        let fm = FileManager.default
        if provider == .gemini {
            // ~/.gemini also exists for Antigravity, so check specifically for Gemini CLI binary or settings.json
            let cliPaths = [
                "/opt/homebrew/bin/gemini",
                "/usr/local/bin/gemini",
                homeDir.appendingPathComponent(".local/bin/gemini").path,
                homeDir.appendingPathComponent(".gemini/settings.json").path
            ]
            return cliPaths.contains { fm.fileExists(atPath: $0) }
        }
        if fm.fileExists(atPath: directory(for: provider).path) {
            return true
        }
        if let appName = provider.macOSAppName,
           fm.fileExists(atPath: "/Applications/\(appName).app") {
            return true
        }
        return false
    }

    static func displayPath(for provider: SessionProvider) -> String {
        let path = directory(for: provider).path
        let home = NSHomeDirectory()
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    private static var homeDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
    }
}
