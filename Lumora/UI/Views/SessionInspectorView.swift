//
//  SessionInspectorView.swift
//  Lumora
//

import AppKit
import SwiftUI

struct SessionInspectorView: View {
    let initialSession: SessionState
    @ObservedObject var sessionMonitor: SessionMonitor
    @ObservedObject var viewModel: NotchViewModel
    @ObservedObject private var shortcutStore = ShortcutStore.shared
    @ObservedObject private var l10n = LocalizationManager.shared

    private var session: SessionState { sessionMonitor.instances.first { $0.sessionId == initialSession.sessionId } ?? initialSession }
    private var tint: Color { ObsidianTheme.providerTint(session.provider) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            topBar
            if session.usage.totalTokens > 0 || session.usage.latestContextTokens > 0 { contextMeterBar }
            if let permission = session.activePermission { approvalBanner(permission) }
            recentTimeline
        }
        .onAppear { sessionMonitor.refreshPreview(sessionId: session.sessionId) }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            NotchBackButton { viewModel.navigateHome() }
            AgentIcon(provider: session.provider, size: 14, color: tint, animate: session.phase == .processing)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(session.displayTitle).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                    if session.phase.isActive, let started = session.activePhaseStartedAt {
                        ActiveElapsedBadge(startedAt: started, tint: tint)
                    }
                }
                Text(PathFormatting.abbreviateHome(session.cwd))
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.42)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            GlassCircleButton(systemName: "arrow.up.forward.app", size: 26, iconSize: 10.5, helpText: l10n.t("跳转到窗口", "Focus Window")) {
                WindowFocusService.focus(session: session)
            }
            GlassCircleButton(systemName: "trash", size: 26, iconSize: 10, helpText: l10n.t("关闭记录", "Dismiss Session")) {
                sessionMonitor.archiveSession(sessionId: session.sessionId); viewModel.navigateHome()
            }
        }
    }

    private var contextMeterBar: some View {
        let usage = session.usage
        let ratio = usage.contextFillRatio
        let pct = Int((ratio * 100).rounded())
        let isHigh = ratio >= 0.80
        let barColor: Color = isHigh ? ObsidianTheme.coral : (ratio >= 0.65 ? ObsidianTheme.amber : ObsidianTheme.geminiCyan)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                if usage.latestContextTokens > 0 {
                    Text(l10n.t("上下文 \(pct)%", "Context \(pct)%")).font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(barColor)
                    Text("\(UsageInfo.formatTokenCount(usage.latestContextTokens)) / \(UsageInfo.formatTokenCount(usage.contextWindowLimit))")
                        .font(.system(size: 9.5, design: .monospaced)).foregroundStyle(.white.opacity(0.42))
                    if isHigh {
                        ObsidianBadgePill(text: l10n.t("建议压缩", "Compact soon"), foreground: .white, background: ObsidianTheme.coral.opacity(0.85), monospaced: false)
                    }
                } else {
                    Text(l10n.t("会话消耗", "Session Usage")).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.55))
                }
                Spacer()
                Text("\(usage.formattedTotal) · \(ModelPricing.formatUSD(usage.estimatedCostUSD))")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced)).foregroundStyle(.white.opacity(0.55)).monospacedDigit()
            }
            if usage.latestContextTokens > 0 { ObsidianProgressBar(ratio: ratio, fill: barColor, trackOpacity: 0.08, height: 4) }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .obsidianCard(cornerRadius: 11, highlighted: isHigh, tint: isHigh ? ObsidianTheme.coral : nil)
    }

    private func approvalBanner(_ permission: PermissionContext) -> some View {
        let risk = permission.riskAssessment
        let isDanger = risk.level == .danger
        let bannerTint = isDanger ? ObsidianTheme.coral : ObsidianTheme.amber

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: isDanger ? "exclamationmark.shield.fill" : "shield.lefthalf.filled")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(bannerTint)
                Text(ToolKind.displayName(permission.toolName)).font(.system(size: 11.5, weight: .semibold, design: .monospaced)).foregroundStyle(bannerTint)
                if risk.level != .safe {
                    ObsidianBadgePill(text: risk.badgeTitle(isChinese: l10n.isChinese),
                                      foreground: isDanger ? .white : .black.opacity(0.9), background: bannerTint, fontSize: 9.5)
                }
                Spacer()
                Text(session.phase.isWaitingForApproval ? l10n.t("等待审批", "Permission Required") : l10n.t("请在终端审批", "Approve in Terminal"))
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.6))
            }
            if risk.level != .safe {
                HStack(spacing: 5) {
                    Image(systemName: isDanger ? "exclamationmark.triangle.fill" : "info.circle.fill").font(.system(size: 10)).foregroundStyle(bannerTint)
                    Text(risk.localizedReason(isChinese: l10n.isChinese)).font(.system(size: 10.5, weight: .medium)).foregroundStyle(bannerTint.opacity(0.95))
                }
            }
            if let input = permission.formattedInput {
                Text(input).font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.88)).lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                    .background(.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            if session.phase.isWaitingForApproval { approvalActionButtons(requestId: permission.toolUseId, isDanger: isDanger) }
        }
        .padding(11).obsidianCard(cornerRadius: 14, highlighted: true, tint: bannerTint)
    }

    private func approvalActionButtons(requestId: String, isDanger: Bool) -> some View {
        let approveHint = shortcutStore.combinations(for: .approvePermission).first?.displayString ?? "⌘⏎"
        let denyHint = shortcutStore.combinations(for: .denyPermission).first?.displayString ?? "⌘Esc"
        return HStack(spacing: 8) {
            Button { sessionMonitor.denyPermission(sessionId: session.sessionId, toolUseId: requestId) } label: {
                HStack(spacing: 5) {
                    Text(l10n.t("拒绝", "Deny")).font(.system(size: 11.5, weight: .semibold))
                    Text(denyHint).font(.system(size: 9.5, weight: .medium, design: .monospaced)).opacity(0.7)
                }
                .foregroundStyle(ObsidianTheme.coral)
                .frame(maxWidth: .infinity).padding(.vertical, 6)
                .background(ObsidianTheme.coral.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(ObsidianTheme.coral.opacity(0.35), lineWidth: 0.6))
            }.buttonStyle(TactileScaleButtonStyle())
            Button { sessionMonitor.approvePermission(sessionId: session.sessionId, toolUseId: requestId) } label: {
                HStack(spacing: 5) {
                    Text(isDanger ? l10n.t("确认允许", "Allow Anyway") : l10n.t("允许", "Allow")).font(.system(size: 11.5, weight: .semibold))
                    Text(approveHint).font(.system(size: 9.5, weight: .medium, design: .monospaced)).opacity(0.65)
                }
                .foregroundStyle(.black.opacity(0.9))
                .frame(maxWidth: .infinity).padding(.vertical, 6)
                .background(isDanger ? ObsidianTheme.amber : ObsidianTheme.emerald, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }.buttonStyle(TactileScaleButtonStyle())
        }
    }

    private var recentTimeline: some View {
        Group {
            if session.recentTurns.isEmpty {
                ObsidianEmptyStateCard(
                    icon: "sparkles", iconColor: tint.opacity(0.75),
                    title: session.lastMessage ?? l10n.t("正在监听会话活动…", "Listening for session activity…"),
                    subtitle: session.provider.displayName, minHeight: 96
                )
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 7) {
                        ForEach(session.recentTurns) { turn in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 5) {
                                    Image(systemName: turn.role == .user ? "person.fill" : (turn.role == .tool ? "wrench.and.screwdriver.fill" : "sparkles"))
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(turn.role == .user ? ObsidianTheme.sky : (turn.role == .tool ? ObsidianTheme.amber : tint))
                                    Text(turn.title ?? (turn.role == .user ? "You" : session.provider.displayName))
                                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.55))
                                }
                                Text(turn.text)
                                    .font(turn.role == .tool ? .system(size: 11, design: .monospaced) : .system(size: 11.5))
                                    .foregroundStyle(.white.opacity(turn.role == .tool ? 0.78 : 0.90))
                                    .lineLimit(5).fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 8)
                            .obsidianCard(cornerRadius: 11, tint: turn.role == .user ? ObsidianTheme.sky : nil)
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
    }
}

struct ActiveElapsedBadge: View {
    let startedAt: Date
    var tint: Color = ObsidianTheme.geminiCyan
    var compact: Bool = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let text = format(from: startedAt, to: context.date) {
                Text(text)
                    .font(.system(size: compact ? 9.5 : 10, weight: .medium, design: .monospaced))
                    .monospacedDigit().lineLimit(1).fixedSize()
                    .foregroundStyle(tint.opacity(compact ? 0.82 : 0.92))
                    .padding(.horizontal, compact ? 5 : 6).padding(.vertical, compact ? 1.5 : 2)
                    .background(tint.opacity(0.14), in: Capsule())
            }
        }
    }

    private func format(from start: Date, to now: Date) -> String? {
        let total = max(0, Int(now.timeIntervalSince(start)))
        guard total >= 1 else { return nil }
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        if h > 0 { return String(format: "%dh %02dm", h, m) }
        if m > 0 { return String(format: "%dm %02ds", m, s) }
        return "\(s)s"
    }
}
