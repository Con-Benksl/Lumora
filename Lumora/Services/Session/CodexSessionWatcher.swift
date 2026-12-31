//
//  CodexSessionWatcher.swift
//  Lumora
//
//  Adaptive-backoff, newline-safe incremental byte-offset tailer for Codex Desktop & CLI.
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
    private var currentIntervalSeconds: Int = 0
    private var tracked: [String: TrackedFile] = [:]
    private var onEvent: (@Sendable (SessionEvent) -> Void)?

    private init() {}

    func start(onEvent: @escaping @Sendable (SessionEvent) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            self.onEvent = onEvent
            guard self.timer == nil else { return }
            let t = DispatchSource.makeTimerSource(queue: self.queue)
            t.setEventHandler { [weak self] in self?.poll() }
            self.timer = t
            self.scheduleTimer(intervalSeconds: 2, initialDelayMs: 400)
            t.resume()
        }
    }

    func stop() {
        queue.async { [weak self] in
            self?.timer?.cancel()
            self?.timer = nil
            self?.currentIntervalSeconds = 0
            self?.onEvent = nil
            self?.tracked.removeAll()
        }
    }

    private func scheduleTimer(intervalSeconds: Int, initialDelayMs: Int? = nil) {
        guard let timer, currentIntervalSeconds != intervalSeconds else { return }
        currentIntervalSeconds = intervalSeconds
        let deadline: DispatchTime = initialDelayMs.map { .now() + .milliseconds($0) } ?? (.now() + .seconds(intervalSeconds))
        timer.schedule(deadline: deadline, repeating: .seconds(intervalSeconds), leeway: .milliseconds(400))
    }

    private func poll() {
        guard AppSettings.codexHooksEnabled else {
            scheduleTimer(intervalSeconds: 15)
            return
        }
        let fm = FileManager.default
        let sessionsRoot = CodexPaths.defaultSessionsRoot
        guard fm.fileExists(atPath: sessionsRoot.path) else {
            scheduleTimer(intervalSeconds: 15)
            return
        }

        let now = Date()
        let cutoff = now.addingTimeInterval(-900)
        var candidateURLs: [String: URL] = [:]
        for (path, file) in tracked { candidateURLs[path] = file.url }

        for dir in CodexPaths.recentDateDirectories(under: sessionsRoot, days: 3, now: now) {
            guard let items = try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey], options: [.skipsHiddenFiles]
            ) else { continue }
            for url in items where url.pathExtension == "jsonl" && url.lastPathComponent.hasPrefix("rollout-") {
                candidateURLs[url.path] = url
            }
        }

        var hasActiveRecentFile = false
        for (key, url) in candidateURLs {
            guard let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                  let mtime = vals.contentModificationDate,
                  let sizeInt = vals.fileSize, sizeInt > 0 else { continue }
            if tracked[key] == nil && mtime < cutoff { continue }
            if now.timeIntervalSince(mtime) < 120 { hasActiveRecentFile = true }
            let size = UInt64(sizeInt)
            if let existing = tracked[key], existing.offset == size { continue }
            consumeDelta(url: url, key: key, fileSize: size, mtime: mtime)
        }

        let staleCutoff = now.addingTimeInterval(-3600)
        tracked = tracked.filter { $0.value.lastModified >= staleCutoff }

        // Adaptive backoff: 2s when Codex is actively writing, 12s when idle
        scheduleTimer(intervalSeconds: hasActiveRecentFile ? 2 : 12)
    }

    private func consumeDelta(url: URL, key: String, fileSize: UInt64, mtime: Date) {
        var state = tracked[key] ?? TrackedFile(
            url: url,
            sessionId: url.deletingPathExtension().lastPathComponent,
            cwd: PathFormatting.homeDirectoryPath,
            offset: 0,
            lastModified: mtime,
            lastPhase: "idle"
        )

        let isInitialCatchup = state.offset == 0
        if state.offset > fileSize { state.offset = 0 }

        var dataToScan: Data
        if isInitialCatchup && fileSize > 163_840 {
            // Fast initial catchup on multi-MB rollouts: read first 16 KB (session_meta) + last 128 KB
            var combined = Data()
            if let fh = try? FileHandle(forReadingFrom: url) {
                if let head = try? fh.read(upToCount: 16_384) { combined.append(head) }
                try? fh.close()
            }
            if let tail = JSONLByteScanner.readTailData(of: url, maxBytes: 131_072) {
                combined.append(0x0A)
                combined.append(tail)
            }
            dataToScan = combined
            state.offset = fileSize
        } else {
            guard let delta = JSONLByteScanner.readCompleteDelta(of: url, fromOffset: state.offset) else { return }
            dataToScan = delta.data
            state.offset = delta.newOffset
        }
        state.lastModified = mtime

        var emitted: [HookEvent] = []
        var latestCodexQuota: ProviderQuotaPayload?
        var sawTokenUpdate = false

        JSONLByteScanner.enumerateMatchingLines(in: dataToScan, needles: []) { lineData in
            guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let type = obj["type"] as? String else { return }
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
                } else if pType == "token_count" {
                    sawTokenUpdate = true
                    if let parsed = SubscriptionQuotaParser.parseCodexRateLimits(fromObject: obj, fallbackDate: mtime) {
                        latestCodexQuota = parsed
                    }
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
        if let quota = latestCodexQuota {
            Task { @MainActor in SubscriptionQuotaStore.shared.ingestLocalQuota(quota) }
        }
        if sawTokenUpdate {
            UsageAggregator.shared.invalidateSummaryCache()
            NotificationCenter.default.post(name: .lumoraUsageDidChange, object: SessionProvider.codex.rawValue)
        }
        guard !emitted.isEmpty else { return }

        if isInitialCatchup {
            let initialPrompt = emitted.first { $0.event == "UserPromptSubmit" }?.message
            onEvent?(.hook(makeEvent(
                state,
                event: "SessionStart",
                status: emitted.last?.status ?? "idle",
                tool: emitted.last?.tool,
                message: emitted.last?.message ?? initialPrompt
            )))
        } else {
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
        ["# AGENTS.md", "<INSTRUCTIONS>", "<environment_context>", "<permissions", "<turn_aborted>"]
            .contains { text.hasPrefix($0) }
    }
}
