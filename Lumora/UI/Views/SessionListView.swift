//
//  SessionListView.swift
//  Lumora
//
//  Borderless AI Agent pulse rows (vertical for Gemini Plasma, compact column for Prism Ribbon).
//

import AppKit
import SwiftUI

struct SessionListView: View {
    @ObservedObject var sessionMonitor: SessionMonitor
    @ObservedObject var viewModel: NotchViewModel
    @ObservedObject private var l10n = LocalizationManager.shared
    let hasMusicVisible: Bool
    var compactSideColumn: Bool = false

    private var sortedInstances: [SessionState] {
        sessionMonitor.instances.sorted { a, b in
            let pa = phasePriority(a.phase), pb = phasePriority(b.phase)
            if pa != pb { return pa < pb }
            return (a.lastUserMessageDate ?? a.lastActivity) > (b.lastUserMessageDate ?? b.lastActivity)
        }
    }

    var body: some View {
        Group {
            if compactSideColumn {
                ribbonSideColumn
            } else {
                plasmaRowStack
            }
        }
        .onReceive(viewModel.$keyboardActivateTrigger) { trigger in
            guard trigger != nil,
                  viewModel.keyboardSelectedIndex >= 0,
                  viewModel.keyboardSelectedIndex < sortedInstances.count else { return }
            let target = sortedInstances[viewModel.keyboardSelectedIndex]
            sessionMonitor.refreshPreview(sessionId: target.sessionId)
            viewModel.inspect(target)
        }
    }

    // MARK: - Style A: Borderless Hairline Pulse Rows

    private var plasmaRowStack: some View {
        VStack(alignment: .leading, spacing: 4) {
            if sortedInstances.isEmpty {
                HStack(spacing: 8) {
                    GeminiSparkleIcon(size: 13, animate: true)
                    Text(l10n.t("AI Agent 已就绪", "Ready for AI Agents"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.68))
                    if !hasMusicVisible {
                        Text("· \(activeAgentSummary(limit: 4))")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.white.opacity(0.36))
                            .lineLimit(1)
                    }
                    Spacer()
                    Text(l10n.t("待命", "IDLE"))
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.30))
                }
                .padding(.vertical, hasMusicVisible ? 4 : 10)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(sortedInstances.enumerated()), id: \.element.stableId) { index, session in
                            BorderlessSessionRow(
                                session: session,
                                isSelected: index == viewModel.keyboardSelectedIndex,
                                onInspect: {
                                    sessionMonitor.refreshPreview(sessionId: session.sessionId)
                                    viewModel.inspect(session)
                                },
                                onFocus: { focusSession(session) },
                                onApprove: { sessionMonitor.approvePermission(sessionId: session.sessionId) },
                                onDeny: { sessionMonitor.denyPermission(sessionId: session.sessionId) },
                                onArchive: { sessionMonitor.archiveSession(sessionId: session.sessionId) }
                            )
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: min(CGFloat(sortedInstances.count) * 30, 96))
            }
        }
    }

    // MARK: - Style B: Editorial Compact Right Column

    private var ribbonSideColumn: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let top = sortedInstances.first {
                let isWorking = top.phase == .processing || top.phase == .compacting
                HStack(spacing: 5) {
                    GeminiSparkleIcon(size: 12, animate: isWorking || top.phase.isWaitingForApproval)
                    Text(top.phase.isWaitingForApproval ? l10n.t("需要审批", "Approval Needed") : top.provider.displayName)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(top.phase.isWaitingForApproval ? ObsidianTheme.amber : .white.opacity(0.92))
                        .lineLimit(1)
                    Spacer()
                    if sortedInstances.count > 1 {
                        Text("+\(sortedInstances.count - 1)")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.45))
                    }
                }

                Text(top.pendingToolInput ?? top.lastMessage ?? top.displayTitle)
                    .font(.system(size: 11, design: top.pendingToolName != nil ? .monospaced : .default))
                    .foregroundStyle(Color.white.opacity(0.55))
                    .lineLimit(1)

                if top.phase.isWaitingForApproval {
                    HStack(spacing: 6) {
                        Button {
                            sessionMonitor.denyPermission(sessionId: top.sessionId)
                        } label: {
                            Text(l10n.t("拒绝", "Deny"))
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(ObsidianTheme.coral)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(ObsidianTheme.coral.opacity(0.16), in: Capsule())
                        }
                        .buttonStyle(TactileScaleButtonStyle())

                        Button {
                            sessionMonitor.approvePermission(sessionId: top.sessionId)
                        } label: {
                            Text(l10n.t("允许", "Allow"))
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.black.opacity(0.9))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 3)
                                .background(
                                    LinearGradient(colors: [ObsidianTheme.emerald, ObsidianTheme.geminiCyan], startPoint: .leading, endPoint: .trailing),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(TactileScaleButtonStyle())
                    }
                    .padding(.top, 1)
                } else {
                    HStack(spacing: 6) {
                        Text(top.displayTitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.white.opacity(0.38))
                            .lineLimit(1)
                        Spacer()
                        if top.usage.totalTokens > 0 {
                            Text(top.usage.formattedTotal)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Color.white.opacity(0.40))
                        }
                    }
                }
            } else {
                HStack(spacing: 6) {
                    GeminiSparkleIcon(size: 12, animate: true)
                    Text(l10n.t("AI 助手", "AI Agents"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.85))
                }
                Text(l10n.t("待命 · 监听中", "Standby · Listening"))
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(0.45))
                Text(activeAgentSummary(limit: 3))
                    .font(.system(size: 10))
                    .foregroundStyle(Color.white.opacity(0.32))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            if let top = sortedInstances.first {
                sessionMonitor.refreshPreview(sessionId: top.sessionId)
                viewModel.inspect(top)
            }
        }
    }

    private func phasePriority(_ phase: SessionPhase) -> Int {
        switch phase {
        case .waitingForApproval, .waitingForTerminalApproval: return 0
        case .processing, .compacting: return 1
        case .waitingForInput: return 2
        case .idle, .ended: return 3
        }
    }

    private func activeAgentSummary(limit: Int) -> String {
        let installed = SessionProvider.allCases.filter {
            ExtendedAgentHookInstaller.isInstalled(for: $0)
        }
        let list = installed.isEmpty ? [.antigravity, .claude, .codex, .cursor] : installed
        let head = list.prefix(limit).map(\.displayName).joined(separator: " · ")
        let extra = list.count - limit
        return extra > 0 ? "\(head) +\(extra)" : head
    }

    private func focusSession(_ session: SessionState) {
        if let appName = session.provider.macOSAppName,
           let running = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == appName }) {
            running.activate()
            return
        }
        Task {
            if let pid = session.pid {
                _ = await YabaiController.shared.focusWindow(forClaudePid: pid)
            } else {
                _ = await YabaiController.shared.focusWindow(forWorkingDirectory: session.cwd)
            }
        }
    }
}

