//
//  WindowFocusService.swift
//  Lumora
//
//  Native macOS window focus & precision terminal/IDE/tmux activation helper.
//  Walks parent PIDs via Darwin sysctl(KERN_PROC_PID) with fail-open AX/AppleScript/tmux
//  tab/window targeting only on explicit user clicks.
//

import AppKit
import ApplicationServices
import Darwin
import Foundation

enum WindowFocusService {

    private static let knownTerminals: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty",
        "dev.warp.Warp-Stable", "com.warp.Warp", "net.kovidgoyal.kitty",
        "com.github.wez.wezterm", "org.alacritty", "com.kaku.terminal",
        "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92",
        "com.exafunction.windsurf", "com.google.antigravity", "dev.zed.Zed"
    ]

    /// Normalizes a TTY name like `ttys003` or `/dev/ttys003` into `/dev/ttys003`.
    nonisolated static func normalizeTTY(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("/dev/") { return trimmed }
        if trimmed.hasPrefix("tty") || trimmed.hasPrefix("pts") { return "/dev/\(trimmed)" }
        return trimmed
    }

    /// Returns true if any ancestor process of `pid` is `tmux` (zero subprocess forks).
    nonisolated static func isInsideTmux(pid: Int?) -> Bool {
        guard let startPid = pid, startPid > 1 else { return false }
        var current = pid_t(startPid)
        for _ in 0..<12 where current > 1 {
            if let name = processName(of: current), name.lowercased() == "tmux" {
                return true
            }
            let parent = parentPid(of: current)
            if parent <= 1 || parent == current { break }
            current = parent
        }
        return false
    }

    /// Activates the ancestor terminal/IDE owning `session.pid` (falling back to provider host app)
    /// and attempts fail-open tab/window/tmux targeting for the session's TTY or project name.
    @MainActor
    static func focus(session: SessionState) {
        let targetApp = resolveTargetApplication(for: session)
        targetApp?.activate()

        let normalizedTTY = normalizeTTY(session.tty)
        let inTmux = session.isInTmux || isInsideTmux(pid: session.pid)

        if inTmux, let tty = normalizedTTY {
            focusTmuxPaneAsync(tty: tty)
        }

        if let bundleId = targetApp?.bundleIdentifier {
            if let tty = normalizedTTY {
                if bundleId == "com.apple.Terminal" {
                    focusTerminalAppTabAsync(tty: tty)
                    return
                }
                if bundleId == "com.googlecode.iterm2" {
                    focusITerm2TabAsync(tty: tty)
                    return
                }
            }
            if let pid = targetApp?.processIdentifier, !session.projectName.isEmpty {
                raiseMatchingWindowViaAccessibility(pid: pid, titleHint: session.projectName)
            }
        }
    }

    @MainActor
    static func isFrontmostApp(for pid: Int?) -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication else { return false }
        if let pid, let owner = ancestorRunningApplication(for: pid) {
            return owner.processIdentifier == front.processIdentifier
        }
        return isKnownTerminalBundle(front.bundleIdentifier)
    }

    @MainActor
    static func isTerminalFrontmost() -> Bool {
        isKnownTerminalBundle(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    }

    @MainActor
    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Private Resolution

    @MainActor
    private static func resolveTargetApplication(for session: SessionState) -> NSRunningApplication? {
        // Prefer exact ancestor GUI app owning the CLI process (e.g. Ghostty/iTerm2 for Codex CLI)
        if let pid = session.pid, let ancestor = ancestorRunningApplication(for: pid) {
            return ancestor
        }
        if let appName = session.provider.macOSAppName,
           let running = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == appName }) {
            return running
        }
        return NSWorkspace.shared.runningApplications.first(where: { isKnownTerminalBundle($0.bundleIdentifier) })
    }

    private static func isKnownTerminalBundle(_ bundleId: String?) -> Bool {
        guard let id = bundleId else { return false }
        return knownTerminals.contains(id) || id.hasPrefix("com.jetbrains.")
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

    nonisolated private static func parentPid(of pid: pid_t) -> pid_t {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return 0 }
        return info.kp_eproc.e_ppid
    }

    nonisolated private static func processName(of pid: pid_t) -> String? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return withUnsafePointer(to: &info.kp_proc.p_comm) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) + 1) {
                String(cString: $0)
            }
        }
    }

    // MARK: - Fail-Open Precision Window / Tab / Tmux Targeting

    @MainActor
    private static func raiseMatchingWindowViaAccessibility(pid: pid_t, titleHint: String) {
        guard AXIsProcessTrusted() else { return }
        let appElement = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return }

        let needle = titleHint.lowercased()
        for window in windows {
            var titleRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &titleRef) == .success,
                  let title = titleRef as? String,
                  title.lowercased().contains(needle) else { continue }
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            return
        }
    }

    private static func focusTerminalAppTabAsync(tty: String) {
        let safeTTY = tty.replacingOccurrences(of: "\"", with: "")
        let source = """
        tell application "Terminal"
            repeat with w in windows
                repeat with t in tabs of w
                    if (tty of t) is "\(safeTTY)" then
                        set selected of t to true
                        set index of w to 1
                        return
                    end if
                end repeat
            end repeat
        end tell
        """
        Task.detached(priority: .userInitiated) {
            var error: NSDictionary?
            NSAppleScript(source: source)?.executeAndReturnError(&error)
        }
    }

    private static func focusITerm2TabAsync(tty: String) {
        let safeTTY = tty.replacingOccurrences(of: "\"", with: "")
        let source = """
        tell application "iTerm2"
            repeat with w in windows
                repeat with t in tabs of w
                    repeat with s in sessions of t
                        if (tty of s) is "\(safeTTY)" then
                            select t
                            select s
                            select w
                            return
                        end if
                    end repeat
                end repeat
            end repeat
        end tell
        """
        Task.detached(priority: .userInitiated) {
            var error: NSDictionary?
            NSAppleScript(source: source)?.executeAndReturnError(&error)
        }
    }

    private static func focusTmuxPaneAsync(tty: String) {
        Task.detached(priority: .userInitiated) {
            let candidates = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"]
            guard let tmuxBin = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return }

            let list = Process()
            list.executableURL = URL(fileURLWithPath: tmuxBin)
            list.arguments = ["list-panes", "-a", "-F", "#{pane_tty}\t#{session_name}:#{window_index}.#{pane_index}"]
            let pipe = Pipe()
            list.standardOutput = pipe
            list.standardError = FileHandle.nullDevice
            guard (try? list.run()) != nil else { return }
            list.waitUntilExit()
            guard list.terminationStatus == 0,
                  let data = try? pipe.fileHandleForReading.readToEnd(),
                  let output = String(data: data, encoding: .utf8) else { return }

            for line in output.split(separator: "\n") {
                let cols = line.split(separator: "\t", maxSplits: 1)
                guard cols.count == 2, String(cols[0]) == tty else { continue }
                let target = String(cols[1])
                let parts = target.split(separator: ".", maxSplits: 1)
                if let winTarget = parts.first {
                    runTmux(bin: tmuxBin, args: ["select-window", "-t", String(winTarget)])
                }
                runTmux(bin: tmuxBin, args: ["select-pane", "-t", target])
                return
            }
        }
    }

    nonisolated private static func runTmux(bin: String, args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
    }
}
