//
//  SessionListView.swift
//  Lumora
//
//  AI Agent Command Deck with inline approval pills and orbital status badges.
//

import SwiftUI

struct SessionListView: View {
    @ObservedObject var sessionMonitor: SessionMonitor
    @ObservedObject var viewModel: NotchViewModel
    let hasMusicVisible: Bool

    private var sortedInstances: [SessionState] {
        sessionMonitor.instances.sorted { a, b in
            let pa = phasePriority(a.phase), pb = phasePriority(b.phase)
            if pa != pb { return pa < pb }
            return (a.lastUserMessageDate ?? a.lastActivity) > (b.lastUserMessageDate ?? b.lastActivity)
        }
    }

    private var activeCount: Int {
        sessionMonitor.instances.filter { $0.phase.isActive }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if sortedInstances.isEmpty {
                compactEmptyPill
            } else {
                sectionHeader
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 6) {
                        ForEach(Array(sortedInstances.enumerated()), id: \.element.stableId) { index, session in
                            SessionDeckRow(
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
                .frame(maxHeight: min(CGFloat(sortedInstances.count) * 66, 210))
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

    private var sectionHeader: some View {
        HStack(spacing: 6) {
            Text("AGENTS")
                .font(.system(size: 10, weight: .semibold))
                .tracking(1.1)
                .foregroundStyle(Color.white.opacity(0.45))

            if activeCount > 0 {
                HStack(spacing: 4) {
                    Circle()
                        .fill(ObsidianTheme.emerald)
                        .frame(width: 5, height: 5)
                    Text("\(activeCount) active")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(ObsidianTheme.emerald.opacity(0.95))
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(ObsidianTheme.emerald.opacity(0.14), in: Capsule())
            }

            Spacer()

            Text("\(sortedInstances.count)")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.white.opacity(0.35))
        }
        .padding(.horizontal, 4)
    }

    private var compactEmptyPill: some View {
        HStack(spacing: 10) {
            HStack(spacing: -4) {
                ForEach(SessionProvider.allCases, id: \.self) { provider in
                    AgentIcon(provider: provider, size: 11, color: ObsidianTheme.providerTint(provider).opacity(0.75))
                        .frame(width: 20, height: 20)
                        .background(ObsidianTheme.obsidianBase.opacity(0.9), in: Circle())
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6))
                }
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("Ready for AI Agents")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.82))
                if !hasMusicVisible {
                    Text("Start Claude Code, Codex, Cursor, or OpenCode")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.white.opacity(0.44))
                }
            }

            Spacer()

            Text("IDLE")
                .font(.system(size: 9, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(Color.white.opacity(0.36))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.white.opacity(0.06), in: Capsule())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, hasMusicVisible ? 9 : 14)
        .obsidianCard(cornerRadius: 14)
    }

    private func phasePriority(_ phase: SessionPhase) -> Int {
        switch phase {
        case .waitingForApproval, .waitingForTerminalApproval: return 0
        case .processing, .compacting: return 1
        case .waitingForInput: return 2
        case .idle, .ended: return 3
        }
    }

    private func focusSession(_ session: SessionState) {
        Task {
            if let pid = session.pid {
                _ = await YabaiController.shared.focusWindow(forClaudePid: pid)
            } else {
                _ = await YabaiController.shared.focusWindow(forWorkingDirectory: session.cwd)
            }
        }
    }
}

// MARK: - Session Deck Row

private struct SessionDeckRow: View {
    let session: SessionState
    let isSelected: Bool
    let onInspect: () -> Void
    let onFocus: () -> Void
    let onApprove: () -> Void
    let onDeny: () -> Void
    let onArchive: () -> Void

    @State private var isHovered = false

    private var tint: Color { ObsidianTheme.providerTint(session.provider) }

