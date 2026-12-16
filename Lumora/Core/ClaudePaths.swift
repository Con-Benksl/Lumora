//
//  ClaudePaths.swift
//  Lumora
//

import Foundation

enum ClaudePaths {
    private nonisolated(unsafe) static var cachedDir: URL?
    private nonisolated static let lock = NSLock()

    nonisolated static var claudeDir: URL {
        lock.lock()
        if let cached = cachedDir { lock.unlock(); return cached }
        lock.unlock()
        let resolved = resolve()
        lock.lock()
        defer { lock.unlock() }
        if let existing = cachedDir { return existing }
        cachedDir = resolved
        return resolved
    }

    nonisolated static var hooksDir: URL { claudeDir.appendingPathComponent("hooks") }
    nonisolated static var settingsFile: URL { claudeDir.appendingPathComponent("settings.json") }
    nonisolated static var projectsDir: URL { claudeDir.appendingPathComponent("projects") }

    nonisolated static func invalidateCache() {
        lock.lock(); cachedDir = nil; lock.unlock()
    }

    private nonisolated static func resolve() -> URL {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        if let env = Foundation.ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"] {
            let url = URL(fileURLWithPath: (env as NSString).expandingTildeInPath)
            if fm.fileExists(atPath: url.path) { return url }
        }
        let custom = AppSettings.claudeDirectoryName
        if !custom.isEmpty && custom != ".claude" {
            return custom.hasPrefix("/") ? URL(fileURLWithPath: custom) : home.appendingPathComponent(custom)
        }
        let xdg = home.appendingPathComponent(".config/claude")
        if fm.fileExists(atPath: xdg.appendingPathComponent("projects").path) { return xdg }
        return home.appendingPathComponent(".claude")
    }
}
