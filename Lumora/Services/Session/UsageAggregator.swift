//
//  UsageAggregator.swift
//  Lumora
//
//  Pure-Swift, local-only, incremental byte-offset AI usage & API-equivalent cost aggregator.
//  Scans Claude Code, Codex, Antigravity, and OpenCode (read-only SQLite) on demand with
//  SIGBUS-safe incremental reads, LRU-bounded file caching, and concurrent-scan coalescing.
//

import Combine
import Foundation
import SQLite3

nonisolated enum UsagePeriod: String, CaseIterable, Identifiable, Sendable {
    case today, sevenDays
    var id: String { rawValue }
    func shortTitle(isChinese: Bool) -> String {
        self == .today ? (isChinese ? "今日" : "Today") : (isChinese ? "近 7 天" : "7 Days")
    }
}

nonisolated struct ProviderUsageBreakdown: Equatable, Identifiable, Sendable {
    let provider: SessionProvider
    let totalTokens: Int
    let costUSD: Double
    let sessionCount: Int
    var turnCount: Int = 0
    var id: String { provider.rawValue }
}

nonisolated struct ProjectUsageItem: Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let provider: SessionProvider
    let totalTokens: Int
    let costUSD: Double
}

nonisolated struct ModelUsageBreakdown: Equatable, Identifiable, Sendable {
    let id: String
    let modelName: String
    let provider: SessionProvider
    let totalTokens: Int
    let costUSD: Double
    let turnCount: Int
}

nonisolated struct AIUsageSummary: Equatable, Sendable {
    let period: UsagePeriod
    let inputTokens: Int
    let outputTokens: Int
    let cacheReadTokens: Int
    let cacheCreationTokens: Int
    let estimatedCostUSD: Double
    let sessionCount: Int
    var turnCount: Int = 0
    let byProvider: [ProviderUsageBreakdown]
    var byModel: [ModelUsageBreakdown] = []
    let topProjects: [ProjectUsageItem]
    let scannedAt: Date

    var totalTokens: Int { inputTokens + outputTokens + cacheReadTokens + cacheCreationTokens }

    var cacheHitRatio: Double {
        let promptTotal = inputTokens + cacheReadTokens + cacheCreationTokens
        return promptTotal > 0 ? Double(cacheReadTokens) / Double(promptTotal) : 0
    }

    static func empty(period: UsagePeriod) -> AIUsageSummary {
        AIUsageSummary(
            period: period, inputTokens: 0, outputTokens: 0, cacheReadTokens: 0,
            cacheCreationTokens: 0, estimatedCostUSD: 0, sessionCount: 0,
            byProvider: [], topProjects: [], scannedAt: Date()
        )
    }
}

nonisolated struct ActivityLedgerSnapshot: Equatable, Sendable {
    let sessions: Int
    let prompts: Int
    let tools: Int
    let byProvider: [SessionProvider: ProviderActivityTotals]
    let topProjects: [LedgerProjectActivity]

    static let empty = ActivityLedgerSnapshot(sessions: 0, prompts: 0, tools: 0, byProvider: [:], topProjects: [])
}

nonisolated struct ProviderActivityTotals: Equatable, Sendable {
    let sessions: Int
    let prompts: Int
    let tools: Int
}

