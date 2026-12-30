//
//  UsageAggregator.swift
//  Lumora
//
//  100% pure-Swift, local-only, off-main-thread AI usage & cost aggregator.
//  Scans Claude Code (~/.claude/projects) and Codex (~/.codex/sessions) JSONL logs
//  strictly on demand with (mtime, size) file caching and zero idle polling.
//

import Combine
import Foundation

nonisolated enum UsagePeriod: String, CaseIterable, Identifiable, Sendable {
    case today
    case sevenDays

    var id: String { rawValue }

    func shortTitle(isChinese: Bool) -> String {
        switch self {
        case .today:     return isChinese ? "今日" : "Today"
        case .sevenDays: return isChinese ? "近 7 天" : "7 Days"
        }
    }
}

nonisolated struct ProviderUsageBreakdown: Equatable, Identifiable, Sendable {
    let provider: SessionProvider
    let totalTokens: Int
    let costUSD: Double
    let sessionCount: Int

    var id: String { provider.rawValue }
}

nonisolated struct ProjectUsageItem: Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let provider: SessionProvider
    let totalTokens: Int
    let costUSD: Double
}

nonisolated struct AIUsageSummary: Equatable, Sendable {
    let period: UsagePeriod
    let inputTokens: Int
    let outputTokens: Int
    let cacheReadTokens: Int
    let cacheCreationTokens: Int
    let estimatedCostUSD: Double
    let sessionCount: Int
    let byProvider: [ProviderUsageBreakdown]
    let topProjects: [ProjectUsageItem]
    let scannedAt: Date

    var totalTokens: Int {
        inputTokens + outputTokens + cacheReadTokens + cacheCreationTokens
    }

    var cacheHitRatio: Double {
        let promptTotal = inputTokens + cacheReadTokens + cacheCreationTokens
        guard promptTotal > 0 else { return 0 }
        return Double(cacheReadTokens) / Double(promptTotal)
    }

    static func empty(period: UsagePeriod) -> AIUsageSummary {
        AIUsageSummary(
            period: period,
            inputTokens: 0,
            outputTokens: 0,
            cacheReadTokens: 0,
            cacheCreationTokens: 0,
            estimatedCostUSD: 0,
            sessionCount: 0,
            byProvider: [],
            topProjects: [],
            scannedAt: Date()
        )
    }
}

nonisolated enum ModelPricing {
    struct Rates: Sendable {
        let inputPerMillion: Double
        let outputPerMillion: Double
        let cacheReadPerMillion: Double
        let cacheWritePerMillion: Double
    }

    static func rates(for model: String?) -> Rates {
        let m = (model ?? "").lowercased()
        if m.contains("opus") {
            return Rates(inputPerMillion: 15.0, outputPerMillion: 75.0, cacheReadPerMillion: 1.5, cacheWritePerMillion: 18.75)
        }
        if m.contains("haiku") {
            return Rates(inputPerMillion: 0.8, outputPerMillion: 4.0, cacheReadPerMillion: 0.08, cacheWritePerMillion: 1.0)
        }
        if m.contains("sonnet") || m.contains("claude") {
            return Rates(inputPerMillion: 3.0, outputPerMillion: 15.0, cacheReadPerMillion: 0.30, cacheWritePerMillion: 3.75)
        }
        if m.contains("o3") || m.contains("o4") {
            return Rates(inputPerMillion: 2.0, outputPerMillion: 8.0, cacheReadPerMillion: 0.50, cacheWritePerMillion: 2.0)
        }
        if m.contains("gpt-5") || m.contains("codex") || m.contains("gpt-4") {
            return Rates(inputPerMillion: 1.75, outputPerMillion: 14.0, cacheReadPerMillion: 0.175, cacheWritePerMillion: 1.75)
        }
        if m.contains("gemini") {
            return Rates(inputPerMillion: 1.25, outputPerMillion: 10.0, cacheReadPerMillion: 0.31, cacheWritePerMillion: 1.25)
        }
        return Rates(inputPerMillion: 3.0, outputPerMillion: 15.0, cacheReadPerMillion: 0.30, cacheWritePerMillion: 3.75)
    }

    static func contextWindowTokens(for model: String?) -> Int {
        let m = (model ?? "").lowercased()
        if m.contains("[1m]") || m.contains("1m") || m.contains("gemini") {
            return 1_000_000
        }
        if m.contains("codex") || m.contains("gpt-5") {
            return 272_000
        }
        return 200_000
    }

    static func estimateCostUSD(
        model: String?,
        inputTokens: Int,
        outputTokens: Int,
        cacheReadTokens: Int = 0,
        cacheCreationTokens: Int = 0
    ) -> Double {
        let r = rates(for: model)
        let million = 1_000_000.0
        return (Double(inputTokens) * r.inputPerMillion
                + Double(outputTokens) * r.outputPerMillion
                + Double(cacheReadTokens) * r.cacheReadPerMillion
                + Double(cacheCreationTokens) * r.cacheWritePerMillion) / million
    }

    static func formatUSD(_ value: Double) -> String {
        if value <= 0 { return "$0.00" }
        if value < 0.01 { return "<$0.01" }
        if value >= 100 { return String(format: "$%.0f", value) }
        return String(format: "$%.2f", value)
    }
}