// MARK: - Borderless Session Row (Style A)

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

    private var tint: Color { ObsidianTheme.providerTint(session.provider) }
    private var isWorking: Bool { session.phase == .processing || session.phase == .compacting }

    var body: some View {
        HStack(spacing: 9) {
            if isWorking {
                GeminiSparkleIcon(size: 14, animate: true)
            } else {
                AgentIcon(provider: session.provider, size: 13.5, color: tint, animate: false)
            }

            HStack(spacing: 6) {
                Text(session.displayTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .lineLimit(1)

                if let tool = session.pendingToolName {
                    Text(ToolKind.displayName(tool))
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(ObsidianTheme.amber)
                    if let input = session.pendingToolInput {
                        Text(input)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.white.opacity(0.60))
                            .lineLimit(1)
                    }
                } else if let msg = session.lastMessage, !msg.isEmpty {
                    let isDuplicate = msg == session.displayTitle
                        || msg.hasPrefix(session.displayTitle)
                        || session.displayTitle.hasPrefix(msg)
                    Text(isDuplicate ? "· \(session.provider.displayName)" : "· \(msg)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.white.opacity(0.42))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            trailingAccessory
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(isHovered || isSelected ? 0.08 : 0))
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { isHovered = hovering }
        }
        .onTapGesture { onInspect() }
    }

    @ViewBuilder
    private var trailingAccessory: some View {
        if session.phase.isWaitingForApproval {
            HStack(spacing: 5) {
                Button(action: onDeny) {
                    Text(l10n.t("拒绝", "Deny"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(ObsidianTheme.coral)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(ObsidianTheme.coral.opacity(0.16), in: Capsule())
                }
                .buttonStyle(TactileScaleButtonStyle())

                Button(action: onApprove) {
                    Text(l10n.t("允许", "Allow"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.black.opacity(0.92))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(
                            LinearGradient(colors: [ObsidianTheme.emerald, ObsidianTheme.geminiCyan], startPoint: .leading, endPoint: .trailing),
                            in: Capsule()
                        )
                }
                .buttonStyle(TactileScaleButtonStyle())
            }
        } else if isHovered {
            HStack(spacing: 4) {
                GlassCircleButton(systemName: "arrow.up.forward.app", size: 22, iconSize: 9.5, helpText: l10n.t("跳转到窗口", "Focus Window"), action: onFocus)
                GlassCircleButton(systemName: "xmark", size: 22, iconSize: 9, helpText: l10n.t("关闭记录", "Dismiss"), action: onArchive)
            }
        } else if session.usage.totalTokens > 0 {
            Text(session.usage.formattedTotal)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.42))
        } else if session.phase == .waitingForInput {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(ObsidianTheme.emerald)
        }
    }
}