nonisolated enum ModelPricing {
    struct Rates: Sendable {
        let inputPerMillion: Double
        let outputPerMillion: Double
        let cacheReadPerMillion: Double
        let cacheWritePerMillion: Double
        let cacheWrite1hPerMillion: Double

        init(inputPerMillion: Double, outputPerMillion: Double, cacheReadPerMillion: Double,
             cacheWritePerMillion: Double, cacheWrite1hPerMillion: Double? = nil) {
            self.inputPerMillion = inputPerMillion
            self.outputPerMillion = outputPerMillion
            self.cacheReadPerMillion = cacheReadPerMillion
            self.cacheWritePerMillion = cacheWritePerMillion
            self.cacheWrite1hPerMillion = cacheWrite1hPerMillion ?? cacheWritePerMillion
        }
    }

    static func rates(for model: String?, promptTokens: Int = 0) -> Rates {
        let m = (model ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if m == "<synthetic>" || m == "synthetic" {
            return Rates(inputPerMillion: 0, outputPerMillion: 0, cacheReadPerMillion: 0, cacheWritePerMillion: 0, cacheWrite1hPerMillion: 0)
        }

        // 1. Anthropic Claude
        if m.contains("opus") {
            let legacy = ["claude-3-opus", "opus-3", "opus-4-2025", "opus-4-0", "opus-4.0", "opus-4-1", "opus-4.1"].contains { m.contains($0) }
            return legacy
                ? Rates(inputPerMillion: 15.0, outputPerMillion: 75.0, cacheReadPerMillion: 1.50, cacheWritePerMillion: 18.75, cacheWrite1hPerMillion: 30.0)
                : Rates(inputPerMillion: 5.0, outputPerMillion: 25.0, cacheReadPerMillion: 0.50, cacheWritePerMillion: 6.25, cacheWrite1hPerMillion: 10.0)
        }
        if m.contains("haiku") {
            let legacy = ["3-5-haiku", "3.5-haiku", "haiku-3", "3-haiku"].contains { m.contains($0) }
            return legacy
                ? Rates(inputPerMillion: 0.80, outputPerMillion: 4.0, cacheReadPerMillion: 0.08, cacheWritePerMillion: 1.0, cacheWrite1hPerMillion: 1.60)
                : Rates(inputPerMillion: 1.0, outputPerMillion: 5.0, cacheReadPerMillion: 0.10, cacheWritePerMillion: 1.25, cacheWrite1hPerMillion: 2.0)
        }
        if m.contains("sonnet") || m.contains("fable") || m.contains("claude") {
            return Rates(inputPerMillion: 3.0, outputPerMillion: 15.0, cacheReadPerMillion: 0.30, cacheWritePerMillion: 3.75, cacheWrite1hPerMillion: 6.0)
        }

        // 2. OpenAI GPT / Codex / o-series / Astra
        if m.contains("gpt") || m.contains("codex") || m.contains("astra") || m.contains("openai")
            || ["o1", "o3", "o4"].contains(where: { m.hasPrefix($0) || m.contains("/\($0)") }) {
            if m.contains("nano") { return Rates(inputPerMillion: 0.10, outputPerMillion: 0.40, cacheReadPerMillion: 0.025, cacheWritePerMillion: 0.10) }
            if m.contains("mini") { return Rates(inputPerMillion: 0.40, outputPerMillion: 1.60, cacheReadPerMillion: 0.10, cacheWritePerMillion: 0.40) }
            if m.contains("o3") || m.contains("o4") { return Rates(inputPerMillion: 2.0, outputPerMillion: 8.0, cacheReadPerMillion: 0.50, cacheWritePerMillion: 2.0) }
            if m.contains("gpt-4o") || m.contains("gpt-4.1") { return Rates(inputPerMillion: 2.50, outputPerMillion: 10.0, cacheReadPerMillion: 1.25, cacheWritePerMillion: 2.50) }
            if m.contains("gpt-5") || m.contains("gpt-6") || m.contains("codex") || m.contains("astra") {
                return Rates(inputPerMillion: 1.75, outputPerMillion: 14.0, cacheReadPerMillion: 0.175, cacheWritePerMillion: 1.75)
            }
            return Rates(inputPerMillion: 2.0, outputPerMillion: 12.0, cacheReadPerMillion: 0.25, cacheWritePerMillion: 2.0)
        }

        // 3. Google Gemini
        if ["gemini", "neon", "helium", "hydrogen", "carbon"].contains(where: { m.contains($0) }) {
            if m.contains("lite") { return Rates(inputPerMillion: 0.10, outputPerMillion: 0.40, cacheReadPerMillion: 0.025, cacheWritePerMillion: 0.10) }
            if m.contains("flash") || m.contains("hydrogen") || m.contains("carbon") {
                return Rates(inputPerMillion: 0.30, outputPerMillion: 2.50, cacheReadPerMillion: 0.075, cacheWritePerMillion: 0.30)
            }
            if promptTokens > 200_000 {
                return Rates(inputPerMillion: 2.50, outputPerMillion: 15.0, cacheReadPerMillion: 0.625, cacheWritePerMillion: 2.50)
            }
            return Rates(inputPerMillion: 1.25, outputPerMillion: 10.0, cacheReadPerMillion: 0.3125, cacheWritePerMillion: 1.25)
        }

        // 4. DeepSeek / Qwen / GLM / Kimi / MiniMax
        if m.contains("deepseek") {
            return (m.contains("r1") || m.contains("reasoner"))
                ? Rates(inputPerMillion: 0.55, outputPerMillion: 2.19, cacheReadPerMillion: 0.14, cacheWritePerMillion: 0.55)
                : Rates(inputPerMillion: 0.27, outputPerMillion: 1.10, cacheReadPerMillion: 0.07, cacheWritePerMillion: 0.27)
        }
        if m.contains("qwen") { return Rates(inputPerMillion: 0.40, outputPerMillion: 1.20, cacheReadPerMillion: 0.10, cacheWritePerMillion: 0.40) }
        if m.contains("glm") || m.contains("kimi") || m.contains("minimax") {
            return Rates(inputPerMillion: 0.60, outputPerMillion: 2.20, cacheReadPerMillion: 0.15, cacheWritePerMillion: 0.60)
        }
        return Rates(inputPerMillion: 2.0, outputPerMillion: 10.0, cacheReadPerMillion: 0.25, cacheWritePerMillion: 2.0)
    }

    static func canonicalDisplayName(for model: String?) -> String {
        guard var raw = model?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return "Unknown" }
        if let slash = raw.lastIndex(of: "/") { raw = String(raw[raw.index(after: slash)...]) }
        var tokens = raw.lowercased().split(separator: "-").map(String.init)
        while let last = tokens.last,
              ["high", "medium", "low", "xhigh", "tiered", "preview"].contains(last)
              || (last.count == 8 && last.allSatisfy(\.isNumber)) {
            tokens.removeLast()
        }
        guard !tokens.isEmpty else { return raw }

        var formatted: [String] = []
        var i = 0
        while i < tokens.count {
            let t = tokens[i]
            if i + 1 < tokens.count, t.allSatisfy(\.isNumber), tokens[i + 1].allSatisfy(\.isNumber) {
                formatted.append("\(t).\(tokens[i + 1])")
                i += 2
            } else if t == "gpt", i + 1 < tokens.count {
                formatted.append("GPT-\(tokens[i + 1])")
                i += 2
            } else {
                formatted.append(t.prefix(1).uppercased() + t.dropFirst())
                i += 1
            }
        }
        return formatted.joined(separator: " ")
    }

    static func contextWindowTokens(for model: String?) -> Int {
        let m = (model ?? "").lowercased()
        if ["[1m]", "1m", "gemini", "neon", "helium"].contains(where: { m.contains($0) }) { return 1_000_000 }
        if ["codex", "gpt-5", "gpt-6", "astra"].contains(where: { m.contains($0) }) { return 272_000 }
        return 200_000
    }

    static func estimateCostUSD(
        model: String?,
        inputTokens: Int,
        outputTokens: Int,
        cacheReadTokens: Int = 0,
        cacheCreationTokens: Int = 0,
        cacheCreation1hTokens: Int = 0
    ) -> Double {
        let r = rates(for: model, promptTokens: inputTokens + cacheReadTokens + cacheCreationTokens)
        return estimateCostUSD(
            rates: r,
            inputTokens: inputTokens,
            outputTokens: outputTokens,
            cacheReadTokens: cacheReadTokens,
            cacheCreationTokens: cacheCreationTokens,
            cacheCreation1hTokens: cacheCreation1hTokens
        )
    }

    static func estimateCostUSD(
        rates r: Rates,
        inputTokens: Int,
        outputTokens: Int,
        cacheReadTokens: Int,
        cacheCreationTokens: Int,
        cacheCreation1hTokens: Int
    ) -> Double {
        let clamped1h = min(cacheCreationTokens, max(0, cacheCreation1hTokens))
        let cache5m = max(0, cacheCreationTokens - clamped1h)
        return (Double(inputTokens) * r.inputPerMillion
                + Double(outputTokens) * r.outputPerMillion
                + Double(cacheReadTokens) * r.cacheReadPerMillion
                + Double(cache5m) * r.cacheWritePerMillion
                + Double(clamped1h) * r.cacheWrite1hPerMillion) / 1_000_000.0
    }

    static func formatUSD(_ value: Double) -> String {
        if value <= 0 { return "$0.00" }
        if value < 0.01 { return "<$0.01" }
        return value >= 100 ? String(format: "$%.0f", value) : String(format: "$%.2f", value)
    }
}

