//
//  SessionInspectorView.swift
//  Lumora
//
//  Lightweight session preview & instant approval inspector.
//

import AppKit
import SwiftUI

struct SessionInspectorView: View {
    let initialSession: SessionState
    @ObservedObject var sessionMonitor: SessionMonitor
    @ObservedObject var viewModel: NotchViewModel
    @ObservedObject private var l10n = LocalizationManager.shared

    private var session: SessionState {
        sessionMonitor.instances.first(where: { $0.sessionId == initialSession.sessionId }) ?? initialSession
    }

    private var tint: Color { ObsidianTheme.providerTint(session.provider) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            topBar

            if let permission = session.activePermission {
                approvalBanner(permission)
            }

            recentTimeline
        }
        .onAppear {
            sessionMonitor.refreshPreview(sessionId: session.sessionId)
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button(action: { viewModel.navigateHome() }) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10, weight: .bold))
                    Text(l10n.t("返回", "Back"))
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(Color.white.opacity(0.85))
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.08), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6))
            }
            .buttonStyle(TactileScaleButtonStyle())

            AgentIcon(provider: session.provider, size: 14, color: tint, animate: session.phase == .processing)

            VStack(alignment: .leading, spacing: 1) {
                Text(session.displayTitle)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(abbreviatedPath(session.cwd))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.42))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            GlassCircleButton(systemName: "arrow.up.forward.app", size: 26, iconSize: 10.5, helpText: l10n.t("跳转到窗口", "Focus Window")) {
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

            GlassCircleButton(systemName: "trash", size: 26, iconSize: 10, helpText: l10n.t("关闭记录", "Dismiss Session")) {
                sessionMonitor.archiveSession(sessionId: session.sessionId)
                viewModel.navigateHome()
            }
        }
    }

    private func approvalBanner(_ permission: PermissionContext) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ObsidianTheme.amber)
                Text(ToolKind.displayName(permission.toolName))
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(ObsidianTheme.amber)
                Spacer()
                Text(session.phase.isWaitingForApproval ? l10n.t("等待审批", "Permission Required") : l10n.t("请在终端审批", "Approve in Terminal"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.6))
            }

            if let input = permission.formattedInput {
                Text(input)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.88))
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Color.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            if session.phase.isWaitingForApproval {
                HStack(spacing: 8) {
                    Button {
                        sessionMonitor.denyPermission(sessionId: session.sessionId)
                    } label: {
                        Text(l10n.t("拒绝", "Deny"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(ObsidianTheme.coral)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(ObsidianTheme.coral.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(ObsidianTheme.coral.opacity(0.35), lineWidth: 0.6))
                    }
                    .buttonStyle(TactileScaleButtonStyle())

                    Button {
                        sessionMonitor.approvePermission(sessionId: session.sessionId)
                    } label: {
                        Text(l10n.t("允许", "Allow"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Color.black.opacity(0.9))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(ObsidianTheme.emerald, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(TactileScaleButtonStyle())
                }
            }
        }
        .padding(11)
        .obsidianCard(cornerRadius: 14, highlighted: true, tint: ObsidianTheme.amber)
    }

    private var recentTimeline: some View {
        Group {
            if session.recentTurns.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 16))
                        .foregroundStyle(tint.opacity(0.75))
                    Text(session.lastMessage ?? l10n.t("正在监听会话活动…", "Listening for session activity…"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 26)
                .obsidianCard(cornerRadius: 14)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 7) {
                        ForEach(session.recentTurns) { turn in
                            turnRow(turn)
                        }
                    }
                }
                .frame(maxHeight: 245)
            }
        }
    }

    private func turnRow(_ turn: PreviewTurn) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: turn.role == .user ? "person.fill" : (turn.role == .tool ? "wrench.and.screwdriver.fill" : "sparkles"))
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(turn.role == .user ? ObsidianTheme.sky : (turn.role == .tool ? ObsidianTheme.amber : tint))

                Text(turn.title ?? (turn.role == .user ? "You" : session.provider.displayName))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.55))
            }

            Text(turn.text)
                .font(turn.role == .tool ? .system(size: 11, design: .monospaced) : .system(size: 11.5))
                .foregroundStyle(Color.white.opacity(turn.role == .tool ? 0.78 : 0.90))
                .lineLimit(5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .obsidianCard(
            cornerRadius: 11,
            tint: turn.role == .user ? ObsidianTheme.sky : nil
        )
    }

    private func abbreviatedPath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}
