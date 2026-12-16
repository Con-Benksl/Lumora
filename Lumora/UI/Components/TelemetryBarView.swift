//
//  TelemetryBarView.swift
//  Lumora
//
//  Apple Watch Ultra-inspired micro-ring telemetry instrument bar.
//

import SwiftUI

struct TelemetryBarView: View {
    @ObservedObject var monitor: PerformanceMonitor

    private var snap: TelemetrySnapshot { monitor.snapshot }

    var body: some View {
        HStack(spacing: 0) {
            ringMetric(
                icon: "cpu",
                label: "CPU",
                value: "\(Int((snap.cpuUsage * 100).rounded()))%",
                ratio: snap.cpuUsage,
                tint: cpuTint
            )
            divider
            ringMetric(
                icon: "memorychip",
                label: "Memory",
                value: String(format: "%.0f/%.0fG", snap.memoryUsedGB, max(1, snap.memoryTotalGB)),
                ratio: snap.memoryRatio,
                tint: memTint
            )
            divider
            ringMetric(
                icon: snap.isCharging ? "bolt.fill" : "battery.100percent",
                label: "Battery",
                value: snap.batteryLevel.map { "\(Int(($0 * 100).rounded()))%" } ?? "AC",
                ratio: snap.batteryLevel ?? 1.0,
                tint: batteryTint
            )
            divider
            netMetric
        }
        .frame(height: 38)
        .obsidianCard(cornerRadius: 13)
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.09))
            .frame(width: 0.6, height: 18)
    }

    private func ringMetric(icon: String, label: String, value: String, ratio: Double, tint: Color) -> some View {
        HStack(spacing: 6) {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.12), lineWidth: 1.8)
                Circle()
                    .trim(from: 0, to: CGFloat(min(max(ratio, 0.04), 1.0)))
                    .stroke(tint, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: tint.opacity(0.45), radius: 2)
                Image(systemName: icon)
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(tint)
            }
            .frame(width: 17, height: 17)

            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.white.opacity(0.90))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .help(label)
    }

    private var netMetric: some View {
        let active = snap.downloadBytesPerSec > 4096
        let tint = active ? ObsidianTheme.sky : Color.white.opacity(0.48)
        return HStack(spacing: 5) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .shadow(color: active ? tint.opacity(0.5) : .clear, radius: 3)

            Text(PerformanceMonitor.formatSpeed(snap.downloadBytesPerSec))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.white.opacity(0.88))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .help("Network Download")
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
        return Color.white.opacity(0.86)
    }
}