nonisolated final class UsageAggregator: @unchecked Sendable {
    static let shared = UsageAggregator()

    private struct CachedFileRecord: Sendable {
        let mtime: Date
        let size: Int
        let provider: SessionProvider
        let projectName: String
        let entries: [UsageEntry]
    }

    struct UsageEntry: Sendable {
        let timestamp: Date
        let model: String?
        let inputTokens: Int
        let outputTokens: Int
        let cacheReadTokens: Int
        let cacheCreationTokens: Int
    }

    private let lock = NSLock()
    private var fileCache: [String: CachedFileRecord] = [:]

    private init() {}

    func collect(
        period: UsagePeriod,
        now: Date = Date(),
        claudeProjectsDir: URL? = nil,
        codexSessionsDir: URL? = nil
    ) -> AIUsageSummary {
        let cal = Calendar.current
        let cutoff: Date
        switch period {
        case .today:
            cutoff = cal.startOfDay(for: now)
        case .sevenDays:
            cutoff = cal.date(byAdding: .day, value: -6, to: cal.startOfDay(for: now)) ?? now.addingTimeInterval(-604_800)
        }

        let claudeRoot = claudeProjectsDir ?? ClaudePaths.projectsDir
        let codexRoot = codexSessionsDir ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions")

        var records: [CachedFileRecord] = []
        records.append(contentsOf: scanClaudeProjects(root: claudeRoot, cutoff: cutoff))
        records.append(contentsOf: scanCodexSessions(root: codexRoot, cutoff: cutoff, now: now))

        return Self.aggregate(records: records, period: period, cutoff: cutoff, now: now)
    }

    private static func aggregate(
        records: [CachedFileRecord],
        period: UsagePeriod,
        cutoff: Date,
        now: Date
    ) -> AIUsageSummary {
        var totalIn = 0
        var totalOut = 0
        var totalCacheRead = 0
        var totalCacheCreate = 0
        var totalCost = 0.0
        var sessionCount = 0

        var providerTokens: [SessionProvider: Int] = [:]
        var providerCost: [SessionProvider: Double] = [:]
        var providerSessions: [SessionProvider: Int] = [:]

        struct ProjectKey: Hashable {
            let name: String
            let provider: SessionProvider
        }
        var projectTokens: [ProjectKey: Int] = [:]
        var projectCost: [ProjectKey: Double] = [:]

        for record in records {
            var fileTokens = 0
            var fileCost = 0.0
            for entry in record.entries where entry.timestamp >= cutoff {
                let entryTokens = entry.inputTokens + entry.outputTokens + entry.cacheReadTokens + entry.cacheCreationTokens
                guard entryTokens > 0 else { continue }
                let entryCost = ModelPricing.estimateCostUSD(
                    model: entry.model,
                    inputTokens: entry.inputTokens,
                    outputTokens: entry.outputTokens,
                    cacheReadTokens: entry.cacheReadTokens,
                    cacheCreationTokens: entry.cacheCreationTokens
                )
                totalIn += entry.inputTokens
                totalOut += entry.outputTokens
                totalCacheRead += entry.cacheReadTokens
                totalCacheCreate += entry.cacheCreationTokens
                fileTokens += entryTokens
                fileCost += entryCost
            }

            guard fileTokens > 0 else { continue }
            sessionCount += 1
            totalCost += fileCost

            providerTokens[record.provider, default: 0] += fileTokens
            providerCost[record.provider, default: 0] += fileCost
            providerSessions[record.provider, default: 0] += 1

            let key = ProjectKey(name: record.projectName, provider: record.provider)
            projectTokens[key, default: 0] += fileTokens
            projectCost[key, default: 0] += fileCost
        }

        let providers = providerTokens.keys.map { provider in
            ProviderUsageBreakdown(
                provider: provider,
                totalTokens: providerTokens[provider] ?? 0,
                costUSD: providerCost[provider] ?? 0,
                sessionCount: providerSessions[provider] ?? 0
            )
        }.sorted { $0.totalTokens > $1.totalTokens }

        let projects = projectTokens.keys.map { key in
            ProjectUsageItem(
                id: "\(key.provider.rawValue):\(key.name)",
                name: key.name,
                provider: key.provider,
                totalTokens: projectTokens[key] ?? 0,
                costUSD: projectCost[key] ?? 0
            )
        }.sorted { $0.totalTokens > $1.totalTokens }.prefix(4)

        return AIUsageSummary(
            period: period,
            inputTokens: totalIn,
            outputTokens: totalOut,
            cacheReadTokens: totalCacheRead,
            cacheCreationTokens: totalCacheCreate,
            estimatedCostUSD: totalCost,
            sessionCount: sessionCount,
            byProvider: providers,
            topProjects: Array(projects),
            scannedAt: now
        )
    }

    // MARK: - Claude JSONL Scanner

    private func scanClaudeProjects(root: URL, cutoff: Date) -> [CachedFileRecord] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path),
              let projectDirs = try? fm.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
              ) else { return [] }

        var results: [CachedFileRecord] = []
        for dir in projectDirs {
            guard (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                  let files = try? fm.contentsOfDirectory(
                    at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey], options: [.skipsHiddenFiles]
                  ) else { continue }

            let fallbackProject = Self.readableProjectName(fromEncodedDir: dir.lastPathComponent)
            for file in files where file.pathExtension == "jsonl" {
                guard let vals = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                      let mtime = vals.contentModificationDate,
                      let size = vals.fileSize, size > 0,
                      mtime >= cutoff else { continue }

                if let cached = cachedRecord(for: file.path, mtime: mtime, size: size) {
                    results.append(cached)
                    continue
                }

                let parsed = Self.parseClaudeFile(url: file, fallbackProject: fallbackProject, fallbackDate: mtime)
                let record = CachedFileRecord(
                    mtime: mtime,
                    size: size,
                    provider: .claude,
                    projectName: parsed.projectName,
                    entries: parsed.entries
                )
                storeCachedRecord(record, for: file.path)
                results.append(record)
            }
        }
        return results
    }

    static func parseClaudeFile(url: URL, fallbackProject: String, fallbackDate: Date) -> (projectName: String, entries: [UsageEntry]) {
        guard let data = try? Data(contentsOf: url),
              let content = String(data: data, encoding: .utf8) else {
            return (fallbackProject, [])
        }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoFallback = ISO8601DateFormatter()

        var projectName = fallbackProject
        var entries: [UsageEntry] = []

        for line in content.split(separator: "\n", omittingEmptySubsequences: true) {
            guard line.contains("\"usage\""),
                  let lineData = line.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else { continue }

            if let cwd = json["cwd"] as? String, !cwd.isEmpty {
                let candidate = URL(fileURLWithPath: cwd).lastPathComponent
                if !candidate.isEmpty { projectName = candidate }
            }

            guard let message = json["message"] as? [String: Any],
                  let usage = message["usage"] as? [String: Any] else { continue }

            let input = usage["input_tokens"] as? Int ?? 0
            let output = usage["output_tokens"] as? Int ?? 0
            let cacheRead = usage["cache_read_input_tokens"] as? Int ?? 0
            let cacheCreate = usage["cache_creation_input_tokens"] as? Int ?? 0
            guard (input + output + cacheRead + cacheCreate) > 0 else { continue }

            let tsString = json["timestamp"] as? String
            let ts = tsString.flatMap { iso.date(from: $0) ?? isoFallback.date(from: $0) } ?? fallbackDate
            let model = message["model"] as? String

            entries.append(UsageEntry(
                timestamp: ts,
                model: model,
                inputTokens: input,
                outputTokens: output,
                cacheReadTokens: cacheRead,
                cacheCreationTokens: cacheCreate
            ))
        }

        return (projectName, entries)
    }

    // MARK: - Codex JSONL Scanner

    private func scanCodexSessions(root: URL, cutoff: Date, now: Date) -> [CachedFileRecord] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return [] }

        let cal = Calendar.current
        var results: [CachedFileRecord] = []

        for offset in 0..<8 {
            guard let date = cal.date(byAdding: .day, value: -offset, to: now) else { continue }
            let c = cal.dateComponents([.year, .month, .day], from: date)
            guard let y = c.year, let m = c.month, let d = c.day else { continue }
            let dir = root.appendingPathComponent(String(format: "%04d/%02d/%02d", y, m, d))
            guard fm.fileExists(atPath: dir.path),
                  let files = try? fm.contentsOfDirectory(
                    at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey], options: [.skipsHiddenFiles]
                  ) else { continue }

            for file in files where file.pathExtension == "jsonl" && file.lastPathComponent.hasPrefix("rollout-") {
                guard let vals = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                      let mtime = vals.contentModificationDate,
                      let size = vals.fileSize, size > 0,
                      mtime >= cutoff else { continue }

                if let cached = cachedRecord(for: file.path, mtime: mtime, size: size) {
                    results.append(cached)
                    continue
                }

                let parsed = Self.parseCodexFile(url: file, fallbackDate: mtime)
                let record = CachedFileRecord(
                    mtime: mtime,
                    size: size,
                    provider: .codex,
                    projectName: parsed.projectName,
                    entries: parsed.entries
                )
                storeCachedRecord(record, for: file.path)
                results.append(record)
            }
        }
        return results
    }

    static func parseCodexFile(url: URL, fallbackDate: Date) -> (projectName: String, entries: [UsageEntry]) {
        guard let data = try? Data(contentsOf: url),
              let content = String(data: data, encoding: .utf8) else {
            return ("Codex", [])
        }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoFallback = ISO8601DateFormatter()

        var projectName = "Codex"
        var modelName: String? = "codex"
        var maxInput = 0
        var maxCachedInput = 0
        var maxOutput = 0
        var latestTimestamp = fallbackDate

        for line in content.split(separator: "\n", omittingEmptySubsequences: true) {
            guard line.contains("session_meta") || line.contains("token_count") || line.contains("turn_context"),
                  let lineData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let type = obj["type"] as? String else { continue }

            let payload = obj["payload"] as? [String: Any] ?? [:]

            if type == "session_meta" {
                if let cwd = payload["cwd"] as? String, !cwd.isEmpty {
                    let candidate = URL(fileURLWithPath: cwd).lastPathComponent
                    if !candidate.isEmpty { projectName = candidate }
                }
                if let m = payload["model"] as? String, !m.isEmpty { modelName = m }
            } else if type == "turn_context", let m = payload["model"] as? String, !m.isEmpty {
                modelName = m
            } else if type == "event_msg", (payload["type"] as? String) == "token_count" {
                if let tsStr = obj["timestamp"] as? String,
                   let ts = iso.date(from: tsStr) ?? isoFallback.date(from: tsStr) {
                    latestTimestamp = ts
                }
                let info = payload["info"] as? [String: Any] ?? [:]
                let total = (info["total_token_usage"] as? [String: Any]) ?? (info["last_token_usage"] as? [String: Any])
                if let total {
                    let totalIn = total["input_tokens"] as? Int ?? 0
                    let cached = total["cached_input_tokens"] as? Int ?? 0
                    let nonCachedIn = max(0, totalIn - cached)
                    let out = (total["output_tokens"] as? Int ?? 0) + (total["reasoning_output_tokens"] as? Int ?? 0)
                    maxInput = max(maxInput, nonCachedIn)
                    maxCachedInput = max(maxCachedInput, cached)
                    maxOutput = max(maxOutput, out)
                }
            }
        }

        guard (maxInput + maxCachedInput + maxOutput) > 0 else {
            return (projectName, [])
        }
        return (projectName, [
            UsageEntry(
                timestamp: latestTimestamp,
                model: modelName,
                inputTokens: maxInput,
                outputTokens: maxOutput,
                cacheReadTokens: maxCachedInput,
                cacheCreationTokens: 0
            )
        ])
    }

    // MARK: - Helpers

    private func cachedRecord(for path: String, mtime: Date, size: Int) -> CachedFileRecord? {
        lock.lock()
        defer { lock.unlock() }
        guard let existing = fileCache[path], existing.mtime == mtime, existing.size == size else { return nil }
        return existing
    }

    private func storeCachedRecord(_ record: CachedFileRecord, for path: String) {
        lock.lock()
        defer { lock.unlock() }
        if fileCache.count > 512 { fileCache.removeAll() }
        fileCache[path] = record
    }

    private static func readableProjectName(fromEncodedDir encoded: String) -> String {
        let parts = encoded.split(separator: "-", omittingEmptySubsequences: true)
        if let last = parts.last, !last.isEmpty { return String(last) }
        return encoded
    }
}

@MainActor
final class AIUsageStore: ObservableObject {
    @Published private(set) var summary: AIUsageSummary = .empty(period: .today)
    @Published var period: UsagePeriod = .today
    @Published private(set) var isLoading = false

    private var refreshTask: Task<Void, Never>?

    func setPeriod(_ newPeriod: UsagePeriod) {
        guard period != newPeriod else { return }
        period = newPeriod
        refresh()
    }

    func refresh() {
        refreshTask?.cancel()
        let activePeriod = period
        isLoading = true
        refreshTask = Task.detached(priority: .utility) {
            let result = UsageAggregator.shared.collect(period: activePeriod)
            await MainActor.run { [weak self] in
                guard let self, self.period == activePeriod else { return }
                self.summary = result
                self.isLoading = false
            }
        }
    }

    func cancel() {
        refreshTask?.cancel()
        refreshTask = nil
    }
}
