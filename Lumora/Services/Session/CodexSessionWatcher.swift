//
//  CodexSessionWatcher.swift
//  Lumora
//
//  Zero-hook, newline-safe incremental byte-offset tailer for Codex Desktop & CLI
//  sessions (~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl).
//

import Foundation

nonisolated final class CodexSessionWatcher: @unchecked Sendable {
    static let shared = CodexSessionWatcher()

    private struct TrackedFile {
        let url: URL
        var sessionId: String
        var cwd: String
        var offset: UInt64
        var lastModified: Date
        var lastPhase: String
    }

    private let queue = DispatchQueue(label: "com.conbenksl.lumora.codex-watcher", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var tracked: [String: TrackedFile] = [:]
    private var onEvent: (@Sendable (SessionEvent) -> Void)?

    private init() {}

    func start(onEvent: @escaping @Sendable (SessionEvent) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            self.onEvent = onEvent
            guard self.timer == nil else { return }
            let t = DispatchSource.makeTimerSource(queue: self.queue)
            t.schedule(deadline: .now() + 0.4, repeating: .seconds(2), leeway: .milliseconds(400))
            t.setEventHandler { [weak self] in self?.poll() }
            t.resume()
            self.timer = t
        }
    }

    func stop() {
        queue.async { [weak self] in
            self?.timer?.cancel()
            self?.timer = nil
            self?.tracked.removeAll()
        }
    }

    private func poll() {
        guard AppSettings.codexHooksEnabled else { return }
        let fm = FileManager.default
        let sessionsRoot = fm.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions")
        guard fm.fileExists(atPath: sessionsRoot.path) else { return }

        let now = Date()
        let cutoff = now.addingTimeInterval(-900)
        var candidateURLs: [String: URL] = [:]

        // Always keep polling already-tracked files even across midnight/multi-day sessions
        for (path, file) in tracked { candidateURLs[path] = file.url }

        for dir in recentDateDirectories(under: sessionsRoot, now: now) {
            guard let items = try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey], options: [.skipsHiddenFiles]
            ) else { continue }
            for url in items where url.pathExtension == "jsonl" && url.lastPathComponent.hasPrefix("rollout-") {
                candidateURLs[url.path] = url
            }
        }

        for (key, url) in candidateURLs {
            guard let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                  let mtime = vals.contentModificationDate,
                  let sizeInt = vals.fileSize, sizeInt > 0 else { continue }
            if tracked[key] == nil && mtime < cutoff { continue }
            let size = UInt64(sizeInt)
            if let existing = tracked[key], existing.offset == size { continue }
            consumeDelta(url: url, key: key, fileSize: size, mtime: mtime)
        }

        let staleCutoff = now.addingTimeInterval(-3600)
        tracked = tracked.filter { $0.value.lastModified >= staleCutoff }
    }

    private func recentDateDirectories(under root: URL, now: Date) -> [URL] {
        let cal = Calendar.current
        let fm = FileManager.default
        return (0..<3).compactMap { offset -> URL? in
            guard let date = cal.date(byAdding: .day, value: -offset, to: now) else { return nil }
            let c = cal.dateComponents([.year, .month, .day], from: date)
            guard let y = c.year, let m = c.month, let d = c.day else { return nil }
            let url = root.appendingPathComponent(String(format: "%04d/%02d/%02d", y, m, d))
            return fm.fileExists(atPath: url.path) ? url : nil
        }
    }

    private func consumeDelta(url: URL, key: String, fileSize: UInt64, mtime: Date) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }

        var state = tracked[key] ?? TrackedFile(
            url: url,
            sessionId: url.deletingPathExtension().lastPathComponent,
            cwd: NSHomeDirectory(),
            offset: 0,
            lastModified: mtime,
            lastPhase: "idle"
        )

        let isInitialCatchup = state.offset == 0
        if state.offset > fileSize { state.offset = 0 }
        do { try handle.seek(toOffset: state.offset) } catch { return }
        guard let rawData = try? handle.readToEnd(), !rawData.isEmpty else { return }

        // Only advance byte offset through the LAST complete newline so partial lines are never dropped.
        let newline = UInt8(ascii: "\n")
        guard let lastNewline = rawData.lastIndex(of: newline) else { return }
        let completeLength = lastNewline + 1
        let completeSlice = rawData.prefix(completeLength)
        state.offset += UInt64(completeLength)
        state.lastModified = mtime

        guard let text = String(data: completeSlice, encoding: .utf8) else {
            tracked[key] = state
            return
        }

        var emitted: [HookEvent] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let lineData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let type = obj["type"] as? String else { continue }
            let payload = obj["payload"] as? [String: Any] ?? [:]
            let pType = payload["type"] as? String ?? ""

            switch type {
            case "session_meta":
                if let sid = (payload["session_id"] as? String) ?? (payload["id"] as? String), !sid.isEmpty { state.sessionId = sid }
                if let cwd = payload["cwd"] as? String, !cwd.isEmpty { state.cwd = cwd }

            case "event_msg":
                if pType == "task_started" {
                    state.lastPhase = "processing"
                    emitted.append(makeEvent(state, event: "PreToolUse", status: "processing", tool: nil, message: nil))
                } else if pType == "task_complete" || pType == "turn_aborted" {
                    let finalStatus = (pType == "turn_aborted") ? "idle" : "waiting_for_input"
                    state.lastPhase = finalStatus
                    emitted.append(makeEvent(state, event: "Stop", status: finalStatus, tool: nil, message: nil))
                }

            case "response_item":
                if pType == "message", let role = payload["role"] as? String, let msgText = extractMessageText(from: payload["content"]) {
                    if role == "user", !isSystemInstruction(msgText) {
                        state.lastPhase = "processing"
                        emitted.append(makeEvent(state, event: "UserPromptSubmit", status: "processing", tool: nil, message: msgText))
                    } else if role == "assistant" {
                        emitted.append(makeEvent(state, event: "PostToolUse", status: state.lastPhase, tool: nil, message: msgText))
                    }
                } else if pType == "custom_tool_call" || pType == "function_call" {
                    let tool = (payload["name"] as? String) ?? "Tool"
                    state.lastPhase = "running_tool"
                    emitted.append(makeEvent(state, event: "PreToolUse", status: "running_tool", tool: tool, message: "Running \(tool)"))
                }
            default:
                break
            }
        }

        tracked[key] = state
        guard !emitted.isEmpty else { return }

        if isInitialCatchup {
            // Avoid replaying an entire old transcript or ringing a stale completion chime on startup
            if let firstPrompt = emitted.first(where: { $0.event == "UserPromptSubmit" }) {
                onEvent?(.hook(makeEvent(state, event: "UserPromptSubmit", status: "idle", tool: nil, message: firstPrompt.message)))
            }
            if let last = emitted.last {
                onEvent?(.hook(last))
            }
        } else {
            // Emit ordered events (coalesce consecutive identical processing pings)
            for ev in emitted { onEvent?(.hook(ev)) }
        }
    }

    private func makeEvent(_ state: TrackedFile, event: String, status: String, tool: String?, message: String?) -> HookEvent {
        HookEvent(
            provider: "codex", sessionId: "codex:\(state.sessionId)", cwd: state.cwd,
            event: event, status: status, pid: nil, tty: nil, tool: tool,
            toolInput: nil, toolUseId: nil, notificationType: nil, message: message
        )
    }

    private func extractMessageText(from raw: Any?) -> String? {
        guard let blocks = raw as? [[String: Any]] else { return nil }
        for block in blocks {
            if let t = block["text"] as? String {
                let trimmed = t.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return String(trimmed.prefix(160)) }
            }
        }
        return nil
    }

    private func isSystemInstruction(_ text: String) -> Bool {
        text.hasPrefix("# AGENTS.md") || text.hasPrefix("<INSTRUCTIONS>")
            || text.hasPrefix("<environment_context>") || text.hasPrefix("<permissions")
            || text.hasPrefix("<turn_aborted>")
    }
}
