//
//  SubscriptionQuotaStore.swift
//  Lumora
//
//  Unified subscription quota & local activity ledger for Lumora's 4 flagship tools:
//  Claude, GPT/Codex, Antigravity, and Cursor (plus custom /tmp/lumora.sock quota pushes).
//
//  Data sources (strictly on-demand, zero idle polling):
//  1. Local Codex rollout JSONL `rate_limits` (5h primary + 7d secondary + plan + reset time).
//  2. Local Lumora ActivityLedger recording prompt/tool/session counts across all 10 agents.
//  3. Local `/tmp/lumora.sock` `"type": "quota"` pushes (from scripts or external tools).
//  4. Opt-in (default OFF) Claude Code OAuth usage sync (cached >= 3 min to avoid 429).
//  5. Opt-in (default OFF) `codexbar usage --json` bridge when user has CodexBar installed.
//

import Combine
import Foundation
import Security

nonisolated struct QuotaWindowSnapshot: Codable, Equatable, Sendable {
    let label: String           // e.g. "5h", "7d", "Mo"
    let usedPercent: Double     // 0...100
    let resetsAt: Date?

    var clampedRatio: Double {
        min(1.0, max(0.0, usedPercent / 100.0))
    }

    func formattedReset(now: Date = Date(), isChinese: Bool) -> String? {
        guard let resetsAt else { return nil }
        let delta = resetsAt.timeIntervalSince(now)
        guard delta > 30 else { return isChinese ? "即将重置" : "Resets soon" }
        let totalMin = Int(delta / 60)
        let days = totalMin / (60 * 24)
        let hours = (totalMin % (60 * 24)) / 60
        let mins = totalMin % 60
        if days > 0 { return isChinese ? "\(days)天\(hours)时" : "\(days)d \(hours)h" }
        if hours > 0 { return isChinese ? "\(hours)时\(mins)分" : "\(hours)h \(mins)m" }
        return isChinese ? "\(mins)分" : "\(mins)m"
    }
}

nonisolated struct ProviderQuotaPayload: Codable, Equatable, Sendable {
    let provider: String
    let planLabel: String?
    let primary: QuotaWindowSnapshot?
    let secondary: QuotaWindowSnapshot?
    let subtitle: String?
    let updatedAt: Date?
}

nonisolated struct ProviderQuotaCardModel: Equatable, Identifiable, Sendable {
    let provider: SessionProvider
    var planLabel: String?
    var primaryWindow: QuotaWindowSnapshot?
    var secondaryWindow: QuotaWindowSnapshot?
    var todaySessions: Int
    var todayPrompts: Int
    var todayToolCalls: Int
    var todayTokens: Int
    var sourceTag: String       // "live" | "local" | "socket" | "activity"
    var updatedAt: Date?

    var id: String { provider.rawValue }
    var hasQuotaBars: Bool { primaryWindow != nil || secondaryWindow != nil }
}

// MARK: - Lightweight Persistent Local Activity Ledger (All 10 Agents)

nonisolated struct DailyProviderActivity: Codable, Equatable, Sendable {
    var dateKey: String         // YYYY-MM-DD
    var provider: String
    var sessionIds: [String]
    var promptCount: Int
    var toolCallCount: Int
    var projectCounts: [String: Int]?
}

nonisolated struct LedgerProjectActivity: Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let provider: SessionProvider
    let interactions: Int
}

