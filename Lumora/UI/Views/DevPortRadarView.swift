//
//  DevPortRadarView.swift
//  Lumora
//
//  Obsidian x Gemini local Dev Server port radar view.
//  Scans strictly on demand with zero subprocess forks.
//

import AppKit
import SwiftUI

struct DevPortRadarView: View {
    @ObservedObject var store: DevPortStore
    @ObservedObject var sessionMonitor: SessionMonitor
    @ObservedObject var viewModel: NotchViewModel
    @ObservedObject private var l10n = LocalizationManager.shared
    let telemetryEnabled: Bool

    @State private var copiedPortId: String?
    @State private var confirmStopId: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            topControlRow
            if store.ports.isEmpty && !store.isScanning {
                emptyStateCard
            } else {
                portsList
            }
        }
        .padding(.top, 6)
        .onAppear { store.refresh(sessions: sessionMonitor.instances) }
        .onDisappear { store.cancel() }
    }

    private var topControlRow: some View {
        HStack(spacing: 6) {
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
                switchChip(icon: "cpu", title: l10n.t("硬件", "HW")) { viewModel.toggleTelemetry() }
            }
            switchChip(icon: "chart.bar.xaxis", title: l10n.t("用量", "AI")) { viewModel.toggleUsage() }
            switchChip(icon: "timer", title: l10n.t("专注", "Focus")) { viewModel.toggleFocus() }

            Spacer(minLength: 4)

            Text(l10n.t("\(store.ports.count) 个端口", "\(store.ports.count) ports"))
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(ObsidianTheme.geminiCyan.opacity(0.85))
                .monospacedDigit()
                .lineLimit(1).fixedSize()

            GlassCircleButton(
                systemName: "arrow.clockwise",
                size: 22,
                iconSize: 9.5,
                helpText: l10n.t("重新扫描本地端口", "Rescan Local Ports"),
                action: { store.refresh(sessions: sessionMonitor.instances) }
            )
            .opacity(store.isScanning ? 0.5 : 1.0)
        }
    }

    private func switchChip(icon: String, title: String, action: @escaping () -> Void) -> some View {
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

    private var portsList: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 6) {
                ForEach(store.ports) { item in
                    portRow(item)
                }
            }
        }
        .frame(maxHeight: 164)
    }

    private func portRow(_ item: DevServerPort) -> some View {
        let isCopied = copiedPortId == item.id
        let isConfirmingStop = confirmStopId == item.id
        let badgeTint = item.matchedProvider.map { ObsidianTheme.providerTint($0) } ?? ObsidianTheme.geminiCyan

        return HStack(spacing: 8) {
            Text(":\(item.port)")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(badgeTint)
                .monospacedDigit()
                .lineLimit(1).fixedSize()
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(badgeTint.opacity(0.14), in: Capsule())

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 5) {
                    Text(item.projectName)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                    if let provider = item.matchedProvider {
                        Text(provider.displayName)
                            .font(.system(size: 9, weight: .semibold))
                            .lineLimit(1).fixedSize()
                            .foregroundStyle(ObsidianTheme.providerTint(provider))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(ObsidianTheme.providerTint(provider).opacity(0.16), in: Capsule())
                    }
                }
                Text("\(item.processName) · PID \(item.pid)")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.42))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 4) {
                GlassCircleButton(
                    systemName: "safari",
                    size: 22,
                    iconSize: 9.5,
                    helpText: l10n.t("在浏览器打开 \(item.urlString)", "Open \(item.urlString)")
                ) {
                    if let url = URL(string: item.urlString) {
                        NSWorkspace.shared.open(url)
                        viewModel.notchClose()
                    }
                }

                GlassCircleButton(
                    systemName: isCopied ? "checkmark" : "doc.on.doc",
                    size: 22,
                    iconSize: 9,
                    helpText: l10n.t("复制地址", "Copy URL")
                ) {
                    copyURL(item)
                }

                if isConfirmingStop {
                    Button {
                        confirmStopId = nil
                        store.stop(port: item, sessions: sessionMonitor.instances)
                    } label: {
                        Text(l10n.t("确认停止", "Stop?"))
                            .font(.system(size: 9.5, weight: .bold))
                            .lineLimit(1).fixedSize()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7).padding(.vertical, 3.5)
                            .background(ObsidianTheme.coral, in: Capsule())
                    }
                    .buttonStyle(TactileScaleButtonStyle())
                } else {
                    GlassCircleButton(
                        systemName: "stop.circle",
                        size: 22,
                        iconSize: 9.5,
                        helpText: l10n.t("停止服务 (SIGTERM)", "Stop Server (SIGTERM)")
                    ) {
                        armStopConfirm(for: item.id)
                    }
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .obsidianCard(cornerRadius: 11, highlighted: item.matchedProvider != nil, tint: item.matchedProvider != nil ? badgeTint : nil)
    }

    private var emptyStateCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "network")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(ObsidianTheme.geminiCyan.opacity(0.80))
            Text(l10n.t("未检测到活跃的本地开发端口", "No active local dev servers found"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.86))
            Text(l10n.t("启动 Vite / Next / Node / Python / Wrangler 等本地服务后点击刷新即可显示", "Start Vite, Next, Node, Python, or Wrangler and refresh to inspect"))
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.42))
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 164)
        .obsidianCard(cornerRadius: 13)
    }

    private func copyURL(_ item: DevServerPort) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.urlString, forType: .string)
        copiedPortId = item.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            if copiedPortId == item.id { copiedPortId = nil }
        }
    }

    private func armStopConfirm(for id: String) {
        confirmStopId = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            if confirmStopId == id { confirmStopId = nil }
        }
    }
}
