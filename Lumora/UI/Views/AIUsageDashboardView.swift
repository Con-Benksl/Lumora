//
//  AIUsageDashboardView.swift
//  Lumora
//
//  Obsidian x Gemini dual-mode AI Subscription Quotas & Local Usage Dashboard.
//  - Quotas mode: 2x2 grid for Claude, GPT/Codex, Antigravity, and Cursor
//    (local Codex rate_limits + Lumora activity ledger + opt-in live sync + socket quota).
//  - Tokens mode: Today / 7-Day token usage, cache hit ratio, API cost, and multi-agent ledger.
//

import SwiftUI

private enum AIUsageTabMode: String, CaseIterable, Identifiable {
    case quotas
    case tokens

    var id: String { rawValue }

    func title(isChinese: Bool) -> String {
        switch self {
        case .quotas: return isChinese ? "额度" : "Quotas"
        case .tokens: return isChinese ? "消耗" : "Tokens"
        }
    }
}

struct AIUsageDashboardView: View {
    @ObservedObject var store: AIUsageStore
    @ObservedObject var viewModel: NotchViewModel
    @ObservedObject private var quotaStore = SubscriptionQuotaStore.shared
    @ObservedObject private var l10n = LocalizationManager.shared
    let telemetryEnabled: Bool

    @State private var tabMode: AIUsageTabMode = .quotas

