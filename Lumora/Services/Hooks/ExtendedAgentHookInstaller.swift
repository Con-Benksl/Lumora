//
//  ExtendedAgentHookInstaller.swift
//  Lumora
//
//  Unified hook/extension installer for Antigravity, GitHub Copilot CLI,
//  Pi Coding Agent, Gemini CLI, Windsurf Cascade, and Factory Droid.
//  All hooks emit normalized JSON with `"provider"` to /tmp/lumora.sock
//  and strictly fail-open so they never block or disrupt host agents.
//

import Foundation

enum ExtendedAgentHookInstaller {

    static let supportedProviders: [SessionProvider] = [
        .antigravity, .copilot, .pi, .gemini, .windsurf, .droid
    ]

    static func installEnabledIfNeeded() {
        for provider in supportedProviders where AppSettings.isHooksEnabled(for: provider) {
            installIfNeeded(for: provider)
        }
    }

    static func isInstalled(for provider: SessionProvider) -> Bool {
        switch provider {
        case .antigravity: return isAntigravityInstalled()
        case .copilot:     return isCopilotInstalled()
        case .pi:          return isPiInstalled()
        case .gemini:      return isGeminiInstalled()
        case .windsurf:    return isWindsurfInstalled()
        case .droid:       return isDroidInstalled()
        case .claude:      return HookInstaller.isInstalled()
        case .codex:       return CodexHookInstaller.isInstalled()
        case .cursor:      return CursorHookInstaller.isInstalled()
        case .opencode:    return OpencodeHookInstaller.isInstalled()
        }
    }

    static func installIfNeeded(for provider: SessionProvider) {
        switch provider {
        case .antigravity: installAntigravity()
        case .copilot:     installCopilot()
        case .pi:          installPi()
        case .gemini:      installGemini()
        case .windsurf:    installWindsurf()
        case .droid:       installDroid()
        case .claude:      HookInstaller.installIfNeeded()
        case .codex:       CodexHookInstaller.installIfNeeded()
        case .cursor:      CursorHookInstaller.installIfNeeded()
        case .opencode:    OpencodeHookInstaller.installIfNeeded()
        }
    }

    static func uninstall(for provider: SessionProvider) {
        switch provider {
        case .antigravity: uninstallAntigravity()
        case .copilot:     uninstallCopilot()
        case .pi:          uninstallPi()
        case .gemini:      uninstallGemini()
        case .windsurf:    uninstallWindsurf()
        case .droid:       uninstallDroid()
        case .claude:      HookInstaller.uninstall()
        case .codex:       CodexHookInstaller.uninstall()
        case .cursor:      CursorHookInstaller.uninstall()
        case .opencode:    OpencodeHookInstaller.uninstall()
        }
    }

    // MARK: - 1. Google Antigravity (~/.gemini/config/hooks.json)

    private static var antigravityHooksJSON: URL {
        AgentPathsResolver.directory(for: .antigravity).appendingPathComponent("hooks.json")
    }

    private static var antigravityScriptURL: URL {
        AgentPathsResolver.hooksDirectory(for: .antigravity).appendingPathComponent("lumora-antigravity-hook.py")
    }

    private static func isAntigravityInstalled() -> Bool {
        guard FileManager.default.fileExists(atPath: antigravityScriptURL.path),
              let json = readJSONObject(antigravityHooksJSON),
              json["lumora"] is [String: Any] else {
            return false
        }
        return true
    }

    private static func installAntigravity() {
        guard AgentPathsResolver.isInstalled(.antigravity) else { return }
        writeExecutableScript(antigravityHookPython, to: antigravityScriptURL)

        var root = readJSONObject(antigravityHooksJSON) ?? [:]
        let scriptPath = antigravityScriptURL.path

        func flatHandler(_ event: String) -> [[String: Any]] {
            [[
                "type": "command",
                "command": "python3 '\(scriptPath)' \(event)",
                "timeout": 5
            ]]
        }

        func toolGroup(_ event: String) -> [[String: Any]] {
            [[
                "matcher": "*",
                "hooks": flatHandler(event)
            ]]
        }

        root["lumora"] = [
            "SessionStart": flatHandler("SessionStart"),
            "PreInvocation": flatHandler("PreInvocation"),
            "PostInvocation": flatHandler("PostInvocation"),
            "PreToolUse": toolGroup("PreToolUse"),
            "PostToolUse": toolGroup("PostToolUse"),
            "Stop": flatHandler("Stop")
        ] as [String: Any]

        writeJSONObject(root, to: antigravityHooksJSON)
    }

