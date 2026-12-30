//
//  SessionListView.swift
//  Lumora
//

import AppKit
import SwiftUI

struct SessionListView: View {
    @ObservedObject var sessionMonitor: SessionMonitor
    @ObservedObject var viewModel: NotchViewModel
    @ObservedObject private var l10n = LocalizationManager.shared
    let hasMusicVisible: Bool
    var compactSideColumn: Bool = false
    @State private var cachedInstalledAgents: [SessionProvider] = []
    @State private var filterMode: SessionFilterMode = .all
    @State private var groupByProject: Bool = false
    @State private var collapsedGroupIds: Set<String> = []

    private var sortedInstances: [SessionState] {
        SessionListOrganizer.sort(sessionMonitor.instances)
    }

    private var filteredInstances: [SessionState] {
        SessionListOrganizer.filter(sessionMonitor.instances, mode: filterMode)
    }

    private var showDenseControls: Bool {
        SessionListOrganizer.shouldShowDenseControls(for: sessionMonitor.instances)
    }

    private var attentionCount: Int {
        sessionMonitor.instances.filter { $0.needsAttention || $0.phase.isWorking }.count
    }

    var body: some View {
        Group {
            if compactSideColumn { ribbonSideColumn } else { plasmaRowStack }
        }
        .onAppear { refreshInstalledAgentsAsync() }
        .onReceive(viewModel.$keyboardActivateTrigger) { trigger in
            let visible = filteredInstances
            guard trigger != nil, viewModel.keyboardSelectedIndex >= 0, viewModel.keyboardSelectedIndex < visible.count else { return }
            let target = visible[viewModel.keyboardSelectedIndex]
            sessionMonitor.refreshPreview(sessionId: target.sessionId)
            viewModel.inspect(target)
        }
        .onChange(of: sessionMonitor.instances.count) { _, newCount in
            if newCount < 4 {
                if filterMode != .all { filterMode = .all }
                if groupByProject { groupByProject = false }
            }
        }
    }

