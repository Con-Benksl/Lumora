//
//  AgentHookManager.swift
//  Lumora
//
//  Safe, fail-open unified hook/extension installer for all 10 AI coding agents:
//  Antigravity, Claude Code, Codex, Cursor, GitHub Copilot, Pi, OpenCode,
//  Gemini CLI, Windsurf Cascade, and Factory Droid.
//
//  Safety guarantees:
//  - Distinguishes missing config files from corrupt/commented JSON (never overwrites unparseable user configs).
//  - Preserves sibling third-party hooks inside the same matcher group.
//  - Backs up modified config files once (*.lumora.bak) and uses POSIX shell quoting.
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
    }

    static func isInstalled(for provider: SessionProvider) -> Bool {
        let fm = FileManager.default
        switch provider {
        case .claude:
            return fm.fileExists(atPath: claudeScriptURL.path)
                && hasHook(in: claudeSettingsURL, key: "hooks", marker: "lumora-state.py")
        case .codex:
            return fm.fileExists(atPath: scriptURL(for: .codex).path)
                && hasHook(in: codexHooksURL, key: "hooks", marker: "lumora-codex-hook.py")
        case .cursor:
            return fm.fileExists(atPath: scriptURL(for: .cursor).path)
                && hasHook(in: cursorHooksURL, key: "hooks", marker: "lumora-cursor-hook.py")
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
        case .gemini:
            return fm.fileExists(atPath: scriptURL(for: .gemini).path)
                && hasHook(in: geminiSettingsURL, key: "hooks", marker: "lumora-gemini-hook.py")
        case .windsurf:
            return fm.fileExists(atPath: scriptURL(for: .windsurf).path)
                && hasHook(in: windsurfHooksURL, key: "hooks", marker: "lumora-windsurf-hook.py")
        case .droid:
            return fm.fileExists(atPath: scriptURL(for: .droid).path)
                && hasHook(in: droidSettingsURL, key: "hooks", marker: "lumora-droid-hook.py")
        }
    }

    @discardableResult
    static func installIfNeeded(for provider: SessionProvider) -> Bool {
        guard AgentPathsResolver.isInstalled(provider) else { return false }
        switch provider {
        case .claude:      return installClaude()
        case .codex:       return installCodex()
        case .cursor:      return installCursor()
        case .opencode:    return installOpencode()
        case .antigravity: return installAntigravity()
        case .copilot:     return installCopilot()
        case .pi:          return installPi()
        case .gemini:      return installGemini()
        case .windsurf:    return installWindsurf()
        case .droid:       return installDroid()
        }
    }

    static func uninstall(for provider: SessionProvider) {
        let fm = FileManager.default
        switch provider {
        case .claude:
            removeHooks(from: claudeSettingsURL, key: "hooks", markers: ["lumora-state.py", "nook-state.py"])
            removeIfOwned(claudeScriptURL, marker: "lumora")
            removeIfOwned(ClaudePaths.hooksDir.appendingPathComponent("nook-state.py"), marker: "lumora")
        case .codex:
            removeHooks(from: codexHooksURL, key: "hooks", markers: ["lumora-codex-hook.py", "nook-codex-hook.py"])
            removeIfOwned(scriptURL(for: .codex), marker: "Lumora")
            removeIfOwned(AgentPathsResolver.hooksDirectory(for: .codex).appendingPathComponent("nook-codex-hook.py"), marker: "lumora")
        case .cursor:
            removeHooks(from: cursorHooksURL, key: "hooks", markers: ["lumora-cursor-hook.py", "nook-cursor-hook.py"])
            removeIfOwned(scriptURL(for: .cursor), marker: "Lumora")
            removeIfOwned(AgentPathsResolver.hooksDirectory(for: .cursor).appendingPathComponent("nook-cursor-hook.py"), marker: "lumora")
        case .opencode:
            removeOpencode()
        case .antigravity:
            if case .loaded(var root) = loadJSONStrict(antigravityHooksURL) {
                root.removeValue(forKey: "lumora")
                _ = writeJSONSafely(root, to: antigravityHooksURL)
            }
            removeIfOwned(scriptURL(for: .antigravity), marker: "Lumora")
        case .copilot:
            try? fm.removeItem(at: copilotConfigURL)
            removeIfOwned(scriptURL(for: .copilot), marker: "Lumora")
        case .pi:
            removeIfOwned(piExtensionURL, marker: "@lumora-managed-pi-extension")
        case .gemini:
            removeHooks(from: geminiSettingsURL, key: "hooks", markers: ["lumora-gemini-hook.py"])
            removeIfOwned(scriptURL(for: .gemini), marker: "Lumora")
        case .windsurf:
            removeHooks(from: windsurfHooksURL, key: "hooks", markers: ["lumora-windsurf-hook.py"])
            removeIfOwned(scriptURL(for: .windsurf), marker: "Lumora")
        case .droid:
            removeHooks(from: droidSettingsURL, key: "hooks", markers: ["lumora-droid-hook.py"])
            removeIfOwned(scriptURL(for: .droid), marker: "Lumora")
        }
    }

    // MARK: - Config URLs

    private static var claudeSettingsURL: URL { ClaudePaths.settingsFile }
    private static var claudeScriptURL: URL { ClaudePaths.hooksDir.appendingPathComponent("lumora-state.py") }
    private static var codexHooksURL: URL { AgentPathsResolver.directory(for: .codex).appendingPathComponent("hooks.json") }
    private static var cursorHooksURL: URL { AgentPathsResolver.directory(for: .cursor).appendingPathComponent("hooks.json") }
    private static var opencodePluginDir: URL { AgentPathsResolver.directory(for: .opencode).appendingPathComponent("plugins/lumora") }
    private static var opencodeConfigURL: URL { AgentPathsResolver.directory(for: .opencode).appendingPathComponent("opencode.json") }
    private static var antigravityHooksURL: URL { AgentPathsResolver.directory(for: .antigravity).appendingPathComponent("hooks.json") }
    private static var copilotConfigURL: URL { AgentPathsResolver.hooksDirectory(for: .copilot).appendingPathComponent("lumora-hooks.json") }
    private static var piExtensionURL: URL { AgentPathsResolver.hooksDirectory(for: .pi).appendingPathComponent("lumora-agent-status.ts") }
    private static var geminiSettingsURL: URL { AgentPathsResolver.directory(for: .gemini).appendingPathComponent("settings.json") }
    private static var windsurfHooksURL: URL { AgentPathsResolver.directory(for: .windsurf).appendingPathComponent("hooks.json") }
    private static var droidSettingsURL: URL { AgentPathsResolver.directory(for: .droid).appendingPathComponent("settings.json") }

    private static func scriptURL(for provider: SessionProvider) -> URL {
        AgentPathsResolver.hooksDirectory(for: provider).appendingPathComponent("lumora-\(provider.rawValue)-hook.py")
    }

    // MARK: - Per-Agent Installers

    private static func installClaude() -> Bool {
        guard let bundled = Bundle.main.url(forResource: "lumora-state", withExtension: "py"),
              let src = try? String(contentsOf: bundled, encoding: .utf8),
              writeScript(src, to: claudeScriptURL) else { return false }
        let cmd = "python3 \(shellQuote(claudeScriptURL.path))"
        let matched = ["PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionRequest", "PermissionDenied", "Notification", "PreCompact", "PostCompact"]
        let plain = ["UserPromptSubmit", "Stop", "StopFailure", "SubagentStart", "SubagentStop", "SessionStart", "SessionEnd"]
        return upsertGroupedHooks(at: claudeSettingsURL, command: { _ in cmd }, markers: ["lumora-state.py", "nook-state.py"], matched: matched, plain: plain, permTimeout: 300)
    }

    private static func installCodex() -> Bool {
        let script = scriptURL(for: .codex)
        guard writeScript(universalHookPython, to: script) else { return false }
        let q = shellQuote(script.path)
        return upsertGroupedHooks(
            at: codexHooksURL,
            command: { "python3 \(q) codex \($0)" },
            markers: ["lumora-codex-hook.py", "nook-codex-hook.py"],
            matched: ["PreToolUse", "PostToolUse"],
            plain: ["SessionStart", "UserPromptSubmit", "Stop", "SessionEnd"],
            permTimeout: nil
        )
    }

    private static func installCursor() -> Bool {
        let script = scriptURL(for: .cursor)
        guard writeScript(universalHookPython, to: script) else { return false }
        guard var root = editableJSON(at: cursorHooksURL, defaultRoot: ["version": 1]) else { return false }
        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        let q = shellQuote(script.path)
        let markers = ["lumora-cursor-hook.py", "nook-cursor-hook.py"]
        for ev in ["sessionStart", "beforeSubmitPrompt", "preToolUse", "postToolUse", "postToolUseFailure", "preCompact", "stop", "sessionEnd"] {
            let entry: [String: Any] = ["command": "python3 \(q) cursor \(ev)"]
            hooks[ev] = upsertFlatHookList(hooks[ev], markers: markers, entry: entry)
        }
        root["hooks"] = hooks
        return writeJSONSafely(root, to: cursorHooksURL)
    }

    private static func installOpencode() -> Bool {
        guard let indexSrc = Bundle.main.url(forResource: "index", withExtension: "js", subdirectory: "opencode-plugin")
                ?? Bundle.main.url(forResource: "index", withExtension: "js") else { return false }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: opencodePluginDir, withIntermediateDirectories: true)
            let indexDest = opencodePluginDir.appendingPathComponent("index.js")
            if fm.fileExists(atPath: indexDest.path) { try fm.removeItem(at: indexDest) }
            try fm.copyItem(at: indexSrc, to: indexDest)
            if let pkgSrc = Bundle.main.url(forResource: "package", withExtension: "json", subdirectory: "opencode-plugin")
                ?? Bundle.main.url(forResource: "package", withExtension: "json") {
                let pkgDest = opencodePluginDir.appendingPathComponent("package.json")
                if fm.fileExists(atPath: pkgDest.path) { try fm.removeItem(at: pkgDest) }
                try fm.copyItem(at: pkgSrc, to: pkgDest)
            }
            return true
        } catch {
            return false
        }
    }

    private static func removeOpencode() {
        let fm = FileManager.default
        for name in ["index.js", "package.json", "lumora-plugin.mjs"] {
            try? fm.removeItem(at: opencodePluginDir.appendingPathComponent(name))
        }
        if let contents = try? fm.contentsOfDirectory(atPath: opencodePluginDir.path), contents.isEmpty {
            try? fm.removeItem(at: opencodePluginDir)
        }
        if case .loaded(var root) = loadJSONStrict(opencodeConfigURL),
           var plugins = root["plugin"] as? [String] {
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
        guard writeScript(universalHookPython, to: script) else { return false }
        guard var root = editableJSON(at: antigravityHooksURL, defaultRoot: [:]) else { return false }
        let q = shellQuote(script.path)
        func flat(_ ev: String) -> [[String: Any]] {
            [["type": "command", "command": "python3 \(q) antigravity \(ev)", "timeout": 5]]
        }
        func grouped(_ ev: String) -> [[String: Any]] { [["matcher": "*", "hooks": flat(ev)]] }
        root["lumora"] = [
            "SessionStart": flat("SessionStart"),
            "PreInvocation": flat("PreInvocation"),
            "PostInvocation": flat("PostInvocation"),
            "PreToolUse": grouped("PreToolUse"),
            "PostToolUse": grouped("PostToolUse"),
            "Stop": flat("Stop"),
        ] as [String: Any]
        return writeJSONSafely(root, to: antigravityHooksURL)
    }

    private static func installCopilot() -> Bool {
        let script = scriptURL(for: .copilot)
        guard writeScript(universalHookPython, to: script) else { return false }
        let q = shellQuote(script.path)
        func entry(_ ev: String) -> [[String: Any]] { [["type": "command", "bash": "python3 \(q) copilot \(ev)"]] }
        let payload: [String: Any] = [
            "version": 1,
            "hooks": [
                "sessionStart": entry("sessionStart"),
                "userPromptSubmitted": entry("userPromptSubmitted"),
                "preToolUse": entry("preToolUse"),
                "postToolUse": entry("postToolUse"),
                "agentStop": entry("agentStop"),
                "sessionEnd": entry("sessionEnd"),
            ]
        ]
        return writeJSONSafely(payload, to: copilotConfigURL)
    }

    private static func installPi() -> Bool {
        do {
            try FileManager.default.createDirectory(at: piExtensionURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try piExtensionTS.write(to: piExtensionURL, atomically: true, encoding: .utf8)
            return true
        } catch {
            return false
        }
    }

    private static func installGemini() -> Bool {
        let script = scriptURL(for: .gemini)
        guard writeScript(universalHookPython, to: script) else { return false }
        guard var root = editableJSON(at: geminiSettingsURL, defaultRoot: [:]) else { return false }
        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        let q = shellQuote(script.path)
        let markers = ["lumora-gemini-hook.py"]
        for ev in ["SessionStart", "BeforeAgent", "BeforeTool", "AfterTool", "AfterAgent", "Notification", "PreCompress", "SessionEnd"] {
            let group: [String: Any] = [
                "matcher": "*",
                "hooks": [["name": "lumora-status", "type": "command", "command": "python3 \(q) gemini \(ev)", "timeout": 5000]]
            ]
            hooks[ev] = upsertGroupedHookList(hooks[ev], markers: markers, newGroup: group)
        }
        root["hooks"] = hooks
        return writeJSONSafely(root, to: geminiSettingsURL)
    }

    private static func installWindsurf() -> Bool {
        let script = scriptURL(for: .windsurf)
        guard writeScript(universalHookPython, to: script) else { return false }
        guard var root = editableJSON(at: windsurfHooksURL, defaultRoot: [:]) else { return false }
        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        let q = shellQuote(script.path)
        let markers = ["lumora-windsurf-hook.py"]
        let events = [
            "pre_user_prompt",
            "pre_run_command", "post_run_command",
            "pre_write_code", "post_write_code",
            "pre_read_code", "post_read_code",
            "pre_mcp_tool_use", "post_mcp_tool_use",
            "post_cascade_response"
        ]
        for ev in events {
            let entry: [String: Any] = ["name": "lumora_\(ev)", "command": "python3 \(q) windsurf \(ev)", "enabled": true]
            hooks[ev] = upsertFlatHookList(hooks[ev], markers: markers, entry: entry)
        }
        root["hooks"] = hooks
        return writeJSONSafely(root, to: windsurfHooksURL)
    }

    private static func installDroid() -> Bool {
        let script = scriptURL(for: .droid)
        guard writeScript(universalHookPython, to: script) else { return false }
        let q = shellQuote(script.path)
        return upsertGroupedHooks(
            at: droidSettingsURL,
            command: { "python3 \(q) droid \($0)" },
            markers: ["lumora-droid-hook.py"],
            matched: ["PreToolUse", "PostToolUse"],
            plain: ["SessionStart", "UserPromptSubmit", "Stop", "Notification", "SessionEnd"],
            permTimeout: nil
        )
    }

    // MARK: - Safe JSON & Sibling-Preserving Hook Mutation

    private static func loadJSONStrict(_ url: URL) -> JSONLoadResult {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard let data = try? Data(contentsOf: url) else { return .unreadableOrInvalid }
        if data.isEmpty { return .loaded([:]) }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .unreadableOrInvalid
        }
        return .loaded(obj)
    }

    private static func editableJSON(at url: URL, defaultRoot: [String: Any]) -> [String: Any]? {
        switch loadJSONStrict(url) {
        case .missing: return defaultRoot
        case .loaded(let obj): return obj
        case .unreadableOrInvalid: return nil // Never overwrite corrupt or JSONC user files
        }
    }

    private static func writeJSONSafely(_ obj: [String: Any], to url: URL) -> Bool {
        guard JSONSerialization.isValidJSONObject(obj),
              let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) else {
            return false
        }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let backup = URL(fileURLWithPath: url.path + ".lumora.bak")
            if fm.fileExists(atPath: url.path) && !fm.fileExists(atPath: backup.path) {
                try? fm.copyItem(at: url, to: backup)
            }
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private static func writeScript(_ contents: String, to url: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            return true
        } catch {
            return false
        }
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

    private static func stripLumoraFromList(_ existing: Any?, markers: [String]) -> [Any] {
        guard let list = existing as? [Any] else { return [] }
        var kept: [Any] = []
        for item in list {
            guard var dict = item as? [String: Any] else {
                kept.append(item)
                continue
            }
            if let nested = dict["hooks"] as? [Any] {
                let remaining = nested.filter { sub in
                    guard let subDict = sub as? [String: Any] else { return true }
                    return !commandMatches(subDict, markers: markers)
                }
                if !remaining.isEmpty {
                    dict["hooks"] = remaining
                    kept.append(dict)
                }
            } else if !commandMatches(dict, markers: markers) {
                kept.append(dict)
            }
        }
        return kept
    }

    private static func upsertFlatHookList(_ existing: Any?, markers: [String], entry: [String: Any]) -> [Any] {
        var list = stripLumoraFromList(existing, markers: markers)
        list.append(entry)
        return list
    }

    private static func upsertGroupedHookList(_ existing: Any?, markers: [String], newGroup: [String: Any]) -> [Any] {
        var list = stripLumoraFromList(existing, markers: markers)
        list.append(newGroup)
        return list
    }

    private static func upsertGroupedHooks(
        at url: URL,
        command: (String) -> String,
        markers: [String],
        matched: [String],
        plain: [String],
        permTimeout: Int?
    ) -> Bool {
        guard var root = editableJSON(at: url, defaultRoot: [:]) else { return false }
        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        for ev in matched {
            var h: [String: Any] = ["type": "command", "command": command(ev)]
            if ev == "PermissionRequest", let permTimeout { h["timeout"] = permTimeout }
            hooks[ev] = upsertGroupedHookList(hooks[ev], markers: markers, newGroup: ["matcher": "*", "hooks": [h]])
        }
        for ev in plain {
            let h: [String: Any] = ["type": "command", "command": command(ev)]
            hooks[ev] = upsertGroupedHookList(hooks[ev], markers: markers, newGroup: ["hooks": [h]])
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
                if let nested = dict["hooks"] as? [Any] {
                    for sub in nested {
                        if let subDict = sub as? [String: Any], commandMatches(subDict, markers: [marker]) { return true }
                    }
                }
            }
        }
        return false
    }

    private static func removeHooks(from url: URL, key: String, markers: [String]) {
        guard case .loaded(var root) = loadJSONStrict(url),
              var hooks = root[key] as? [String: Any] else { return }
        for (k, v) in hooks {
            let kept = stripLumoraFromList(v, markers: markers)
            if kept.isEmpty { hooks.removeValue(forKey: k) } else { hooks[k] = kept }
        }
        root[key] = hooks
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
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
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
        s.close()
    except Exception:
        pass

    emit_neutral(provider, ev or cli_event)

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
