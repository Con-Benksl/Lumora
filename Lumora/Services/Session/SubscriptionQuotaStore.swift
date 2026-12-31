//
//  SubscriptionQuotaStore.swift
//  Lumora
//
//  Zero-Keychain, privacy-first subscription quota & local activity ledger for Lumora.
//  Never touches macOS Keychain, never reads OAuth tokens or browser cookies, never prompts for passwords.
//

import Combine
import Foundation

extension Notification.Name {
    nonisolated static let lumoraUsageDidChange = Notification.Name("com.conbenksl.lumora.usageDidChange")
}

nonisolated struct QuotaWindowSnapshot: Codable, Equatable, Sendable {
    let label: String
    let usedPercent: Double
    let resetsAt: Date?

    func isExpired(at now: Date = Date()) -> Bool {
        resetsAt.map { $0 <= now } ?? false
    }

    func effectiveUsedPercent(at now: Date = Date()) -> Double {
        isExpired(at: now) ? 0 : min(100.0, max(0.0, usedPercent))
    }

    func effectiveRatio(at now: Date = Date()) -> Double {
        min(1.0, max(0.0, effectiveUsedPercent(at: now) / 100.0))
    }

    func formattedReset(now: Date = Date(), isChinese: Bool) -> String? {
        guard let resetsAt else { return nil }
        let delta = resetsAt.timeIntervalSince(now)
        if delta <= 0 { return isChinese ? "已重置" : "Reset" }
        guard delta > 30 else { return isChinese ? "即将重置" : "Soon" }
        let totalMin = Int(delta / 60)
        let days = totalMin / 1440, hours = (totalMin % 1440) / 60, mins = totalMin % 60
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
    var source: String? = nil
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
    var sourceTag: String
    var updatedAt: Date?
    var statusNote: String?

    var id: String { provider.rawValue }
    var hasQuotaBars: Bool { primaryWindow != nil || secondaryWindow != nil }

    func formattedFreshness(now: Date = Date(), isChinese: Bool) -> String? {
        guard let updatedAt else { return nil }
        let age = max(0, now.timeIntervalSince(updatedAt))
        if age < 60 { return isChinese ? "刚刚" : "now" }
        let mins = Int(age / 60)
        if mins < 60 { return isChinese ? "\(mins)分前" : "\(mins)m ago" }
        let hours = mins / 60
        if hours < 24 { return isChinese ? "\(hours)时前" : "\(hours)h ago" }
        return isChinese ? "\(hours / 24)天前" : "\(hours / 24)d ago"
    }
}

// MARK: - Lightweight Debounced Local Activity Ledger (All 10 Agents)

nonisolated struct DailyProviderActivity: Codable, Equatable, Sendable {
    var dateKey: String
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
    private let ioQueue = DispatchQueue(label: "com.conbenksl.lumora.activity-ledger", qos: .utility)
    private let storageURL: URL
    private let writeDebounceSeconds: TimeInterval
    private var records: [DailyProviderActivity] = []
    private var loaded = false
    private var lastPrunedDayKey = ""
    private var pendingSaveWorkItem: DispatchWorkItem?

    init(storageURL: URL? = nil, writeDebounceSeconds: TimeInterval? = nil) {
        if let storageURL {
            self.storageURL = storageURL
            self.writeDebounceSeconds = writeDebounceSeconds ?? 0
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            self.storageURL = appSupport.appendingPathComponent("Lumora/activity-ledger.json")
            self.writeDebounceSeconds = writeDebounceSeconds ?? 1.2
        }
    }

    func record(provider: SessionProvider, sessionId: String, projectName: String = "", isPrompt: Bool, isToolCall: Bool, now: Date = Date()) {
        let key = Self.dayKey(for: now)
        let cleanProject = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock()
        ensureLoadedLocked()
        if lastPrunedDayKey != key {
            let valid = Self.allowedDayKeys(for: .sevenDays, now: now)
            records = records.filter { valid.contains($0.dateKey) }
            lastPrunedDayKey = key
        }

        if let idx = records.firstIndex(where: { $0.dateKey == key && $0.provider == provider.rawValue }) {
            if !records[idx].sessionIds.contains(sessionId) { records[idx].sessionIds.append(sessionId) }
            if isPrompt { records[idx].promptCount += 1 }
            if isToolCall { records[idx].toolCallCount += 1 }
            if !cleanProject.isEmpty && (isPrompt || isToolCall) {
                var pc = records[idx].projectCounts ?? [:]
                pc[cleanProject, default: 0] += 1
                records[idx].projectCounts = pc
            }
        } else {
            var pc: [String: Int] = [:]
            if !cleanProject.isEmpty && (isPrompt || isToolCall) { pc[cleanProject] = 1 }
            records.append(DailyProviderActivity(
                dateKey: key, provider: provider.rawValue, sessionIds: [sessionId],
                promptCount: isPrompt ? 1 : 0, toolCallCount: isToolCall ? 1 : 0,
                projectCounts: pc.isEmpty ? nil : pc
            ))
        }
        let immediateSnapshot: [DailyProviderActivity]? = writeDebounceSeconds <= 0 ? records : nil
        scheduleSaveLocked(immediateSnapshot: immediateSnapshot)
        lock.unlock()
    }

    func summary(for provider: SessionProvider, period: UsagePeriod, now: Date = Date()) -> (sessions: Int, prompts: Int, tools: Int) {
        let allowedKeys = Self.allowedDayKeys(for: period, now: now)
        lock.lock()
        ensureLoadedLocked()
        var sIds = Set<String>()
        var prompts = 0, tools = 0
        for rec in records where rec.provider == provider.rawValue && allowedKeys.contains(rec.dateKey) {
            rec.sessionIds.forEach { sIds.insert($0) }
            prompts += rec.promptCount
            tools += rec.toolCallCount
        }
        lock.unlock()
        return (sIds.count, prompts, tools)
    }

    func snapshot(period: UsagePeriod, now: Date = Date()) -> ActivityLedgerSnapshot {
        let allowedKeys = Self.allowedDayKeys(for: period, now: now)
        lock.lock()
        ensureLoadedLocked()
        var byProv: [SessionProvider: (s: Set<String>, p: Int, t: Int)] = [:]
        var allSessions = Set<String>()
        var totalPrompts = 0, totalTools = 0
        struct ProjKey: Hashable { let name: String; let provider: SessionProvider }
        var projCounts: [ProjKey: Int] = [:]

        for rec in records where allowedKeys.contains(rec.dateKey) {
            guard let prov = SessionProvider(rawValue: rec.provider) else { continue }
            var cur = byProv[prov] ?? (Set<String>(), 0, 0)
            for sid in rec.sessionIds {
                cur.s.insert(sid)
                allSessions.insert("\(prov.rawValue):\(sid)")
            }
            cur.p += rec.promptCount
            cur.t += rec.toolCallCount
            totalPrompts += rec.promptCount
            totalTools += rec.toolCallCount
            byProv[prov] = cur

            if let pc = rec.projectCounts {
                for (name, cnt) in pc where !name.isEmpty && cnt > 0 {
                    projCounts[ProjKey(name: name, provider: prov), default: 0] += cnt
                }
            }
        }
        lock.unlock()

        let map = byProv.mapValues { ProviderActivityTotals(sessions: $0.s.count, prompts: $0.p, tools: $0.t) }
        let projects = projCounts.map { key, cnt in
            LedgerProjectActivity(id: "\(key.provider.rawValue):\(key.name)", name: key.name, provider: key.provider, interactions: cnt)
        }.sorted { $0.interactions > $1.interactions }

        return ActivityLedgerSnapshot(
            sessions: allSessions.count, prompts: totalPrompts, tools: totalTools,
            byProvider: map, topProjects: Array(projects.prefix(6))
        )
    }

    private func ensureLoadedLocked() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([DailyProviderActivity].self, from: data) else { return }
        records = decoded
    }

    private func scheduleSaveLocked(immediateSnapshot: [DailyProviderActivity]?) {
        if let immediateSnapshot {
            Self.writeRecords(immediateSnapshot, to: storageURL)
            return
        }
        pendingSaveWorkItem?.cancel()
        let url = storageURL
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let latest = self.records
            self.pendingSaveWorkItem = nil
            self.lock.unlock()
            Self.writeRecords(latest, to: url)
        }
        pendingSaveWorkItem = item
        ioQueue.asyncAfter(deadline: .now() + writeDebounceSeconds, execute: item)
    }

    private static func writeRecords(_ records: [DailyProviderActivity], to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(records) {
            try? data.write(to: url, options: .atomic)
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
        keys.reserveCapacity(days)
        for offset in 0..<days {
            if let d = cal.date(byAdding: .day, value: -offset, to: now) { keys.insert(dayKey(for: d)) }
        }
        return keys
    }
}