    private static func uninstallAntigravity() {
        if var root = readJSONObject(antigravityHooksJSON) {
            root.removeValue(forKey: "lumora")
            writeJSONObject(root, to: antigravityHooksJSON)
        }
        try? FileManager.default.removeItem(at: antigravityScriptURL)
    }

    // MARK: - 2. GitHub Copilot CLI (~/.copilot/hooks/lumora-hooks.json)

    private static var copilotConfigURL: URL {
        AgentPathsResolver.hooksDirectory(for: .copilot).appendingPathComponent("lumora-hooks.json")
    }

    private static var copilotScriptURL: URL {
        AgentPathsResolver.hooksDirectory(for: .copilot).appendingPathComponent("lumora-copilot-hook.py")
    }

    private static func isCopilotInstalled() -> Bool {
        FileManager.default.fileExists(atPath: copilotConfigURL.path) &&
        FileManager.default.fileExists(atPath: copilotScriptURL.path)
    }

    private static func installCopilot() {
        guard AgentPathsResolver.isInstalled(.copilot) else { return }
        writeExecutableScript(copilotHookPython, to: copilotScriptURL)

        let scriptPath = copilotScriptURL.path
        func entry(_ event: String) -> [[String: Any]] {
            [[
                "type": "command",
                "bash": "python3 '\(scriptPath)' \(event)"
            ]]
        }

        let payload: [String: Any] = [
            "version": 1,
            "hooks": [
                "sessionStart": entry("sessionStart"),
                "userPromptSubmitted": entry("userPromptSubmitted"),
                "preToolUse": entry("preToolUse"),
                "postToolUse": entry("postToolUse"),
                "sessionEnd": entry("sessionEnd")
            ]
        ]
        writeJSONObject(payload, to: copilotConfigURL)
    }

    private static func uninstallCopilot() {
        try? FileManager.default.removeItem(at: copilotConfigURL)
        try? FileManager.default.removeItem(at: copilotScriptURL)
    }

    // MARK: - 3. Pi Coding Agent (~/.pi/agent/extensions/lumora-agent-status.ts)

    private static var piExtensionURL: URL {
        AgentPathsResolver.hooksDirectory(for: .pi).appendingPathComponent("lumora-agent-status.ts")
    }

    private static func isPiInstalled() -> Bool {
        FileManager.default.fileExists(atPath: piExtensionURL.path)
    }

    private static func installPi() {
        guard AgentPathsResolver.isInstalled(.pi) else { return }
        let dir = piExtensionURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? piExtensionTS.write(to: piExtensionURL, atomically: true, encoding: .utf8)
    }

    private static func uninstallPi() {
        try? FileManager.default.removeItem(at: piExtensionURL)
    }

    // MARK: - 4. Gemini CLI (~/.gemini/settings.json)

    private static var geminiSettingsURL: URL {
        AgentPathsResolver.directory(for: .gemini).appendingPathComponent("settings.json")
    }

    private static var geminiScriptURL: URL {
        AgentPathsResolver.hooksDirectory(for: .gemini).appendingPathComponent("lumora-gemini-hook.py")
    }

    private static func isGeminiInstalled() -> Bool {
        guard FileManager.default.fileExists(atPath: geminiScriptURL.path),
              let root = readJSONObject(geminiSettingsURL),
              let hooks = root["hooks"] as? [String: Any] else {
            return false
        }
        return containsLumoraHook(in: hooks, marker: "lumora-gemini-hook.py")
    }

    private static func installGemini() {
        guard AgentPathsResolver.isInstalled(.gemini) else { return }
        writeExecutableScript(geminiHookPython, to: geminiScriptURL)

        var root = readJSONObject(geminiSettingsURL) ?? [:]
        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        let scriptPath = geminiScriptURL.path

        let events = ["SessionStart", "BeforeAgent", "BeforeTool", "AfterTool", "AfterAgent", "Notification", "PreCompress", "SessionEnd"]
        for event in events {
            let group: [String: Any] = [
                "matcher": "*",
                "hooks": [[
                    "name": "lumora-status",
                    "type": "command",
                    "command": "python3 '\(scriptPath)' \(event)",
                    "timeout": 5000
                ]]
            ]
            hooks[event] = upsertHookArray(hooks[event], marker: "lumora-gemini-hook.py", entry: group)
        }
        root["hooks"] = hooks
        writeJSONObject(root, to: geminiSettingsURL)
    }