nonisolated final class UsageAggregator: @unchecked Sendable {
    static let shared = UsageAggregator()

    struct UsageEntry: Sendable {
        let timestamp: Date
        let model: String?
        let inputTokens: Int
        let outputTokens: Int
        let cacheReadTokens: Int
        let cacheCreationTokens: Int
        var cacheCreation1hTokens: Int = 0
        var sessionKey: String? = nil
    }

    private struct CodexParserCursor: Sendable {
        var modelName: String = "codex"
        var hasPrevTotal: Bool = false
        var prevTotalIn: Int = 0
        var prevCachedIn: Int = 0
        var prevCacheWrite: Int = 0
        var prevOutput: Int = 0
    }

    private struct CachedFileRecord: Sendable {
        var mtime: Date
        var size: Int
        var offset: UInt64
        var lastAccess: Date
        let provider: SessionProvider
        var projectName: String
        var entries: [UsageEntry]
        var claudeDedupIndex: [String: Int] = [:]
        var codexCursor: CodexParserCursor = CodexParserCursor()
        var agyLastModel: String = "gemini"
    }

    private struct CoalescedSummary: Sendable {
        let cachedAt: Date
        let summary: AIUsageSummary
    }

    private static let summaryCacheTTL: TimeInterval = 10.0
    private static let maxFileCacheEntries = 512
    private static let claudeNeedles: [[UInt8]] = [Array("\"usage\"".utf8)]
    private static let codexNeedles: [[UInt8]] = [
        Array("\"token_count\"".utf8), Array("\"session_meta\"".utf8), Array("\"turn_context\"".utf8)
    ]
    private static let agyNeedles: [[UInt8]] = [
        Array("\"input_tokens\"".utf8), Array("\"output_tokens\"".utf8)
    ]

    private let lock = NSLock()
    private let scanLock = NSLock()
    private var fileCache: [String: CachedFileRecord] = [:]
    private var summaryCache: [UsagePeriod: CoalescedSummary] = [:]

    private init() {}

    /// Collects both `.today` and `.sevenDays` in one serialized pass (coalesces concurrent callers).
    func collectBoth(
        now: Date = Date(),
        bypassSummaryCache: Bool = false
    ) -> (today: AIUsageSummary, sevenDays: AIUsageSummary) {
        if !bypassSummaryCache, let hit = freshSummaryPair(now: now) { return hit }

        scanLock.lock()
        defer { scanLock.unlock() }
        // Re-check after acquiring scanLock so coalesced callers reuse the just-completed scan
        if !bypassSummaryCache, let hit = freshSummaryPair(now: now) { return hit }

        let cal = Calendar.current
        let todayCutoff = cal.startOfDay(for: now)
        let sevenDayCutoff = cal.date(byAdding: .day, value: -6, to: todayCutoff) ?? now.addingTimeInterval(-604_800)

        let home = FileManager.default.homeDirectoryForCurrentUser
        var records: [CachedFileRecord] = []
        records.append(contentsOf: scanClaudeProjects(root: ClaudePaths.projectsDir, cutoff: sevenDayCutoff))
        records.append(contentsOf: scanCodexSessions(root: CodexPaths.defaultSessionsRoot, cutoff: sevenDayCutoff, now: now))
        records.append(contentsOf: scanAntigravityTranscripts(root: home.appendingPathComponent(".gemini/antigravity/brain"), cutoff: sevenDayCutoff))
        if let openCodeDB = Self.defaultOpenCodeDBURL() {
            records.append(contentsOf: scanOpenCodeDatabase(dbURL: openCodeDB, cutoff: sevenDayCutoff))
        }

        let todaySummary = Self.aggregate(records: records, period: .today, cutoff: todayCutoff, now: now)
        let sevenDaySummary = Self.aggregate(records: records, period: .sevenDays, cutoff: sevenDayCutoff, now: now)

        lock.lock()
        summaryCache[.today] = CoalescedSummary(cachedAt: now, summary: todaySummary)
        summaryCache[.sevenDays] = CoalescedSummary(cachedAt: now, summary: sevenDaySummary)
        lock.unlock()

        return (todaySummary, sevenDaySummary)
    }

    func collect(
        period: UsagePeriod,
        now: Date = Date(),
        claudeProjectsDir: URL? = nil,
        codexSessionsDir: URL? = nil,
        antigravityBrainDir: URL? = nil,
        openCodeDBURL: URL? = nil,
        bypassSummaryCache: Bool = false
    ) -> AIUsageSummary {
        if claudeProjectsDir == nil && codexSessionsDir == nil && antigravityBrainDir == nil && openCodeDBURL == nil {
            let both = collectBoth(now: now, bypassSummaryCache: bypassSummaryCache)
            return period == .today ? both.today : both.sevenDays
        }

        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: now)
        let cutoff = (period == .today)
            ? todayStart
            : (cal.date(byAdding: .day, value: -6, to: todayStart) ?? now.addingTimeInterval(-604_800))

        var records: [CachedFileRecord] = []
        records.append(contentsOf: scanClaudeProjects(root: claudeProjectsDir ?? ClaudePaths.projectsDir, cutoff: cutoff))
        records.append(contentsOf: scanCodexSessions(root: codexSessionsDir ?? CodexPaths.defaultSessionsRoot, cutoff: cutoff, now: now))
        if let agyRoot = antigravityBrainDir {
            records.append(contentsOf: scanAntigravityTranscripts(root: agyRoot, cutoff: cutoff))
        }
        if let openCodeDBURL {
            records.append(contentsOf: scanOpenCodeDatabase(dbURL: openCodeDBURL, cutoff: cutoff))
        }

        return Self.aggregate(records: records, period: period, cutoff: cutoff, now: now)
    }

    func invalidateSummaryCache() {
        lock.lock()
        summaryCache.removeAll()
        lock.unlock()
    }

    private func freshSummaryPair(now: Date) -> (today: AIUsageSummary, sevenDays: AIUsageSummary)? {
        lock.lock()
        defer { lock.unlock() }
        guard let t = summaryCache[.today], let s = summaryCache[.sevenDays],
              abs(now.timeIntervalSince(t.cachedAt)) < Self.summaryCacheTTL,
              abs(now.timeIntervalSince(s.cachedAt)) < Self.summaryCacheTTL else { return nil }
        return (t.summary, s.summary)
    }

    private static func aggregate(records: [CachedFileRecord], period: UsagePeriod, cutoff: Date, now: Date) -> AIUsageSummary {
        var totalIn = 0, totalOut = 0, totalCacheRead = 0, totalCacheCreate = 0
        var totalCost = 0.0, sessionCount = 0, totalTurns = 0

        var providerAgg: [SessionProvider: (tokens: Int, cost: Double, sessions: Int, turns: Int)] = [:]
        struct ProjectKey: Hashable { let name: String; let provider: SessionProvider }
        struct ModelKey: Hashable { let displayName: String; let provider: SessionProvider }
        var projectAgg: [ProjectKey: (tokens: Int, cost: Double)] = [:]
        var modelAgg: [ModelKey: (tokens: Int, cost: Double, turns: Int)] = [:]

        // Memoize expensive string normalization & pricing lookup per distinct raw model name
        var displayNameMemo: [String: String] = [:]
        var ratesShortMemo: [String: ModelPricing.Rates] = [:]
        var ratesLongMemo: [String: ModelPricing.Rates] = [:]

        for record in records {
            var fileTokens = 0, fileCost = 0.0, fileTurns = 0
            var distinctSessions = Set<String>()

            for entry in record.entries where entry.timestamp >= cutoff {
                let entryTokens = entry.inputTokens + entry.outputTokens + entry.cacheReadTokens + entry.cacheCreationTokens
                guard entryTokens > 0 else { continue }

                let rawModel = entry.model ?? ""
                let promptTotal = entry.inputTokens + entry.cacheReadTokens + entry.cacheCreationTokens
                let rates: ModelPricing.Rates
                if promptTotal > 200_000 {
                    if let cached = ratesLongMemo[rawModel] { rates = cached }
                    else { let r = ModelPricing.rates(for: entry.model, promptTokens: promptTotal); ratesLongMemo[rawModel] = r; rates = r }
                } else {
                    if let cached = ratesShortMemo[rawModel] { rates = cached }
                    else { let r = ModelPricing.rates(for: entry.model, promptTokens: promptTotal); ratesShortMemo[rawModel] = r; rates = r }
                }

                let entryCost = ModelPricing.estimateCostUSD(
                    rates: rates,
                    inputTokens: entry.inputTokens,
                    outputTokens: entry.outputTokens,
                    cacheReadTokens: entry.cacheReadTokens,
                    cacheCreationTokens: entry.cacheCreationTokens,
                    cacheCreation1hTokens: entry.cacheCreation1hTokens
                )
                totalIn += entry.inputTokens
                totalOut += entry.outputTokens
                totalCacheRead += entry.cacheReadTokens
                totalCacheCreate += entry.cacheCreationTokens
                fileTokens += entryTokens
                fileCost += entryCost
                fileTurns += 1
                if let sk = entry.sessionKey, !sk.isEmpty { distinctSessions.insert(sk) }

                let displayName: String
                if let cached = displayNameMemo[rawModel] { displayName = cached }
                else { let d = ModelPricing.canonicalDisplayName(for: entry.model); displayNameMemo[rawModel] = d; displayName = d }

                let mKey = ModelKey(displayName: displayName, provider: record.provider)
                var ma = modelAgg[mKey] ?? (0, 0, 0)
                ma.tokens += entryTokens; ma.cost += entryCost; ma.turns += 1
                modelAgg[mKey] = ma
            }

            guard fileTokens > 0 else { continue }
            let recordSessions = max(1, distinctSessions.count)
            sessionCount += recordSessions
            totalTurns += fileTurns
            totalCost += fileCost

            var pa = providerAgg[record.provider] ?? (0, 0, 0, 0)
            pa.tokens += fileTokens; pa.cost += fileCost; pa.sessions += recordSessions; pa.turns += fileTurns
            providerAgg[record.provider] = pa

            let pKey = ProjectKey(name: record.projectName, provider: record.provider)
            var pja = projectAgg[pKey] ?? (0, 0)
            pja.tokens += fileTokens; pja.cost += fileCost
            projectAgg[pKey] = pja
        }

        let providers = providerAgg.map { prov, v in
            ProviderUsageBreakdown(provider: prov, totalTokens: v.tokens, costUSD: v.cost, sessionCount: v.sessions, turnCount: v.turns)
        }.sorted { $0.totalTokens > $1.totalTokens }

        let models = modelAgg.map { key, v in
            ModelUsageBreakdown(id: "\(key.provider.rawValue):\(key.displayName)", modelName: key.displayName,
                                provider: key.provider, totalTokens: v.tokens, costUSD: v.cost, turnCount: v.turns)
        }.sorted { $0.costUSD > $1.costUSD }

        let projects = projectAgg.map { key, v in
            ProjectUsageItem(id: "\(key.provider.rawValue):\(key.name)", name: key.name,
                             provider: key.provider, totalTokens: v.tokens, costUSD: v.cost)
        }.sorted { $0.totalTokens > $1.totalTokens }

        return AIUsageSummary(
            period: period, inputTokens: totalIn, outputTokens: totalOut,
            cacheReadTokens: totalCacheRead, cacheCreationTokens: totalCacheCreate,
            estimatedCostUSD: totalCost, sessionCount: sessionCount, turnCount: totalTurns,
            byProvider: providers, byModel: Array(models.prefix(6)), topProjects: Array(projects.prefix(4)),
            scannedAt: now
        )
    }

    // MARK: - Unified Incremental JSONL Cache Loader (SIGBUS-Safe, O(delta) on Growing Logs)

    private func loadIncrementalJSONL(
        file: URL,
        mtime: Date,
        size: Int,
        provider: SessionProvider,
        fallbackProject: String,
        parseDelta: (Data, inout CachedFileRecord) -> Void
    ) -> CachedFileRecord {
        let key = file.path
        let existing = cachedRecord(for: key)
        if var hit = existing, hit.mtime == mtime, hit.size == size {
            hit.lastAccess = Date()
            return hit
        }

        let fileSize = UInt64(size)
        var record: CachedFileRecord
        let startOffset: UInt64
        if let prev = existing, fileSize >= prev.offset, prev.provider == provider {
            record = prev
            startOffset = prev.offset
        } else {
            record = CachedFileRecord(
                mtime: mtime, size: 0, offset: 0, lastAccess: Date(),
                provider: provider, projectName: fallbackProject, entries: []
            )
            startOffset = 0
        }

        if let delta = JSONLByteScanner.readCompleteDelta(of: file, fromOffset: startOffset) {
            parseDelta(delta.data, &record)
            record.offset = delta.newOffset
        }
        record.mtime = mtime
        record.size = size
        record.lastAccess = Date()
        storeCachedRecord(record, for: key)
        return record
    }

    // MARK: - Claude JSONL Scanner (Recursive + Incremental + message.id Deduplicated)

    private func scanClaudeProjects(root: URL, cutoff: Date) -> [CachedFileRecord] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path),
              let projectDirs = try? fm.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
              ) else { return [] }

        var results: [CachedFileRecord] = []
        for dir in projectDirs {
            guard (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            let fallbackProject = Self.readableProjectName(fromEncodedDir: dir.lastPathComponent)
            guard let enumerator = fm.enumerator(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for case let file as URL in enumerator {
                guard file.pathExtension == "jsonl",
                      let vals = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
                      vals.isRegularFile == true,
                      let mtime = vals.contentModificationDate,
                      let size = vals.fileSize, size > 0, mtime >= cutoff else { continue }

                let record = loadIncrementalJSONL(file: file, mtime: mtime, size: size, provider: .claude, fallbackProject: fallbackProject) { data, rec in
                    Self.consumeClaudeDelta(data, fallbackDate: mtime, record: &rec)
                }
                results.append(record)
            }
        }
        return results
    }

    private static func consumeClaudeDelta(_ data: Data, fallbackDate: Date, record: inout CachedFileRecord) {
        JSONLByteScanner.enumerateMatchingLines(in: data, needles: claudeNeedles) { lineData in
            guard let json = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else { return }

            if let cwd = json["cwd"] as? String, !cwd.isEmpty {
                let candidate = (cwd as NSString).lastPathComponent
                if !candidate.isEmpty { record.projectName = candidate }
            }
            if let rowType = json["type"] as? String, rowType != "assistant" { return }
            guard let message = json["message"] as? [String: Any],
                  let usage = message["usage"] as? [String: Any] else { return }

            let model = message["model"] as? String
            if let m = model?.lowercased(), m == "<synthetic>" || m == "synthetic" { return }

            let input = usage["input_tokens"] as? Int ?? 0
            let output = usage["output_tokens"] as? Int ?? 0
            let cacheRead = usage["cache_read_input_tokens"] as? Int ?? 0
            let cacheCreate = usage["cache_creation_input_tokens"] as? Int ?? 0
            let ccDetail = usage["cache_creation"] as? [String: Any]
            let cacheCreate1h = ccDetail?["ephemeral_1h_input_tokens"] as? Int ?? 0
            guard (input + output + cacheRead + cacheCreate) > 0 else { return }

            let ts = (json["timestamp"] as? String).flatMap(FastDateParser.parseISO8601) ?? fallbackDate
            let entry = UsageEntry(
                timestamp: ts, model: model, inputTokens: input, outputTokens: output,
                cacheReadTokens: cacheRead, cacheCreationTokens: cacheCreate, cacheCreation1hTokens: cacheCreate1h
            )

            let dedupKey = (message["id"] as? String).flatMap { $0.isEmpty ? nil : "msg:\($0)" }
                ?? (json["requestId"] as? String).flatMap { $0.isEmpty ? nil : "req:\($0)" }
            if let dedupKey {
                if let idx = record.claudeDedupIndex[dedupKey] {
                    let prev = record.entries[idx]
                    let prevTotal = prev.inputTokens + prev.outputTokens + prev.cacheReadTokens + prev.cacheCreationTokens
                    if output >= prev.outputTokens || (input + output + cacheRead + cacheCreate) >= prevTotal {
                        record.entries[idx] = entry
                    }
                } else {
                    record.claudeDedupIndex[dedupKey] = record.entries.count
                    record.entries.append(entry)
                }
            } else {
                record.entries.append(entry)
            }
        }
    }

    // MARK: - Codex JSONL Scanner (Incremental + Safe Monotonic Delta Attribution)

    private func scanCodexSessions(root: URL, cutoff: Date, now: Date) -> [CachedFileRecord] {
        let fm = FileManager.default
        var results: [CachedFileRecord] = []
        for dir in CodexPaths.recentDateDirectories(under: root, days: 14, now: now) {
            guard let files = try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey], options: [.skipsHiddenFiles]
            ) else { continue }
            for file in files where file.pathExtension == "jsonl" && file.lastPathComponent.hasPrefix("rollout-") {
                guard let vals = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                      let mtime = vals.contentModificationDate,
                      let size = vals.fileSize, size > 0, mtime >= cutoff else { continue }
                let record = loadIncrementalJSONL(file: file, mtime: mtime, size: size, provider: .codex, fallbackProject: "Codex") { data, rec in
                    Self.consumeCodexDelta(data, fallbackDate: mtime, record: &rec)
                }
                results.append(record)
            }
        }
        return results
    }

    private static func consumeCodexDelta(_ data: Data, fallbackDate: Date, record: inout CachedFileRecord) {
        JSONLByteScanner.enumerateMatchingLines(in: data, needles: codexNeedles, maxLineBytes: 65_536) { lineData in
            guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let type = obj["type"] as? String else { return }
            let payload = obj["payload"] as? [String: Any] ?? [:]

            if type == "session_meta" {
                if let cwd = payload["cwd"] as? String, !cwd.isEmpty {
                    let candidate = (cwd as NSString).lastPathComponent
                    if !candidate.isEmpty { record.projectName = candidate }
                }
                if let m = payload["model"] as? String, !m.isEmpty { record.codexCursor.modelName = m }
            } else if type == "turn_context", let m = payload["model"] as? String, !m.isEmpty {
                record.codexCursor.modelName = m
            } else if type == "event_msg", (payload["type"] as? String) == "token_count" {
                let ts = (obj["timestamp"] as? String).flatMap(FastDateParser.parseISO8601) ?? fallbackDate
                let info = payload["info"] as? [String: Any] ?? [:]

                if let total = info["total_token_usage"] as? [String: Any] {
                    let totalIn = total["input_tokens"] as? Int ?? 0
                    let cached = total["cached_input_tokens"] as? Int ?? 0
                    let cacheWrite = total["cache_write_input_tokens"] as? Int ?? 0
                    let out = total["output_tokens"] as? Int ?? 0

                    let c = record.codexCursor
                    let isCounterReset = c.hasPrevTotal && totalIn < c.prevTotalIn && out < c.prevOutput
                    let deltaIn: Int
                    let deltaCached: Int
                    let deltaCacheWrite: Int
                    let deltaOut: Int

                    if c.hasPrevTotal && !isCounterReset {
                        let dTotalIn = max(0, totalIn - c.prevTotalIn)
                        deltaCached = max(0, cached - c.prevCachedIn)
                        deltaCacheWrite = max(0, cacheWrite - c.prevCacheWrite)
                        deltaIn = max(0, dTotalIn - deltaCached - deltaCacheWrite)
                        deltaOut = max(0, out - c.prevOutput)
                    } else {
                        deltaCached = cached
                        deltaCacheWrite = cacheWrite
                        deltaIn = max(0, totalIn - cached - cacheWrite)
                        deltaOut = out
                    }

                    record.codexCursor.prevTotalIn = totalIn
                    record.codexCursor.prevCachedIn = cached
                    record.codexCursor.prevCacheWrite = cacheWrite
                    record.codexCursor.prevOutput = out
                    record.codexCursor.hasPrevTotal = true

                    if (deltaIn + deltaCached + deltaCacheWrite + deltaOut) > 0 {
                        record.entries.append(UsageEntry(
                            timestamp: ts, model: record.codexCursor.modelName,
                            inputTokens: deltaIn, outputTokens: deltaOut,
                            cacheReadTokens: deltaCached, cacheCreationTokens: deltaCacheWrite
                        ))
                    }
                } else if let last = info["last_token_usage"] as? [String: Any] {
                    let totalIn = last["input_tokens"] as? Int ?? 0
                    let cached = last["cached_input_tokens"] as? Int ?? 0
                    let cacheWrite = last["cache_write_input_tokens"] as? Int ?? 0
                    let nonCachedIn = max(0, totalIn - cached - cacheWrite)
                    let out = last["output_tokens"] as? Int ?? 0
                    if (nonCachedIn + cached + cacheWrite + out) > 0 {
                        record.entries.append(UsageEntry(
                            timestamp: ts, model: record.codexCursor.modelName,
                            inputTokens: nonCachedIn, outputTokens: out,
                            cacheReadTokens: cached, cacheCreationTokens: cacheWrite
                        ))
                    }
                }
            }
        }
    }

    // MARK: - Antigravity Local Transcript Scanner (Incremental)

    private func scanAntigravityTranscripts(root: URL, cutoff: Date) -> [CachedFileRecord] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path),
              let convDirs = try? fm.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
              ) else { return [] }

        var results: [CachedFileRecord] = []
        for dir in convDirs {
            guard (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            let transcript = dir.appendingPathComponent(".system_generated/logs/transcript.jsonl")
            guard fm.fileExists(atPath: transcript.path),
                  let vals = try? transcript.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                  let mtime = vals.contentModificationDate,
                  let size = vals.fileSize, size > 0, mtime >= cutoff else { continue }

            let record = loadIncrementalJSONL(file: transcript, mtime: mtime, size: size, provider: .antigravity, fallbackProject: "Antigravity") { data, rec in
                Self.consumeAntigravityDelta(data, fallbackDate: mtime, record: &rec)
            }
            if !record.entries.isEmpty { results.append(record) }
        }
        return results
    }

    private static func consumeAntigravityDelta(_ data: Data, fallbackDate: Date, record: inout CachedFileRecord) {
        JSONLByteScanner.enumerateMatchingLines(in: data, needles: agyNeedles) { lineData in
            guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else { return }
            if let explicitModel = obj["model"] as? String, !explicitModel.isEmpty {
                record.agyLastModel = explicitModel
            }
            let input = obj["input_tokens"] as? Int ?? 0
            let output = obj["output_tokens"] as? Int ?? 0
            let cacheRead = obj["cache_read_tokens"] as? Int ?? 0
            let cacheCreate = obj["cache_creation_tokens"] as? Int ?? 0
            guard (input + output + cacheRead + cacheCreate) > 0 else { return }

            let ts = (obj["created_at"] as? String).flatMap(FastDateParser.parseISO8601) ?? fallbackDate
            let effectiveModel = (obj["model"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? record.agyLastModel
            record.entries.append(UsageEntry(
                timestamp: ts, model: effectiveModel, inputTokens: input, outputTokens: output,
                cacheReadTokens: cacheRead, cacheCreationTokens: cacheCreate
            ))
        }
    }

    // MARK: - OpenCode Read-Only SQLite Scanner (WAL-Aware + Cutoff-Pruned)

    private static func defaultOpenCodeDBURL() -> URL? {
        let fm = FileManager.default
        let base: URL
        if let xdg = ProcessInfo.processInfo.environment["XDG_DATA_HOME"], !xdg.isEmpty {
            base = URL(fileURLWithPath: (xdg as NSString).expandingTildeInPath)
        } else {
            base = fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/share")
        }
        let db = base.appendingPathComponent("opencode/opencode.db")
        return fm.fileExists(atPath: db.path) ? db : nil
    }

    private func scanOpenCodeDatabase(dbURL: URL, cutoff: Date) -> [CachedFileRecord] {
        guard let vals = try? dbURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let dbMtime = vals.contentModificationDate,
              let dbSize = vals.fileSize, dbSize > 0 else { return [] }

        // Incorporate WAL file mtime/size so live OpenCode writes are detected immediately
        let walURL = URL(fileURLWithPath: dbURL.path + "-wal")
        let walVals = try? walURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let effectiveMtime = max(dbMtime, walVals?.contentModificationDate ?? .distantPast)
        let effectiveSize = dbSize &+ (walVals?.fileSize ?? 0)
        guard effectiveMtime >= cutoff else { return [] }

        if let cached = cachedRecord(for: dbURL.path), cached.mtime == effectiveMtime, cached.size == effectiveSize {
            return cached.entries.isEmpty ? [] : [cached]
        }

        let entries = Self.readOpenCodeUsageEntries(dbURL: dbURL, cutoff: cutoff)
        let record = CachedFileRecord(
            mtime: effectiveMtime, size: effectiveSize, offset: 0, lastAccess: Date(),
            provider: .opencode, projectName: "OpenCode", entries: entries
        )
        storeCachedRecord(record, for: dbURL.path)
        return entries.isEmpty ? [] : [record]
    }

    static func readOpenCodeUsageEntries(dbURL: URL, cutoff: Date = .distantPast) -> [UsageEntry] {
        SQLiteReadOnly.withDatabase(at: dbURL) { db in
            let cutoffSec = Int64(max(0, cutoff.timeIntervalSince1970))
            let cutoffMs = cutoffSec * 1000
            let queries = [
                "SELECT session_id, time_created, data FROM message WHERE ((time_created >= ?1 AND time_created < 10000000000) OR time_created >= ?2) AND data LIKE '%\"tokens\"%' ORDER BY time_created DESC LIMIT 2000",
                "SELECT session_id, created_at, data FROM session_message WHERE ((created_at >= ?1 AND created_at < 10000000000) OR created_at >= ?2) AND data LIKE '%\"tokens\"%' ORDER BY created_at DESC LIMIT 2000"
            ]

            for sql in queries {
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { continue }
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_int64(stmt, 1, cutoffSec)
                sqlite3_bind_int64(stmt, 2, cutoffMs)

                var out: [UsageEntry] = []
                while sqlite3_step(stmt) == SQLITE_ROW {
                    let sessionId = sqlite3_column_text(stmt, 0).map { String(cString: $0) }
                    let rawTime = sqlite3_column_int64(stmt, 1)
                    let seconds: TimeInterval = rawTime > 10_000_000_000 ? Double(rawTime) / 1000.0 : Double(rawTime)
                    guard seconds > 1_000_000_000 else { continue }
                    guard let dataPtr = sqlite3_column_text(stmt, 2) else { continue }
                    let byteLen = Int(sqlite3_column_bytes(stmt, 2))
                    let jsonData = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: dataPtr), count: byteLen, deallocator: .none)
                    guard let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
                          let tokens = obj["tokens"] as? [String: Any] else { continue }

                    let input = tokens["input"] as? Int ?? 0
                    let output = (tokens["output"] as? Int ?? 0) + (tokens["reasoning"] as? Int ?? 0)
                    let cache = tokens["cache"] as? [String: Any]
                    let cacheRead = cache?["read"] as? Int ?? 0
                    let cacheWrite = cache?["write"] as? Int ?? 0
                    guard (input + output + cacheRead + cacheWrite) > 0 else { continue }

                    let model = (obj["modelID"] as? String) ?? (obj["model"] as? String)
                    out.append(UsageEntry(
                        timestamp: Date(timeIntervalSince1970: seconds), model: model,
                        inputTokens: input, outputTokens: output,
                        cacheReadTokens: cacheRead, cacheCreationTokens: cacheWrite,
                        sessionKey: sessionId
                    ))
                }
                return out
            }
            return []
        } ?? []
    }

    // MARK: - LRU-Bounded Cache & Project Name Helpers

    private func cachedRecord(for path: String) -> CachedFileRecord? {
        lock.lock()
        defer { lock.unlock() }
        return fileCache[path]
    }

    private func storeCachedRecord(_ record: CachedFileRecord, for path: String) {
        lock.lock()
        defer { lock.unlock() }
        if fileCache.count >= Self.maxFileCacheEntries, fileCache[path] == nil {
            let evictKeys = fileCache.sorted { $0.value.lastAccess < $1.value.lastAccess }.prefix(128).map(\.key)
            for k in evictKeys { fileCache.removeValue(forKey: k) }
        }
        fileCache[path] = record
    }

    static func readableProjectName(fromEncodedDir encoded: String) -> String {
        for marker in ["-GitHub-", "-Projects-", "-Repos-", "-Workspace-", "-Code-", "-dev-", "-src-"] {
            if let range = encoded.range(of: marker, options: .caseInsensitive) {
                let tail = String(encoded[range.upperBound...])
                if !tail.isEmpty { return tail }
            }
        }
        let parts = encoded.split(separator: "-", omittingEmptySubsequences: true)
        return parts.last.map(String.init) ?? encoded
    }
}

