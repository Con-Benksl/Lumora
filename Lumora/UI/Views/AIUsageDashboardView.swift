//
//  AIUsageDashboardView.swift
//  Lumora
//
//  Obsidian x Gemini dual-mode AI Subscription Quotas & Local Usage Dashboard.
//

import Foundation
import SwiftUI

private enum AIUsageTabMode: String, CaseIterable, Identifiable {
    case quotas, tokens
    var id: String { rawValue }
    func title(isChinese: Bool) -> String {
        self == .quotas ? (isChinese ? "额度" : "Quotas") : (isChinese ? "消耗" : "Tokens")
    }
}

private struct UnifiedProviderRow: Identifiable {
    let provider: SessionProvider
    let detailText: String
    let ratio: Double
    var id: String { provider.rawValue }
}

private struct UnifiedProjectRow: Identifiable {
    let id: String
    let name: String
    let provider: SessionProvider
    let metricText: String
}

struct AIUsageDashboardView: View {
    @ObservedObject var store: AIUsageStore
    @ObservedObject var viewModel: NotchViewModel
    @ObservedObject private var quotaStore = SubscriptionQuotaStore.shared
    @ObservedObject private var l10n = LocalizationManager.shared
    @AppStorage(AppSettings.claudeLiveQuotaSyncEnabledKey) private var claudeStatusLineEnabled = false
    @AppStorage(AppSettings.antigravityLiveQuotaSyncEnabledKey) private var agySyncEnabled = true
    let telemetryEnabled: Bool

    @State private var tabMode: AIUsageTabMode = .quotas
    @State private var rightBreakdownShowsModels = false
    @State private var liveNow: Date = Date()
    @State private var liveLoopTask: Task<Void, Never>?
    @State private var changeDebounceTask: Task<Void, Never>?

