//
//  TelemetryBarView.swift
//  Lumora
//
//  Sleek single-row frosted instrument telemetry bar (CPU, MEM, BAT, NET).
//

import SwiftUI

struct TelemetryBarView: View {
    @ObservedObject var monitor: PerformanceMonitor

    private var snap: TelemetrySnapshot { monitor.snapshot }

    var body: some View {
        HStack(spacing: 0) {
            metricCell(
                icon: "cpu",
                label: "CPU",
                value: "\(Int((snap.cpuUsage * 100).rounded()))%",
                tint: cpuTint,
                fillRatio: snap.cpuUsage
            )
            divider
            metricCell(
                icon: "memorychip",
                label: "MEM",
                value: String(format: "%.0f/%.0fG", snap.memoryUsedGB, max(1, snap.memoryTotalGB)),
                tint: memTint,
                fillRatio: snap.memoryRatio
            )
            divider
            metricCell(
                icon: batteryIcon,
                label: "BAT",
                value: snap.batteryLevel.map { "\(Int(($0 * 100).rounded()))%" } ?? "AC",
                tint: batteryTint,
                fillRatio: snap.batteryLevel
            )
            divider
            metricCell(
                icon: "arrow.down.arrow.up",
                label: "NET",
                value: "↓\(PerformanceMonitor.formatSpeed(snap.downloadBytesPerSec))",
                tint: snap.downloadBytesPerSec > 4096 ? ObsidianTheme.sky : Color.white.opacity(0.55),
                fillRatio: nil
            )
        }
        .frame(height: 36)
        .obsidianCard(cornerRadius: 12)
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .frame(width: 0.6, height: 16)
    }

    private func metricCell(icon: String, label: String, value: String, tint: Color, fillRatio: Double?) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)

            Text(value)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.white.opacity(0.88))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            if let ratio = fillRatio {
                GeometryReader { geo in
                    Capsule()
                        .fill(tint.opacity(0.55))
                        .frame(width: max(2, (geo.size.width - 24) * min(max(ratio, 0), 1)), height: 1.5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                }
                .frame(height: 2)
                .padding(.bottom, 2)
            }
        }
        .help(label)
    }

    private var cpuTint: Color {
        if snap.cpuUsage >= 0.80 { return ObsidianTheme.coral }
        if snap.cpuUsage >= 0.55 { return ObsidianTheme.amber }
        return ObsidianTheme.emerald
    }

    private var memTint: Color {
        if snap.memoryRatio >= 0.85 { return ObsidianTheme.coral }
        if snap.memoryRatio >= 0.70 { return ObsidianTheme.amber }
        return ObsidianTheme.sky
    }

    private var batteryTint: Color {
        if snap.isCharging { return ObsidianTheme.emerald }
        if let level = snap.batteryLevel {
            if level <= 0.15 { return ObsidianTheme.coral }
            if level <= 0.30 { return ObsidianTheme.amber }
        }
        return Color.white.opacity(0.82)
    }

    private var batteryIcon: String {
        if snap.isCharging { return "battery.100percent.bolt" }
        guard let level = snap.batteryLevel else { return "powerplug.fill" }
        switch level {
        case 0.80...: return "battery.100percent"
        case 0.55...: return "battery.75percent"
        case 0.30...: return "battery.50percent"
        case 0.12...: return "battery.25percent"
        default: return "battery.0percent"
        }
    }
}
