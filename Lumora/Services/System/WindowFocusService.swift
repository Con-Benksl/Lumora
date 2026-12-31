//
//  WindowFocusService.swift
//  Lumora
//
//  Native macOS window focus & precision terminal/IDE/tmux activation helper.
//  Single-sysctl ancestor walk, timeout-guarded AX IPC, deadlock-free tmux & osascript.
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

    nonisolated static func normalizeTTY(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("/dev/") { return trimmed }
        if trimmed.hasPrefix("tty") || trimmed.hasPrefix("pts") { return "/dev/\(trimmed)" }
        return trimmed
    }

    /// Single-sysctl-per-hop ancestor walk to detect `tmux` (zero subprocess forks).
    nonisolated static func isInsideTmux(pid: Int?) -> Bool {
        guard let startPid = pid, startPid > 1 else { return false }
        var current = pid_t(startPid)
        for _ in 0..<12 where current > 1 {
            guard let info = processBasicInfo(of: current) else { break }
            if info.name.lowercased() == "tmux" { return true }
            if info.ppid <= 1 || info.ppid == current { break }
            current = info.ppid
        }
        return false
    }

    @MainActor
    static func focus(session: SessionState) {
        let targetApp = resolveTargetApplication(for: session)
        targetApp?.activate()

        let normalizedTTY = normalizeTTY(session.tty)
        let inTmux = session.isInTmux || isInsideTmux(pid: session.pid)

        if inTmux, let tty = normalizedTTY { focusTmuxPaneAsync(tty: tty) }

        if let bundleId = targetApp?.bundleIdentifier {
            if let tty = normalizedTTY {
                if bundleId == "com.apple.Terminal" { runAppleScriptForTTY(app: "Terminal", tty: tty); return }
                if bundleId == "com.googlecode.iterm2" { runAppleScriptForTTY(app: "iTerm2", tty: tty); return }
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
        if let pid = session.pid, let ancestor = ancestorRunningApplication(for: pid) { return ancestor }
        if let appName = session.provider.macOSAppName,
           let running = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == appName }) {
            return running
        }
        return NSWorkspace.shared.runningApplications.first { isKnownTerminalBundle($0.bundleIdentifier) }
    }

    private static func isKnownTerminalBundle(_ bundleId: String?) -> Bool {
        guard let id = bundleId else { return false }
        return knownTerminals.contains(id) || id.hasPrefix("com.jetbrains.")
    }

    private static func ancestorRunningApplication(for startPid: Int) -> NSRunningApplication? {
        var pid = pid_t(startPid)
        for _ in 0..<12 where pid > 1 {
            if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular {
                return app
            }
            guard let info = processBasicInfo(of: pid), info.ppid > 1, info.ppid != pid else { break }
            pid = info.ppid
        }
        return nil
    }

    nonisolated private static func processBasicInfo(of pid: pid_t) -> (ppid: pid_t, name: String)? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let name = withUnsafePointer(to: &info.kp_proc.p_comm) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) + 1) { String(cString: $0) }
        }
        return (info.kp_eproc.e_ppid, name)
    }

    // MARK: - Fail-Open Precision Window / Tab / Tmux Targeting

    @MainActor
    private static func raiseMatchingWindowViaAccessibility(pid: pid_t, titleHint: String) {
        guard AXIsProcessTrusted() else { return }
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.4)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return }

        let needle = titleHint.lowercased()
        for window in windows {
            AXUIElementSetMessagingTimeout(window, 0.25)
            var titleRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &titleRef) == .success,
                  let title = titleRef as? String, title.lowercased().contains(needle) else { continue }
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            return
        }
    }

    private static func runAppleScriptForTTY(app: String, tty: String) {
        // Strict AppleScript literal escaping + osascript subprocess (thread-safe off MainActor)
        let safeTTY = tty
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
        let source: String
        if app == "Terminal" {
            source = """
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
        } else {
            source = """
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
        }
        Task.detached(priority: .userInitiated) {
            _ = runBoundedSubprocess(executable: "/usr/bin/osascript", args: ["-e", source], timeoutSeconds: 2.5)
        }
    }

    private static func focusTmuxPaneAsync(tty: String) {
        Task.detached(priority: .userInitiated) {
            let candidates = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"]
            guard let tmuxBin = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }),
                  let data = runBoundedSubprocess(
                    executable: tmuxBin,
                    args: ["list-panes", "-a", "-F", "#{pane_tty}\t#{session_name}:#{window_index}.#{pane_index}"],
                    timeoutSeconds: 2.0
                  ),
                  let output = String(data: data, encoding: .utf8) else { return }

            for line in output.split(separator: "\n") {
                let cols = line.split(separator: "\t", maxSplits: 1)
                guard cols.count == 2, String(cols[0]) == tty else { continue }
                let target = String(cols[1])
                var args: [String] = []
                if let winTarget = target.split(separator: ".", maxSplits: 1).first {
                    args += ["select-window", "-t", String(winTarget), ";"]
                }
                args += ["select-pane", "-t", target]
                _ = runBoundedSubprocess(executable: tmuxBin, args: args, timeoutSeconds: 2.0)
                return
            }
        }
    }

    /// Deadlock-free bounded subprocess runner (reads stdout BEFORE waitUntilExit + timeout guard).
    nonisolated private static func runBoundedSubprocess(executable: String, args: [String], timeoutSeconds: TimeInterval) -> Data? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        proc.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        let killer = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeoutSeconds, execute: killer)
        defer {
            killer.cancel()
            try? pipe.fileHandleForReading.close()
        }

        guard (try? proc.run()) != nil else { return nil }
        let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
        proc.waitUntilExit()
        return proc.terminationStatus == 0 ? data : nil
    }
}
