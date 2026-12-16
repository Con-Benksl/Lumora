//
//  AgentHookManager.swift
//  Lumora
//
//  Single unified hook/extension installer for all 10 AI coding agents:
//  Antigravity, Claude Code, Codex, Cursor, GitHub Copilot, Pi, OpenCode,
//  Gemini CLI, Windsurf Cascade, and Factory Droid.
//

import Foundation

enum AgentHookManager {

    static func installEnabledIfNeeded() {
        for provider in SessionProvider.allCases where AppSettings.isHooksEnabled(for: provider) {
            installIfNeeded(for: provider)
        }
    }

    static func isInstalled(for provider: SessionProvider) -> Bool {
        let fm = FileManager.default
        switch provider {
        case .claude:
            return hasHook(in: claudeSettingsURL, key: "hooks", marker: "lumora-state.py")
        case .codex:
            return hasHook(in: codexHooksURL, key: "hooks", marker: "lumora-codex-hook.py")
        case .cursor:
            return hasHook(in: cursorHooksURL, key: "hooks", marker: "lumora-cursor-hook.py")
        case .opencode:
            return fm.fileExists(atPath: opencodePluginDir.appendingPathComponent("lumora-plugin.mjs").path)
        case .antigravity:
            return fm.fileExists(atPath: scriptURL(for: .antigravity).path)
                && (readJSON(antigravityHooksURL)?["lumora"] is [String: Any])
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

    static func installIfNeeded(for provider: SessionProvider) {
        guard AgentPathsResolver.isInstalled(provider) else { return }
        switch provider {
        case .claude:      installClaude()
        case .codex:       installCodex()
        case .cursor:      installCursor()
        case .opencode:    installOpencode()
        case .antigravity: installAntigravity()
        case .copilot:     installCopilot()
        case .pi:          installPi()
        case .gemini:      installGemini()
        case .windsurf:    installWindsurf()
        case .droid:       installDroid()
        }
    }

    static func uninstall(for provider: SessionProvider) {
        let fm = FileManager.default
        switch provider {
        case .claude:
            removeHooks(from: claudeSettingsURL, key: "hooks", markers: ["lumora-state.py", "nook-state.py"])
            try? fm.removeItem(at: ClaudePaths.hooksDir.appendingPathComponent("lumora-state.py"))
        case .codex:
            removeHooks(from: codexHooksURL, key: "hooks", markers: ["lumora-codex-hook.py", "nook-codex-hook.py"])
            try? fm.removeItem(at: scriptURL(for: .codex))
        case .cursor:
            removeHooks(from: cursorHooksURL, key: "hooks", markers: ["lumora-cursor-hook.py", "nook-cursor-hook.py"])
            try? fm.removeItem(at: scriptURL(for: .cursor))
        case .opencode:
            try? fm.removeItem(at: opencodePluginDir)
        case .antigravity:
            if var root = readJSON(antigravityHooksURL) {
                root.removeValue(forKey: "lumora")
                writeJSON(root, to: antigravityHooksURL)
            }
            try? fm.removeItem(at: scriptURL(for: .antigravity))
        case .copilot:
            try? fm.removeItem(at: copilotConfigURL)
            try? fm.removeItem(at: scriptURL(for: .copilot))
        case .pi:
            try? fm.removeItem(at: piExtensionURL)
        case .gemini:
            removeHooks(from: geminiSettingsURL, key: "hooks", markers: ["lumora-gemini-hook.py"])
            try? fm.removeItem(at: scriptURL(for: .gemini))
        case .windsurf:
            removeHooks(from: windsurfHooksURL, key: "hooks", markers: ["lumora-windsurf-hook.py"])
            try? fm.removeItem(at: scriptURL(for: .windsurf))
        case .droid:
            removeHooks(from: droidSettingsURL, key: "hooks", markers: ["lumora-droid-hook.py"])
            try? fm.removeItem(at: scriptURL(for: .droid))
        }
    }

    // MARK: - Config URLs

    private static var claudeSettingsURL: URL { ClaudePaths.settingsFile }
    private static var codexHooksURL: URL { AgentPathsResolver.directory(for: .codex).appendingPathComponent("hooks.json") }
    private static var cursorHooksURL: URL { AgentPathsResolver.directory(for: .cursor).appendingPathComponent("hooks.json") }
    private static var opencodePluginDir: URL { AgentPathsResolver.directory(for: .opencode).appendingPathComponent("plugins/lumora") }
    private static var antigravityHooksURL: URL { AgentPathsResolver.directory(for: .antigravity).appendingPathComponent("hooks.json") }
    private static var copilotConfigURL: URL { AgentPathsResolver.hooksDirectory(for: .copilot).appendingPathComponent("lumora-hooks.json") }
    private static var piExtensionURL: URL { AgentPathsResolver.hooksDirectory(for: .pi).appendingPathComponent("lumora-agent-status.ts") }
    private static var geminiSettingsURL: URL { AgentPathsResolver.directory(for: .gemini).appendingPathComponent("settings.json") }
    private static var windsurfHooksURL: URL { AgentPathsResolver.directory(for: .windsurf).appendingPathComponent("hooks.json") }
    private static var droidSettingsURL: URL { AgentPathsResolver.directory(for: .droid).appendingPathComponent("settings.json") }

    private static func scriptURL(for provider: SessionProvider) -> URL {
        AgentPathsResolver.hooksDirectory(for: provider).appendingPathComponent("lumora-\(provider.rawValue)-hook.py")
    }

    // MARK: - Individual Agent Installers

    private static func installClaude() {
        let dest = ClaudePaths.hooksDir.appendingPathComponent("lumora-state.py")
        guard let bundled = Bundle.main.url(forResource: "lumora-state", withExtension: "py") else { return }
        try? FileManager.default.createDirectory(at: ClaudePaths.hooksDir, withIntermediateDirectories: true)
        if let src = try? String(contentsOf: bundled, encoding: .utf8) {
            writeScript(src, to: dest)
        }
        let cmd = "python3 '\(dest.path)'"
        let matched = ["PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionRequest", "Notification", "PreCompact", "PostCompact"]
        let plain = ["UserPromptSubmit", "Stop", "SessionStart", "SessionEnd"]
        upsertClaudeStyleHooks(at: claudeSettingsURL, command: cmd, marker: "lumora-state.py", matched: matched, plain: plain, permTimeout: 86400)
    }

    private static func installCodex() {
        let script = scriptURL(for: .codex)
        writeScript(universalHookPython, to: script)
        let matched = ["PreToolUse", "PostToolUse"]
        let plain = ["SessionStart", "UserPromptSubmit", "Stop", "SessionEnd"]
        upsertUniversalHooks(at: codexHooksURL, provider: "codex", script: script, matched: matched, plain: plain)
    }

    private static func installCursor() {
        let script = scriptURL(for: .cursor)
        writeScript(universalHookPython, to: script)
        var root = readJSON(cursorHooksURL) ?? ["version": 1]
        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        for event in ["sessionStart", "beforeSubmitPrompt", "preToolUse", "postToolUse", "preCompact", "stop", "sessionEnd"] {
            let entry: [String: Any] = ["command": "python3 '\(script.path)' cursor \(event)"]
            hooks[event] = upsertArray(hooks[event], markers: ["lumora-cursor-hook.py", "nook-cursor-hook.py"], entry: entry)
        }
        root["hooks"] = hooks
        writeJSON(root, to: cursorHooksURL)
    }

    private static func installOpencode() {
        guard let bundled = Bundle.main.url(forResource: "lumora-plugin", withExtension: "mjs", subdirectory: "opencode-plugin")
                ?? Bundle.main.url(forResource: "lumora-plugin", withExtension: "mjs") else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: opencodePluginDir, withIntermediateDirectories: true)
        let dest = opencodePluginDir.appendingPathComponent("lumora-plugin.mjs")
        try? fm.removeItem(at: dest)
        try? fm.copyItem(at: bundled, to: dest)
    }

    private static func installAntigravity() {
        let script = scriptURL(for: .antigravity)
        writeScript(universalHookPython, to: script)
        var root = readJSON(antigravityHooksURL) ?? [:]
        func flat(_ ev: String) -> [[String: Any]] {
            [["type": "command", "command": "python3 '\(script.path)' antigravity \(ev)", "timeout": 5]]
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
        writeJSON(root, to: antigravityHooksURL)
    }

    private static func installCopilot() {
        let script = scriptURL(for: .copilot)
        writeScript(universalHookPython, to: script)
        func entry(_ ev: String) -> [[String: Any]] {
            [["type": "command", "bash": "python3 '\(script.path)' copilot \(ev)"]]
        }
        let payload: [String: Any] = [
            "version": 1,
            "hooks": [
                "sessionStart": entry("sessionStart"),
                "userPromptSubmitted": entry("userPromptSubmitted"),
                "preToolUse": entry("preToolUse"),
                "postToolUse": entry("postToolUse"),
                "sessionEnd": entry("sessionEnd"),
            ]
        ]
        writeJSON(payload, to: copilotConfigURL)
    }

    private static func installPi() {
        try? FileManager.default.createDirectory(at: piExtensionURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? piExtensionTS.write(to: piExtensionURL, atomically: true, encoding: .utf8)
    }

    private static func installGemini() {
        let script = scriptURL(for: .gemini)
        writeScript(universalHookPython, to: script)
        var root = readJSON(geminiSettingsURL) ?? [:]
        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        for ev in ["SessionStart", "BeforeAgent", "BeforeTool", "AfterTool", "AfterAgent", "Notification", "PreCompress", "SessionEnd"] {
            let group: [String: Any] = [
                "matcher": "*",
                "hooks": [["name": "lumora-status", "type": "command", "command": "python3 '\(script.path)' gemini \(ev)", "timeout": 5000]]
            ]
            hooks[ev] = upsertArray(hooks[ev], markers: ["lumora-gemini-hook.py"], entry: group)
        }
        root["hooks"] = hooks
        writeJSON(root, to: geminiSettingsURL)
    }

    private static func installWindsurf() {
        let script = scriptURL(for: .windsurf)
        writeScript(universalHookPython, to: script)
        var root = readJSON(windsurfHooksURL) ?? [:]
        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        for ev in ["pre_run_command", "post_run_command", "pre_write_code", "post_write_code", "pre_read_code", "post_read_code", "pre_mcp_tool_use", "post_mcp_tool_use", "post_cascade_response"] {
            let entry: [String: Any] = ["name": "lumora_\(ev)", "command": "python3 '\(script.path)' windsurf \(ev)", "enabled": true]
            hooks[ev] = upsertArray(hooks[ev], markers: ["lumora-windsurf-hook.py"], entry: entry)
        }
        root["hooks"] = hooks
        writeJSON(root, to: windsurfHooksURL)
    }

    private static func installDroid() {
        let script = scriptURL(for: .droid)
        writeScript(universalHookPython, to: script)
        upsertUniversalHooks(
            at: droidSettingsURL, provider: "droid", script: script,
            matched: ["PreToolUse", "PostToolUse"],
            plain: ["SessionStart", "UserPromptSubmit", "Stop", "Notification", "SessionEnd"]
        )
    }

    // MARK: - Shared JSON & Script Helpers

    private static func upsertUniversalHooks(at url: URL, provider: String, script: URL, matched: [String], plain: [String]) {
        var root = readJSON(url) ?? [:]
        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        let marker = "lumora-\(provider)-hook.py"
        for ev in matched {
            let entry: [String: Any] = ["matcher": "*", "hooks": [["type": "command", "command": "python3 '\(script.path)' \(provider) \(ev)"]]]
            hooks[ev] = upsertArray(hooks[ev], markers: [marker], entry: entry)
        }
        for ev in plain {
            let entry: [String: Any] = ["hooks": [["type": "command", "command": "python3 '\(script.path)' \(provider) \(ev)"]]]
            hooks[ev] = upsertArray(hooks[ev], markers: [marker], entry: entry)
        }
        root["hooks"] = hooks
        writeJSON(root, to: url)
    }

    private static func upsertClaudeStyleHooks(at url: URL, command: String, marker: String, matched: [String], plain: [String], permTimeout: Int) {
        var root = readJSON(url) ?? [:]
        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        for ev in matched {
            var h: [String: Any] = ["type": "command", "command": command]
            if ev == "PermissionRequest" { h["timeout"] = permTimeout }
            hooks[ev] = upsertArray(hooks[ev], markers: [marker, "nook-state.py"], entry: ["matcher": "*", "hooks": [h]])
        }
        for ev in plain {
            hooks[ev] = upsertArray(hooks[ev], markers: [marker, "nook-state.py"], entry: ["hooks": [["type": "command", "command": command]]])
        }
        root["hooks"] = hooks
        writeJSON(root, to: url)
    }

    private static func writeScript(_ contents: String, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? contents.write(to: url, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    private static func readJSON(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func writeJSON(_ obj: [String: Any], to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private static func jsonStr(_ value: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: value)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    private static func hasHook(in url: URL, key: String, marker: String) -> Bool {
        guard let hooks = readJSON(url)?[key] as? [String: Any] else { return false }
        return hooks.values.contains { ($0 as? [Any])?.contains { jsonStr($0).contains(marker) } == true }
    }

    private static func upsertArray(_ existing: Any?, markers: [String], entry: [String: Any]) -> [Any] {
        var list = (existing as? [Any]) ?? []
        list.removeAll { item in let s = jsonStr(item); return markers.contains { s.contains($0) } }
        list.append(entry)
        return list
    }

    private static func removeHooks(from url: URL, key: String, markers: [String]) {
        guard var root = readJSON(url), var hooks = root[key] as? [String: Any] else { return }
        for (k, v) in hooks {
            if var arr = v as? [Any] {
                arr.removeAll { item in let s = jsonStr(item); return markers.contains { s.contains($0) } }
                if arr.isEmpty { hooks.removeValue(forKey: k) } else { hooks[k] = arr }
            }
        }
        root[key] = hooks
        writeJSON(root, to: url)
    }

    // MARK: - Single Universal Python Bridge (Replaces 6 Copy-Pasted Scripts)

    private static let universalHookPython = #"""
#!/usr/bin/env python3
"""Lumora universal fail-open status bridge for AI coding agents."""
import json, os, socket, sys

SOCK = "/tmp/lumora.sock"

def main():
    provider = (sys.argv[1] if len(sys.argv) > 1 else "antigravity").lower()
    cli_event = sys.argv[2] if len(sys.argv) > 2 else ""
    data = {}
    try:
        raw = sys.stdin.read()
        if raw.strip():
            data = json.loads(raw)
    except Exception:
        pass

    ev = str(data.get("hookEventName") or data.get("hook_event_name") or cli_event or "PreToolUse")
    ws = data.get("workspacePaths") or data.get("workspace_roots") or []
    ti = data.get("tool_info") if isinstance(data.get("tool_info"), dict) else {}
    tc = data.get("toolCall") if isinstance(data.get("toolCall"), dict) else {}

    sid = str(data.get("conversationId") or data.get("conversation_id") or data.get("session_id")
              or data.get("sessionId") or data.get("trajectory_id") or f"{provider}-main")
    cwd = str(data.get("cwd") or ti.get("cwd") or data.get("workspace_path")
              or (ws[0] if isinstance(ws, list) and ws else os.getcwd()))
    tool = tc.get("name") or data.get("tool_name") or data.get("toolName") or ti.get("mcp_tool_name")
    prompt = data.get("lastUserInput") or data.get("prompt") or data.get("userPrompt") or ti.get("command_line") or data.get("message")

    ev_l = ev.lower()
    if ev_l in ("sessionend", "session_end"):
        status, norm_ev = "ended", "SessionEnd"
    elif ev_l in ("precompact", "precompress"):
        status, norm_ev = "compacting", "PreCompact"
    elif ev_l in ("stop", "afteragent", "notification", "post_cascade_response"):
        status, norm_ev = "waiting_for_input", "Stop"
    elif ev_l in ("sessionstart", "session_start"):
        status, norm_ev = "idle", "SessionStart"
    elif "pre" in ev_l or "beforetool" in ev_l:
        status, norm_ev = "running_tool", ev
    else:
        status, norm_ev = "processing", ev

    msg = str(prompt).strip()[:160] if prompt else (f"Running {tool}" if tool and status == "running_tool" else None)

    try:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(0.3)
        s.connect(SOCK)
        s.sendall(json.dumps({
            "provider": provider, "session_id": f"{provider}:{sid}", "cwd": cwd,
            "event": norm_ev, "status": status, "tool": tool, "tool_use_id": tc.get("id"), "message": msg
        }).encode("utf-8"))
        s.close()
    except Exception:
        pass

    if provider == "antigravity":
        print('{"decision":"allow"}' if ev == "PreToolUse" else ('{"decision":""}' if ev == "Stop" else "{}"))
    elif provider == "gemini":
        print("{}")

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
    c.on('connect', () => { try { c.end(JSON.stringify(p)) } catch {} })
    c.on('error', () => {})
    c.on('timeout', () => { try { c.destroy() } catch {} })
    if (typeof c.unref === 'function') c.unref()
  } catch {}
}
export default function (pi: any) {
  const sid = (ctx?: any) => `pi:${ctx?.sessionId || ctx?.session?.id || (typeof pi?.getSessionName === 'function' ? pi.getSessionName() : '') || process.pid}`
  const send = (event: string, status: string, extra: Record<string, unknown> = {}, ctx?: any) =>
    emit({ provider: 'pi', session_id: sid(ctx), cwd: process.cwd(), pid: process.pid, event, status, ...extra })
  pi.on('session_start', (_e: any, ctx: any) => send('SessionStart', 'idle', {}, ctx))
  pi.on('agent_start', (_e: any, ctx: any) => send('UserPromptSubmit', 'processing', {}, ctx))
  pi.on('tool_call', (e: any, ctx: any) => { const t = e?.toolName || e?.name || 'Tool'; send('PreToolUse', 'running_tool', { tool: t, message: `Running ${t}` }, ctx) })
  pi.on('tool_result', (_e: any, ctx: any) => send('PostToolUse', 'processing', {}, ctx))
  pi.on('agent_end', (_e: any, ctx: any) => send('Stop', 'waiting_for_input', {}, ctx))
  pi.on('session_shutdown', (_e: any, ctx: any) => send('SessionEnd', 'ended', {}, ctx))
}
"""#
}