    private static func uninstallGemini() {
        if var root = readJSONObject(geminiSettingsURL), var hooks = root["hooks"] as? [String: Any] {
            hooks = removeLumoraHooks(from: hooks, marker: "lumora-gemini-hook.py")
            root["hooks"] = hooks
            writeJSONObject(root, to: geminiSettingsURL)
        }
        try? FileManager.default.removeItem(at: geminiScriptURL)
    }

    // MARK: - 5. Windsurf Cascade (~/.codeium/windsurf/hooks.json)

    private static var windsurfHooksJSON: URL {
        AgentPathsResolver.directory(for: .windsurf).appendingPathComponent("hooks.json")
    }

    private static var windsurfScriptURL: URL {
        AgentPathsResolver.hooksDirectory(for: .windsurf).appendingPathComponent("lumora-windsurf-hook.py")
    }

    private static func isWindsurfInstalled() -> Bool {
        guard FileManager.default.fileExists(atPath: windsurfScriptURL.path),
              let root = readJSONObject(windsurfHooksJSON),
              let hooks = root["hooks"] as? [String: Any] else {
            return false
        }
        return containsLumoraHook(in: hooks, marker: "lumora-windsurf-hook.py")
    }

    private static func installWindsurf() {
        guard AgentPathsResolver.isInstalled(.windsurf) else { return }
        writeExecutableScript(windsurfHookPython, to: windsurfScriptURL)

        var root = readJSONObject(windsurfHooksJSON) ?? [:]
        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        let scriptPath = windsurfScriptURL.path

        let events = [
            "pre_run_command", "post_run_command",
            "pre_write_code", "post_write_code",
            "pre_read_code", "post_read_code",
            "pre_mcp_tool_use", "post_mcp_tool_use",
            "post_cascade_response"
        ]
        for event in events {
            let entry: [String: Any] = [
                "name": "lumora_\(event)",
                "command": "python3 '\(scriptPath)' \(event)",
                "enabled": true
            ]
            hooks[event] = upsertHookArray(hooks[event], marker: "lumora-windsurf-hook.py", entry: entry)
        }
        root["hooks"] = hooks
        writeJSONObject(root, to: windsurfHooksJSON)
    }

    private static func uninstallWindsurf() {
        if var root = readJSONObject(windsurfHooksJSON), var hooks = root["hooks"] as? [String: Any] {
            hooks = removeLumoraHooks(from: hooks, marker: "lumora-windsurf-hook.py")
            root["hooks"] = hooks
            writeJSONObject(root, to: windsurfHooksJSON)
        }
        try? FileManager.default.removeItem(at: windsurfScriptURL)
    }

    // MARK: - 6. Factory Droid (~/.factory/settings.json)

    private static var droidSettingsURL: URL {
        AgentPathsResolver.directory(for: .droid).appendingPathComponent("settings.json")
    }

    private static var droidScriptURL: URL {
        AgentPathsResolver.hooksDirectory(for: .droid).appendingPathComponent("lumora-droid-hook.py")
    }

    private static func isDroidInstalled() -> Bool {
        guard FileManager.default.fileExists(atPath: droidScriptURL.path),
              let root = readJSONObject(droidSettingsURL),
              let hooks = root["hooks"] as? [String: Any] else {
            return false
        }
        return containsLumoraHook(in: hooks, marker: "lumora-droid-hook.py")
    }

    private static func installDroid() {
        guard AgentPathsResolver.isInstalled(.droid) else { return }
        writeExecutableScript(droidHookPython, to: droidScriptURL)

        var root = readJSONObject(droidSettingsURL) ?? [:]
        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        let scriptPath = droidScriptURL.path

        let matchedEvents = ["PreToolUse", "PostToolUse"]
        for event in matchedEvents {
            let entry: [String: Any] = [
                "matcher": "*",
                "hooks": [[
                    "type": "command",
                    "command": "python3 '\(scriptPath)' \(event)"
                ]]
            ]
            hooks[event] = upsertHookArray(hooks[event], marker: "lumora-droid-hook.py", entry: entry)
        }

        let plainEvents = ["SessionStart", "UserPromptSubmit", "Stop", "Notification", "SessionEnd"]
        for event in plainEvents {
            let entry: [String: Any] = [
                "hooks": [[
                    "type": "command",
                    "command": "python3 '\(scriptPath)' \(event)"
                ]]
            ]
            hooks[event] = upsertHookArray(hooks[event], marker: "lumora-droid-hook.py", entry: entry)
        }

        root["hooks"] = hooks
        writeJSONObject(root, to: droidSettingsURL)
    }

