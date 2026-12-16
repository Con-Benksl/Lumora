//
//  CodexSessionWatcher.swift
//  Lumora
//
//  Zero-hook, incremental byte-offset tailer for Codex Desktop & CLI sessions
//  (~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl). Works immediately without
//  requiring manual per-hook trust approval in Codex Desktop.
//

import Foundation

nonisolated final class CodexSessionWatcher: @unchecked Sendable {
    static let shared = CodexSessionWatcher()

    private struct TrackedFile {
        var sessionId: String
        var cwd: String
        var offset: UInt64
        var lastModified: Date
        var hasUserPrompt: Bool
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
        let cutoff = now.addingTimeInterval(-900) // Active within last 15 minutes
        let dirs = recentDateDirectories(under: sessionsRoot, now: now)

        for dir in dirs {
            guard let items = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for url in items where url.pathExtension == "jsonl" && url.lastPathComponent.hasPrefix("rollout-") {
                guard let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                      let mtime = vals.contentModificationDate, mtime >= cutoff,
                      let sizeInt = vals.fileSize, sizeInt > 0 else { continue }
                let size = UInt64(sizeInt)
                let key = url.path

                if let existing = tracked[key], existing.offset == size {
                    continue
                }
                consumeDelta(url: url, key: key, fileSize: size, mtime: mtime)
            }
        }

        // Drop stale entries from memory after 1 hour of inactivity
        let staleCutoff = now.addingTimeInterval(-3600)
        tracked = tracked.filter { $0.value.lastModified >= staleCutoff }
    }

    private func recentDateDirectories(under root: URL, now: Date) -> [URL] {
        let cal = Calendar.current
        let dates = [now, cal.date(byAdding: .day, value: -1, to: now)].compactMap { $0 }
        let fm = FileManager.default
        return dates.compactMap { date -> URL? in
            let c = cal.dateComponents([.year, .month, .day], from: date)
            guard let y = c.year, let m = c.month, let d = c.day else { return nil }
            let url = root
                .appendingPathComponent(String(format: "%04d", y))
                .appendingPathComponent(String(format: "%02d", m))
                .appendingPathComponent(String(format: "%02d", d))
            return fm.fileExists(atPath: url.path) ? url : nil
        }
    }

    private func consumeDelta(url: URL, key: String, fileSize: UInt64, mtime: Date) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }

        var state = tracked[key] ?? TrackedFile(
            sessionId: fallbackSessionId(from: url),
            cwd: NSHomeDirectory(),
            offset: 0,
            lastModified: mtime,
            hasUserPrompt: false,
            lastPhase: "idle"
        )

        let isInitialCatchup = state.offset == 0
        if state.offset > fileSize { state.offset = 0 }
        do { try handle.seek(toOffset: state.offset) } catch { return }
        guard let data = try? handle.readToEnd(), !data.isEmpty else { return }
        state.offset += UInt64(data.count)
        state.lastModified = mtime

        guard let text = String(data: data, encoding: .utf8) else {
            tracked[key] = state
            return
        }

        var promptEvent: HookEvent?
        var latestEvent: HookEvent?

        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let lineData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let type = obj["type"] as? String else { continue }
            let payload = obj["payload"] as? [String: Any] ?? [:]
            let pType = payload["type"] as? String ?? ""

            switch type {
            case "session_meta":
                if let sid = (payload["session_id"] as? String) ?? (payload["id"] as? String), !sid.isEmpty {
                    state.sessionId = sid
                }
                if let cwd = payload["cwd"] as? String, !cwd.isEmpty {
                    state.cwd = cwd
                }

            case "event_msg":
                switch pType {
                case "task_started":
                    state.lastPhase = "processing"
                    latestEvent = makeEvent(state, event: "PreToolUse", status: "processing", tool: nil, message: nil)
                case "task_complete", "turn_aborted":
                    state.lastPhase = "waiting_for_input"
                    latestEvent = makeEvent(state, event: "Stop", status: "waiting_for_input", tool: nil, message: nil)
                default:
                    break
                }

            case "response_item":
                if pType == "message", let role = payload["role"] as? String {
                    let msgText = extractMessageText(from: payload["content"])
                    if role == "user", let msgText, !isSystemInstruction(msgText) {
                        state.hasUserPrompt = true
                        state.lastPhase = "processing"
                        let ev = makeEvent(state, event: "UserPromptSubmit", status: "processing", tool: nil, message: msgText)
                        if promptEvent == nil { promptEvent = ev }
                        latestEvent = ev
                    } else if role == "assistant", let msgText, !msgText.isEmpty {
                        latestEvent = makeEvent(state, event: "PostToolUse", status: state.lastPhase, tool: nil, message: msgText)
                    }
                } else if pType == "custom_tool_call" || pType == "function_call" {
                    let tool = (payload["name"] as? String) ?? "Tool"
                    state.lastPhase = "running_tool"
                    latestEvent = makeEvent(state, event: "PreToolUse", status: "running_tool", tool: tool, message: "Running \(tool)")
                }

            default:
                break
            }
        }

        tracked[key] = state
        if let promptEvent {
            // If catching up on an already-finished session, seed the prompt with idle status
            // so the subsequent Stop event doesn't trigger a stale completion chime.
            let seed = (isInitialCatchup && state.lastPhase == "waiting_for_input")
                ? makeEvent(state, event: "UserPromptSubmit", status: "idle", tool: nil, message: promptEvent.message)
                : promptEvent
            onEvent?(.hook(seed))
        }
        if let latestEvent, latestEvent.event != "UserPromptSubmit" || promptEvent == nil {
            onEvent?(.hook(latestEvent))
        }
    }

    private func makeEvent(_ state: TrackedFile, event: String, status: String, tool: String?, message: String?) -> HookEvent {
        HookEvent(
            provider: "codex",
            sessionId: "codex:\(state.sessionId)",
            cwd: state.cwd,
            event: event,
            status: status,
            pid: nil,
            tty: nil,
            tool: tool,
            toolInput: nil,
            toolUseId: nil,
            notificationType: nil,
            message: message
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
        text.hasPrefix("# AGENTS.md")
            || text.hasPrefix("<INSTRUCTIONS>")
            || text.hasPrefix("<environment_context>")
            || text.hasPrefix("<permissions")
            || text.hasPrefix("<turn_aborted>")
    }

    private func fallbackSessionId(from url: URL) -> String {
        url.deletingPathExtension().lastPathComponent
    }
}