nonisolated final class LocalActivityLedger: @unchecked Sendable {
    static let shared = LocalActivityLedger()

    private let lock = NSLock()
    private let storageURL: URL
    private var records: [DailyProviderActivity] = []
    private var loaded = false

    init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            self.storageURL = appSupport.appendingPathComponent("Lumora/activity-ledger.json")
        }
    }

    func record(provider: SessionProvider, sessionId: String, projectName: String = "", isPrompt: Bool, isToolCall: Bool, now: Date = Date()) {
        let key = Self.dayKey(for: now)
        let cleanProject = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock()
        ensureLoadedLocked()
        pruneOldLocked(now: now)

        if let idx = records.firstIndex(where: { $0.dateKey == key && $0.provider == provider.rawValue }) {
            if !records[idx].sessionIds.contains(sessionId) {
                records[idx].sessionIds.append(sessionId)
            }
            if isPrompt { records[idx].promptCount += 1 }
            if isToolCall { records[idx].toolCallCount += 1 }
            if !cleanProject.isEmpty && (isPrompt || isToolCall) {
                var pc = records[idx].projectCounts ?? [:]
                pc[cleanProject, default: 0] += 1
                records[idx].projectCounts = pc
            }
        } else {
            var pc: [String: Int] = [:]
            if !cleanProject.isEmpty { pc[cleanProject] = 1 }
            records.append(DailyProviderActivity(
                dateKey: key,
                provider: provider.rawValue,
                sessionIds: [sessionId],
                promptCount: isPrompt ? 1 : 0,
                toolCallCount: isToolCall ? 1 : 0,
                projectCounts: pc.isEmpty ? nil : pc
            ))
        }
        saveLocked()
        lock.unlock()
    }

    func summary(for provider: SessionProvider, period: UsagePeriod, now: Date = Date()) -> (sessions: Int, prompts: Int, tools: Int) {
        let allowedKeys = Self.allowedDayKeys(for: period, now: now)
        lock.lock()
        ensureLoadedLocked()
        var sIds = Set<String>()
        var prompts = 0
        var tools = 0
        for rec in records where rec.provider == provider.rawValue && allowedKeys.contains(rec.dateKey) {
            rec.sessionIds.forEach { sIds.insert($0) }
            prompts += rec.promptCount
            tools += rec.toolCallCount
        }
        lock.unlock()
        return (sIds.count, prompts, tools)
    }

    func totals(period: UsagePeriod, now: Date = Date()) -> (
        sessions: Int,
        prompts: Int,
        tools: Int,
        byProvider: [SessionProvider: (sessions: Int, prompts: Int, tools: Int)],
        topProjects: [LedgerProjectActivity]
    ) {
        let allowedKeys = Self.allowedDayKeys(for: period, now: now)
        lock.lock()
        ensureLoadedLocked()
        var map: [SessionProvider: (s: Set<String>, p: Int, t: Int)] = [:]
        var allSessions = Set<String>()
        var totalPrompts = 0
        var totalTools = 0

        struct ProjKey: Hashable { let name: String; let provider: SessionProvider }
        var projCounts: [ProjKey: Int] = [:]

        for rec in records where allowedKeys.contains(rec.dateKey) {
            guard let prov = SessionProvider(rawValue: rec.provider) else { continue }
            var cur = map[prov] ?? (Set<String>(), 0, 0)
            rec.sessionIds.forEach {
                cur.s.insert($0)
                allSessions.insert("\(prov.rawValue):\($0)")
            }
            cur.p += rec.promptCount
            cur.t += rec.toolCallCount
            totalPrompts += rec.promptCount
            totalTools += rec.toolCallCount
            map[prov] = cur

            if let pc = rec.projectCounts {
                for (name, cnt) in pc where !name.isEmpty && cnt > 0 {
                    projCounts[ProjKey(name: name, provider: prov), default: 0] += cnt
                }
            }
        }
        lock.unlock()

        var out: [SessionProvider: (sessions: Int, prompts: Int, tools: Int)] = [:]
        for (prov, v) in map {
            out[prov] = (v.s.count, v.p, v.t)
        }
        let projects = projCounts.map { key, cnt in
            LedgerProjectActivity(id: "\(key.provider.rawValue):\(key.name)", name: key.name, provider: key.provider, interactions: cnt)
        }.sorted { $0.interactions > $1.interactions }.prefix(3)

        return (allSessions.count, totalPrompts, totalTools, out, Array(projects))
    }

    private func ensureLoadedLocked() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([DailyProviderActivity].self, from: data) else { return }
        records = decoded
    }

    private func pruneOldLocked(now: Date) {
        let valid = Self.allowedDayKeys(for: .sevenDays, now: now)
        records = records.filter { valid.contains($0.dateKey) }
    }

    private func saveLocked() {
        let dir = storageURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(records) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }

    static func dayKey(for date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 2026, c.month ?? 1, c.day ?? 1)
    }

    private static func allowedDayKeys(for period: UsagePeriod, now: Date) -> Set<String> {
        let days = period == .today ? 1 : 7
        let cal = Calendar.current
        var keys = Set<String>()
        for offset in 0..<days {
            if let d = cal.date(byAdding: .day, value: -offset, to: now) {
                keys.insert(dayKey(for: d))
            }
        }
        return keys
    }
}

// MARK: - Codex Local Rate-Limit & Multi-Source Quota Parser