    private static func uninstallDroid() {
        if var root = readJSONObject(droidSettingsURL), var hooks = root["hooks"] as? [String: Any] {
            hooks = removeLumoraHooks(from: hooks, marker: "lumora-droid-hook.py")
            root["hooks"] = hooks
            writeJSONObject(root, to: droidSettingsURL)
        }
        try? FileManager.default.removeItem(at: droidScriptURL)
    }

    // MARK: - JSON & File Helpers

    private static func writeExecutableScript(_ contents: String, to url: URL) {
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? contents.write(to: url, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    private static func readJSONObject(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }

    private static func writeJSONObject(_ object: [String: Any], to url: URL) {
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) else {
            return
        }
        try? data.write(to: url, options: .atomic)
    }

    private static func jsonString(_ value: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value),
              let str = String(data: data, encoding: .utf8) else { return "" }
        return str
    }

    private static func containsLumoraHook(in hooks: [String: Any], marker: String) -> Bool {
        for (_, val) in hooks {
            if let arr = val as? [Any], arr.contains(where: { jsonString($0).contains(marker) }) {
                return true
            }
        }
        return false
    }

    private static func upsertHookArray(_ existing: Any?, marker: String, entry: [String: Any]) -> [Any] {
        var list = (existing as? [Any]) ?? []
        list.removeAll { jsonString($0).contains(marker) }
        list.append(entry)
        return list
    }

    private static func removeLumoraHooks(from hooks: [String: Any], marker: String) -> [String: Any] {
        var result = hooks
        for (key, val) in hooks {
            if var arr = val as? [Any] {
                arr.removeAll { jsonString($0).contains(marker) }
                if arr.isEmpty {
                    result.removeValue(forKey: key)
                } else {
                    result[key] = arr
                }
            }
        }
        return result
    }

    // MARK: - Embedded Hook Scripts

    private static let antigravityHookPython = #"""
#!/usr/bin/env python3
"""Lumora live status bridge for Google Antigravity (~/.gemini/config/hooks.json)."""
import json, os, socket, sys

SOCK = "/tmp/lumora.sock"

def send(payload):
    try:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(0.35)
        s.connect(SOCK)
        s.sendall(json.dumps(payload).encode("utf-8"))
        s.close()
    except Exception:
        pass

def main():
    cli_event = sys.argv[1] if len(sys.argv) > 1 else ""
    raw = ""
    try:
        raw = sys.stdin.read()
    except Exception:
        pass

    data = {}
    if raw.strip():
        try:
            data = json.loads(raw)
        except Exception:
            pass

    event = data.get("hookEventName") or cli_event or "PreInvocation"
    conv_id = str(data.get("conversationId") or "antigravity-default")
    ws = data.get("workspacePaths") or []
    cwd = data.get("cwd") or (ws[0] if isinstance(ws, list) and ws else os.path.expanduser("~"))
    last_input = (data.get("lastUserInput") or "").strip()
    tool_call = data.get("toolCall") if isinstance(data.get("toolCall"), dict) else {}
    tool_name = tool_call.get("name")
    tool_id = tool_call.get("id")

    status_map = {
        "SessionStart": "idle",
        "PreInvocation": "processing",
        "PreToolUse": "running_tool",
        "PostToolUse": "processing",
        "PostInvocation": "processing",
        "Stop": "waiting_for_input",
    }
    status = status_map.get(event, "processing")

    msg = None
    if tool_name and event == "PreToolUse":
        msg = f"Running {tool_name}"
    elif last_input:
        msg = last_input[:160]

    send({
        "provider": "antigravity",
        "session_id": f"agy:{conv_id}",
        "cwd": str(cwd),
        "event": event,
        "status": status,
        "tool": tool_name,
        "tool_use_id": tool_id,
        "message": msg,
    })

    # Strict protojson stdout contract so Antigravity never logs or blocks
    if event == "PreToolUse":
        print('{"decision":"allow"}')
    elif event == "Stop":
        print('{"decision":""}')
    else:
        print('{}')

if __name__ == "__main__":
    main()
"""#

    private static let copilotHookPython = #"""
#!/usr/bin/env python3
"""Lumora live status bridge for GitHub Copilot CLI (~/.copilot/hooks/lumora-hooks.json)."""
import json, os, socket, sys

SOCK = "/tmp/lumora.sock"

def send(payload):
    try:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(0.35)
        s.connect(SOCK)
        s.sendall(json.dumps(payload).encode("utf-8"))
        s.close()
    except Exception:
        pass

def main():
    event = sys.argv[1] if len(sys.argv) > 1 else "preToolUse"
    data = {}
    try:
        raw = sys.stdin.read()
        if raw.strip():
            data = json.loads(raw)
    except Exception:
        pass

