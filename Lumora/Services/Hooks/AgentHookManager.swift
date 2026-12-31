//
//  AgentHookManager.swift
//  Lumora
//
//  Safe, fail-open, skip-if-identical unified hook/extension installer for all 10 AI agents.
//  Preserves sibling third-party hooks, creates `.lumora.bak` before any mutation, and never
//  overwrites corrupt or JSONC user configs.
//

import Foundation

nonisolated enum AgentHookManager {

    private enum JSONLoadResult {
        case missing
        case loaded([String: Any])
        case unreadableOrInvalid
    }

    static func installEnabledIfNeeded() {
        for provider in SessionProvider.allCases where AppSettings.isHooksEnabled(for: provider) {
            installIfNeeded(for: provider)
        }
        if AppSettings.claudeLiveQuotaSyncEnabled, AgentInstallCache.isInstalled(.claude) {
            _ = installClaudeStatusLineQuotaBridge()
        }
    }

    // MARK: - Claude Code Native statusLine Quota Bridge (Zero Keychain / Zero Network)

    static func isClaudeStatusLineQuotaBridgeInstalled(settingsURL: URL? = nil, scriptURL: URL? = nil) -> Bool {
        let sURL = settingsURL ?? claudeSettingsURL
        let pURL = scriptURL ?? claudeStatusLineScriptURL
        guard FileManager.default.fileExists(atPath: pURL.path),
              case .loaded(let root) = loadJSONStrict(sURL),
              let statusLine = root["statusLine"] as? [String: Any],
              let cmd = statusLine["command"] as? String else { return false }
        return cmd.contains("lumora-statusline.py")
    }

    @discardableResult
    static func installClaudeStatusLineQuotaBridge(
        settingsURL: URL? = nil,
        scriptURL: URL? = nil,
        upstreamURL: URL? = nil,
        quotaFileURL: URL? = nil
    ) -> Bool {
        let sURL = settingsURL ?? claudeSettingsURL
        let pURL = scriptURL ?? claudeStatusLineScriptURL
        let uURL = upstreamURL ?? claudeStatusLineUpstreamURL
        let qURL = quotaFileURL ?? claudeStatusLineQuotaURL

        guard var root = editableJSON(at: sURL, defaultRoot: [:]) else { return false }

        // Preserve any pre-existing third-party statusLine command; abort if backup write fails
        if let existing = root["statusLine"] as? [String: Any],
           let existingCmd = existing["command"] as? String,
           !existingCmd.contains("lumora-statusline.py") {
            guard writeJSONSafely(existing, to: uURL) else { return false }
        }

        let scriptBody = renderClaudeStatusLineScript(quotaPath: qURL.path, upstreamPath: uURL.path)
        guard writeScript(scriptBody, to: pURL) else { return false }

        root["statusLine"] = ["type": "command", "command": "python3 \(shellQuote(pURL.path))"] as [String: Any]
        return writeJSONSafely(root, to: sURL)
    }

    @discardableResult
    static func uninstallClaudeStatusLineQuotaBridge(
        settingsURL: URL? = nil,
        scriptURL: URL? = nil,
        upstreamURL: URL? = nil
    ) -> Bool {
        let sURL = settingsURL ?? claudeSettingsURL
        let pURL = scriptURL ?? claudeStatusLineScriptURL
        let uURL = upstreamURL ?? claudeStatusLineUpstreamURL

        var ok = true
        if case .loaded(var root) = loadJSONStrict(sURL),
           let existing = root["statusLine"] as? [String: Any],
           let cmd = existing["command"] as? String,
           cmd.contains("lumora-statusline.py") {
            if case .loaded(let savedUpstream) = loadJSONStrict(uURL), !savedUpstream.isEmpty {
                root["statusLine"] = savedUpstream
            } else {
                root.removeValue(forKey: "statusLine")
            }
            ok = writeJSONSafely(root, to: sURL)
        }
        removeIfOwned(pURL, marker: "lumora-statusline")
        if ok { try? FileManager.default.removeItem(at: uURL) }
        return ok
    }

    private static func escapePythonString(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func renderClaudeStatusLineScript(quotaPath: String, upstreamPath: String) -> String {
        claudeStatusLinePython
            .replacingOccurrences(of: "__LUMORA_QUOTA_PATH__", with: escapePythonString(quotaPath))
            .replacingOccurrences(of: "__LUMORA_UPSTREAM_PATH__", with: escapePythonString(upstreamPath))
    }

    // MARK: - Unified Install / Status / Uninstall

    private struct JSONHookSpec {
        let configURL: URL
        let scriptURL: URL
        let markers: [String]
        let legacyScriptURL: URL?
    }

    private static func jsonHookSpec(for provider: SessionProvider) -> JSONHookSpec? {
        switch provider {
        case .claude:
            return JSONHookSpec(configURL: claudeSettingsURL, scriptURL: claudeScriptURL,
                                markers: ["lumora-state.py", "nook-state.py"],
                                legacyScriptURL: ClaudePaths.hooksDir.appendingPathComponent("nook-state.py"))
        case .codex:
            return JSONHookSpec(configURL: AgentPathsResolver.directory(for: .codex).appendingPathComponent("hooks.json"),
                                scriptURL: scriptURL(for: .codex),
                                markers: ["lumora-codex-hook.py", "nook-codex-hook.py"],
                                legacyScriptURL: AgentPathsResolver.hooksDirectory(for: .codex).appendingPathComponent("nook-codex-hook.py"))
        case .cursor:
            return JSONHookSpec(configURL: AgentPathsResolver.directory(for: .cursor).appendingPathComponent("hooks.json"),
                                scriptURL: scriptURL(for: .cursor),
                                markers: ["lumora-cursor-hook.py", "nook-cursor-hook.py"],
                                legacyScriptURL: AgentPathsResolver.hooksDirectory(for: .cursor).appendingPathComponent("nook-cursor-hook.py"))
        case .gemini:
            return JSONHookSpec(configURL: AgentPathsResolver.directory(for: .gemini).appendingPathComponent("settings.json"),
                                scriptURL: scriptURL(for: .gemini), markers: ["lumora-gemini-hook.py"], legacyScriptURL: nil)
        case .windsurf:
            return JSONHookSpec(configURL: AgentPathsResolver.directory(for: .windsurf).appendingPathComponent("hooks.json"),
                                scriptURL: scriptURL(for: .windsurf), markers: ["lumora-windsurf-hook.py"], legacyScriptURL: nil)
        case .droid:
            return JSONHookSpec(configURL: AgentPathsResolver.directory(for: .droid).appendingPathComponent("settings.json"),
                                scriptURL: scriptURL(for: .droid), markers: ["lumora-droid-hook.py"], legacyScriptURL: nil)
        default:
            return nil
        }
    }

    static func isInstalled(for provider: SessionProvider) -> Bool {
        let fm = FileManager.default
        if let spec = jsonHookSpec(for: provider) {
            return fm.fileExists(atPath: spec.scriptURL.path)
                && hasHook(in: spec.configURL, key: "hooks", marker: spec.markers[0])
        }
        switch provider {
        case .opencode:
            return fm.fileExists(atPath: opencodePluginDir.appendingPathComponent("index.js").path)
        case .antigravity:
            if case .loaded(let root) = loadJSONStrict(antigravityHooksURL) {
                return fm.fileExists(atPath: scriptURL(for: .antigravity).path) && root["lumora"] is [String: Any]
            }
            return false
        case .copilot:
            return fm.fileExists(atPath: copilotConfigURL.path) && fm.fileExists(atPath: scriptURL(for: .copilot).path)
        case .pi:
            return fm.fileExists(atPath: piExtensionURL.path)
        default:
            return false
        }
    }

    @discardableResult
    static func installIfNeeded(for provider: SessionProvider) -> Bool {
        guard AgentInstallCache.isInstalled(provider) else { return false }
        switch provider {
        case .claude:      return installClaude()
        case .codex:       return installGroupedBridge(.codex, matched: ["PreToolUse", "PostToolUse"],
                                                       plain: ["SessionStart", "UserPromptSubmit", "Stop", "SessionEnd"])
        case .droid:       return installGroupedBridge(.droid, matched: ["PreToolUse", "PostToolUse"],
                                                       plain: ["SessionStart", "UserPromptSubmit", "Stop", "Notification", "SessionEnd"])
        case .cursor:      return installCursor()
        case .opencode:    return installOpencode()
        case .antigravity: return installAntigravity()
        case .copilot:     return installCopilot()
        case .pi:          return installPi()
        case .gemini:      return installGemini()
        case .windsurf:    return installWindsurf()
        }
    }

    static func uninstall(for provider: SessionProvider) {
        if let spec = jsonHookSpec(for: provider) {
            removeHooks(from: spec.configURL, key: "hooks", markers: spec.markers)
            removeIfOwned(spec.scriptURL, marker: "lumora")
            if let legacy = spec.legacyScriptURL { removeIfOwned(legacy, marker: "lumora") }
            return
        }
        switch provider {
        case .opencode: removeOpencode()
        case .antigravity:
            if case .loaded(var root) = loadJSONStrict(antigravityHooksURL), root.removeValue(forKey: "lumora") != nil {
                _ = writeJSONSafely(root, to: antigravityHooksURL)
            }
            removeIfOwned(scriptURL(for: .antigravity), marker: "Lumora")
        case .copilot:
            try? FileManager.default.removeItem(at: copilotConfigURL)
            removeIfOwned(scriptURL(for: .copilot), marker: "Lumora")
        case .pi:
            removeIfOwned(piExtensionURL, marker: "@lumora-managed-pi-extension")
        default:
            break
        }
    }

    // MARK: - Config URLs

    private static var claudeSettingsURL: URL { ClaudePaths.settingsFile }
    private static var claudeScriptURL: URL { ClaudePaths.hooksDir.appendingPathComponent("lumora-state.py") }
    static var claudeStatusLineScriptURL: URL { ClaudePaths.hooksDir.appendingPathComponent("lumora-statusline.py") }
    static var claudeStatusLineUpstreamURL: URL { ClaudePaths.hooksDir.appendingPathComponent("lumora-statusline-upstream.json") }
    static var claudeStatusLineQuotaURL: URL { ClaudePaths.claudeDir.appendingPathComponent("lumora-quota.json") }
    private static var opencodePluginDir: URL { AgentPathsResolver.directory(for: .opencode).appendingPathComponent("plugins/lumora") }
    private static var opencodeConfigURL: URL { AgentPathsResolver.directory(for: .opencode).appendingPathComponent("opencode.json") }
    private static var antigravityHooksURL: URL { AgentPathsResolver.directory(for: .antigravity).appendingPathComponent("hooks.json") }
    private static var copilotConfigURL: URL { AgentPathsResolver.hooksDirectory(for: .copilot).appendingPathComponent("lumora-hooks.json") }
    private static var piExtensionURL: URL { AgentPathsResolver.hooksDirectory(for: .pi).appendingPathComponent("lumora-agent-status.ts") }

    private static func scriptURL(for provider: SessionProvider) -> URL {
        AgentPathsResolver.hooksDirectory(for: provider).appendingPathComponent("lumora-\(provider.rawValue)-hook.py")
    }

    // MARK: - Per-Agent Installers

    private static func installClaude() -> Bool {
        guard let bundled = Bundle.main.url(forResource: "lumora-state", withExtension: "py"),
              let src = try? String(contentsOf: bundled, encoding: .utf8),
              writeScript(src, to: claudeScriptURL) else { return false }
        let cmd = "python3 \(shellQuote(claudeScriptURL.path))"
        return upsertGroupedHooks(
            at: claudeSettingsURL, command: { _ in cmd }, markers: ["lumora-state.py", "nook-state.py"],
            matched: ["PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionRequest", "PermissionDenied", "Notification", "PreCompact", "PostCompact"],
            plain: ["UserPromptSubmit", "Stop", "StopFailure", "SubagentStart", "SubagentStop", "SessionStart", "SessionEnd"],
            permTimeout: 300
        )
    }

    private static func installGroupedBridge(_ provider: SessionProvider, matched: [String], plain: [String]) -> Bool {
        guard let spec = jsonHookSpec(for: provider), writeScript(universalHookPython, to: spec.scriptURL) else { return false }
        let q = shellQuote(spec.scriptURL.path)
        return upsertGroupedHooks(
            at: spec.configURL, command: { "python3 \(q) \(provider.rawValue) \($0)" },
            markers: spec.markers, matched: matched, plain: plain, permTimeout: nil
        )
    }

    private static func installCursor() -> Bool {
        guard let spec = jsonHookSpec(for: .cursor),
              writeScript(universalHookPython, to: spec.scriptURL),
              var root = editableJSON(at: spec.configURL, defaultRoot: ["version": 1]) else { return false }
        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        let q = shellQuote(spec.scriptURL.path)
        for ev in ["sessionStart", "beforeSubmitPrompt", "preToolUse", "postToolUse", "postToolUseFailure", "preCompact", "stop", "sessionEnd"] {
            hooks[ev] = upsertHookList(hooks[ev], markers: spec.markers, item: ["command": "python3 \(q) cursor \(ev)"])
        }
        root["hooks"] = hooks
        return writeJSONSafely(root, to: spec.configURL)
    }

    private static func installOpencode() -> Bool {
        guard let indexSrc = Bundle.main.url(forResource: "index", withExtension: "js", subdirectory: "opencode-plugin")
                ?? Bundle.main.url(forResource: "index", withExtension: "js"),
              let indexData = try? Data(contentsOf: indexSrc) else { return false }
        guard writeDataIfChanged(indexData, to: opencodePluginDir.appendingPathComponent("index.js")) else { return false }
        if let pkgSrc = Bundle.main.url(forResource: "package", withExtension: "json", subdirectory: "opencode-plugin")
            ?? Bundle.main.url(forResource: "package", withExtension: "json"),
           let pkgData = try? Data(contentsOf: pkgSrc) {
            _ = writeDataIfChanged(pkgData, to: opencodePluginDir.appendingPathComponent("package.json"))
        }
        return true
    }

    private static func removeOpencode() {
        let fm = FileManager.default
        for name in ["index.js", "package.json", "lumora-plugin.mjs"] {
            try? fm.removeItem(at: opencodePluginDir.appendingPathComponent(name))
        }
        if let contents = try? fm.contentsOfDirectory(atPath: opencodePluginDir.path), contents.isEmpty {
            try? fm.removeItem(at: opencodePluginDir)
        }
        if case .loaded(var root) = loadJSONStrict(opencodeConfigURL), var plugins = root["plugin"] as? [String] {
            let before = plugins.count
            plugins.removeAll { $0.contains("plugins/lumora") || $0.contains("plugins/nook") }
            if plugins.count != before {
                root["plugin"] = plugins
                _ = writeJSONSafely(root, to: opencodeConfigURL)
            }
        }
    }

    private static func installAntigravity() -> Bool {
        let script = scriptURL(for: .antigravity)
        guard writeScript(universalHookPython, to: script),
              var root = editableJSON(at: antigravityHooksURL, defaultRoot: [:]) else { return false }
        let q = shellQuote(script.path)
        func flat(_ ev: String) -> [[String: Any]] { [["type": "command", "command": "python3 \(q) antigravity \(ev)", "timeout": 5]] }
        func grouped(_ ev: String) -> [[String: Any]] { [["matcher": "*", "hooks": flat(ev)]] }
        root["lumora"] = [
            "SessionStart": flat("SessionStart"), "PreInvocation": flat("PreInvocation"),
            "PostInvocation": flat("PostInvocation"), "PreToolUse": grouped("PreToolUse"),
            "PostToolUse": grouped("PostToolUse"), "Stop": flat("Stop"),
        ] as [String: Any]
        return writeJSONSafely(root, to: antigravityHooksURL)
    }

    private static func installCopilot() -> Bool {
        let script = scriptURL(for: .copilot)
        guard writeScript(universalHookPython, to: script) else { return false }
        let q = shellQuote(script.path)
        func entry(_ ev: String) -> [[String: Any]] { [["type": "command", "bash": "python3 \(q) copilot \(ev)"]] }
        return writeJSONSafely([
            "version": 1,
            "hooks": [
                "sessionStart": entry("sessionStart"), "userPromptSubmitted": entry("userPromptSubmitted"),
                "preToolUse": entry("preToolUse"), "postToolUse": entry("postToolUse"),
                "agentStop": entry("agentStop"), "sessionEnd": entry("sessionEnd"),
            ]
        ], to: copilotConfigURL)
    }

    private static func installPi() -> Bool {
        writeDataIfChanged(Data(piExtensionTS.utf8), to: piExtensionURL)
    }

    private static func installGemini() -> Bool {
        guard let spec = jsonHookSpec(for: .gemini),
              writeScript(universalHookPython, to: spec.scriptURL),
              var root = editableJSON(at: spec.configURL, defaultRoot: [:]) else { return false }
        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        let q = shellQuote(spec.scriptURL.path)
        for ev in ["SessionStart", "BeforeAgent", "BeforeTool", "AfterTool", "AfterAgent", "Notification", "PreCompress", "SessionEnd"] {
            let group: [String: Any] = ["matcher": "*", "hooks": [["name": "lumora-status", "type": "command", "command": "python3 \(q) gemini \(ev)", "timeout": 5000]]]
            hooks[ev] = upsertHookList(hooks[ev], markers: spec.markers, item: group)
        }
        root["hooks"] = hooks
        return writeJSONSafely(root, to: spec.configURL)
    }

    private static func installWindsurf() -> Bool {
        guard let spec = jsonHookSpec(for: .windsurf),
              writeScript(universalHookPython, to: spec.scriptURL),
              var root = editableJSON(at: spec.configURL, defaultRoot: [:]) else { return false }
        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        let q = shellQuote(spec.scriptURL.path)
        let events = [
            "pre_user_prompt", "pre_run_command", "post_run_command", "pre_write_code", "post_write_code",
            "pre_read_code", "post_read_code", "pre_mcp_tool_use", "post_mcp_tool_use", "post_cascade_response"
        ]
        for ev in events {
            hooks[ev] = upsertHookList(hooks[ev], markers: spec.markers, item: ["name": "lumora_\(ev)", "command": "python3 \(q) windsurf \(ev)", "enabled": true])
        }
        root["hooks"] = hooks
        return writeJSONSafely(root, to: spec.configURL)
    }

    // MARK: - Safe JSON & Sibling-Preserving Hook Mutation (Skip-If-Identical)

    private static func loadJSONStrict(_ url: URL) -> JSONLoadResult {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard let data = try? Data(contentsOf: url) else { return .unreadableOrInvalid }
        if data.isEmpty { return .loaded([:]) }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .unreadableOrInvalid }
        return .loaded(obj)
    }

    private static func editableJSON(at url: URL, defaultRoot: [String: Any]) -> [String: Any]? {
        switch loadJSONStrict(url) {
        case .missing: return defaultRoot
        case .loaded(let obj): return obj
        case .unreadableOrInvalid: return nil
        }
    }

    private static func writeDataIfChanged(_ data: Data, to url: URL, posixPermissions: Int? = nil) -> Bool {
        let fm = FileManager.default
        if let existing = try? Data(contentsOf: url), existing == data {
            return true
        }
        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            if let perms = posixPermissions {
                try fm.setAttributes([.posixPermissions: perms], ofItemAtPath: url.path)
            }
            return true
        } catch {
            return false
        }
    }

    private static func writeJSONSafely(_ obj: [String: Any], to url: URL) -> Bool {
        guard JSONSerialization.isValidJSONObject(obj),
              let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) else {
            return false
        }
        let fm = FileManager.default
        if let existing = try? Data(contentsOf: url), existing == data {
            return true
        }
        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let backup = URL(fileURLWithPath: url.path + ".lumora.bak")
            if fm.fileExists(atPath: url.path) && !fm.fileExists(atPath: backup.path) {
                try fm.copyItem(at: url, to: backup)
            }
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private static func writeScript(_ contents: String, to url: URL) -> Bool {
        writeDataIfChanged(Data(contents.utf8), to: url, posixPermissions: 0o755)
    }

    private static func removeIfOwned(_ url: URL, marker: String) {
        guard let content = try? String(contentsOf: url, encoding: .utf8),
              content.localizedCaseInsensitiveContains(marker) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private static func shellQuote(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func commandMatches(_ dict: [String: Any], markers: [String]) -> Bool {
        let cmd = (dict["command"] as? String) ?? (dict["bash"] as? String) ?? ""
        return markers.contains { cmd.contains($0) }
    }

    private static func stripLumoraFromList(_ existing: Any?, markers: [String]) -> (kept: [Any], removedAny: Bool) {
        guard let list = existing as? [Any] else { return ([], false) }
        var kept: [Any] = []
        var removedAny = false
        for item in list {
            guard var dict = item as? [String: Any] else { kept.append(item); continue }
            if let nested = dict["hooks"] as? [Any] {
                let remaining = nested.filter { sub in
                    guard let subDict = sub as? [String: Any] else { return true }
                    return !commandMatches(subDict, markers: markers)
                }
                if remaining.count != nested.count { removedAny = true }
                if !remaining.isEmpty {
                    dict["hooks"] = remaining
                    kept.append(dict)
                }
            } else if commandMatches(dict, markers: markers) {
                removedAny = true
            } else {
                kept.append(dict)
            }
        }
        return (kept, removedAny)
    }

    private static func upsertHookList(_ existing: Any?, markers: [String], item: [String: Any]) -> [Any] {
        var list = stripLumoraFromList(existing, markers: markers).kept
        list.append(item)
        return list
    }

    private static func upsertGroupedHooks(
        at url: URL, command: (String) -> String, markers: [String],
        matched: [String], plain: [String], permTimeout: Int?
    ) -> Bool {
        guard var root = editableJSON(at: url, defaultRoot: [:]) else { return false }
        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        for ev in matched {
            var h: [String: Any] = ["type": "command", "command": command(ev)]
            if ev == "PermissionRequest", let permTimeout { h["timeout"] = permTimeout }
            hooks[ev] = upsertHookList(hooks[ev], markers: markers, item: ["matcher": "*", "hooks": [h]])
        }
        for ev in plain {
            hooks[ev] = upsertHookList(hooks[ev], markers: markers, item: ["hooks": [["type": "command", "command": command(ev)]]])
        }
        root["hooks"] = hooks
        return writeJSONSafely(root, to: url)
    }

    private static func hasHook(in url: URL, key: String, marker: String) -> Bool {
        guard case .loaded(let root) = loadJSONStrict(url),
              let hooks = root[key] as? [String: Any] else { return false }
        for val in hooks.values {
            guard let list = val as? [Any] else { continue }
            for item in list {
                guard let dict = item as? [String: Any] else { continue }
                if commandMatches(dict, markers: [marker]) { return true }
                if let nested = dict["hooks"] as? [Any],
                   nested.contains(where: { ($0 as? [String: Any]).map { commandMatches($0, markers: [marker]) } ?? false }) {
                    return true
                }
            }
        }
        return false
    }

    private static func removeHooks(from url: URL, key: String, markers: [String]) {
        guard case .loaded(var root) = loadJSONStrict(url),
              var hooks = root[key] as? [String: Any] else { return }
        var changed = false
        for (k, v) in hooks {
            let res = stripLumoraFromList(v, markers: markers)
            if res.removedAny { changed = true }
            if res.kept.isEmpty { hooks.removeValue(forKey: k) } else { hooks[k] = res.kept }
        }
        guard changed else { return }
        if hooks.isEmpty { root.removeValue(forKey: key) } else { root[key] = hooks }
        _ = writeJSONSafely(root, to: url)
    }

    // MARK: - Hardened Universal Fail-Open Python Bridge

    private static let universalHookPython = #"""
#!/usr/bin/env python3
"""Lumora universal fail-open status bridge for AI coding agents."""
import json, os, socket, sys

SOCK = "/tmp/lumora.sock"

def emit_neutral(provider, ev):
    if provider == "antigravity":
        print('{"decision":"allow"}' if ev == "PreToolUse" else ('{"decision":""}' if ev == "Stop" else "{}"))
    elif provider == "gemini":
        print("{}")

def main():
    provider = (sys.argv[1] if len(sys.argv) > 1 else "antigravity").lower()
    cli_event = sys.argv[2] if len(sys.argv) > 2 else ""
    data = None
    try:
        raw = sys.stdin.read()
        if raw.strip():
            parsed = json.loads(raw)
            if isinstance(parsed, dict):
                data = parsed
    except Exception:
        data = None

    if data is None:
        emit_neutral(provider, cli_event)
        return

    ev = str(data.get("hookEventName") or data.get("hook_event_name") or cli_event or "")
    ws = data.get("workspacePaths") or data.get("workspace_roots") or []
    ti = data.get("tool_info") if isinstance(data.get("tool_info"), dict) else {}
    tc = data.get("toolCall") if isinstance(data.get("toolCall"), dict) else {}

    sid = str(data.get("conversationId") or data.get("conversation_id") or data.get("session_id")
              or data.get("sessionId") or data.get("trajectory_id") or "").strip()
    if not sid:
        emit_neutral(provider, ev or cli_event)
        return

    cwd = str(data.get("cwd") or ti.get("cwd") or data.get("workspace_path")
              or (ws[0] if isinstance(ws, list) and ws else os.getcwd()))
    tool = tc.get("name") or data.get("tool_name") or data.get("toolName") or ti.get("mcp_tool_name")
    if not tool and provider == "windsurf":
        tool = {"pre_run_command": "Bash", "pre_write_code": "Edit", "pre_read_code": "Read"}.get(ev)
    tool_id = tc.get("id") or data.get("tool_use_id")
    tool_input = tc.get("args") if isinstance(tc.get("args"), dict) else (data.get("tool_input") if isinstance(data.get("tool_input"), dict) else None)
    notif_type = str(data.get("notification_type") or data.get("notificationType") or "")

    ev_l = ev.lower()
    norm_ev = ev
    status = "processing"
    msg = None

    if ev_l in ("sessionend", "session_end"):
        status, norm_ev = "ended", "SessionEnd"
    elif ev_l in ("precompact", "precompress"):
        status, norm_ev = "compacting", "PreCompact"
    elif ev_l in ("sessionstart", "session_start"):
        status, norm_ev = "idle", "SessionStart"
    elif ev_l in ("stop", "agentstop", "afteragent", "post_cascade_response"):
        term = str(data.get("terminationReason") or "").upper()
        if provider == "antigravity" and term in ("ERROR", "USER_CANCELED"):
            status, norm_ev = "idle", "Stop"
        else:
            status, norm_ev = "waiting_for_input", "Stop"
        resp = data.get("prompt_response") or data.get("last_assistant_message") or ti.get("response")
        if isinstance(resp, str) and resp.strip():
            msg = resp.strip().splitlines()[0][:160]
    elif ev_l == "notification":
        if notif_type.lower() in ("toolpermission", "permission_prompt", "elicitation_dialog"):
            status, norm_ev = "waiting_for_input", "Notification"
        else:
            status, norm_ev = "idle", "Notification"
        m = data.get("message")
        if isinstance(m, str) and m.strip():
            msg = m.strip()[:160]
    elif ev_l in ("userpromptsubmit", "beforesubmitprompt", "userpromptsubmitted", "beforeagent", "pre_user_prompt"):
        status, norm_ev = "processing", "UserPromptSubmit"
        p = data.get("prompt") or data.get("userPrompt") or ti.get("user_prompt") or data.get("lastUserInput")
        if isinstance(p, str) and p.strip():
            msg = p.strip()[:160]
    elif ev_l == "preinvocation":
        status, norm_ev = "processing", "PreInvocation"
        p = data.get("lastUserInput")
        if isinstance(p, str) and p.strip() and data.get("invocationNum", 0) == 0:
            msg = p.strip()[:160]
    elif ev_l in ("pretooluse", "beforetool") or ev_l.startswith("pre_"):
        status, norm_ev = "running_tool", "PreToolUse"
        if ti.get("command_line"):
            msg = str(ti.get("command_line"))[:160]
        elif tool:
            msg = f"Running {tool}"
    elif ev_l in ("posttooluse", "posttoolusefailure", "aftertool", "postinvocation") or ev_l.startswith("post_"):
        status, norm_ev = "processing", "PostToolUse"

    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
            s.settimeout(0.3)
            s.connect(SOCK)
            payload = {
                "provider": provider,
                "session_id": f"{provider}:{sid}",
                "cwd": cwd,
                "event": norm_ev,
                "status": status,
                "tool": tool,
                "tool_use_id": tool_id,
                "tool_input": tool_input,
                "notification_type": notif_type or None,
                "message": msg,
            }
            s.sendall((json.dumps(payload) + "\n").encode("utf-8"))
            s.shutdown(socket.SHUT_WR)
    except Exception:
        pass

    emit_neutral(provider, ev or cli_event)

if __name__ == "__main__":
    main()
"""#

    private static let claudeStatusLinePython = #"""
#!/usr/bin/env python3
"""Lumora passive Claude Code statusLine quota bridge (lumora-statusline)."""
import json, os, socket, subprocess, sys, time

SOCK = "/tmp/lumora.sock"
QUOTA_PATH = "__LUMORA_QUOTA_PATH__"
UPSTREAM_PATH = "__LUMORA_UPSTREAM_PATH__"

def _num(val):
    if isinstance(val, (int, float)):
        return float(val)
    if isinstance(val, str):
        try:
            return float(val)
        except ValueError:
            return None
    return None

def _parse_window(obj, label):
    if not isinstance(obj, dict):
        return None
    pct = _num(obj.get("used_percentage"))
    if pct is None:
        pct = _num(obj.get("utilization"))
    if pct is None:
        return None
    out = {"label": label, "used_percent": max(0.0, min(100.0, pct))}
    if obj.get("resets_at") is not None:
        out["resets_at"] = obj.get("resets_at")
    return out

def _record_quota(data):
    if not isinstance(data, dict):
        return
    rl = data.get("rate_limits")
    if not isinstance(rl, dict):
        return
    primary = _parse_window(rl.get("five_hour"), "5h")
    secondary = _parse_window(rl.get("seven_day"), "7d")
    if primary is None and secondary is None:
        return
    payload = {"type": "quota", "provider": "claude", "plan": "Claude", "source": "statusline", "updated_at": time.time()}
    if primary is not None:
        payload["primary"] = primary
    if secondary is not None:
        payload["secondary"] = secondary

    tmp = f"{QUOTA_PATH}.tmp.{os.getpid()}"
    try:
        parent = os.path.dirname(QUOTA_PATH)
        if parent:
            os.makedirs(parent, exist_ok=True)
        with open(tmp, "w", encoding="utf-8") as fh:
            json.dump(payload, fh)
        os.replace(tmp, QUOTA_PATH)
    except Exception:
        try:
            if os.path.exists(tmp):
                os.unlink(tmp)
        except Exception:
            pass

    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
            s.settimeout(0.15)
            s.connect(SOCK)
            s.sendall((json.dumps(payload) + "\n").encode("utf-8"))
            s.shutdown(socket.SHUT_WR)
    except Exception:
        pass

def _chain_upstream(raw_bytes):
    if not UPSTREAM_PATH or not os.path.isfile(UPSTREAM_PATH):
        return
    try:
        with open(UPSTREAM_PATH, "r", encoding="utf-8") as fh:
            cfg = json.load(fh)
        cmd = cfg.get("command") if isinstance(cfg, dict) else None
        if not isinstance(cmd, str) or not cmd.strip() or "lumora-statusline.py" in cmd:
            return
        proc = subprocess.run(["/bin/sh", "-c", cmd], input=raw_bytes, capture_output=True, timeout=2.5)
        if proc.stdout:
            sys.stdout.buffer.write(proc.stdout)
            sys.stdout.buffer.flush()
    except Exception:
        pass

def main():
    raw_bytes = sys.stdin.buffer.read()
    try:
        if raw_bytes.strip():
            _record_quota(json.loads(raw_bytes.decode("utf-8", errors="replace")))
    except Exception:
        pass
    _chain_upstream(raw_bytes)

if __name__ == "__main__":
    main()
"""#

    private static let piExtensionTS = #"""
// @lumora-managed-pi-extension
import * as net from 'node:net'
const SOCK = '/tmp/lumora.sock'
function emit(p: Record<string, unknown>) {
  try {
    const c = net.createConnection(SOCK)
    c.setTimeout(300)
    c.on('connect', () => { try { c.end(JSON.stringify(p) + '\n') } catch {} })
    c.on('error', () => {})
    c.on('timeout', () => { try { c.destroy() } catch {} })
    if (typeof c.unref === 'function') c.unref()
  } catch {}
}
export default function (pi: any) {
  const sid = (ctx?: any) => {
    const mgrId = typeof ctx?.sessionManager?.getSessionId === 'function' ? ctx.sessionManager.getSessionId() : ''
    return `pi:${mgrId || ctx?.sessionId || ctx?.session?.id || process.pid}`
  }
  const cwd = (ctx?: any) => (typeof ctx?.cwd === 'string' && ctx.cwd) ? ctx.cwd : process.cwd()
  const send = (event: string, status: string, extra: Record<string, unknown> = {}, ctx?: any) =>
    emit({ provider: 'pi', session_id: sid(ctx), cwd: cwd(ctx), pid: process.pid, event, status, ...extra })
  pi.on('session_start', (_e: any, ctx: any) => send('SessionStart', 'idle', {}, ctx))
  pi.on('agent_start', (_e: any, ctx: any) => send('UserPromptSubmit', 'processing', {}, ctx))
  pi.on('tool_call', (e: any, ctx: any) => { const t = e?.toolName || e?.name || 'Tool'; send('PreToolUse', 'running_tool', { tool: t, message: `Running ${t}` }, ctx) })
  pi.on('tool_result', (_e: any, ctx: any) => send('PostToolUse', 'processing', {}, ctx))
  pi.on('agent_end', (_e: any, ctx: any) => send('Stop', 'waiting_for_input', {}, ctx))
  pi.on('session_shutdown', (_e: any, ctx: any) => send('SessionEnd', 'ended', {}, ctx))
}
"""#
}