nonisolated enum SubscriptionQuotaParser {
    /// Extracts the latest server-reported Codex `rate_limits` snapshot from local rollout JSONL files.
    static func scanLatestCodexQuota(
        root: URL? = nil,
        now: Date = Date()
    ) -> ProviderQuotaPayload? {
        let fm = FileManager.default
        let sessionsRoot = root ?? fm.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions")
        guard fm.fileExists(atPath: sessionsRoot.path) else { return nil }

        let cal = Calendar.current
        var candidates: [(url: URL, mtime: Date)] = []

        for offset in 0..<14 {
            guard let date = cal.date(byAdding: .day, value: -offset, to: now) else { continue }
            let c = cal.dateComponents([.year, .month, .day], from: date)
            guard let y = c.year, let m = c.month, let d = c.day else { continue }
            let dir = sessionsRoot.appendingPathComponent(String(format: "%04d/%02d/%02d", y, m, d))
            guard fm.fileExists(atPath: dir.path),
                  let files = try? fm.contentsOfDirectory(
                    at: dir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]
                  ) else { continue }
            for file in files where file.pathExtension == "jsonl" && file.lastPathComponent.hasPrefix("rollout-") {
                let mtime = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                candidates.append((file, mtime))
            }
        }

        candidates.sort { $0.mtime > $1.mtime }
        for item in candidates.prefix(12) {
            if let parsed = parseCodexRateLimits(fromFile: item.url, fallbackDate: item.mtime, now: now) {
                return parsed
            }
        }
        return nil
    }

    static func parseCodexRateLimits(fromFile url: URL, fallbackDate: Date, now: Date = Date()) -> ProviderQuotaPayload? {
        guard let data = try? Data(contentsOf: url),
              let content = String(data: data, encoding: .utf8) else { return nil }
        return parseCodexRateLimits(fromJSONL: content, fallbackDate: fallbackDate, now: now)
    }

    static func parseCodexRateLimits(fromJSONL content: String, fallbackDate: Date, now: Date = Date()) -> ProviderQuotaPayload? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoFallback = ISO8601DateFormatter()

        // Walk lines in reverse to find the freshest `rate_limits` snapshot quickly
        let lines = content.split(separator: "\n", omittingEmptySubsequences: true)
        for line in lines.reversed() {
            guard line.contains("rate_limits"),
                  let lineData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else { continue }

            let payload = obj["payload"] as? [String: Any] ?? obj
            guard let rateLimits = payload["rate_limits"] as? [String: Any] else { continue }

            let planRaw = (rateLimits["plan_type"] as? String) ?? (rateLimits["planType"] as? String)
            let planLabel = planRaw.map { formatPlan($0) }

            let primary = parseCodexWindow(rateLimits["primary"] as? [String: Any], defaultLabel: "5h", now: now)
            let secondary = parseCodexWindow(rateLimits["secondary"] as? [String: Any], defaultLabel: "7d", now: now)
            guard primary != nil || secondary != nil else { continue }

            let ts = (obj["timestamp"] as? String).flatMap { iso.date(from: $0) ?? isoFallback.date(from: $0) } ?? fallbackDate
            return ProviderQuotaPayload(
                provider: SessionProvider.codex.rawValue,
                planLabel: planLabel,
                primary: primary,
                secondary: secondary,
                subtitle: nil,
                updatedAt: ts
            )
        }
        return nil
    }

    /// Parses Claude OAuth `/api/oauth/usage` response JSON into `ProviderQuotaPayload`.
    static func parseClaudeOAuthUsage(data: Data, now: Date = Date()) -> ProviderQuotaPayload? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let fiveHour = parseClaudeWindow(obj["five_hour"] as? [String: Any], label: "5h", now: now)
        let sevenDay = parseClaudeWindow(obj["seven_day"] as? [String: Any], label: "7d", now: now)
        guard fiveHour != nil || sevenDay != nil else { return nil }
        return ProviderQuotaPayload(
            provider: SessionProvider.claude.rawValue,
            planLabel: "Claude",
            primary: fiveHour,
            secondary: sevenDay,
            subtitle: nil,
            updatedAt: now
        )
    }

    /// Parses official Google Antigravity CLI (`agy usage --json`) output into `ProviderQuotaPayload`.
    static func parseAntigravityUsageJSON(data: Data, now: Date = Date()) -> ProviderQuotaPayload? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let command = obj["command"] as? [String: Any]
        let payloadData = (command?["data"] as? [String: Any]) ?? (obj["data"] as? [String: Any]) ?? obj
        guard let groups = payloadData["groups"] as? [[String: Any]], !groups.isEmpty else { return nil }

        // Prefer the Gemini Models group (or the group with active consumption)
        let preferredGroup = groups.first(where: { (($0["name"] as? String) ?? "").lowercased().contains("gemini") })
            ?? groups.first
        guard let group = preferredGroup, let buckets = group["buckets"] as? [[String: Any]] else { return nil }

        var fiveHour: QuotaWindowSnapshot?
        var weekly: QuotaWindowSnapshot?

        for bucket in buckets {
            guard let remaining = numericValue(bucket["remaining_fraction"] ?? bucket["remainingFraction"]) else { continue }
            let clampedRem = min(1.0, max(0.0, remaining))
            let usedPct = (1.0 - clampedRem) * 100.0
            let windowRaw = ((bucket["window"] as? String) ?? (bucket["id"] as? String) ?? "").lowercased()
            let resetDate = parseAntigravityResetTime(bucket["reset_time"] ?? bucket["resetTime"])

            if windowRaw.contains("5h") || windowRaw.contains("five") {
                fiveHour = QuotaWindowSnapshot(label: "5h", usedPercent: usedPct, resetsAt: resetDate)
            } else if windowRaw.contains("week") || windowRaw.contains("7d") {
                weekly = QuotaWindowSnapshot(label: "7d", usedPercent: usedPct, resetsAt: resetDate)
            }
        }

        guard fiveHour != nil || weekly != nil else { return nil }
        return ProviderQuotaPayload(
            provider: SessionProvider.antigravity.rawValue,
            planLabel: "Gemini",
            primary: fiveHour ?? weekly,
            secondary: fiveHour != nil ? weekly : nil,
            subtitle: nil,
            updatedAt: now
        )
    }

    private static func parseAntigravityResetTime(_ raw: Any?) -> Date? {
        guard let date = parseTimestamp(raw) else { return nil }
        // Ignore Unix epoch sentinel ("1970-01-01T00:00:00Z") returned for untouched buckets
        guard date.timeIntervalSince1970 > 1_000_000_000 else { return nil }
        return date
    }

    /// Parses a `/tmp/lumora.sock` `"type": "quota"` JSON payload.
    static func decodeSocketQuota(from data: Data, now: Date = Date()) -> ProviderQuotaPayload? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawType = (obj["type"] as? String)?.lowercased(),
              rawType == "quota" || rawType == "subscription_quota",
              let rawProvider = (obj["provider"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !rawProvider.isEmpty else { return nil }

        let plan = obj["plan"] as? String ?? obj["plan_label"] as? String
        let primary = parseGenericWindow(obj["primary"] as? [String: Any], defaultLabel: "5h", now: now)
            ?? (numericValue(obj["used_percent"]).map { QuotaWindowSnapshot(label: (obj["window"] as? String) ?? "5h", usedPercent: $0, resetsAt: parseTimestamp(obj["resets_at"])) })
        let secondary = parseGenericWindow(obj["secondary"] as? [String: Any], defaultLabel: "7d", now: now)
        guard primary != nil || secondary != nil else { return nil }

        return ProviderQuotaPayload(
            provider: normalizeProviderKey(rawProvider),
            planLabel: plan,
            primary: primary,
            secondary: secondary,
            subtitle: obj["subtitle"] as? String,
            updatedAt: now
        )
    }

    /// Parses `codexbar usage --json` stdout when the user explicitly enables the CodexBar CLI bridge.
    static func parseCodexBarJSON(data: Data, now: Date = Date()) -> [ProviderQuotaPayload] {
        guard let raw = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let items: [[String: Any]]
        if let arr = raw as? [[String: Any]] {
            items = arr
        } else if let dict = raw as? [String: Any] {
            if let providers = dict["providers"] as? [[String: Any]] {
                items = providers
            } else {
                items = [dict]
            }
        } else {
            return []
        }

        var results: [ProviderQuotaPayload] = []
        for item in items {
            guard let name = (item["provider"] as? String) ?? (item["id"] as? String) else { continue }
            let normalized = normalizeProviderKey(name)
            let usage = (item["usage"] as? [String: Any]) ?? item
            let primary = parseGenericWindow(usage["primary"] as? [String: Any], defaultLabel: "5h", now: now)
            let secondary = parseGenericWindow(usage["secondary"] as? [String: Any], defaultLabel: "7d", now: now)
            guard primary != nil || secondary != nil else { continue }
            let plan = (usage["loginMethod"] as? String)
                ?? (item["plan"] as? String)
                ?? (usage["plan"] as? String)
            results.append(ProviderQuotaPayload(
                provider: normalized,
                planLabel: plan,
                primary: primary,
                secondary: secondary,
                subtitle: nil,
                updatedAt: now
            ))
        }
        return results
    }

    private static func parseCodexWindow(_ dict: [String: Any]?, defaultLabel: String, now: Date) -> QuotaWindowSnapshot? {
        guard let dict,
              let used = numericValue(dict["used_percent"] ?? dict["usedPercent"]) else { return nil }
        let mins = intValue(dict["window_minutes"] ?? dict["windowDurationMins"])
        let label = formatWindowLabel(minutes: mins, fallback: defaultLabel)
        let resetsAt = parseTimestamp(dict["resets_at"] ?? dict["resetsAt"])
        // If the reset timestamp has already elapsed, the quota window has reset to 0%
        let effectiveUsed: Double = (resetsAt.map { $0 <= now } ?? false) ? 0 : min(100, max(0, used))
        return QuotaWindowSnapshot(label: label, usedPercent: effectiveUsed, resetsAt: resetsAt)
    }

    private static func parseClaudeWindow(_ dict: [String: Any]?, label: String, now: Date) -> QuotaWindowSnapshot? {
        guard let dict, let util = numericValue(dict["utilization"]) else { return nil }
        let resetsAt = parseTimestamp(dict["resets_at"])
        let effectiveUsed: Double = (resetsAt.map { $0 <= now } ?? false) ? 0 : min(100, max(0, util))
        return QuotaWindowSnapshot(label: label, usedPercent: effectiveUsed, resetsAt: resetsAt)
    }

    private static func parseGenericWindow(_ dict: [String: Any]?, defaultLabel: String, now: Date) -> QuotaWindowSnapshot? {
        guard let dict else { return nil }
        let used: Double?
        if let u = numericValue(dict["used_percent"] ?? dict["usedPercent"] ?? dict["utilization"]) {
            used = u
        } else if let remaining = numericValue(dict["remaining_percent"] ?? dict["remainingPercent"]) {
            used = 100.0 - remaining
        } else {
            used = nil
        }
        guard let used else { return nil }
        let mins = intValue(dict["window_minutes"] ?? dict["windowMinutes"] ?? dict["windowDurationMins"])
        let label = (dict["label"] as? String) ?? formatWindowLabel(minutes: mins, fallback: defaultLabel)
        let resetsAt = parseTimestamp(dict["resets_at"] ?? dict["resetsAt"])
        let effectiveUsed: Double = (resetsAt.map { $0 <= now } ?? false) ? 0 : min(100, max(0, used))
        return QuotaWindowSnapshot(label: label, usedPercent: effectiveUsed, resetsAt: resetsAt)
    }

    private static func formatWindowLabel(minutes: Int?, fallback: String) -> String {
        guard let m = minutes, m > 0 else { return fallback }
        if m >= 40_000 { return "Mo" }
        if m >= 1440 { return "\(m / 1440)d" }
        if m >= 60 { return "\(m / 60)h" }
        return "\(m)m"
    }

    private static func formatPlan(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Codex" }
        return trimmed.prefix(1).uppercased() + trimmed.dropFirst().lowercased()
    }

    private static func normalizeProviderKey(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower.contains("claude") || lower.contains("anthropic") { return SessionProvider.claude.rawValue }
        if lower.contains("codex") || lower.contains("openai") || lower.contains("chatgpt") || lower == "gpt" { return SessionProvider.codex.rawValue }
        if lower.contains("antigravity") { return SessionProvider.antigravity.rawValue }
        if lower.contains("cursor") { return SessionProvider.cursor.rawValue }
        if lower.contains("copilot") { return SessionProvider.copilot.rawValue }
        if lower.contains("gemini") { return SessionProvider.gemini.rawValue }
        if lower.contains("windsurf") { return SessionProvider.windsurf.rawValue }
        return lower
    }

    private static func numericValue(_ raw: Any?) -> Double? {
        if let d = raw as? Double { return d }
        if let i = raw as? Int { return Double(i) }
        if let s = raw as? String { return Double(s) }
        return nil
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let i = raw as? Int { return i }
        if let d = raw as? Double { return Int(d) }
        return nil
    }

    private static func parseTimestamp(_ raw: Any?) -> Date? {
        if let epoch = numericValue(raw), epoch > 1_000_000_000 {
            return Date(timeIntervalSince1970: epoch > 10_000_000_000 ? epoch / 1000.0 : epoch)
        }
        if let str = raw as? String, !str.isEmpty {
            let f1 = ISO8601DateFormatter()
            f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = f1.date(from: str) { return d }
            return ISO8601DateFormatter().date(from: str)
        }
        return nil
    }
}