    var body: some View {
        HStack(spacing: 11) {
            providerBadge

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(session.displayTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.95))
                        .lineLimit(1)

                    Text(session.provider.displayName)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(tint.opacity(0.16), in: Capsule())

                    if session.usage.totalTokens > 0 {
                        Text(session.usage.formattedTotal)
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.38))
                    }
                }

                subtitleLine
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            trailingAccessory
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .obsidianCard(
            cornerRadius: 14,
            highlighted: isHovered || isSelected,
            tint: session.phase.isWaitingForApproval ? ObsidianTheme.amber : nil
        )
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) { isHovered = hovering }
        }
        .onTapGesture { onInspect() }
    }

    private var providerBadge: some View {
        let isWorking = session.phase == .processing || session.phase == .compacting
        let isApproval = session.phase.isWaitingForApproval || session.phase.isWaitingForTerminalApproval
        let ringColor = isApproval ? ObsidianTheme.amber : (session.phase == .waitingForInput ? ObsidianTheme.emerald : tint)

        return ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(tint.opacity(0.14))
                .frame(width: 30, height: 30)
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(ringColor.opacity(isWorking || isApproval ? 0.65 : 0.22), lineWidth: isWorking || isApproval ? 1.1 : 0.6)
                )

            AgentIcon(provider: session.provider, size: 15, color: tint, animate: isWorking)
        }
    }

    @ViewBuilder
    private var subtitleLine: some View {
        if let tool = session.pendingToolName {
            HStack(spacing: 4) {
                Text(ToolKind.displayName(tool))
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(ObsidianTheme.amber)
                if let input = session.pendingToolInput {
                    Text(input)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.58))
                        .lineLimit(1)
                }
            }
        } else if let msg = session.lastMessage, !msg.isEmpty {
            HStack(spacing: 4) {
                if session.lastMessageRole == "tool", let tool = session.lastToolName {
                    Text(ToolKind.displayName(tool))
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(tint.opacity(0.85))
                }
                Text(msg)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(0.50))
                    .lineLimit(1)
            }
        } else {
            Text(phaseText)
                .font(.system(size: 11))
                .foregroundStyle(Color.white.opacity(0.42))
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var trailingAccessory: some View {
        if session.phase.isWaitingForApproval {
            HStack(spacing: 5) {
                Button(action: onDeny) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(ObsidianTheme.coral)
                        .frame(width: 24, height: 24)
                        .background(ObsidianTheme.coral.opacity(0.16), in: Circle())
                        .overlay(Circle().strokeBorder(ObsidianTheme.coral.opacity(0.35), lineWidth: 0.6))
                }
                .buttonStyle(TactileScaleButtonStyle())
                .help("Deny")

                Button(action: onApprove) {
                    HStack(spacing: 3) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9.5, weight: .bold))
                        Text("Allow")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(Color.black.opacity(0.88))
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(ObsidianTheme.emerald, in: Capsule())
                }
                .buttonStyle(TactileScaleButtonStyle())
                .help("Approve tool call")
            }
        } else if session.phase.isWaitingForTerminalApproval {
            Text("Terminal")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(ObsidianTheme.amber)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(ObsidianTheme.amber.opacity(0.16), in: Capsule())
        } else if isHovered {
            HStack(spacing: 5) {
                if session.pid != nil || !session.cwd.isEmpty {
                    GlassCircleButton(systemName: "arrow.up.forward.app", size: 24, iconSize: 10, helpText: "Focus Terminal", action: onFocus)
                }
                GlassCircleButton(systemName: "xmark", size: 24, iconSize: 9.5, helpText: "Dismiss", action: onArchive)
            }
        } else {
            statusPill
        }
    }

    @ViewBuilder
    private var statusPill: some View {
        switch session.phase {
        case .processing, .compacting:
            ProcessingSpinner(color: tint)
                .scaleEffect(0.85)
        case .waitingForInput:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(ObsidianTheme.emerald)
        default:
            Circle()
                .fill(Color.white.opacity(0.20))
                .frame(width: 6, height: 6)
        }
    }

    private var phaseText: String {
        switch session.phase {
        case .processing: return "Thinking…"
        case .compacting: return "Compacting context…"
        case .waitingForInput: return "Ready for input"
        case .waitingForApproval: return "Awaiting approval"
        case .waitingForTerminalApproval: return "Approve in terminal"
        case .idle: return session.projectName
        case .ended: return "Ended"
        }
    }
}
