//
//  FocusTimerView.swift
//  Lumora
//

import SwiftUI

struct FocusTimerView: View {
    @ObservedObject var timer: FocusTimerManager
    @ObservedObject var viewModel: NotchViewModel
    @ObservedObject private var l10n = LocalizationManager.shared
    let telemetryEnabled: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            topControlRow
            timerHeroCard
            presetRow
        }
        .padding(.top, 6)
    }

    private var topControlRow: some View {
        HStack(spacing: 6) {
            NotchBackButton { viewModel.navigateHome() }
            if telemetryEnabled { NotchNavChip(icon: "cpu", title: l10n.t("硬件", "HW")) { viewModel.toggleTelemetry() } }
            NotchNavChip(icon: "chart.bar.xaxis", title: l10n.t("用量", "AI")) { viewModel.toggleUsage() }
            NotchNavChip(icon: "network", title: l10n.t("端口", "Ports")) { viewModel.togglePorts() }
            NotchNavChip(icon: "tray.and.arrow.down", title: l10n.t("暂存", "Shelf")) { viewModel.toggleShelf() }
            Spacer()
        }
    }

    private var timerHeroCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(statusTitle).font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(timer.isRunning ? ObsidianTheme.geminiCyan : .white.opacity(0.55))
                    Text(timer.formattedRemaining).font(.system(size: 28, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white).monospacedDigit()
                }
                Spacer()
                HStack(spacing: 7) {
                    Button { timer.togglePause() } label: {
                        HStack(spacing: 5) {
                            Image(systemName: timer.isRunning ? "pause.fill" : "play.fill").font(.system(size: 10, weight: .bold))
                            Text(primaryButtonTitle).font(.system(size: 11, weight: .semibold))
                        }
                        .lineLimit(1).fixedSize().foregroundStyle(.black.opacity(0.92))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(LinearGradient(colors: [ObsidianTheme.geminiCyan, ObsidianTheme.emerald], startPoint: .leading, endPoint: .trailing), in: Capsule())
                    }.buttonStyle(TactileScaleButtonStyle())

                    if timer.isActive {
                        GlassCircleButton(systemName: "stop.fill", size: 26, iconSize: 9.5, helpText: l10n.t("结束计时", "Stop Timer")) { timer.stop() }
                    }
                }
            }
            ObsidianProgressBar(ratio: timer.progress, fill: ObsidianTheme.geminiLinear, trackOpacity: 0.08, height: 4.5)
                .animation(.easeOut(duration: 0.25), value: timer.progress)
        }
        .padding(12)
        .obsidianCard(cornerRadius: 13, highlighted: timer.isRunning, tint: timer.isRunning ? ObsidianTheme.geminiViolet : nil)
    }

    private var presetRow: some View {
        HStack(spacing: 8) {
            ForEach(FocusPreset.allCases) { preset in
                let selected = timer.activePreset == preset && timer.isActive
                Button { timer.start(preset: preset) } label: {
                    VStack(spacing: 2) {
                        Text(preset.shortTitle(isChinese: l10n.isChinese)).font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundStyle(selected ? .white : .white.opacity(0.84))
                        Text(preset.label(isChinese: l10n.isChinese)).font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(selected ? ObsidianTheme.geminiCyan : .white.opacity(0.45))
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 8)
                    .obsidianCard(cornerRadius: 11, highlighted: selected, tint: selected ? ObsidianTheme.geminiViolet : nil)
                }.buttonStyle(TactileScaleButtonStyle())
            }
        }
    }

    private var statusTitle: String {
        switch timer.state {
        case .idle:    return l10n.t("专注番茄钟 · 选择时长开始", "Focus Timer · Pick a preset")
        case .running: return l10n.t("\(timer.activePreset.label(isChinese: true))进行中", "\(timer.activePreset.label(isChinese: false)) Running")
        case .paused:  return l10n.t("已暂停", "Paused")
        }
    }

    private var primaryButtonTitle: String {
        switch timer.state {
        case .idle:    return l10n.t("开始", "Start")
        case .running: return l10n.t("暂停", "Pause")
        case .paused:  return l10n.t("继续", "Resume")
        }
    }
}