    sid = str(data.get("sessionId") or data.get("session_id") or data.get("conversationId") or "copilot-main")
    cwd = str(data.get("cwd") or data.get("workspace") or os.getcwd())
    tool = data.get("toolName") or data.get("tool_name") or (data.get("tool") if isinstance(data.get("tool"), str) else None)
    prompt = data.get("prompt") or data.get("userPrompt")

    status_map = {
        "sessionStart": "idle",
        "userPromptSubmitted": "processing",
        "preToolUse": "running_tool",
        "postToolUse": "processing",
        "sessionEnd": "ended",
    }
    status = status_map.get(event, "processing")
    msg = (str(prompt).strip()[:160] if prompt else (f"Running {tool}" if tool and event == "preToolUse" else None))

    send({
        "provider": "copilot",
        "session_id": f"copilot:{sid}",
        "cwd": cwd,
        "event": "SessionEnd" if event == "sessionEnd" else event,
        "status": status,
        "tool": tool,
        "message": msg,
    })

if __name__ == "__main__":
    main()
"""#

    private static let piExtensionTS = #"""
// @lumora-managed-pi-extension
// Lightweight non-blocking status bridge from Pi Coding Agent to /tmp/lumora.sock.
import * as net from 'node:net'

const SOCK = '/tmp/lumora.sock'

function emit(payload: Record<string, unknown>): void {
  try {
    const client = net.createConnection(SOCK)
    client.setTimeout(350)
    client.on('connect', () => {
      try {
        client.end(JSON.stringify(payload))
      } catch {}
    })
    client.on('error', () => {})
    client.on('timeout', () => { try { client.destroy() } catch {} })
    if (typeof client.unref === 'function') client.unref()
  } catch {}
}

export default function (pi: any) {
  const getSid = (ctx?: any) => {
    const name = typeof pi?.getSessionName === 'function' ? pi.getSessionName() : ''
    const id = ctx?.sessionId || ctx?.session?.id || name || String(process.pid)
    return `pi:${id}`
  }

  const sendState = (event: string, status: string, extra: Record<string, unknown> = {}, ctx?: any) => {
    emit({
      provider: 'pi',
      session_id: getSid(ctx),
      cwd: process.cwd(),
      pid: process.pid,
      event,
      status,
      ...extra,
    })
  }

  pi.on('session_start', (_e: any, ctx: any) => sendState('SessionStart', 'idle', {}, ctx))
  pi.on('agent_start', (_e: any, ctx: any) => sendState('UserPromptSubmit', 'processing', {}, ctx))
  pi.on('tool_call', (e: any, ctx: any) => {
    const tool = e?.toolName || e?.name || e?.tool?.name || 'Tool'
    sendState('PreToolUse', 'running_tool', { tool, message: `Running ${tool}` }, ctx)
  })
  pi.on('tool_result', (_e: any, ctx: any) => sendState('PostToolUse', 'processing', {}, ctx))
  pi.on('agent_end', (_e: any, ctx: any) => sendState('Stop', 'waiting_for_input', {}, ctx))
  pi.on('session_shutdown', (_e: any, ctx: any) => sendState('SessionEnd', 'ended', {}, ctx))
}
"""#

    private static let geminiHookPython = #"""
#!/usr/bin/env python3
"""Lumora live status bridge for Google Gemini CLI (~/.gemini/settings.json)."""
import json, os, socket, sys

SOCK = "/tmp/lumora.sock"

def send(payload):
    try:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(0.35)
        s.connect(SOCK)
        s.sendall(json.dumps(payload).encode("utf-8"))
        s.close()
    except Exception:
        pass

def main():
    cli_event = sys.argv[1] if len(sys.argv) > 1 else ""
    data = {}
    try:
        raw = sys.stdin.read()
        if raw.strip():
            data = json.loads(raw)
    except Exception:
        pass