// MARK: - Opt-In Remote Fetchers (Zero Network Unless User Explicitly Enables)

nonisolated enum OptInQuotaFetcher {
    static func findAgyCLI() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.local/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
            "/usr/bin/agy",
            "/Applications/Antigravity.app/Contents/Resources/app/bin/agy",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func findCodexBarCLI() -> String? {
        let candidates = ["/opt/homebrew/bin/codexbar", "/usr/local/bin/codexbar", "/usr/bin/codexbar"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func hasClaudeCredentials() -> Bool {
        readClaudeOAuthAccessToken() != nil
    }

    private final class AgyStreamState: @unchecked Sendable {
        private let lock = NSLock()
        private let done = DispatchSemaphore(value: 0)
        private var buffer = Data()
        private var parsed: ProviderQuotaPayload?
        private var signaled = false

        func append(_ chunk: Data) {
            lock.lock()
            defer { lock.unlock() }
            if chunk.isEmpty {
                if parsed == nil, !buffer.isEmpty {
                    parsed = SubscriptionQuotaParser.parseAntigravityUsageJSON(data: buffer)
                }
                signalLocked()
                return
            }
            buffer.append(chunk)
            if buffer.contains(UInt8(ascii: "\n")),
               let result = SubscriptionQuotaParser.parseAntigravityUsageJSON(data: buffer) {
                parsed = result
                signalLocked()
            }
        }

        func markTerminated() {
            lock.lock()
            defer { lock.unlock() }
            signalLocked()
        }

        func wait(timeoutSeconds: TimeInterval) -> ProviderQuotaPayload? {
            _ = done.wait(timeout: .now() + timeoutSeconds)
            lock.lock()
            defer { lock.unlock() }
            return parsed ?? (buffer.isEmpty ? nil : SubscriptionQuotaParser.parseAntigravityUsageJSON(data: buffer))
        }

        private func signalLocked() {
            guard !signaled else { return }
            signaled = true
            done.signal()
        }
    }

    /// Runs official documented `agy usage --json` to fetch real Antigravity 5h & 7d quotas.
    /// Reads stdout incrementally and terminates `agy` as soon as the complete JSON line arrives
    /// (since `agy` may keep background handles open after emitting the response).
    static func fetchAntigravityCLIUsage(timeoutSeconds: TimeInterval = 18) -> ProviderQuotaPayload? {
        guard AppSettings.antigravityLiveQuotaSyncEnabled,
              let bin = findAgyCLI() else { return nil }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: bin)
        proc.arguments = ["usage", "--json"]
        proc.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        let state = AgyStreamState()
        let reader = pipe.fileHandleForReading
        reader.readabilityHandler = { handle in
            state.append(handle.availableData)
        }
        proc.terminationHandler = { _ in
            state.markTerminated()
        }

        guard (try? proc.run()) != nil else {
            reader.readabilityHandler = nil
            return nil
        }

        let result = state.wait(timeoutSeconds: timeoutSeconds)
        reader.readabilityHandler = nil
        if proc.isRunning {
            proc.terminate()
        }
        return result
    }

    /// Fetches Claude Pro/Max 5h & 7d utilization using local Claude Code OAuth credentials
    /// ONLY when `AppSettings.claudeLiveQuotaSyncEnabled` is explicitly enabled by the user.
    static func fetchClaudeOAuthUsage() async -> ProviderQuotaPayload? {
        guard AppSettings.claudeLiveQuotaSyncEnabled,
              let token = readClaudeOAuthAccessToken() else { return nil }
        guard let url = URL(string: "https://api.anthropic.com/api/oauth/usage") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 8
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        let session = URLSession(configuration: config)
        guard let (data, response) = try? await session.data(for: req),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else { return nil }
        return SubscriptionQuotaParser.parseClaudeOAuthUsage(data: data)
    }

    /// Runs `codexbar usage --json` ONLY when the user explicitly opts in and has CodexBar installed.
    static func fetchCodexBarQuotas() -> [ProviderQuotaPayload] {
        guard AppSettings.codexBarBridgeEnabled,
              let bin = findCodexBarCLI() else { return [] }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: bin)
        proc.arguments = ["usage", "--json"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        guard (try? proc.run()) != nil else { return [] }

        let deadline = Date().addingTimeInterval(6)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if proc.isRunning {
            proc.terminate()
            return []
        }
        guard proc.terminationStatus == 0,
              let data = try? pipe.fileHandleForReading.readToEnd(),
              !data.isEmpty else { return [] }
        return SubscriptionQuotaParser.parseCodexBarJSON(data: data)
    }

    private static func readClaudeOAuthAccessToken() -> String? {
        // 1. Check ~/.claude/.credentials.json first
        let credFile = ClaudePaths.claudeDir.appendingPathComponent(".credentials.json")
        if let data = try? Data(contentsOf: credFile),
           let token = extractClaudeAccessToken(from: data) {
            return token
        }
        // 2. Fallback to standard Claude Code macOS Keychain entry
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Claude Code-credentials",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data {
            return extractClaudeAccessToken(from: data)
        }
        return nil
    }

    private static func extractClaudeAccessToken(from data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let oauth = obj["claudeAiOauth"] as? [String: Any],
           let token = oauth["accessToken"] as? String, !token.isEmpty {
            return token
        }
        if let token = obj["accessToken"] as? String, !token.isEmpty { return token }
        return nil
    }
}