// MARK: - Multi-Agent Zero-Keychain Quota Parsers (with File-Stat Caching)

nonisolated enum SubscriptionQuotaParser {
    private struct FileCacheEntry<V: Sendable>: Sendable {
        let mtime: Date
        let size: Int
        let value: V?
    }

    private static let cacheLock = NSLock()
    private nonisolated(unsafe) static var payloadCache: [String: FileCacheEntry<ProviderQuotaPayload>] = [:]
    private nonisolated(unsafe) static var stringCache: [String: FileCacheEntry<String>] = [:]

    private static func cachedFile<V: Sendable>(
        url: URL,
        in store: inout [String: FileCacheEntry<V>],
        includeWAL: Bool = false,
        parse: (Date) -> V?
    ) -> V? {
        guard let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              var mtime = vals.contentModificationDate,
              var size = vals.fileSize, size > 0 else { return nil }
        if includeWAL,
           let walVals = try? URL(fileURLWithPath: url.path + "-wal").resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) {
            if let wm = walVals.contentModificationDate, wm > mtime { mtime = wm }
            size &+= walVals.fileSize ?? 0
        }

        let key = url.path
        cacheLock.lock()
        if let hit = store[key], hit.mtime == mtime, hit.size == size {
            cacheLock.unlock()
            return hit.value
        }
        cacheLock.unlock()

        let value = parse(mtime)
        cacheLock.lock()
        if store.count > 32 { store.removeAll(keepingCapacity: true) }
        store[key] = FileCacheEntry(mtime: mtime, size: size, value: value)
        cacheLock.unlock()
        return value
    }

    // MARK: 1. Claude Code Native statusLine Passive Quota File

    static func scanLatestClaudeStatusLineQuota(fileURL: URL? = nil, now: Date = Date()) -> ProviderQuotaPayload? {
        let url = fileURL ?? AgentHookManager.claudeStatusLineQuotaURL
        return cachedFile(url: url, in: &payloadCache) { mtime in
            guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
            return parseClaudeStatusLineJSON(data: data, fallbackDate: mtime, now: now)
        }
    }

    static func parseClaudeStatusLineJSON(data: Data, fallbackDate: Date = Date(), now: Date = Date()) -> ProviderQuotaPayload? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let updatedAt = parseTimestamp(obj["updated_at"] ?? obj["updatedAt"]) ?? fallbackDate
        let plan = (obj["plan"] as? String) ?? (obj["plan_label"] as? String) ?? "Claude"

        let primary: QuotaWindowSnapshot?
        let secondary: QuotaWindowSnapshot?
        if obj["primary"] != nil || obj["secondary"] != nil {
            primary = parseWindow(obj["primary"] as? [String: Any], defaultLabel: "5h", now: now)
            secondary = parseWindow(obj["secondary"] as? [String: Any], defaultLabel: "7d", now: now)
        } else {
            let rl = (obj["rate_limits"] as? [String: Any]) ?? obj
            primary = parseWindow(rl["five_hour"] as? [String: Any], defaultLabel: "5h", forceLabel: true, now: now)
            secondary = parseWindow(rl["seven_day"] as? [String: Any], defaultLabel: "7d", forceLabel: true, now: now)
        }
        guard primary != nil || secondary != nil else { return nil }
        return ProviderQuotaPayload(
            provider: SessionProvider.claude.rawValue, planLabel: plan,
            primary: primary, secondary: secondary, subtitle: nil, updatedAt: updatedAt, source: "statusline"
        )
    }

    // MARK: 2. Codex Local Rollout `rate_limits`

    static func scanLatestCodexQuota(root: URL? = nil, now: Date = Date()) -> ProviderQuotaPayload? {
        let fm = FileManager.default
        let sessionsRoot = root ?? CodexPaths.defaultSessionsRoot
        var candidates: [(url: URL, mtime: Date)] = []
        for dir in CodexPaths.recentDateDirectories(under: sessionsRoot, days: 14, now: now) {
            guard let files = try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]
            ) else { continue }
            for file in files where file.pathExtension == "jsonl" && file.lastPathComponent.hasPrefix("rollout-") {
                let mtime = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                candidates.append((file, mtime))
            }
        }
        candidates.sort { $0.mtime > $1.mtime }
        for item in candidates.prefix(12) {
            if let parsed = cachedFile(url: item.url, in: &payloadCache, parse: { mtime in
                parseCodexRateLimits(fromFile: item.url, fallbackDate: mtime, now: now)
            }) {
                return parsed
            }
        }
        return nil
    }

    static func parseCodexRateLimits(fromFile url: URL, fallbackDate: Date, now: Date = Date()) -> ProviderQuotaPayload? {
        if let tailData = JSONLByteScanner.readTailData(of: url, maxBytes: 131_072),
           let tailText = String(data: tailData, encoding: .utf8),
           let parsed = parseCodexRateLimits(fromJSONL: tailText, fallbackDate: fallbackDate, now: now) {
            return parsed
        }
        guard let data = try? Data(contentsOf: url),
              let content = String(data: data, encoding: .utf8) else { return nil }
        return parseCodexRateLimits(fromJSONL: content, fallbackDate: fallbackDate, now: now)
    }

    static func parseCodexRateLimits(fromJSONL content: String, fallbackDate: Date, now: Date = Date()) -> ProviderQuotaPayload? {
        for line in content.split(separator: "\n", omittingEmptySubsequences: true).reversed() {
            guard line.contains("rate_limits"),
                  let lineData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let parsed = parseCodexRateLimits(fromObject: obj, fallbackDate: fallbackDate, now: now) else { continue }
            return parsed
        }
        return nil
    }

    /// Zero-reparse entry point used directly by `CodexSessionWatcher` on already-decoded JSON objects.
    static func parseCodexRateLimits(fromObject obj: [String: Any], fallbackDate: Date, now: Date = Date()) -> ProviderQuotaPayload? {
        let payload = obj["payload"] as? [String: Any] ?? obj
        guard let rateLimits = payload["rate_limits"] as? [String: Any] else { return nil }
        let planRaw = (rateLimits["plan_type"] as? String) ?? (rateLimits["planType"] as? String)
        let primary = parseWindow(rateLimits["primary"] as? [String: Any], defaultLabel: "5h", now: now)
        let secondary = parseWindow(rateLimits["secondary"] as? [String: Any], defaultLabel: "7d", now: now)
        guard primary != nil || secondary != nil else { return nil }
        let ts = (obj["timestamp"] as? String).flatMap(FastDateParser.parseISO8601) ?? fallbackDate
        return ProviderQuotaPayload(
            provider: SessionProvider.codex.rawValue, planLabel: planRaw.map(formatPlan),
            primary: primary, secondary: secondary, subtitle: nil, updatedAt: ts, source: "local"
        )
    }

    // MARK: 3. Antigravity Official CLI (`agy usage --json`)

    static func parseAntigravityUsageJSON(data: Data, now: Date = Date()) -> ProviderQuotaPayload? {
        guard let obj = decodeFirstJSONValue(from: data) as? [String: Any] else { return nil }
        let command = obj["command"] as? [String: Any]
        let payloadData = (command?["data"] as? [String: Any]) ?? (obj["data"] as? [String: Any]) ?? obj
        guard let groups = payloadData["groups"] as? [[String: Any]], !groups.isEmpty else { return nil }

        struct CandidateGroup {
            let planLabel: String
            let primary: QuotaWindowSnapshot?
            let secondary: QuotaWindowSnapshot?
            let maxUsed: Double
            let isGemini: Bool
        }

        var parsedGroups: [CandidateGroup] = []
        for group in groups {
            guard let buckets = group["buckets"] as? [[String: Any]], !buckets.isEmpty else { continue }
            let rawName = ((group["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let lowerName = rawName.lowercased()

            var fiveHour: QuotaWindowSnapshot?, weekly: QuotaWindowSnapshot?, other: QuotaWindowSnapshot?
            for bucket in buckets {
                guard let remaining = numericValue(bucket["remaining_fraction"] ?? bucket["remainingFraction"]) else { continue }
                let usedPct = (1.0 - min(1.0, max(0.0, remaining))) * 100.0
                let w = ((bucket["window"] as? String) ?? (bucket["id"] as? String) ?? "").lowercased()
                let resetDate = parseTimestamp(bucket["reset_time"] ?? bucket["resetTime"]).flatMap {
                    $0.timeIntervalSince1970 > 1_000_000_000 ? $0 : nil
                }
                let eff = (resetDate.map { $0 <= now } ?? false) ? 0.0 : usedPct

                if w.contains("5h") || w.contains("five") { fiveHour = QuotaWindowSnapshot(label: "5h", usedPercent: eff, resetsAt: resetDate) }
                else if w.contains("week") || w.contains("7d") { weekly = QuotaWindowSnapshot(label: "7d", usedPercent: eff, resetsAt: resetDate) }
                else if w.contains("day") || w.contains("24h") { other = QuotaWindowSnapshot(label: "24h", usedPercent: eff, resetsAt: resetDate) }
                else if w.contains("month") || w.contains("30d") { other = QuotaWindowSnapshot(label: "Mo", usedPercent: eff, resetsAt: resetDate) }
                else if other == nil { other = QuotaWindowSnapshot(label: "Win", usedPercent: eff, resetsAt: resetDate) }
            }

            let primary = fiveHour ?? weekly ?? other
            let secondary = (fiveHour != nil) ? (weekly ?? other) : (weekly != nil ? other : nil)
            guard primary != nil || secondary != nil else { continue }

            let planLabel: String
            if lowerName.contains("gemini") { planLabel = "Gemini" }
            else if lowerName.contains("claude") || lowerName.contains("anthropic") { planLabel = "Claude" }
            else if !rawName.isEmpty { planLabel = String(rawName.split(separator: " ").first ?? Substring(rawName)).prefix(10).description }
            else { planLabel = "Gemini" }

            parsedGroups.append(CandidateGroup(
                planLabel: planLabel, primary: primary, secondary: secondary,
                maxUsed: max(primary?.usedPercent ?? 0, secondary?.usedPercent ?? 0),
                isGemini: lowerName.contains("gemini")
            ))
        }

        guard let chosen = parsedGroups.max(by: { lhs, rhs in
            abs(lhs.maxUsed - rhs.maxUsed) > 0.5 ? (lhs.maxUsed < rhs.maxUsed) : (!lhs.isGemini && rhs.isGemini)
        }) else { return nil }

        return ProviderQuotaPayload(
            provider: SessionProvider.antigravity.rawValue, planLabel: chosen.planLabel,
            primary: chosen.primary, secondary: chosen.secondary, subtitle: nil, updatedAt: now, source: "cli"
        )
    }

    // MARK: 4. Windsurf & Cursor Read-Only Local SQLite (Zero Auth / Cached)

    static func scanLocalWindsurfQuota(dbURL: URL? = nil, now: Date = Date()) -> ProviderQuotaPayload? {
        let url = dbURL ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Windsurf/User/globalStorage/state.vscdb")
        return cachedFile(url: url, in: &payloadCache, includeWAL: true) { mtime in
            guard let raw = SQLiteReadOnly.readItemTableValue(dbURL: url, key: "windsurf.settings.cachedPlanInfo"),
                  let data = raw.data(using: .utf8) else { return nil }
            return parseWindsurfCachedPlanInfo(data: data, fallbackDate: mtime, now: now)
        }
    }

    static func parseWindsurfCachedPlanInfo(data: Data, fallbackDate: Date = Date(), now: Date = Date()) -> ProviderQuotaPayload? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let planStatus = (obj["planStatus"] as? [String: Any]) ?? (obj["plan_status"] as? [String: Any]) ?? obj
        let planInfo = (obj["planInfo"] as? [String: Any]) ?? (obj["plan_info"] as? [String: Any]) ?? planStatus
        let rawPlan = (planInfo["planName"] as? String) ?? (planInfo["plan_name"] as? String)
            ?? (planInfo["tier"] as? String) ?? (obj["planName"] as? String)
        let resetAt = parseTimestamp(
            planStatus["planEnd"] ?? planStatus["plan_end"] ?? planStatus["billingCycleEnd"]
            ?? planStatus["resetsAt"] ?? planStatus["resets_at"]
        )

        func creditWindow(usedKeys: [String], totalKeys: [String], label: String) -> QuotaWindowSnapshot? {
            guard let u = usedKeys.lazy.compactMap({ numericValue(planStatus[$0] ?? planInfo[$0]) }).first,
                  let t = totalKeys.lazy.compactMap({ numericValue(planStatus[$0] ?? planInfo[$0]) }).first(where: { $0 > 0 })
            else { return nil }
            let pct = (resetAt.map { $0 <= now } ?? false) ? 0.0 : min(100.0, max(0.0, (u / t) * 100.0))
            return QuotaWindowSnapshot(label: label, usedPercent: pct, resetsAt: resetAt)
        }

        let promptWindow = creditWindow(
            usedKeys: ["usedPromptCredits", "used_prompt_credits", "promptCreditsUsed"],
            totalKeys: ["monthlyPromptCredits", "monthly_prompt_credits", "availablePromptCredits", "totalPromptCredits"],
            label: "Mo"
        )
        let flowWindow = creditWindow(
            usedKeys: ["usedFlowActionCredits", "used_flow_action_credits", "usedFlexCredits", "used_flex_credits"],
            totalKeys: ["monthlyFlowActionCredits", "monthly_flow_action_credits", "availableFlexCredits", "monthlyFlexCredits"],
            label: "Flow"
        )
        guard promptWindow != nil || flowWindow != nil else { return nil }
        return ProviderQuotaPayload(
            provider: SessionProvider.windsurf.rawValue, planLabel: rawPlan.map(formatPlan) ?? "Windsurf",
            primary: promptWindow ?? flowWindow, secondary: promptWindow != nil ? flowWindow : nil,
            subtitle: nil, updatedAt: fallbackDate, source: "local"
        )
    }

    static func scanLocalCursorPlanBadge(dbURL: URL? = nil) -> String? {
        let url = dbURL ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb")
        return cachedFile(url: url, in: &stringCache, includeWAL: true) { _ in
            guard let raw = SQLiteReadOnly.readItemTableValue(dbURL: url, key: "cursorAuth/stripeMembershipType")?
                .trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
            switch raw.lowercased() {
            case "pro": return "Pro"
            case "pro_plus", "pro+": return "Pro+"
            case "ultra": return "Ultra"
            case "business", "team": return "Team"
            case "enterprise": return "Ent"
            case "free": return "Free"
            case "free_trial": return "Trial"
            default: return formatPlan(raw)
            }
        }
    }

    // MARK: 5. Socket & CodexBar Parsers

    static func decodeSocketQuota(from data: Data, now: Date = Date()) -> ProviderQuotaPayload? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return decodeSocketQuota(fromObject: obj, now: now)
    }

    static func decodeSocketQuota(fromObject obj: [String: Any], now: Date = Date()) -> ProviderQuotaPayload? {
        guard let rawType = (obj["type"] as? String)?.lowercased(),
              rawType == "quota" || rawType == "subscription_quota",
              let rawProvider = (obj["provider"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !rawProvider.isEmpty else { return nil }

        let primary = parseWindow(obj["primary"] as? [String: Any], defaultLabel: "5h", now: now)
            ?? numericValue(obj["used_percent"]).map {
                QuotaWindowSnapshot(
                    label: (obj["window"] as? String) ?? "5h",
                    usedPercent: min(100, max(0, $0)),
                    resetsAt: parseTimestamp(obj["resets_at"])
                )
            }
        let secondary = parseWindow(obj["secondary"] as? [String: Any], defaultLabel: "7d", now: now)
        guard primary != nil || secondary != nil else { return nil }

        return ProviderQuotaPayload(
            provider: normalizeProviderKey(rawProvider),
            planLabel: (obj["plan"] as? String) ?? (obj["plan_label"] as? String),
            primary: primary, secondary: secondary,
            subtitle: obj["subtitle"] as? String,
            updatedAt: parseTimestamp(obj["updated_at"] ?? obj["updatedAt"]) ?? now,
            source: (obj["source"] as? String) ?? "socket"
        )
    }

    static func parseCodexBarJSON(data: Data, now: Date = Date()) -> [ProviderQuotaPayload] {
        guard let raw = decodeFirstJSONValue(from: data) else { return [] }
        let items: [[String: Any]]
        if let arr = raw as? [[String: Any]] { items = arr }
        else if let dict = raw as? [String: Any] { items = (dict["providers"] as? [[String: Any]]) ?? [dict] }
        else { return [] }

        return items.compactMap { item -> ProviderQuotaPayload? in
            guard let name = (item["provider"] as? String) ?? (item["id"] as? String) else { return nil }
            let usage = (item["usage"] as? [String: Any]) ?? item
            let primary = parseWindow(usage["primary"] as? [String: Any], defaultLabel: "5h", now: now)
            let secondary = parseWindow(usage["secondary"] as? [String: Any], defaultLabel: "7d", now: now)
            guard primary != nil || secondary != nil else { return nil }
            let plan = (usage["loginMethod"] as? String) ?? (item["plan"] as? String) ?? (usage["plan"] as? String)
            return ProviderQuotaPayload(
                provider: normalizeProviderKey(name), planLabel: plan,
                primary: primary, secondary: secondary, subtitle: nil, updatedAt: now, source: "cli"
            )
        }
    }

    // MARK: - Unified JSON & Window Helpers

    private static func decodeFirstJSONValue(from data: Data) -> Any? {
        if let direct = try? JSONSerialization.jsonObject(with: data) { return direct }
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        for (openCh, closeCh): (Character, Character) in [("{", "}"), ("[", "]")] {
            guard let start = text.firstIndex(of: openCh),
                  let end = text.lastIndex(of: closeCh), start <= end else { continue }
            if let sliceData = String(text[start...end]).data(using: .utf8),
               let parsed = try? JSONSerialization.jsonObject(with: sliceData) {
                return parsed
            }
        }
        return nil
    }

    private static func parseWindow(
        _ dict: [String: Any]?,
        defaultLabel: String,
        forceLabel: Bool = false,
        now: Date
    ) -> QuotaWindowSnapshot? {
        guard let dict else { return nil }
        let used: Double?
        if let u = numericValue(dict["used_percent"] ?? dict["usedPercent"] ?? dict["used_percentage"] ?? dict["utilization"]) {
            used = u
        } else if let rem = numericValue(dict["remaining_percent"] ?? dict["remainingPercent"]) {
            used = 100.0 - rem
        } else {
            return nil
        }
        guard let used else { return nil }
        let label: String
        if forceLabel {
            label = defaultLabel
        } else {
            let mins = intValue(dict["window_minutes"] ?? dict["windowMinutes"] ?? dict["windowDurationMins"])
            label = (dict["label"] as? String) ?? formatWindowLabel(minutes: mins, fallback: defaultLabel)
        }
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
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "Pro" : t.prefix(1).uppercased() + t.dropFirst().lowercased()
    }

    private static func normalizeProviderKey(_ raw: String) -> String {
        let l = raw.lowercased()
        if l.contains("claude") || l.contains("anthropic") { return SessionProvider.claude.rawValue }
        if l.contains("codex") || l.contains("openai") || l.contains("chatgpt") || l == "gpt" { return SessionProvider.codex.rawValue }
        if l.contains("antigravity") { return SessionProvider.antigravity.rawValue }
        if l.contains("cursor") { return SessionProvider.cursor.rawValue }
        if l.contains("copilot") { return SessionProvider.copilot.rawValue }
        if l.contains("gemini") { return SessionProvider.gemini.rawValue }
        if l.contains("windsurf") || l.contains("codeium") { return SessionProvider.windsurf.rawValue }
        if l.contains("opencode") { return SessionProvider.opencode.rawValue }
        if l.contains("droid") || l.contains("factory") { return SessionProvider.droid.rawValue }
        return l == "pi" ? SessionProvider.pi.rawValue : l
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
            return FastDateParser.parseISO8601(str)
        }
        return nil
    }
}

// MARK: - Zero-Keychain Official CLI Fetchers (EOF-Safe, Non-Blocking Cooperative Pool)

nonisolated enum QuotaFetchOutcome: Sendable {
    case success(ProviderQuotaPayload)
    case skipped
    case failed(String)
}

nonisolated enum OptInQuotaFetcher {
    private static let cliQueue = DispatchQueue(label: "com.conbenksl.lumora.quota-cli", qos: .utility, attributes: .concurrent)

    static func findAgyCLI() -> String? {
        let home = PathFormatting.homeDirectoryPath
        return [
            "\(home)/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy",
            "/usr/bin/agy", "/Applications/Antigravity.app/Contents/Resources/app/bin/agy"
        ].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func findCodexBarCLI() -> String? {
        ["/opt/homebrew/bin/codexbar", "/usr/local/bin/codexbar", "/usr/bin/codexbar"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func hasClaudeStatusLineBridge() -> Bool {
        AgentHookManager.isClaudeStatusLineQuotaBridgeInstalled()
    }

    private final class StreamBufferState<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private let done = DispatchSemaphore(value: 0)
        private var buffer = Data()
        private var parsed: T?
        private var eofReached = false
        private var signaled = false
        private let earlyParse: (@Sendable (Data) -> T?)?

        init(earlyParse: (@Sendable (Data) -> T?)?) { self.earlyParse = earlyParse }

        func append(_ chunk: Data) {
            lock.lock()
            defer { lock.unlock() }
            if chunk.isEmpty {
                eofReached = true
                if parsed == nil, !buffer.isEmpty, let earlyParse { parsed = earlyParse(buffer) }
                signalLocked()
                return
            }
            buffer.append(chunk)
            // O(chunk) check instead of O(buffer) scan from byte 0
            if let earlyParse,
               chunk.contains(0x7D) || chunk.contains(0x5D), // '}' or ']'
               let hit = earlyParse(buffer) {
                parsed = hit
                signalLocked()
            }
        }

        func markTerminated() {
            // Allow readabilityHandler a brief window to deliver buffered EOF bytes before waking
            OptInQuotaFetcher.cliQueue.asyncAfter(deadline: .now() + 0.08) { [self] in
                self.lock.lock()
                defer { self.lock.unlock() }
                if self.parsed == nil, !self.buffer.isEmpty, let earlyParse = self.earlyParse {
                    self.parsed = earlyParse(self.buffer)
                }
                self.signalLocked()
            }
        }

        func wait(timeoutSeconds: TimeInterval) -> (data: Data, early: T?, timedOut: Bool) {
            let waitRes = done.wait(timeout: .now() + timeoutSeconds)
            lock.lock()
            defer { lock.unlock() }
            return (buffer, parsed, (waitRes == .timedOut) && parsed == nil && !eofReached)
        }

        private func signalLocked() {
            guard !signaled else { return }
            signaled = true
            done.signal()
        }
    }

    private static func runCLI<T: Sendable>(
        executable: String,
        arguments: [String],
        timeoutSeconds: TimeInterval,
        earlyParse: (@Sendable (Data) -> T?)? = nil
    ) -> (data: Data, early: T?, timedOut: Bool, launchFailed: Bool) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        proc.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        let state = StreamBufferState<T>(earlyParse: earlyParse)
        let reader = pipe.fileHandleForReading
        reader.readabilityHandler = { handle in state.append(handle.availableData) }
        proc.terminationHandler = { _ in state.markTerminated() }

        guard (try? proc.run()) != nil else {
            reader.readabilityHandler = nil
            try? reader.close()
            return (Data(), nil, false, true)
        }

        let result = state.wait(timeoutSeconds: timeoutSeconds)
        reader.readabilityHandler = nil
        if proc.isRunning { proc.terminate() }
        try? reader.close()
        return (result.data, result.early, result.timedOut, false)
    }

    /// Runs `agy usage --json` off Swift's cooperative thread pool so 35s waits never starve tasks.
    static func fetchAntigravityCLIUsageAsync(timeoutSeconds: TimeInterval = 35) async -> QuotaFetchOutcome {
        await withCheckedContinuation { cont in
            cliQueue.async {
                cont.resume(returning: fetchAntigravityCLIUsage(timeoutSeconds: timeoutSeconds))
            }
        }
    }

    static func fetchAntigravityCLIUsage(timeoutSeconds: TimeInterval = 35) -> QuotaFetchOutcome {
        guard AppSettings.antigravityLiveQuotaSyncEnabled, let bin = findAgyCLI() else { return .skipped }
        let res = runCLI(
            executable: bin, arguments: ["usage", "--json"], timeoutSeconds: timeoutSeconds,
            earlyParse: { SubscriptionQuotaParser.parseAntigravityUsageJSON(data: $0) }
        )
        if res.launchFailed { return .failed("agy launch failed") }
        if let parsed = res.early ?? (res.data.isEmpty ? nil : SubscriptionQuotaParser.parseAntigravityUsageJSON(data: res.data)) {
            return .success(parsed)
        }
        return .failed(res.timedOut ? "timeout" : "unavailable")
    }

    static func fetchCodexBarQuotas(timeoutSeconds: TimeInterval = 8) -> [ProviderQuotaPayload] {
        guard AppSettings.codexBarBridgeEnabled, let bin = findCodexBarCLI() else { return [] }
        let res = runCLI(
            executable: bin, arguments: ["usage", "--json"], timeoutSeconds: timeoutSeconds,
            earlyParse: { data -> [ProviderQuotaPayload]? in
                let items = SubscriptionQuotaParser.parseCodexBarJSON(data: data)
                return items.isEmpty ? nil : items
            }
        )
        if let early = res.early { return early }
        return res.data.isEmpty ? [] : SubscriptionQuotaParser.parseCodexBarJSON(data: res.data)
    }
}

// MARK: - MainActor Subscription Quota Store

@MainActor
final class SubscriptionQuotaStore: ObservableObject {
    static let shared = SubscriptionQuotaStore()

    private static let agyLiveCooldownSeconds: TimeInterval = 30
    private static let codexBarCooldownSeconds: TimeInterval = 60
    nonisolated private static let socketTTLSeconds: TimeInterval = 86_400

    @Published private(set) var cards: [ProviderQuotaCardModel] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var refreshingProviders: Set<SessionProvider> = []

    private var cachedCLIQuotas: [SessionProvider: ProviderQuotaPayload] = [:]
    private var socketQuotas: [SessionProvider: ProviderQuotaPayload] = [:]
    private var localSnapshots: [SessionProvider: ProviderQuotaPayload] = [:]
    private var localPlanBadges: [SessionProvider: String] = [:]
    private var lastTokenByProvider: [SessionProvider: Int] = [:]
    private var statusNotes: [SessionProvider: String] = [:]
    private var lastAttemptByProvider: [SessionProvider: Date] = [:]
    private var consecutiveFailures: [SessionProvider: Int] = [:]

    private var fastRefreshTask: Task<Void, Never>?
    private var slowAgyTask: Task<Void, Never>?
    private var debouncedAgyTriggerTask: Task<Void, Never>?
    private let cacheURL: URL
    private let diskQueue = DispatchQueue(label: "com.conbenksl.lumora.quota-cache", qos: .utility)

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        self.cacheURL = appSupport.appendingPathComponent("Lumora/quota-cache.json")

        let loaded = Self.loadDiskCache(from: cacheURL)
        let now = Date()
        for (provider, payload) in loaded {
            if payload.source == "socket" {
                if let ts = payload.updatedAt, now.timeIntervalSince(ts) < Self.socketTTLSeconds {
                    socketQuotas[provider] = payload
                }
            } else {
                if provider == .antigravity && !AppSettings.antigravityLiveQuotaSyncEnabled { continue }
                cachedCLIQuotas[provider] = payload
                if let ts = payload.updatedAt { lastAttemptByProvider[provider] = ts }
            }
        }
        rebuildCardsInMemory(now: now)
    }

    func ingestSocketQuota(_ payload: ProviderQuotaPayload) {
        guard let provider = SessionProvider(rawValue: payload.provider) else { return }
        if payload.source == "statusline" { localSnapshots[provider] = payload }
        else { socketQuotas[provider] = payload }
        statusNotes.removeValue(forKey: provider)
        consecutiveFailures[provider] = 0
        persistDiskCache()
        rebuildCardsInMemory(now: Date())
    }

    func ingestLocalQuota(_ payload: ProviderQuotaPayload) {
        guard let provider = SessionProvider(rawValue: payload.provider) else { return }
        localSnapshots[provider] = payload
        statusNotes.removeValue(forKey: provider)
        rebuildCardsInMemory(now: Date())
    }

    func notifyAgentActivity(provider: SessionProvider, isTurnComplete: Bool) {
        UsageAggregator.shared.invalidateSummaryCache()
        NotificationCenter.default.post(name: .lumoraUsageDidChange, object: provider.rawValue)

        if isTurnComplete {
            switch provider {
            case .antigravity:
                guard AppSettings.antigravityLiveQuotaSyncEnabled, slowAgyTask == nil else { return }
                debouncedAgyTriggerTask?.cancel()
                debouncedAgyTriggerTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(1500))
                    guard !Task.isCancelled, let self else { return }
                    self.triggerAgyRefreshIfAllowed(force: false)
                }
            case .claude, .codex, .windsurf:
                refreshLocalOnly()
            default:
                rebuildCardsInMemory(now: Date())
            }
        } else {
            rebuildCardsInMemory(now: Date())
        }
    }

    func clearCache(for provider: SessionProvider) {
        cachedCLIQuotas.removeValue(forKey: provider)
        localSnapshots.removeValue(forKey: provider)
        socketQuotas.removeValue(forKey: provider)
        statusNotes.removeValue(forKey: provider)
        lastAttemptByProvider.removeValue(forKey: provider)
        consecutiveFailures.removeValue(forKey: provider)
        persistDiskCache()
        rebuildCardsInMemory(now: Date())
    }

    func refreshLocalOnly(bypassUsageCache: Bool = false) {
        runLocalScanPhase(bypassUsageCache: bypassUsageCache, fetchCodexBar: false, showSpinner: false)
    }

    func refresh(forceRemote: Bool = false) {
        let now = Date()
        let shouldFetchCodexBar = AppSettings.codexBarBridgeEnabled
            && (forceRemote || canAttempt(.cursor, baseCooldown: Self.codexBarCooldownSeconds, now: now))
        if shouldFetchCodexBar { lastAttemptByProvider[.cursor] = now }

        runLocalScanPhase(bypassUsageCache: forceRemote, fetchCodexBar: shouldFetchCodexBar, showSpinner: true)
        triggerAgyRefreshIfAllowed(force: forceRemote)
    }

    private func runLocalScanPhase(bypassUsageCache: Bool, fetchCodexBar: Bool, showSpinner: Bool) {
        fastRefreshTask?.cancel()
        if showSpinner { isRefreshing = true }

        fastRefreshTask = Task.detached(priority: .utility) { [weak self] in
            let scanNow = Date()
            let usageToday = UsageAggregator.shared.collect(period: .today, now: scanNow, bypassSummaryCache: bypassUsageCache)
            let tokenByProvider = Dictionary(uniqueKeysWithValues: usageToday.byProvider.map { ($0.provider, $0.totalTokens) })

            var foundLocal: [SessionProvider: ProviderQuotaPayload] = [:]
            if AppSettings.claudeLiveQuotaSyncEnabled,
               let claudeLocal = SubscriptionQuotaParser.scanLatestClaudeStatusLineQuota(now: scanNow) {
                foundLocal[.claude] = claudeLocal
            }
            if let codexLocal = SubscriptionQuotaParser.scanLatestCodexQuota(now: scanNow) {
                foundLocal[.codex] = codexLocal
            }
            if let windsurfLocal = SubscriptionQuotaParser.scanLocalWindsurfQuota(now: scanNow) {
                foundLocal[.windsurf] = windsurfLocal
            }

            var badges: [SessionProvider: String] = [:]
            if let cursorPlan = SubscriptionQuotaParser.scanLocalCursorPlanBadge() {
                badges[.cursor] = cursorPlan
            }
            let barItems = fetchCodexBar ? OptInQuotaFetcher.fetchCodexBarQuotas() : []
            guard !Task.isCancelled else { return }

            let finalLocal = foundLocal, finalBadges = badges
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.lastTokenByProvider = tokenByProvider
                for (prov, fresh) in finalLocal {
                    if let existingTs = self.localSnapshots[prov]?.updatedAt,
                       let freshTs = fresh.updatedAt, existingTs > freshTs { continue }
                    self.localSnapshots[prov] = fresh
                }
                if !AppSettings.claudeLiveQuotaSyncEnabled { self.localSnapshots.removeValue(forKey: .claude) }
                self.localPlanBadges = finalBadges
                if !barItems.isEmpty {
                    for item in barItems {
                        if let p = SessionProvider(rawValue: item.provider) {
                            self.cachedCLIQuotas[p] = item
                            self.statusNotes.removeValue(forKey: p)
                            self.consecutiveFailures[p] = 0
                        }
                    }
                    self.persistDiskCache()
                }
                self.rebuildCardsInMemory(now: Date())
                if self.slowAgyTask == nil { self.isRefreshing = false }
            }
        }
    }

    func triggerAgyRefreshIfAllowed(force: Bool) {
        guard AppSettings.antigravityLiveQuotaSyncEnabled, slowAgyTask == nil else { return }
        let now = Date()
        guard force || canAttempt(.antigravity, baseCooldown: Self.agyLiveCooldownSeconds, now: now) else { return }
        lastAttemptByProvider[.antigravity] = now
        refreshingProviders.insert(.antigravity)
        isRefreshing = true

        slowAgyTask = Task { [weak self] in
            let outcome = await OptInQuotaFetcher.fetchAntigravityCLIUsageAsync()
            guard let self else { return }
            self.slowAgyTask = nil
            self.refreshingProviders.remove(.antigravity)
            self.isRefreshing = !self.refreshingProviders.isEmpty
            switch outcome {
            case .success(let agyQuota):
                self.cachedCLIQuotas[.antigravity] = agyQuota
                self.statusNotes.removeValue(forKey: .antigravity)
                self.consecutiveFailures[.antigravity] = 0
                self.lastAttemptByProvider[.antigravity] = Date()
                self.persistDiskCache()
            case .failed(let reason):
                self.statusNotes[.antigravity] = reason
                self.consecutiveFailures[.antigravity, default: 0] += 1
                self.lastAttemptByProvider[.antigravity] = Date()
            case .skipped:
                break
            }
            self.rebuildCardsInMemory(now: Date())
        }
    }

    func cancel() {
        fastRefreshTask?.cancel()
        fastRefreshTask = nil
        if slowAgyTask == nil { isRefreshing = false }
    }

    private func canAttempt(_ provider: SessionProvider, baseCooldown: TimeInterval, now: Date) -> Bool {
        guard let prev = lastAttemptByProvider[provider] else { return true }
        let multiplier = min(4.0, pow(2.0, Double(consecutiveFailures[provider] ?? 0)))
        return now.timeIntervalSince(prev) >= (baseCooldown * multiplier)
    }

    private func persistDiskCache() {
        var combined = cachedCLIQuotas
        let now = Date()
        for (p, sock) in socketQuotas {
            if let ts = sock.updatedAt, now.timeIntervalSince(ts) < Self.socketTTLSeconds { combined[p] = sock }
        }
        let url = cacheURL
        diskQueue.async { Self.saveDiskCache(combined, to: url) }
    }

    private func rebuildCardsInMemory(now: Date) {
        let claudeEnabled = AppSettings.claudeLiveQuotaSyncEnabled
        let agyEnabled = AppSettings.antigravityLiveQuotaSyncEnabled
        let todayLedger = LocalActivityLedger.shared.snapshot(period: .today, now: now)

        let featured = Self.selectFeaturedProviders(
            localMap: localSnapshots, cliMap: cachedCLIQuotas, sockMap: socketQuotas,
            tokens: lastTokenByProvider, ledgerByProvider: todayLedger.byProvider, now: now
        )

        self.cards = featured.map { provider in
            let ledger = todayLedger.byProvider[provider]
            let tokenCount = lastTokenByProvider[provider] ?? 0
            let resolved = Self.resolveBestPayload(
                for: provider, localMap: localSnapshots, cliMap: cachedCLIQuotas, sockMap: socketQuotas,
                claudeEnabled: claudeEnabled, agyEnabled: agyEnabled, now: now
            )
            return ProviderQuotaCardModel(
                provider: provider,
                planLabel: resolved.payload?.planLabel ?? localPlanBadges[provider],
                primaryWindow: resolved.payload?.primary,
                secondaryWindow: resolved.payload?.secondary,
                todaySessions: max(ledger?.sessions ?? 0, tokenCount > 0 ? 1 : 0),
                todayPrompts: ledger?.prompts ?? 0,
                todayToolCalls: ledger?.tools ?? 0,
                todayTokens: tokenCount,
                sourceTag: resolved.source,
                updatedAt: resolved.payload?.updatedAt,
                statusNote: statusNotes[provider]
            )
        }
    }

    nonisolated static func selectFeaturedProviders(
        localMap: [SessionProvider: ProviderQuotaPayload],
        cliMap: [SessionProvider: ProviderQuotaPayload],
        sockMap: [SessionProvider: ProviderQuotaPayload],
        tokens: [SessionProvider: Int],
        ledgerByProvider: [SessionProvider: ProviderActivityTotals]? = nil,
        now: Date
    ) -> [SessionProvider] {
        var result: [SessionProvider] = [.claude, .codex, .antigravity]
        let ledgerMap = ledgerByProvider ?? LocalActivityLedger.shared.snapshot(period: .today, now: now).byProvider

        func hasQuota(_ p: SessionProvider) -> Bool {
            if let s = sockMap[p], now.timeIntervalSince(s.updatedAt ?? now) < socketTTLSeconds { return true }
            return localMap[p] != nil || cliMap[p] != nil
        }

        if hasQuota(.cursor) { result.append(.cursor); return result }

        let extraCandidates: [SessionProvider] = [.windsurf, .copilot, .gemini, .opencode, .pi, .droid]
        if let quotaProvider = extraCandidates.first(where: hasQuota) {
            result.append(quotaProvider)
            return result
        }

        let cursorActivity = ledgerMap[.cursor]
        if AgentInstallCache.isInstalled(.cursor, now: now) || (cursorActivity?.prompts ?? 0) > 0 || (cursorActivity?.tools ?? 0) > 0 {
            result.append(.cursor)
            return result
        }

        let busiest = extraCandidates
            .map { prov -> (SessionProvider, Int) in
                let l = ledgerMap[prov]
                let score = ((l?.prompts ?? 0) + (l?.tools ?? 0)) * 10
                    + ((tokens[prov] ?? 0) > 0 ? 5 : 0)
                    + (AgentInstallCache.isInstalled(prov, now: now) ? 1 : 0)
                return (prov, score)
            }
            .filter { $0.1 > 0 }
            .max { $0.1 < $1.1 }?.0

        result.append(busiest ?? .cursor)
        return result
    }

    nonisolated private static func resolveBestPayload(
        for provider: SessionProvider,
        localMap: [SessionProvider: ProviderQuotaPayload],
        cliMap: [SessionProvider: ProviderQuotaPayload],
        sockMap: [SessionProvider: ProviderQuotaPayload],
        claudeEnabled: Bool,
        agyEnabled: Bool,
        now: Date
    ) -> (payload: ProviderQuotaPayload?, source: String) {
        var candidates: [(payload: ProviderQuotaPayload, source: String, updatedAt: Date)] = []

        if let local = localMap[provider], provider != .claude || claudeEnabled {
            candidates.append((local, local.source ?? (provider == .claude ? "statusline" : "local"), local.updatedAt ?? .distantPast))
        }
        if let cli = cliMap[provider], provider != .antigravity || agyEnabled {
            candidates.append((cli, cli.source ?? "cli", cli.updatedAt ?? .distantPast))
        }
        if let sock = sockMap[provider] {
            let ts = sock.updatedAt ?? now
            if now.timeIntervalSince(ts) < socketTTLSeconds {
                candidates.append((sock, "socket", ts))
            }
        }

        guard let freshest = candidates.max(by: { $0.updatedAt < $1.updatedAt }) else { return (nil, "activity") }
        return (freshest.payload, freshest.source)
    }

    nonisolated private static func loadDiskCache(from url: URL) -> [SessionProvider: ProviderQuotaPayload] {
        guard let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode([String: ProviderQuotaPayload].self, from: data) else { return [:] }
        var out: [SessionProvider: ProviderQuotaPayload] = [:]
        for (k, v) in raw { if let p = SessionProvider(rawValue: k) { out[p] = v } }
        return out
    }

    nonisolated private static func saveDiskCache(_ map: [SessionProvider: ProviderQuotaPayload], to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var raw: [String: ProviderQuotaPayload] = [:]
        for (k, v) in map { raw[k.rawValue] = v }
        if let data = try? JSONEncoder().encode(raw) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
