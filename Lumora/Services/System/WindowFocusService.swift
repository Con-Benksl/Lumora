//
//  WindowFocusService.swift
//  Lumora
//
//  Zero-subprocess native macOS window focus & terminal visibility helper.
//  Walks parent PIDs via Darwin sysctl(KERN_PROC_PID) — no ps/lsof/yabai forks.
//

import AppKit
import Darwin
import Foundation

enum WindowFocusService {

    private static let knownTerminals: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty",
        "dev.warp.Warp-Stable", "net.kovidgoyal.kitty", "com.github.wez.wezterm",
        "org.alacritty", "com.kaku.terminal", "com.microsoft.VSCode",
        "com.todesktop.230313mzl4w4u92", "com.google.antigravity"
    ]

    /// Activates the GUI host app or the ancestor terminal app owning `pid`.
    @MainActor
    static func focus(session: SessionState) {
        if let appName = session.provider.macOSAppName,
           let running = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == appName }) {
            running.activate()
            return
        }
        if let pid = session.pid, let app = ancestorRunningApplication(for: pid) {
            app.activate()
            return
        }
        // Fallback: activate any running known terminal
        if let term = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier.map { knownTerminals.contains($0) } ?? false
        }) {
            term.activate()
        }
    }

    @MainActor
    static func isFrontmostApp(for pid: Int?) -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication else { return false }
        if let pid, let owner = ancestorRunningApplication(for: pid) {
            return owner.processIdentifier == front.processIdentifier
        }
        return front.bundleIdentifier.map { knownTerminals.contains($0) } ?? false
    }

    @MainActor
    static func isTerminalFrontmost() -> Bool {
        guard let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return false }
        return knownTerminals.contains(id)
    }

    @MainActor
    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private static func ancestorRunningApplication(for startPid: Int) -> NSRunningApplication? {
        var pid = pid_t(startPid)
        for _ in 0..<12 where pid > 1 {
            if let app = NSRunningApplication(processIdentifier: pid),
               app.activationPolicy == .regular {
                return app
            }
            let parent = parentPid(of: pid)
            if parent <= 1 || parent == pid { break }
            pid = parent
        }
        return nil
    }

    private static func parentPid(of pid: pid_t) -> pid_t {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return 0 }
        return info.kp_eproc.e_ppid
    }
}