    private var denseControlBar: some View {
        HStack(spacing: 6) {
            filterChip(title: l10n.t("全部 \(sortedInstances.count)", "All \(sortedInstances.count)"), active: filterMode == .all) {
                filterMode = .all
            }
            filterChip(title: l10n.t("关注 \(attentionCount)", "Active \(attentionCount)"), active: filterMode == .attentionOnly) {
                filterMode = .attentionOnly
            }
            Spacer()
            if SessionListOrganizer.hasMultiSessionProject(in: filteredInstances) || groupByProject {
                Button {
                    withAnimation(.spring(duration: 0.24, bounce: 0.08)) { groupByProject.toggle() }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: groupByProject ? "rectangle.3.group.fill" : "rectangle.3.group")
                            .font(.system(size: 8.5, weight: .semibold))
                        Text(l10n.t("按项目", "Group"))
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    .foregroundStyle(groupByProject ? ObsidianTheme.geminiCyan : .white.opacity(0.48))
                    .padding(.horizontal, 6).padding(.vertical, 2.5)
                    .background(Capsule().fill(groupByProject ? ObsidianTheme.geminiViolet.opacity(0.24) : .white.opacity(0.06)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 2)
    }

    private func filterChip(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(active ? .white : .white.opacity(0.46))
                .padding(.horizontal, 7).padding(.vertical, 2.5)
                .background(Capsule().fill(active ? Color.white.opacity(0.16) : Color.white.opacity(0.05)))
        }
        .buttonStyle(.plain)
    }

    private var plasmaRowStack: some View {
        VStack(alignment: .leading, spacing: 4) {
            if sortedInstances.isEmpty {
                HStack(spacing: 8) {
                    GeminiSparkleIcon(size: 13, animate: true)
                    Text(l10n.t("AI Agent 已就绪", "Ready for AI Agents"))
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.68))
                    if !hasMusicVisible {
                        Text("· \(activeAgentSummary(limit: 4))").font(.system(size: 11)).foregroundStyle(.white.opacity(0.36)).lineLimit(1)
                    }
                    Spacer()
                    Button { viewModel.toggleFocus() } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "timer").font(.system(size: 9, weight: .semibold))
                            Text(l10n.t("专注", "Focus")).font(.system(size: 9.5, weight: .semibold))
                        }
                        .foregroundStyle(.white.opacity(0.45))
                        .padding(.horizontal, 6).padding(.vertical, 2.5)
                        .background(.white.opacity(0.06), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    Text(l10n.t("待命", "IDLE")).font(.system(size: 9.5, weight: .semibold, design: .monospaced)).foregroundStyle(.white.opacity(0.30))
                }
                .padding(.vertical, hasMusicVisible ? 4 : 10)
            } else {
                if showDenseControls { denseControlBar }
                if filteredInstances.isEmpty {
                    Text(l10n.t("当前没有运行中或待审批的会话", "No active or attention-needed sessions"))
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.42))
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 10)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 2) {
                            if groupByProject {
                                groupedSessionRows
                            } else {
                                flatSessionRows
                            }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: showDenseControls ? 134 : min(CGFloat(filteredInstances.count) * 36 - 2, 106))
                }
            }
        }
    }

    @ViewBuilder
    private var flatSessionRows: some View {
        ForEach(Array(filteredInstances.enumerated()), id: \.element.stableId) { index, session in
            sessionRow(for: session, isSelected: index == viewModel.keyboardSelectedIndex)
        }
    }

    @ViewBuilder
    private var groupedSessionRows: some View {
        ForEach(SessionListOrganizer.groupByProject(filteredInstances)) { group in
            let isCollapsed = collapsedGroupIds.contains(group.id) && !group.hasPendingApproval
            VStack(alignment: .leading, spacing: 2) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        if isCollapsed { collapsedGroupIds.remove(group.id) } else { collapsedGroupIds.insert(group.id) }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 8, weight: .bold)).foregroundStyle(.white.opacity(0.42))
                        Text(group.projectName)
                            .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                        Text("\(group.sessions.count)")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.55))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(.white.opacity(0.08), in: Capsule())
                        Spacer()
                        if group.workingCount > 0 {
                            Text(l10n.t("\(group.workingCount) 运行中", "\(group.workingCount) active"))
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .foregroundStyle(ObsidianTheme.geminiCyan.opacity(0.85))
                        }
                    }
                    .padding(.horizontal, 6).padding(.vertical, 3)
                }
                .buttonStyle(.plain)

                if !isCollapsed {
                    ForEach(group.sessions, id: \.stableId) { session in
                        sessionRow(for: session, isSelected: false)
                            .padding(.leading, 8)
                    }
                }
            }
        }
    }

    private func sessionRow(for session: SessionState, isSelected: Bool) -> some View {
        BorderlessSessionRow(
            session: session,
            isSelected: isSelected,
            onInspect: { sessionMonitor.refreshPreview(sessionId: session.sessionId); viewModel.inspect(session) },
            onFocus: { WindowFocusService.focus(session: session) },
            onApprove: {
                if let tid = session.pendingToolId {
                    sessionMonitor.approvePermission(sessionId: session.sessionId, toolUseId: tid)
                }
            },
            onDeny: {
                if let tid = session.pendingToolId {
                    sessionMonitor.denyPermission(sessionId: session.sessionId, toolUseId: tid)
                }
            },
            onArchive: { sessionMonitor.archiveSession(sessionId: session.sessionId) }
        )
    }

    private var ribbonSideColumn: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let top = sortedInstances.first {
                HStack(spacing: 5) {
                    let topRisk = top.activePermission?.riskAssessment ?? .safe
                    let isDanger = topRisk.level == .danger
                    GeminiSparkleIcon(size: 12, animate: top.phase.isWorking || top.phase.isWaitingForApproval)
                    Text(top.phase.isWaitingForApproval
                         ? (isDanger ? l10n.t("高危审批", "Risky Approval") : l10n.t("需要审批", "Approval Needed"))
                         : top.provider.displayName)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(top.phase.isWaitingForApproval ? (isDanger ? ObsidianTheme.coral : ObsidianTheme.amber) : .white.opacity(0.92)).lineLimit(1)
                    Spacer()
                    if sortedInstances.count > 1 {
                        Text("+\(sortedInstances.count - 1)").font(.system(size: 9.5, weight: .semibold, design: .monospaced)).foregroundStyle(.white.opacity(0.45))
                    }
                }
                Text(top.pendingToolInput ?? top.lastMessage ?? top.displayTitle)
                    .font(.system(size: 11, design: top.pendingToolName != nil ? .monospaced : .default))
                    .foregroundStyle(.white.opacity(0.55)).lineLimit(1)

                if top.phase.isWaitingForApproval, let tid = top.pendingToolId {
                    ApprovalPills(
                        onDeny: { sessionMonitor.denyPermission(sessionId: top.sessionId, toolUseId: tid) },
                        onApprove: { sessionMonitor.approvePermission(sessionId: top.sessionId, toolUseId: tid) }
                    ).padding(.top, 1)
                } else {
                    HStack(spacing: 6) {
                        Text(top.displayTitle).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.38)).lineLimit(1)
                        Spacer()
                        if top.usage.totalTokens > 0 {
                            Text(top.usage.formattedTotal).font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.35))
                        }
                    }
                }
            } else {
                HStack(spacing: 5) {
                    GeminiSparkleIcon(size: 12, animate: true)
                    Text(l10n.t("AI 助手", "AI Agents")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                }
                Text(l10n.t("待命 · 监听中", "Standby · Listening")).font(.system(size: 11)).foregroundStyle(.white.opacity(0.45))
                Text(activeAgentSummary(limit: 3)).font(.system(size: 10)).foregroundStyle(.white.opacity(0.32)).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            if let top = sortedInstances.first { sessionMonitor.refreshPreview(sessionId: top.sessionId); viewModel.inspect(top) }
        }
    }

    private func activeAgentSummary(limit: Int) -> String {
        let list = cachedInstalledAgents.isEmpty ? [.antigravity, .claude, .codex, .cursor] : cachedInstalledAgents
        let head = list.prefix(limit).map(\.displayName).joined(separator: " · ")
        return list.count > limit ? "\(head) +\(list.count - limit)" : head
    }

    private func refreshInstalledAgentsAsync() {
        Task.detached(priority: .utility) {
            let active = SessionProvider.allCases.filter { AgentHookManager.isInstalled(for: $0) }
            await MainActor.run { cachedInstalledAgents = active }
        }
    }
}