    private var summary: AIUsageSummary { store.summary }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            topControlRow
            if tabMode == .quotas {
                quotasGridView
            } else {
                tokensUsageView
            }
        }
        .padding(.top, 6)
        .onAppear {
            quotaStore.refresh(forceRemote: false)
            store.refresh()
        }
        .onDisappear {
            quotaStore.cancel()
            store.cancel()
        }
    }

    // MARK: - Top Control Row

    private var topControlRow: some View {
        HStack(spacing: 5) {
            Button(action: { viewModel.navigateHome() }) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left").font(.system(size: 9.5, weight: .bold))
                    Text(l10n.t("返回", "Back")).font(.system(size: 11, weight: .semibold))
                }
                .lineLimit(1).fixedSize()
                .foregroundStyle(Color.white.opacity(0.84))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Color.white.opacity(0.08), in: Capsule())
            }
            .buttonStyle(TactileScaleButtonStyle())

            if telemetryEnabled {
                navChip(icon: "cpu", title: l10n.t("硬件", "HW")) { viewModel.toggleTelemetry() }
            }
            navChip(icon: "network", title: l10n.t("端口", "Ports")) { viewModel.togglePorts() }
            navChip(icon: "timer", title: l10n.t("专注", "Focus")) { viewModel.toggleFocus() }

            Spacer(minLength: 4)

            modePicker

            GlassCircleButton(
                systemName: "arrow.clockwise",
                size: 22,
                iconSize: 9.5,
                helpText: l10n.t("刷新额度与本地日志", "Refresh Quotas & Logs"),
                action: {
                    quotaStore.refresh(forceRemote: true)
                    store.refresh()
                }
            )
            .opacity(quotaStore.isRefreshing || store.isLoading ? 0.5 : 1.0)
        }
    }

    private var modePicker: some View {
        HStack(spacing: 2) {
            ForEach(AIUsageTabMode.allCases) { item in
                let selected = tabMode == item
                Button {
                    withAnimation(.spring(duration: 0.24, bounce: 0.08)) {
                        tabMode = item
                    }
                } label: {
                    Text(item.title(isChinese: l10n.isChinese))
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1).fixedSize()
                        .foregroundStyle(selected ? .white : Color.white.opacity(0.46))
                        .padding(.horizontal, 8).padding(.vertical, 3.5)
                        .background(Capsule().fill(selected ? ObsidianTheme.geminiViolet.opacity(0.32) : .clear))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Color.white.opacity(0.06), in: Capsule())
    }

    private func navChip(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3.5) {
                Image(systemName: icon).font(.system(size: 9, weight: .semibold))
                Text(title).font(.system(size: 10, weight: .semibold))
            }
            .lineLimit(1).fixedSize()
            .foregroundStyle(Color.white.opacity(0.62))
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(Color.white.opacity(0.06), in: Capsule())
        }
        .buttonStyle(TactileScaleButtonStyle())
    }

    // MARK: - Tab 1: 4-Provider Subscription Quotas 2x2 Grid

    private var quotasGridView: some View {
        let cards = quotaStore.cards
        let topRow = Array(cards.prefix(2))
        let bottomRow = Array(cards.dropFirst(2).prefix(2))

        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                ForEach(topRow) { card in quotaCard(card) }
            }
            HStack(spacing: 8) {
                ForEach(bottomRow) { card in quotaCard(card) }
            }
        }
    }

    private func quotaCard(_ card: ProviderQuotaCardModel) -> some View {
        let tint = ObsidianTheme.providerTint(card.provider)
        let primaryHigh = (card.primaryWindow?.usedPercent ?? 0) >= 85
        let badgeText = cardBadgeText(for: card)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                AgentIcon(provider: card.provider, size: 12, color: tint)
                Text(shortProviderName(card.provider))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(badgeText)
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .lineLimit(1).fixedSize()
                    .foregroundStyle(card.hasQuotaBars ? tint : .white.opacity(0.50))
                    .padding(.horizontal, 5.5).padding(.vertical, 1.5)
                    .background((card.hasQuotaBars ? tint : .white).opacity(0.13), in: Capsule())
            }

            if card.hasQuotaBars {
                VStack(alignment: .leading, spacing: 5) {
                    if let primary = card.primaryWindow {
                        quotaProgressRow(primary, fallbackTint: tint)
                    }
                    if let secondary = card.secondaryWindow {
                        quotaProgressRow(secondary, fallbackTint: tint.opacity(0.85))
                    } else {
                        activitySubline(for: card)
                    }
                }
            } else {
                Spacer(minLength: 0)
                activityPrimaryStat(for: card, tint: tint)
                Button {
                    viewModel.openSettingsWindow()
                } label: {
                    HStack(spacing: 3) {
                        Text(syncHintText(for: card.provider))
                            .font(.system(size: 9.5, weight: .medium))
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 7.5, weight: .bold))
                    }
                    .foregroundStyle(tint.opacity(0.82))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, minHeight: 86, maxHeight: 86, alignment: .topLeading)
        .obsidianCard(cornerRadius: 12, highlighted: primaryHigh || card.hasQuotaBars, tint: primaryHigh ? ObsidianTheme.coral : (card.hasQuotaBars ? tint : nil))
    }

    private func quotaProgressRow(_ window: QuotaWindowSnapshot, fallbackTint: Color) -> some View {
        let pct = Int(window.usedPercent.rounded())
        let barColor: Color = pct >= 85 ? ObsidianTheme.coral : (pct >= 65 ? ObsidianTheme.amber : fallbackTint)

        return VStack(alignment: .leading, spacing: 2.5) {
            HStack(spacing: 4) {
                Text(window.label)
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1).fixedSize()
                Text("\(pct)%")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(barColor)
                    .monospacedDigit()
                    .lineLimit(1).fixedSize()
                Spacer(minLength: 2)
                if let resetText = window.formattedReset(isChinese: l10n.isChinese) {
                    Text(resetText)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.42))
                        .lineLimit(1)
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.09))
                    Capsule().fill(barColor)
                        .frame(width: max(3, geo.size.width * CGFloat(window.clampedRatio)))
                }
            }
            .frame(height: 3.5)
        }
    }

    private func activityPrimaryStat(for card: ProviderQuotaCardModel, tint: Color) -> some View {
        Group {
            if card.todayTokens > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(UsageInfo.formatTokenCount(card.todayTokens))
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                        .monospacedDigit()
                    Text(l10n.t("今日 Token", "today"))
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.45))
                }
            } else if card.todayPrompts > 0 || card.todayToolCalls > 0 || card.todaySessions > 0 {
                Text(l10n.t("\(card.todayPrompts) 轮 · \(card.todayToolCalls) 工具", "\(card.todayPrompts) turns · \(card.todayToolCalls) tools"))
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.90))
                    .lineLimit(1)
            } else {
                Text(l10n.t("今日待命 · 0 活动", "Idle today"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.42))
                    .lineLimit(1)
            }
        }
    }

    private func activitySubline(for card: ProviderQuotaCardModel) -> some View {
        let text: String
        if card.todayTokens > 0 {
            text = l10n.t("今日 \(UsageInfo.formatTokenCount(card.todayTokens)) tok", "Today \(UsageInfo.formatTokenCount(card.todayTokens)) tok")
        } else if card.todaySessions > 0 {
            text = l10n.t("今日 \(card.todaySessions) 会话 · \(card.todayToolCalls) 工具", "\(card.todaySessions) sess · \(card.todayToolCalls) tools")
        } else {
            text = l10n.t("已同步周期额度", "Quota synced")
        }
        return Text(text)
            .font(.system(size: 9.5, design: .monospaced))
            .foregroundStyle(.white.opacity(0.46))
            .lineLimit(1)
    }

    private func shortProviderName(_ provider: SessionProvider) -> String {
        switch provider {
        case .claude:      return "Claude"
        case .codex:       return "GPT · Codex"
        case .antigravity: return "Antigravity"
        case .cursor:      return "Cursor"
        default:           return provider.displayName
        }
    }

    private func cardBadgeText(for card: ProviderQuotaCardModel) -> String {
        if let plan = card.planLabel, !plan.isEmpty { return plan }
        switch card.sourceTag {
        case "live":   return l10n.t("实时", "LIVE")
        case "local":  return l10n.t("本地", "LOCAL")
        case "socket": return "SYNC"
        default:       return card.todaySessions > 0 ? l10n.t("\(card.todaySessions) 会话", "\(card.todaySessions) sess") : l10n.t("活动", "ACT")
        }
    }

    private func syncHintText(for provider: SessionProvider) -> String {
        switch provider {
        case .claude:      return l10n.t("设置开启 Claude 额度同步", "Enable Claude quota sync")
        case .codex:       return l10n.t("对话后自动读 5h/7d 额度", "Auto-reads 5h/7d on run")
        case .antigravity: return quotaStore.isRefreshing
            ? l10n.t("正在通过 agy 拉取额度…", "Fetching via agy CLI…")
            : l10n.t("原生 agy 自动同步", "Native agy quota sync")
        case .cursor:      return l10n.t("已开启本地活动追踪", "Local activity tracked")
        default:           return l10n.t("设置", "Settings")
        }
    }

    // MARK: - Tab 2: Local Token & Multi-Agent Activity Breakdown

    private var tokensUsageView: some View {
        let ledger = LocalActivityLedger.shared.totals(period: store.period)
        let activeSessions = max(summary.sessionCount, ledger.sessions)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                tokenHeroCard(
                    prompts: ledger.prompts,
                    tools: ledger.tools,
                    activeProviders: ledger.byProvider.count
                )
                costHeroCard(
                    sessionCount: activeSessions,
                    totalInteractions: ledger.prompts + ledger.tools
                )
            }
            if summary.totalTokens == 0 && ledger.sessions == 0 && !store.isLoading {
                emptyStateCard
            } else {
                bottomBreakdownRow(byProvider: ledger.byProvider, ledgerProjects: ledger.topProjects)
            }
        }
    }

    private var periodMiniPicker: some View {
        HStack(spacing: 2) {
            ForEach(UsagePeriod.allCases) { item in
                let selected = store.period == item
                Button {
                    withAnimation(.spring(duration: 0.24, bounce: 0.08)) {
                        store.setPeriod(item)
                    }
                } label: {
                    Text(item.shortTitle(isChinese: l10n.isChinese))
                        .font(.system(size: 9, weight: .semibold))
                        .lineLimit(1).fixedSize()
                        .foregroundStyle(selected ? .white : Color.white.opacity(0.46))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(selected ? ObsidianTheme.geminiViolet.opacity(0.32) : .clear))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(1.5)
        .background(Color.white.opacity(0.06), in: Capsule())
    }

    private func tokenHeroCard(prompts: Int, tools: Int, activeProviders: Int) -> some View {
        let hasTokens = summary.totalTokens > 0
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center) {
                Text(hasTokens ? l10n.t("Token 总消耗", "Total Tokens") : l10n.t("实时协作活动", "Agent Activity"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.50))
                Spacer()
                periodMiniPicker
            }

            Text(hasTokens
                 ? UsageInfo.formatTokenCount(summary.totalTokens)
                 : l10n.t("\(prompts) 轮 · \(tools) 工具", "\(prompts)t · \(tools) tools"))
                .font(.system(size: hasTokens ? 19 : 16, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
                .monospacedDigit()
                .lineLimit(1)

            if hasTokens {
                HStack(spacing: 6) {
                    metricMiniLabel(l10n.t("入", "In"), UsageInfo.formatTokenCount(summary.inputTokens), ObsidianTheme.geminiCyan)
                    metricMiniLabel(l10n.t("出", "Out"), UsageInfo.formatTokenCount(summary.outputTokens), ObsidianTheme.geminiPink)
                    metricMiniLabel(l10n.t("缓", "Cache"), UsageInfo.formatTokenCount(summary.cacheReadTokens), ObsidianTheme.emerald)
                }
            } else {
                HStack(spacing: 6) {
                    metricMiniLabel(l10n.t("对话", "Turns"), "\(prompts)", ObsidianTheme.geminiCyan)
                    metricMiniLabel(l10n.t("工具", "Tools"), "\(tools)", ObsidianTheme.geminiPink)
                    metricMiniLabel(l10n.t("助手", "Agents"), "\(max(1, activeProviders))", ObsidianTheme.emerald)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 82, alignment: .leading)
        .obsidianCard(cornerRadius: 12)
    }

    private func costHeroCard(sessionCount: Int, totalInteractions: Int) -> some View {
        let hasTokens = summary.totalTokens > 0
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(hasTokens ? l10n.t("估算 API 费用", "Est. API Cost") : l10n.t("订阅活动概览", "Subscription Runs"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.50))
                Spacer()
                Text(l10n.t("\(sessionCount) 会话", "\(sessionCount) sess"))
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .lineLimit(1).fixedSize()
                    .foregroundStyle(ObsidianTheme.geminiCyan)
                    .padding(.horizontal, 5).padding(.vertical, 1.5)
                    .background(ObsidianTheme.geminiCyan.opacity(0.14), in: Capsule())
            }

            if hasTokens {
                Text(ModelPricing.formatUSD(summary.estimatedCostUSD))
                    .font(.system(size: 19, weight: .bold, design: .monospaced))
                    .foregroundStyle(ObsidianTheme.geminiLinear)
                    .monospacedDigit()
            } else {
                Text(l10n.t("\(totalInteractions) 次交互", "\(totalInteractions) actions"))
                    .font(.system(size: 17, weight: .bold, design: .monospaced))
                    .foregroundStyle(ObsidianTheme.geminiLinear)
                    .monospacedDigit()
                    .lineLimit(1)
            }

            if hasTokens && summary.cacheHitRatio > 0.01 {
                let pct = Int((summary.cacheHitRatio * 100).rounded())
                Text(l10n.t("缓存命中 \(pct)% · 本地账本", "\(pct)% cache · Local ledger"))
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(ObsidianTheme.emerald.opacity(0.82))
                    .lineLimit(1)
            } else if !hasTokens && store.period == .today {
                Button {
                    withAnimation(.spring(duration: 0.24, bounce: 0.08)) {
                        store.setPeriod(.sevenDays)
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(l10n.t("查看近 7 天 Token 与费用", "View 7-day tokens & cost"))
                            .font(.system(size: 9.5, weight: .medium))
                            .lineLimit(1)
                        Image(systemName: "chevron.right").font(.system(size: 7.5, weight: .bold))
                    }
                    .foregroundStyle(ObsidianTheme.geminiCyan.opacity(0.85))
                }
                .buttonStyle(.plain)
            } else {
                Text(l10n.t("订阅制助手（按额度计费）", "Subscription tier (quota-based)"))
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.40))
                    .lineLimit(1)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 82, alignment: .leading)
        .obsidianCard(cornerRadius: 12, highlighted: hasTokens || totalInteractions > 0, tint: ObsidianTheme.geminiViolet)
    }

    private func bottomBreakdownRow(
        byProvider: [SessionProvider: (sessions: Int, prompts: Int, tools: Int)],
        ledgerProjects: [LedgerProjectActivity]
    ) -> some View {
        HStack(alignment: .top, spacing: 10) {
            providerSection(byProvider: byProvider)
            projectsSection(ledgerProjects: ledgerProjects)
        }
    }

    private func providerSection(byProvider: [SessionProvider: (sessions: Int, prompts: Int, tools: Int)]) -> some View {
        let maxTokens = max(1, summary.byProvider.first?.totalTokens ?? 1)
        let activeLedgerProviders = byProvider
            .sorted { ($0.value.prompts + $0.value.tools) > ($1.value.prompts + $1.value.tools) }
        let maxLedgerHits = max(1, activeLedgerProviders.first.map { $0.value.prompts + $0.value.tools } ?? 1)

        return VStack(alignment: .leading, spacing: 6) {
            Text(l10n.t("平台分布", "By Provider"))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))

            if !summary.byProvider.isEmpty {
                ForEach(summary.byProvider.prefix(2)) { item in
                    let ratio = min(1.0, max(0.08, Double(item.totalTokens) / Double(maxTokens)))
                    let tint = ObsidianTheme.providerTint(item.provider)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Circle().fill(tint).frame(width: 6, height: 6)
                            Text(item.provider.displayName)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.86))
                                .lineLimit(1)
                            Spacer()
                            Text("\(UsageInfo.formatTokenCount(item.totalTokens)) · \(ModelPricing.formatUSD(item.costUSD))")
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.55))
                                .lineLimit(1).fixedSize()
                                .monospacedDigit()
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.08))
                                Capsule().fill(tint.opacity(0.85))
                                    .frame(width: max(4, geo.size.width * ratio))
                            }
                        }
                        .frame(height: 3.5)
                    }
                }
            } else if !activeLedgerProviders.isEmpty {
                ForEach(Array(activeLedgerProviders.prefix(2)), id: \.key) { prov, stats in
                    let hits = stats.prompts + stats.tools
                    let ratio = min(1.0, max(0.12, Double(hits) / Double(maxLedgerHits)))
                    let tint = ObsidianTheme.providerTint(prov)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Circle().fill(tint).frame(width: 6, height: 6)
                            Text(prov.displayName)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.86))
                                .lineLimit(1)
                            Spacer()
                            Text(l10n.t("\(stats.prompts)轮/\(stats.tools)工具", "\(stats.prompts)t/\(stats.tools)tl"))
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.55))
                                .lineLimit(1).fixedSize()
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.08))
                                Capsule().fill(tint.opacity(0.85))
                                    .frame(width: max(4, geo.size.width * ratio))
                            }
                        }
                        .frame(height: 3.5)
                    }
                }
            } else {
                Text("—")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.35))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
        .obsidianCard(cornerRadius: 12)
    }

    private func projectsSection(ledgerProjects: [LedgerProjectActivity]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(l10n.t("高频项目", "Top Projects"))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))

            if !summary.topProjects.isEmpty {
                ForEach(summary.topProjects.prefix(3)) { proj in
                    HStack(spacing: 5) {
                        Circle().fill(ObsidianTheme.providerTint(proj.provider)).frame(width: 5.5, height: 5.5)
                        Text(proj.name)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.84))
                            .lineLimit(1)
                        Spacer()
                        Text(UsageInfo.formatTokenCount(proj.totalTokens))
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1).fixedSize()
                            .monospacedDigit()
                    }
                }
            } else if !ledgerProjects.isEmpty {
                ForEach(ledgerProjects.prefix(3)) { proj in
                    HStack(spacing: 5) {
                        Circle().fill(ObsidianTheme.providerTint(proj.provider)).frame(width: 5.5, height: 5.5)
                        Text(proj.name)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.84))
                            .lineLimit(1)
                        Spacer()
                        Text(l10n.t("\(proj.interactions) 次", "\(proj.interactions)x"))
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1).fixedSize()
                            .monospacedDigit()
                    }
                }
            } else {
                Text(l10n.t("当前时间段无项目记录", "No project activity yet"))
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.36))
                    .lineLimit(2)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
        .obsidianCard(cornerRadius: 12)
    }

    private var emptyStateCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "chart.bar.doc.horizontal")
                .font(.system(size: 16))
                .foregroundStyle(ObsidianTheme.geminiViolet.opacity(0.75))
            VStack(alignment: .leading, spacing: 2) {
                Text(l10n.t("该时间段暂无活动记录", "No AI activity in this window"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.82))
                Text(l10n.t("在 Claude、Codex、Antigravity 或 Cursor 中发消息后将自动记录活动与消耗", "Use Claude, Codex, Antigravity, or Cursor to record activity & usage"))
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.42))
                    .lineLimit(2)
            }
            Spacer()
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 88)
        .obsidianCard(cornerRadius: 12)
    }

    private func metricMiniLabel(_ title: String, _ value: String, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 4.5, height: 4.5)
            Text("\(title) \(value)")
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.white.opacity(0.52))
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .monospacedDigit()
        }
    }
}