    private var summary: AIUsageSummary { store.summary }
    private var ledger: ActivityLedgerSnapshot { store.ledgerSnapshot }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            topControlRow
            if tabMode == .quotas { quotasGridView } else { tokensUsageView }
        }
        .padding(.top, 6)
        .onAppear {
            liveNow = Date()
            quotaStore.refresh(forceRemote: false)
            store.refresh(forceRescan: false)
            startLiveRefreshLoop()
        }
        .onDisappear {
            liveLoopTask?.cancel(); liveLoopTask = nil
            changeDebounceTask?.cancel(); changeDebounceTask = nil
            quotaStore.cancel()
            store.cancel()
        }
        .onReceive(NotificationCenter.default.publisher(for: .lumoraUsageDidChange)) { _ in
            // Coalesce rapid socket/turn bursts into one local scan
            changeDebounceTask?.cancel()
            changeDebounceTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                if tabMode == .quotas { liveNow = Date() }
                quotaStore.refreshLocalOnly(bypassUsageCache: true)
                store.refresh(forceRescan: true)
            }
        }
    }

    private func startLiveRefreshLoop() {
        liveLoopTask?.cancel()
        liveLoopTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { break }
                if tabMode == .quotas {
                    liveNow = Date()
                    quotaStore.refreshLocalOnly(bypassUsageCache: false)
                    quotaStore.triggerAgyRefreshIfAllowed(force: false)
                } else {
                    store.refresh(forceRescan: false, isPeriodicTick: true)
                }
            }
        }
    }

    // MARK: - Top Control Row

    private var topControlRow: some View {
        HStack(spacing: 5) {
            NotchBackButton { viewModel.navigateHome() }
            if telemetryEnabled { NotchNavChip(icon: "cpu", title: l10n.t("硬件", "HW")) { viewModel.toggleTelemetry() } }
            NotchNavChip(icon: "network", title: l10n.t("端口", "Ports")) { viewModel.togglePorts() }
            NotchNavChip(icon: "timer", title: l10n.t("专注", "Focus")) { viewModel.toggleFocus() }
            Spacer(minLength: 4)
            ObsidianSegmentedControl(options: AIUsageTabMode.allCases, selection: tabMode, label: { $0.title(isChinese: l10n.isChinese) }) { item in
                withAnimation(.spring(duration: 0.24, bounce: 0.08)) {
                    tabMode = item
                    if item == .quotas { liveNow = Date() }
                }
            }
            GlassCircleButton(systemName: "arrow.clockwise", size: 22, iconSize: 9.5,
                              helpText: l10n.t("刷新额度与本地日志", "Refresh Quotas & Logs")) {
                quotaStore.refresh(forceRemote: true)
                store.refresh(forceRescan: true)
            }
            .opacity(quotaStore.isRefreshing || store.isLoading ? 0.5 : 1.0)
        }
    }

    // MARK: - Tab 1: Subscription Quotas 2x2 Grid

    private var quotasGridView: some View {
        let cards = quotaStore.cards
        let topRow = Array(cards.prefix(2))
        let bottomRow = Array(cards.dropFirst(2).prefix(2))
        return VStack(spacing: 8) {
            HStack(spacing: 8) { ForEach(topRow) { quotaCard($0) } }
            if !bottomRow.isEmpty {
                HStack(spacing: 8) { ForEach(bottomRow) { quotaCard($0) } }
            }
        }
    }

    private func quotaCard(_ card: ProviderQuotaCardModel) -> some View {
        let now = liveNow
        let tint = ObsidianTheme.providerTint(card.provider)
        let primaryHigh = (card.primaryWindow?.effectiveUsedPercent(at: now) ?? 0) >= 85
        let isCardSyncing = quotaStore.refreshingProviders.contains(card.provider)

        return VStack(alignment: .leading, spacing: 6) {
            quotaCardHeader(card: card, tint: tint, badgeText: cardBadgeText(for: card), now: now, isSyncing: isCardSyncing)
            if card.hasQuotaBars {
                VStack(alignment: .leading, spacing: 5) {
                    if let primary = card.primaryWindow { quotaProgressRow(primary, now: now, fallbackTint: tint) }
                    if let secondary = card.secondaryWindow { quotaProgressRow(secondary, now: now, fallbackTint: tint.opacity(0.85)) }
                    else { activitySubline(for: card, now: now) }
                }
            } else {
                Spacer(minLength: 0)
                activityPrimaryStat(for: card)
                quotaCardFooterHint(card: card, tint: tint)
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, minHeight: 86, maxHeight: 86, alignment: .topLeading)
        .obsidianCard(cornerRadius: 12, highlighted: primaryHigh || card.hasQuotaBars,
                      tint: primaryHigh ? ObsidianTheme.coral : (card.hasQuotaBars ? tint : nil))
    }

    private func quotaCardHeader(card: ProviderQuotaCardModel, tint: Color, badgeText: String, now: Date, isSyncing: Bool) -> some View {
        HStack(spacing: 5) {
            AgentIcon(provider: card.provider, size: 12, color: tint)
            Text(shortProviderName(card.provider)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.92)).lineLimit(1)
            Spacer(minLength: 4)
            if isSyncing {
                Text(l10n.t("同步中…", "Syncing…")).font(.system(size: 8.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(tint.opacity(0.85)).lineLimit(1).fixedSize()
            } else if card.hasQuotaBars, let age = card.formattedFreshness(now: now, isChinese: l10n.isChinese) {
                Text(age).font(.system(size: 8.5, design: .monospaced)).foregroundStyle(.white.opacity(0.38)).lineLimit(1).fixedSize()
            }
            ObsidianBadgePill(text: badgeText, foreground: card.hasQuotaBars ? tint : .white.opacity(0.54),
                              background: (card.hasQuotaBars ? tint : .white).opacity(0.13))
        }
    }

    @ViewBuilder
    private func quotaCardFooterHint(card: ProviderQuotaCardModel, tint: Color) -> some View {
        let hint = syncHint(for: card)
        if hint.opensAgentsSettings {
            Button { viewModel.openSettingsWindow(tab: .agents) } label: {
                HStack(spacing: 3) {
                    Text(hint.text).font(.system(size: 9.5, weight: .medium)).lineLimit(1)
                    Image(systemName: "chevron.right").font(.system(size: 7.5, weight: .bold))
                }
                .foregroundStyle(tint.opacity(0.86))
            }.buttonStyle(.plain)
        } else {
            Text(hint.text).font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(hint.isError ? ObsidianTheme.amber.opacity(0.88) : .white.opacity(0.46)).lineLimit(1)
        }
    }

    private func quotaProgressRow(_ window: QuotaWindowSnapshot, now: Date, fallbackTint: Color) -> some View {
        let pct = Int(window.effectiveUsedPercent(at: now).rounded())
        let barColor: Color = pct >= 85 ? ObsidianTheme.coral : (pct >= 65 ? ObsidianTheme.amber : fallbackTint)
        return VStack(alignment: .leading, spacing: 2.5) {
            HStack(spacing: 4) {
                Text(window.label).font(.system(size: 9.5, weight: .semibold, design: .monospaced)).foregroundStyle(.white.opacity(0.55)).lineLimit(1).fixedSize()
                Text("\(pct)%").font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(barColor).monospacedDigit().lineLimit(1).fixedSize()
                Spacer(minLength: 2)
                if let resetText = window.formattedReset(now: now, isChinese: l10n.isChinese) {
                    Text(resetText).font(.system(size: 9, design: .monospaced)).foregroundStyle(.white.opacity(0.42)).lineLimit(1)
                }
            }
            ObsidianProgressBar(ratio: window.effectiveRatio(at: now), fill: barColor, height: 3.5)
        }
    }

    @ViewBuilder
    private func activityPrimaryStat(for card: ProviderQuotaCardModel) -> some View {
        if card.todayTokens > 0 {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(UsageInfo.formatTokenCount(card.todayTokens)).font(.system(size: 14, weight: .bold, design: .monospaced)).foregroundStyle(.white).monospacedDigit()
                Text(l10n.t("今日 Token", "today")).font(.system(size: 9.5)).foregroundStyle(.white.opacity(0.45))
            }
        } else if card.todayPrompts > 0 || card.todayToolCalls > 0 || card.todaySessions > 0 {
            Text(l10n.t("\(card.todayPrompts) 轮 · \(card.todayToolCalls) 工具", "\(card.todayPrompts) turns · \(card.todayToolCalls) tools"))
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced)).foregroundStyle(.white.opacity(0.90)).lineLimit(1)
        } else {
            Text(l10n.t("今日待命 · 0 活动", "Idle today")).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.42)).lineLimit(1)
        }
    }

    private func activitySubline(for card: ProviderQuotaCardModel, now: Date) -> some View {
        let text: String
        if card.todayTokens > 0 { text = l10n.t("今日 \(UsageInfo.formatTokenCount(card.todayTokens)) tok", "Today \(UsageInfo.formatTokenCount(card.todayTokens)) tok") }
        else if card.todaySessions > 0 { text = l10n.t("今日 \(card.todaySessions) 会话 · \(card.todayToolCalls) 工具", "\(card.todaySessions) sess · \(card.todayToolCalls) tools") }
        else if let age = card.formattedFreshness(now: now, isChinese: l10n.isChinese) { text = l10n.t("上次更新 · \(age)", "Synced · \(age)") }
        else { text = l10n.t("已同步周期额度", "Quota synced") }
        return Text(text).font(.system(size: 9.5, design: .monospaced)).foregroundStyle(.white.opacity(0.46)).lineLimit(1)
    }

    private func shortProviderName(_ provider: SessionProvider) -> String {
        switch provider {
        case .claude: return "Claude"
        case .codex:  return "GPT · Codex"
        case .copilot: return "Copilot"
        default:      return provider.displayName
        }
    }

    private func cardBadgeText(for card: ProviderQuotaCardModel) -> String {
        if let plan = card.planLabel, !plan.isEmpty { return plan }
        switch card.sourceTag {
        case "statusline": return "NATIVE"
        case "cli":        return "CLI"
        case "local":      return l10n.t("本地", "LOCAL")
        case "socket":     return "SYNC"
        default:           return card.todaySessions > 0 ? l10n.t("\(card.todaySessions) 会话", "\(card.todaySessions) sess") : l10n.t("活动", "ACT")
        }
    }

    private func syncHint(for card: ProviderQuotaCardModel) -> (text: String, opensAgentsSettings: Bool, isError: Bool) {
        switch card.provider {
        case .claude:
            return claudeStatusLineEnabled
                ? (l10n.t("已桥接 · 发 1 轮对话同步 5h/7d", "Bridged · sends 5h/7d on reply"), false, false)
                : (l10n.t("开启 statusLine 零密码同步", "Enable zero-password statusLine"), true, false)
        case .codex:
            return (l10n.t("对话后自动读本地 5h/7d", "Auto-reads local 5h/7d on run"), false, false)
        case .antigravity:
            if !agySyncEnabled { return (l10n.t("设置开启 agy 官方同步", "Enable official agy sync"), true, false) }
            if quotaStore.refreshingProviders.contains(.antigravity) { return (l10n.t("正在通过 agy 拉取额度…", "Fetching via agy CLI…"), false, false) }
            if let note = card.statusNote, !note.isEmpty {
                return (note == "timeout" ? l10n.t("agy 拉取超时 · 点右上角重试", "agy timed out · retry above")
                                          : l10n.t("agy 暂不可用 · 点右上角重试", "agy unavailable · retry above"), false, true)
            }
            return (l10n.t("未检测到 agy 或未登录", "Install & sign in to agy CLI"), false, false)
        case .cursor:
            return (l10n.t("本地活动追踪 · 支持 Socket 推送", "Local activity · Socket quota API"), false, false)
        case .windsurf:
            return (l10n.t("本地缓存套餐与活动追踪", "Local cached plan & activity"), false, false)
        default:
            return (l10n.t("本地日志与活动追踪", "Local logs & activity tracked"), false, false)
        }
    }

    // MARK: - Tab 2: Local Token & Unified 10-Agent Activity Breakdown

    private var tokensUsageView: some View {
        let logSess = Dictionary(uniqueKeysWithValues: summary.byProvider.map { ($0.provider, $0.sessionCount) })
        let logTurns = Dictionary(uniqueKeysWithValues: summary.byProvider.map { ($0.provider, $0.turnCount) })
        let allProvs = Set(logSess.keys).union(ledger.byProvider.keys)
        let activeSessions = allProvs.reduce(0) { $0 + max(logSess[$1] ?? 0, ledger.byProvider[$1]?.sessions ?? 0) }
        let totalTurns = allProvs.reduce(0) { $0 + max(logTurns[$1] ?? 0, ledger.byProvider[$1]?.prompts ?? 0) }

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                tokenHeroCard
                costAndActivityHeroCard(sessionCount: activeSessions, turns: totalTurns, tools: ledger.tools, activeProviders: allProvs.count)
            }
            if summary.totalTokens == 0 && activeSessions == 0 && totalTurns == 0 && ledger.tools == 0 && !store.isLoading {
                ObsidianEmptyStateCard(
                    icon: "chart.bar.doc.horizontal", iconColor: ObsidianTheme.geminiViolet.opacity(0.75),
                    title: l10n.t("该时间段暂无活动记录", "No AI activity in this window"),
                    subtitle: l10n.t("在任意已接入的 AI 助手中发消息后将自动记录活动与消耗", "Use any connected AI agent to automatically record activity & usage"),
                    minHeight: 88
                )
            } else {
                HStack(alignment: .top, spacing: 10) { providerSection; projectsSection }
            }
        }
    }

    private var tokenHeroCard: some View {
        let hasTokens = summary.totalTokens > 0
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center) {
                Text(l10n.t("Token 消耗", "Total Tokens")).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.50))
                Spacer()
                ObsidianSegmentedControl(options: UsagePeriod.allCases, selection: store.period, fontSize: 9, hPad: 6, vPad: 2,
                                         label: { $0.shortTitle(isChinese: l10n.isChinese) }) { item in
                    withAnimation(.easeOut(duration: 0.14)) { store.setPeriod(item) }
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(UsageInfo.formatTokenCount(summary.totalTokens))
                    .font(.system(size: 19, weight: .bold, design: .monospaced))
                    .foregroundStyle(hasTokens ? .white : .white.opacity(0.45)).monospacedDigit().lineLimit(1)
                if hasTokens && summary.cacheHitRatio > 0.01 {
                    let pct = Int((summary.cacheHitRatio * 100).rounded())
                    Text(l10n.t("缓 \(pct)%", "\(pct)% hit"))
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(ObsidianTheme.emerald.opacity(0.86)).lineLimit(1).fixedSize()
                }
            }
            HStack(spacing: 6) {
                MetricDotLabel(color: ObsidianTheme.geminiCyan, text: "\(l10n.t("入", "In")) \(UsageInfo.formatTokenCount(summary.inputTokens))")
                MetricDotLabel(color: ObsidianTheme.geminiPink, text: "\(l10n.t("出", "Out")) \(UsageInfo.formatTokenCount(summary.outputTokens))")
                MetricDotLabel(color: ObsidianTheme.emerald, text: "\(l10n.t("缓", "Cache")) \(UsageInfo.formatTokenCount(summary.cacheReadTokens))")
            }
        }
        .padding(10).frame(maxWidth: .infinity, minHeight: 82, alignment: .leading).obsidianCard(cornerRadius: 12)
    }

    private func costAndActivityHeroCard(sessionCount: Int, turns: Int, tools: Int, activeProviders: Int) -> some View {
        let hasCost = summary.estimatedCostUSD > 0
        let hasActivity = hasCost || turns > 0 || tools > 0 || sessionCount > 0
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(l10n.t("等值费用 & 交互", "Equiv. Cost & Runs")).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.50)).lineLimit(1)
                Spacer(minLength: 4)
                ObsidianBadgePill(text: l10n.t("\(sessionCount) 会话", "\(sessionCount) sess"),
                                  foreground: ObsidianTheme.geminiCyan, background: ObsidianTheme.geminiCyan.opacity(0.14))
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(ModelPricing.formatUSD(summary.estimatedCostUSD))
                    .font(.system(size: 19, weight: .bold, design: .monospaced))
                    .foregroundStyle(hasCost ? AnyShapeStyle(ObsidianTheme.geminiLinear) : AnyShapeStyle(Color.white.opacity(0.45)))
                    .monospacedDigit().lineLimit(1)
                Text(l10n.t("订阅内折算", "plan equiv.")).font(.system(size: 8.5, weight: .medium)).foregroundStyle(.white.opacity(0.38)).lineLimit(1)
            }
            HStack(spacing: 6) {
                MetricDotLabel(color: ObsidianTheme.geminiCyan, text: "\(l10n.t("轮", "Turns")) \(turns)")
                MetricDotLabel(color: ObsidianTheme.geminiPink, text: "\(l10n.t("工具", "Tools")) \(tools)")
                MetricDotLabel(color: ObsidianTheme.emerald, text: "\(l10n.t("助手", "Agents")) \(activeProviders)")
            }
        }
        .padding(10).frame(maxWidth: .infinity, minHeight: 82, alignment: .leading)
        .obsidianCard(cornerRadius: 12, highlighted: hasActivity, tint: ObsidianTheme.geminiViolet)
    }

    private var unifiedProviderRows: [UnifiedProviderRow] {
        var rows: [UnifiedProviderRow] = []
        let maxTokens = max(1, summary.byProvider.first?.totalTokens ?? 1)
        var included = Set<SessionProvider>()
        for item in summary.byProvider {
            let ratio = min(1.0, max(0.10, Double(item.totalTokens) / Double(maxTokens)))
            rows.append(UnifiedProviderRow(provider: item.provider,
                                           detailText: "\(UsageInfo.formatTokenCount(item.totalTokens)) · \(ModelPricing.formatUSD(item.costUSD))",
                                           ratio: ratio))
            included.insert(item.provider)
        }
        let ledgerOnly = ledger.byProvider
            .filter { !included.contains($0.key) && ($0.value.prompts + $0.value.tools + $0.value.sessions) > 0 }
            .sorted { ($0.value.prompts + $0.value.tools) > ($1.value.prompts + $1.value.tools) }
        let maxHits = max(1, ledgerOnly.first.map { $0.value.prompts + $0.value.tools } ?? 1)
        for (prov, stats) in ledgerOnly {
            let ratio = min(1.0, max(0.14, Double(max(1, stats.prompts + stats.tools)) / Double(maxHits)))
            rows.append(UnifiedProviderRow(provider: prov, detailText: l10n.t("\(stats.prompts)轮/\(stats.tools)工具", "\(stats.prompts)t/\(stats.tools)tl"), ratio: ratio))
        }
        return Array(rows.prefix(3))
    }

    private var unifiedProjectRows: [UnifiedProjectRow] {
        var rows: [UnifiedProjectRow] = []
        var seen = Set<String>()
        let hasNamedAgy = ledger.topProjects.contains { $0.provider == .antigravity && $0.name != "Antigravity" }
        for proj in summary.topProjects {
            if proj.provider == .antigravity && proj.name == "Antigravity" && hasNamedAgy { continue }
            rows.append(UnifiedProjectRow(id: proj.id, name: proj.name, provider: proj.provider, metricText: UsageInfo.formatTokenCount(proj.totalTokens)))
            seen.insert(proj.id)
        }
        for proj in ledger.topProjects where !seen.contains(proj.id) {
            rows.append(UnifiedProjectRow(id: proj.id, name: proj.name, provider: proj.provider, metricText: l10n.t("\(proj.interactions) 次", "\(proj.interactions)x")))
            seen.insert(proj.id)
        }
        return Array(rows.prefix(3))
    }

    private var providerSection: some View {
        let rows = unifiedProviderRows
        return VStack(alignment: .leading, spacing: 5) {
            Text(l10n.t("平台分布", "By Provider")).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.45))
            if !rows.isEmpty {
                ForEach(rows) { row in
                    let tint = ObsidianTheme.providerTint(row.provider)
                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 5) {
                            Circle().fill(tint).frame(width: 5.5, height: 5.5)
                            Text(shortProviderName(row.provider)).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.86)).lineLimit(1)
                            Spacer()
                            Text(row.detailText).font(.system(size: 9.5, design: .monospaced)).foregroundStyle(.white.opacity(0.55)).lineLimit(1).fixedSize().monospacedDigit()
                        }
                        ObsidianProgressBar(ratio: row.ratio, fill: tint.opacity(0.85), trackOpacity: 0.08, height: 3)
                    }
                }
            } else {
                Text("—").font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.35))
            }
        }
        .padding(10).frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading).obsidianCard(cornerRadius: 12)
    }

    private var projectsSection: some View {
        let projectRows = unifiedProjectRows
        let modelRows = Array(summary.byModel.prefix(3))
        let showingModels = rightBreakdownShowsModels && !modelRows.isEmpty

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(showingModels ? l10n.t("模型明细", "By Model") : l10n.t("高频项目", "Top Projects"))
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.45))
                Spacer()
                if !modelRows.isEmpty {
                    Button { withAnimation(.easeOut(duration: 0.14)) { rightBreakdownShowsModels.toggle() } } label: {
                        ObsidianBadgePill(text: showingModels ? l10n.t("看项目", "Projects") : l10n.t("看模型(\(summary.byModel.count))", "Models(\(summary.byModel.count))"),
                                          foreground: ObsidianTheme.geminiCyan.opacity(0.85), background: ObsidianTheme.geminiCyan.opacity(0.12), fontSize: 8.5, monospaced: false)
                    }.buttonStyle(.plain)
                }
            }
            if showingModels {
                ForEach(modelRows) { item in
                    HStack(spacing: 5) {
                        Circle().fill(ObsidianTheme.providerTint(item.provider)).frame(width: 5.5, height: 5.5)
                        Text(item.modelName).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.86)).lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(UsageInfo.formatTokenCount(item.totalTokens)) · \(ModelPricing.formatUSD(item.costUSD))")
                            .font(.system(size: 9, weight: .medium, design: .monospaced)).foregroundStyle(.white.opacity(0.58)).lineLimit(1).fixedSize().monospacedDigit()
                    }
                }
            } else if !projectRows.isEmpty {
                ForEach(projectRows) { proj in
                    HStack(spacing: 5) {
                        Circle().fill(ObsidianTheme.providerTint(proj.provider)).frame(width: 5.5, height: 5.5)
                        Text(proj.name).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.84)).lineLimit(1)
                        Spacer()
                        Text(proj.metricText).font(.system(size: 9.5, weight: .medium, design: .monospaced)).foregroundStyle(.white.opacity(0.55)).lineLimit(1).fixedSize().monospacedDigit()
                    }
                }
            } else {
                Text(l10n.t("当前时间段无项目记录", "No project activity yet")).font(.system(size: 10)).foregroundStyle(.white.opacity(0.36)).lineLimit(2)
            }
        }
        .padding(10).frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading).obsidianCard(cornerRadius: 12)
    }
}