@MainActor
final class AIUsageStore: ObservableObject {
    @Published private(set) var summaries: [UsagePeriod: AIUsageSummary] = [
        .today: .empty(period: .today),
        .sevenDays: .empty(period: .sevenDays)
    ]
    @Published private(set) var ledgers: [UsagePeriod: ActivityLedgerSnapshot] = [
        .today: .empty,
        .sevenDays: .empty
    ]
    @Published var period: UsagePeriod = .today
    @Published private(set) var isLoading = false

    var summary: AIUsageSummary { summaries[period] ?? .empty(period: period) }
    var ledgerSnapshot: ActivityLedgerSnapshot { ledgers[period] ?? .empty }

    private var refreshTask: Task<Void, Never>?
    private var refreshGeneration: UInt64 = 0

    func setPeriod(_ newPeriod: UsagePeriod) {
        guard period != newPeriod else { return }
        period = newPeriod
    }

    func refresh(forceRescan: Bool = false, isPeriodicTick: Bool = false) {
        if isPeriodicTick, refreshTask != nil { return }
        refreshTask?.cancel()
        refreshGeneration &+= 1
        let gen = refreshGeneration
        if !isPeriodicTick { isLoading = true }

        refreshTask = Task.detached(priority: .utility) { [weak self] in
            let now = Date()
            let both = UsageAggregator.shared.collectBoth(now: now, bypassSummaryCache: forceRescan)
            let todayLedger = LocalActivityLedger.shared.snapshot(period: .today, now: now)
            let sevenDayLedger = LocalActivityLedger.shared.snapshot(period: .sevenDays, now: now)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.refreshGeneration == gen else { return }
                self.summaries[.today] = both.today
                self.summaries[.sevenDays] = both.sevenDays
                self.ledgers[.today] = todayLedger
                self.ledgers[.sevenDays] = sevenDayLedger
                self.isLoading = false
                self.refreshTask = nil
            }
        }
    }

    func cancel() {
        refreshGeneration &+= 1
        refreshTask?.cancel()
        refreshTask = nil
        isLoading = false
    }
}