// MARK: - MainActor Subscription Quota Store

@MainActor
final class SubscriptionQuotaStore: ObservableObject {
    static let shared = SubscriptionQuotaStore()

    nonisolated static let featuredProviders: [SessionProvider] = [.claude, .codex, .antigravity, .cursor]
    private static let remoteCacheTTL: TimeInterval = 240 // >= 4 minutes to avoid rate limits

    @Published private(set) var cards: [ProviderQuotaCardModel] = []
    @Published private(set) var isRefreshing = false

    private var socketQuotas: [SessionProvider: ProviderQuotaPayload] = [:]
    private var cachedRemoteQuotas: [SessionProvider: ProviderQuotaPayload] = [:]
    private var lastRemoteFetchAt: Date = .distantPast
    private var fastRefreshTask: Task<Void, Never>?
    private var slowAgyTask: Task<Void, Never>?
    private let cacheURL: URL

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        self.cacheURL = appSupport.appendingPathComponent("Lumora/quota-cache.json")
        self.cachedRemoteQuotas = Self.loadDiskCache(from: cacheURL)
        self.cards = Self.featuredProviders.map { provider in
            let cached = cachedRemoteQuotas[provider]
            return ProviderQuotaCardModel(
                provider: provider,
                planLabel: cached?.planLabel,
                primaryWindow: cached?.primary,
                secondaryWindow: cached?.secondary,
                todaySessions: 0, todayPrompts: 0, todayToolCalls: 0, todayTokens: 0,
                sourceTag: cached != nil ? "live" : "activity",
                updatedAt: cached?.updatedAt
            )
        }
    }

    func ingestSocketQuota(_ payload: ProviderQuotaPayload) {
        guard let provider = SessionProvider(rawValue: payload.provider) else { return }
        socketQuotas[provider] = payload
        refresh(forceRemote: false)
    }

    func refresh(forceRemote: Bool = false) {
        fastRefreshTask?.cancel()
        isRefreshing = true
        let socketSnapshot = socketQuotas
        let cachedRemote = cachedRemoteQuotas
        let shouldFetchRemote = forceRemote || Date().timeIntervalSince(lastRemoteFetchAt) >= Self.remoteCacheTTL

        // Phase A: Instant local + fast remote (Codex local JSONL, ActivityLedger, Claude OAuth, optional CodexBar)
        fastRefreshTask = Task.detached(priority: .utility) { [weak self] in
            let now = Date()
            let usageToday = UsageAggregator.shared.collect(period: .today, now: now)
            let tokenByProvider = Dictionary(uniqueKeysWithValues: usageToday.byProvider.map { ($0.provider, $0.totalTokens) })
            let localCodex = SubscriptionQuotaParser.scanLatestCodexQuota(now: now)

            var remoteMap = cachedRemote
            var fetchedRemoteNow = false
            if shouldFetchRemote {
                if AppSettings.claudeLiveQuotaSyncEnabled,
                   let claudeLive = await OptInQuotaFetcher.fetchClaudeOAuthUsage() {
                    remoteMap[.claude] = claudeLive
                    fetchedRemoteNow = true
                }
                if AppSettings.codexBarBridgeEnabled {
                    let barItems = OptInQuotaFetcher.fetchCodexBarQuotas()
                    for item in barItems {
                        if let p = SessionProvider(rawValue: item.provider) {
                            remoteMap[p] = item
                            fetchedRemoteNow = true
                        }
                    }
                }
            }

            let built = Self.assembleCards(
                now: now,
                tokenByProvider: tokenByProvider,
                localCodex: localCodex,
                socketSnapshot: socketSnapshot,
                remoteMap: remoteMap
            )

            guard !Task.isCancelled else { return }
            let finalRemoteMap = remoteMap
            let didFetchRemote = fetchedRemoteNow
            await MainActor.run { [weak self] in
                guard let self else { return }
                if didFetchRemote {
                    self.cachedRemoteQuotas = finalRemoteMap
                    self.lastRemoteFetchAt = Date()
                    Self.saveDiskCache(finalRemoteMap, to: self.cacheURL)
                }
                self.cards = built
                if self.slowAgyTask == nil {
                    self.isRefreshing = false
                }
            }
        }

        // Phase B: Non-blocking native Antigravity CLI (`agy usage --json`) refresh
        if shouldFetchRemote, AppSettings.antigravityLiveQuotaSyncEnabled, slowAgyTask == nil {
            slowAgyTask = Task.detached(priority: .utility) { [weak self] in
                let agyQuota = OptInQuotaFetcher.fetchAntigravityCLIUsage()
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.slowAgyTask = nil
                    self.isRefreshing = false
                    if let agyQuota {
                        self.cachedRemoteQuotas[.antigravity] = agyQuota
                        self.lastRemoteFetchAt = Date()
                        Self.saveDiskCache(self.cachedRemoteQuotas, to: self.cacheURL)
                        self.refresh(forceRemote: false)
                    }
                }
            }
        }
    }

    func cancel() {
        fastRefreshTask?.cancel()
        fastRefreshTask = nil
        // Note: intentionally let an in-flight `agy usage --json` finish caching to disk
        // so the next panel open shows the fresh quota immediately without restarting!
    }

    nonisolated private static func assembleCards(
        now: Date,
        tokenByProvider: [SessionProvider: Int],
        localCodex: ProviderQuotaPayload?,
        socketSnapshot: [SessionProvider: ProviderQuotaPayload],
        remoteMap: [SessionProvider: ProviderQuotaPayload]
    ) -> [ProviderQuotaCardModel] {
        Self.featuredProviders.map { provider in
            let ledger = LocalActivityLedger.shared.summary(for: provider, period: .today, now: now)
            let tokens = tokenByProvider[provider] ?? 0

            let resolved: (payload: ProviderQuotaPayload?, source: String)
            if let sock = socketSnapshot[provider] {
                resolved = (sock, "socket")
            } else if let remote = remoteMap[provider] {
                resolved = (remote, "live")
            } else if provider == .codex, let localCodex {
                resolved = (localCodex, "local")
            } else {
                resolved = (nil, "activity")
            }

            return ProviderQuotaCardModel(
                provider: provider,
                planLabel: resolved.payload?.planLabel,
                primaryWindow: resolved.payload?.primary,
                secondaryWindow: resolved.payload?.secondary,
                todaySessions: max(ledger.sessions, tokens > 0 ? 1 : 0),
                todayPrompts: ledger.prompts,
                todayToolCalls: ledger.tools,
                todayTokens: tokens,
                sourceTag: resolved.source,
                updatedAt: resolved.payload?.updatedAt
            )
        }
    }

    nonisolated private static func loadDiskCache(from url: URL) -> [SessionProvider: ProviderQuotaPayload] {
        guard let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode([String: ProviderQuotaPayload].self, from: data) else { return [:] }
        var out: [SessionProvider: ProviderQuotaPayload] = [:]
        for (k, v) in raw {
            if let p = SessionProvider(rawValue: k) { out[p] = v }
        }
        return out
    }

    nonisolated private static func saveDiskCache(_ map: [SessionProvider: ProviderQuotaPayload], to url: URL) {
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var raw: [String: ProviderQuotaPayload] = [:]
        for (k, v) in map { raw[k.rawValue] = v }
        if let data = try? JSONEncoder().encode(raw) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