    event = data.get("hook_event_name") or cli_event or "BeforeAgent"
    sid = str(data.get("session_id") or "gemini-main")
    cwd = str(data.get("cwd") or os.getcwd())
    tool = data.get("tool_name") or data.get("tool")
    prompt = data.get("prompt") or data.get("message")

    status_map = {
        "SessionStart": "idle",
        "BeforeAgent": "processing",
        "BeforeTool": "running_tool",
        "AfterTool": "processing",
        "PreCompress": "compacting",
        "AfterAgent": "waiting_for_input",
        "Notification": "waiting_for_input",
        "SessionEnd": "ended",
    }
    status = status_map.get(event, "processing")
    msg = (str(prompt).strip()[:160] if prompt else (f"Running {tool}" if tool and event == "BeforeTool" else None))

    send({
        "provider": "gemini",
        "session_id": f"gemini:{sid}",
        "cwd": cwd,
        "event": "PreCompact" if event == "PreCompress" else event,
        "status": status,
        "tool": tool,
        "message": msg,
    })
    print("{}")

if __name__ == "__main__":
    main()
"""#

    private static let windsurfHookPython = #"""
#!/usr/bin/env python3
"""Lumora live status bridge for Windsurf Cascade (~/.codeium/windsurf/hooks.json)."""
import json, os, socket, sys

SOCK = "/tmp/lumora.sock"

def send(payload):
    try:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(0.35)
        s.connect(SOCK)
        s.sendall(json.dumps(payload).encode("utf-8"))
        s.close()
    except Exception:
        pass

def main():
    event = sys.argv[1] if len(sys.argv) > 1 else "pre_run_command"
    data = {}
    try:
        raw = sys.stdin.read()
        if raw.strip():
            data = json.loads(raw)
    except Exception:
        pass

    traj = str(data.get("trajectory_id") or data.get("execution_id") or "windsurf-main")
    tool_info = data.get("tool_info") if isinstance(data.get("tool_info"), dict) else {}
    cwd = str(tool_info.get("cwd") or data.get("workspace_path") or os.getcwd())
    tool_label = {
        "pre_run_command": "Bash",
        "pre_write_code": "Edit",
        "pre_read_code": "Read",
        "pre_mcp_tool_use": tool_info.get("mcp_tool_name") or "MCP",
    }.get(event)

    status = "waiting_for_input" if event == "post_cascade_response" else ("running_tool" if event.startswith("pre_") else "processing")
    msg = None
    if event == "pre_run_command" and tool_info.get("command_line"):
        msg = str(tool_info.get("command_line"))[:140]
    elif event == "post_cascade_response" and tool_info.get("response"):
        msg = str(tool_info.get("response")).strip().splitlines()[0][:140]

    send({
        "provider": "windsurf",
        "session_id": f"windsurf:{traj}",
        "cwd": cwd,
        "event": event,
        "status": status,
        "tool": tool_label,
        "message": msg,
    })

if __name__ == "__main__":
    main()
"""#

    private static let droidHookPython = #"""
#!/usr/bin/env python3
"""Lumora live status bridge for Factory Droid (~/.factory/settings.json)."""
import json, os, socket, sys

SOCK = "/tmp/lumora.sock"

def send(payload):
    try:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(0.35)
        s.connect(SOCK)
        s.sendall(json.dumps(payload).encode("utf-8"))
        s.close()
    except Exception:
        pass

def main():
    cli_event = sys.argv[1] if len(sys.argv) > 1 else ""
    data = {}
    try:
        raw = sys.stdin.read()
        if raw.strip():
            data = json.loads(raw)
    except Exception:
        pass

    event = data.get("hook_event_name") or cli_event or "PreToolUse"
    sid = str(data.get("session_id") or "droid-main")
    cwd = str(data.get("cwd") or os.getcwd())
    tool = data.get("tool_name")
    prompt = data.get("prompt") or data.get("message")

    status_map = {
        "SessionStart": "idle",
        "UserPromptSubmit": "processing",
        "PreToolUse": "running_tool",
        "PostToolUse": "processing",
        "Stop": "waiting_for_input",
        "Notification": "waiting_for_input",
        "SessionEnd": "ended",
    }
    status = status_map.get(event, "processing")
    msg = (str(prompt).strip()[:160] if prompt else (f"Running {tool}" if tool and event == "PreToolUse" else None))

    send({
        "provider": "droid",
        "session_id": f"droid:{sid}",
        "cwd": cwd,
        "event": event,
        "status": status,
        "tool": tool,
        "message": msg,
    })

if __name__ == "__main__":
    main()
"""#
}