private struct ApprovalPills: View {
    @ObservedObject private var l10n = LocalizationManager.shared
    let onDeny: () -> Void
    let onApprove: () -> Void

    var body: some View {
        HStack(spacing: 5) {
            Button(action: onDeny) {
                Text(l10n.t("拒绝", "Deny")).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(ObsidianTheme.coral)
                    .padding(.horizontal, 8).padding(.vertical, 3).background(ObsidianTheme.coral.opacity(0.16), in: Capsule())
            }.buttonStyle(TactileScaleButtonStyle())
            Button(action: onApprove) {
                Text(l10n.t("允许", "Allow")).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.black.opacity(0.92))
                    .padding(.horizontal, 10).padding(.vertical, 3)
                    .background(LinearGradient(colors: [ObsidianTheme.emerald, ObsidianTheme.geminiCyan], startPoint: .leading, endPoint: .trailing), in: Capsule())
            }.buttonStyle(TactileScaleButtonStyle())
        }
    }
}

private struct BorderlessSessionRow: View {
    let session: SessionState
    let isSelected: Bool
    let onInspect: () -> Void
    let onFocus: () -> Void
    let onApprove: () -> Void
    let onDeny: () -> Void
    let onArchive: () -> Void

    @State private var isHovered = false
    @ObservedObject private var l10n = LocalizationManager.shared

    var body: some View {
        HStack(spacing: 9) {
            if session.phase.isWorking {
                GeminiSparkleIcon(size: 14, animate: true)
            } else {
                AgentIcon(provider: session.provider, size: 13.5, color: ObsidianTheme.providerTint(session.provider))
            }
            HStack(spacing: 6) {
                Text(session.displayTitle).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.92)).lineLimit(1)
                if let permission = session.activePermission {
                    let risk = permission.riskAssessment
                    if risk.level != .safe {
                        let color = risk.level == .danger ? ObsidianTheme.coral : ObsidianTheme.amber
                        Text(risk.badgeTitle(isChinese: l10n.isChinese))
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(risk.level == .danger ? .white : .black.opacity(0.9))
                            .padding(.horizontal, 5).padding(.vertical, 1.5)
                            .background(color, in: Capsule())
                    }
                    Text(ToolKind.displayName(permission.toolName))
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(risk.level == .danger ? ObsidianTheme.coral : ObsidianTheme.amber)
                    if let input = permission.formattedInput {
                        Text(input).font(.system(size: 11)).foregroundStyle(.white.opacity(0.60)).lineLimit(1)
                    }
                } else if let msg = session.lastMessage, !msg.isEmpty {
                    let dup = msg == session.displayTitle || msg.hasPrefix(session.displayTitle) || session.displayTitle.hasPrefix(msg)
                    Text(dup ? "· \(session.provider.displayName)" : "· \(msg)").font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.42)).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if session.phase.isWaitingForApproval {
                ApprovalPills(onDeny: onDeny, onApprove: onApprove)
            } else if isHovered {
                HStack(spacing: 4) {
                    GlassCircleButton(systemName: "arrow.up.forward.app", size: 22, iconSize: 9.5, helpText: l10n.t("跳转到窗口", "Focus Window"), action: onFocus)
                    GlassCircleButton(systemName: "xmark", size: 22, iconSize: 9, helpText: l10n.t("关闭记录", "Dismiss"), action: onArchive)
                }
            } else if session.phase.isWorking, let started = session.activePhaseStartedAt {
                ActiveElapsedBadge(startedAt: started, tint: ObsidianTheme.providerTint(session.provider), compact: true)
            } else if session.usage.totalTokens > 0 {
                Text(session.usage.formattedTotal).font(.system(size: 10.5, weight: .medium, design: .monospaced)).foregroundStyle(.white.opacity(0.42))
            } else if session.phase == .waitingForInput {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 12)).foregroundStyle(ObsidianTheme.emerald)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(isHovered || isSelected ? 0.08 : 0)))
        .contentShape(Rectangle())
        .onHover { hovering in withAnimation(.easeOut(duration: 0.12)) { isHovered = hovering } }
        .onTapGesture { onInspect() }
    }
}
