//
//  TelemetryDashboardView.swift
//  Lumora
//
//  Obsidian & Gemini Rainbow Pulse hardware telemetry dashboard with 3 switchable
//  flagship styles: Obsidian Bento Pulse, Segmented Telemetry Deck, and Arc Ring Studio.
//

import SwiftUI

private enum TelemetrySubTab: String, CaseIterable, Identifiable {
    case cpu
    case memory
    case battery
    case network

    var id: String { rawValue }

    func title(isChinese: Bool) -> String {
        switch self {
        case .cpu:     return "CPU"
        case .memory:  return isChinese ? "内存" : "RAM"
        case .battery: return isChinese ? "电池" : "Battery"
        case .network: return isChinese ? "网络" : "Network"
        }
    }
}

struct TelemetryDashboardView: View {
    @ObservedObject var monitor: PerformanceMonitor
    @ObservedObject var viewModel: NotchViewModel
    @ObservedObject private var l10n = LocalizationManager.shared
    @AppStorage(AppSettings.telemetryDashboardStyleKey) private var styleRaw = TelemetryDashboardStyle.bentoPulse.rawValue

    @State private var subTab: TelemetrySubTab = .cpu

    private var style: TelemetryDashboardStyle {
        TelemetryDashboardStyle.resolve(styleRaw)
    }

    private var s: TelemetrySnapshot { monitor.snapshot }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            topControlRow

            Group {
                switch style {
                case .bentoPulse:    bentoPulseView
                case .segmentedDeck: segmentedDeckView
                case .arcRings:      arcRingsView
                }
            }
            .transition(.opacity.animation(.easeInOut(duration: 0.18)))
        }
        .padding(.top, 6)
        .onAppear {
            viewModel.telemetryStyle = style
        }
    }

    // MARK: - Top Control Row (Back + Instant A/B/C Style Switcher)

    private var topControlRow: some View {
        HStack(spacing: 8) {
            Button(action: { viewModel.navigateHome() }) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 9.5, weight: .bold))
                    Text(l10n.t("返回", "Back"))
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(Color.white.opacity(0.84))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.08), in: Capsule())
            }
            .buttonStyle(TactileScaleButtonStyle())

            if let temp = s.batteryTempC {
                Text(String(format: "%.0f°C", temp) + (s.batteryWatts.map { String(format: " · %.1fW", $0) } ?? ""))
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.45))
                    .monospacedDigit()
            }

            Spacer()

            // Instant 3-style switcher pill (总览 | 分段 | 环表)
            HStack(spacing: 2) {
                ForEach(TelemetryDashboardStyle.allCases) { item in
                    let selected = style == item
                    Button {
                        withAnimation(.spring(duration: 0.30, bounce: 0.08)) {
                            styleRaw = item.rawValue
                            viewModel.telemetryStyle = item
                        }
                    } label: {
                        Text(item.shortTitle(isChinese: l10n.isChinese))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(selected ? .white : Color.white.opacity(0.46))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(
                                Capsule().fill(selected ? Color.white.opacity(0.18) : .clear)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(Color.white.opacity(0.06), in: Capsule())
        }
    }

    // MARK: - Style A: Obsidian Bento Pulse (One-Glance Borderless Overview)

    private var bentoPulseView: some View {
        VStack(spacing: 10) {
            HStack(alignment: .bottom, spacing: 18) {
                // Left: CPU + Sparkline
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(l10n.t("处理器 CPU", "CPU Load"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.48))
                        Spacer()
                        Text("\(Int((s.cpuUsage * 100).rounded()))%")
                            .font(.system(size: 16, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white)
                            .monospacedDigit()
                    }

                    TelemetrySparkline(values: s.cpuHistory, maxValue: 1.0)
                        .frame(height: 32)

                    HStack {
                        Text(l10n.t(
                            "用户 \(Int((s.cpuUserRatio * 100).rounded()))% · 系统 \(Int((s.cpuSystemRatio * 100).rounded()))%",
                            "User \(Int((s.cpuUserRatio * 100).rounded()))% · Sys \(Int((s.cpuSystemRatio * 100).rounded()))%"
                        ))
                        Spacer()
                        Text(String(format: l10n.t("负载 %.1f", "Load %.1f"), s.loadAverage1m))
                    }
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.42))
                    .monospacedDigit()
                }
                .frame(maxWidth: .infinity)

                // Right: Memory Breakdown
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(l10n.t("内存 RAM", "Memory"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.48))
                        Spacer()
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text(String(format: "%.1f", s.memoryUsedGB))
                                .font(.system(size: 15, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.white)
                            Text(String(format: "/ %.0f GB", s.memoryTotalGB))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Color.white.opacity(0.42))
                        }
                        .monospacedDigit()
                    }

                    memorySegmentedBar(height: 7)

                    HStack(spacing: 8) {
                        legendDot(ObsidianTheme.geminiCyan, l10n.t("活跃", "Act"), String(format: "%.1fG", s.memoryActiveGB))
                        legendDot(ObsidianTheme.geminiViolet, l10n.t("联动", "Wire"), String(format: "%.1fG", s.memoryWiredGB))
                        legendDot(ObsidianTheme.geminiPink, l10n.t("压缩", "Cmp"), String(format: "%.1fG", s.memoryCompressedGB))
                    }
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.48))
                }
                .frame(maxWidth: .infinity)
            }

            Rectangle().fill(ObsidianTheme.hairline).frame(height: 0.7)

            // Bottom 3-column stat strip: Battery | Network | Disk
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(batteryStatusTitle)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.45))
                        .lineLimit(1)
                    Text(batteryHeadlineText)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(s.isCharging || s.isPluggedIn ? ObsidianTheme.emerald : .white)
                        .monospacedDigit()
                    Text(batterySublineText)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.40))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.t("实时网络", "Network"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.45))
                    Text("↓ \(PerformanceMonitor.formatSpeed(s.downloadBytesPerSec))")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(ObsidianTheme.geminiCyan)
                        .monospacedDigit()
                    Text("↑ \(PerformanceMonitor.formatSpeed(s.uploadBytesPerSec))")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.45))
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 3) {
                    Text(l10n.t("磁盘空间", "Storage"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.45))
                    Text(l10n.t(
                        String(format: "剩 %.0f GB", s.diskFreeGB),
                        String(format: "%.0f GB Free", s.diskFreeGB)
                    ))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .monospacedDigit()
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.10))
                            Capsule().fill(ObsidianTheme.geminiLinear)
                                .frame(width: max(4, geo.size.width * s.diskUsedRatio))
                        }
                    }
                    .frame(height: 3.5)
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - Style B: Segmented Telemetry Deck (Sub-Tabs + Top 3 CPU Processes)

    private var segmentedDeckView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                ForEach(TelemetrySubTab.allCases) { tab in
                    let active = subTab == tab
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) { subTab = tab }
                    } label: {
                        Text(tab.title(isChinese: l10n.isChinese))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(active ? .white : Color.white.opacity(0.48))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(active ? Color.white.opacity(0.15) : Color.white.opacity(0.04)))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }

            switch subTab {
            case .cpu:
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(Int((s.cpuUsage * 100).rounded()))%")
                                .font(.system(size: 22, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.white)
                                .monospacedDigit()
                            Text(l10n.t(
                                "用户 \(Int((s.cpuUserRatio * 100).rounded()))% · 系统 \(Int((s.cpuSystemRatio * 100).rounded()))%",
                                "User \(Int((s.cpuUserRatio * 100).rounded()))% · Sys \(Int((s.cpuSystemRatio * 100).rounded()))%"
                            ))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.46))
                        }
                        TelemetrySparkline(values: s.cpuHistory, maxValue: 1.0)
                            .frame(height: 34)
                    }
                    .frame(maxWidth: .infinity)

                    Rectangle().fill(ObsidianTheme.hairline).frame(width: 0.7, height: 64)

                    VStack(alignment: .leading, spacing: 5) {
                        Text(l10n.t("Top 占用进程", "Top Processes"))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.45))

                        if s.topProcesses.isEmpty {
                            Text(l10n.t("采样中…", "Sampling…"))
                                .font(.system(size: 11))
                                .foregroundStyle(Color.white.opacity(0.4))
                        } else {
                            ForEach(s.topProcesses) { proc in
                                HStack(spacing: 6) {
                                    Text(proc.name)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(Color.white.opacity(0.86))
                                        .lineLimit(1)
                                    Spacer()
                                    Text(String(format: "%.1f%%", proc.cpuPercent))
                                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(ObsidianTheme.geminiViolet)
                                        .monospacedDigit()
                                }
                            }
                        }
                    }
                    .frame(width: 175)
                }

            case .memory:
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(String(format: "%.1f GB", s.memoryUsedGB))
                            .font(.system(size: 20, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white)
                        Text(String(format: "/ %.0f GB", s.memoryTotalGB))
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.45))
                        Spacer()
                        Text(l10n.t(
                            String(format: "可用 %.1f GB", max(0, s.memoryTotalGB - s.memoryUsedGB)),
                            String(format: "%.1f GB Free", max(0, s.memoryTotalGB - s.memoryUsedGB))
                        ))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(ObsidianTheme.emerald)
                    }
                    .monospacedDigit()

                    memorySegmentedBar(height: 8)

                    HStack {
                        legendDot(ObsidianTheme.geminiCyan, l10n.t("活跃内存", "Active"), String(format: "%.1f GB", s.memoryActiveGB))
                        Spacer()
                        legendDot(ObsidianTheme.geminiViolet, l10n.t("系统联动", "Wired"), String(format: "%.1f GB", s.memoryWiredGB))
                        Spacer()
                        legendDot(ObsidianTheme.geminiPink, l10n.t("已压缩", "Compressed"), String(format: "%.1f GB", s.memoryCompressedGB))
                    }
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.55))
                }

            case .battery:
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(l10n.t("电量与电源", "Charge & Power"))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.45))
                        Text(s.batteryLevel.map { "\(Int(($0 * 100).rounded()))%" } ?? "AC")
                            .font(.system(size: 20, weight: .semibold, design: .monospaced))
                            .foregroundStyle(ObsidianTheme.emerald)
                        Text(batteryStatusTitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.white.opacity(0.52))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(l10n.t("实时功耗与温度", "Power & Thermal"))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.45))
                        Text(s.batteryWatts.map { String(format: "%.1f W", $0) } ?? "-- W")
                            .font(.system(size: 17, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white)
                        Text(s.batteryTempC.map { String(format: l10n.t("电池温度 %.1f°C", "Temp %.1f°C"), $0) } ?? "--")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.50))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(l10n.t("电池寿命", "Battery Health"))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.45))
                        Text(s.batteryHealthPercent.map { l10n.t("\($0)% 健康", "\($0)% Health") } ?? "--")
                            .font(.system(size: 16, weight: .semibold, design: .monospaced))
                            .foregroundStyle(ObsidianTheme.geminiCyan)
                        Text(s.batteryCycleCount.map { l10n.t("循环 \($0) 次", "\($0) cycles") } ?? "--")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.50))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

            case .network:
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("↓ \(l10n.t("下载", "Down")) \(PerformanceMonitor.formatSpeed(s.downloadBytesPerSec))")
                            .foregroundStyle(ObsidianTheme.geminiCyan)
                        Spacer()
                        Text("↑ \(l10n.t("上传", "Up")) \(PerformanceMonitor.formatSpeed(s.uploadBytesPerSec))")
                            .foregroundStyle(ObsidianTheme.geminiPink)
                    }
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .monospacedDigit()

                    let peak = max(2.0, (s.netDownHistory.max() ?? 2.0) * 1.25)
                    TelemetrySparkline(values: s.netDownHistory, maxValue: peak)
                        .frame(height: 38)
                }
            }
        }
    }

    // MARK: - Style C: Arc Ring Studio (3 Rainbow Gauges + Live Specs)

    private var arcRingsView: some View {
        HStack(alignment: .center, spacing: 16) {
            HStack(spacing: 14) {
                TelemetryArcRing(
                    progress: s.cpuUsage,
                    valueText: "\(Int((s.cpuUsage * 100).rounded()))%",
                    label: "CPU",
                    colors: [ObsidianTheme.geminiCyan, ObsidianTheme.geminiViolet]
                )
                TelemetryArcRing(
                    progress: s.memoryRatio,
                    valueText: "\(Int((s.memoryRatio * 100).rounded()))%",
                    label: l10n.t("内存", "RAM"),
                    colors: [ObsidianTheme.geminiViolet, ObsidianTheme.geminiPink]
                )
                TelemetryArcRing(
                    progress: s.batteryLevel ?? 1.0,
                    valueText: s.batteryLevel.map { "\(Int(($0 * 100).rounded()))%" } ?? "AC",
                    label: l10n.t("电池", "BAT"),
                    colors: [ObsidianTheme.emerald, ObsidianTheme.geminiCyan]
                )
            }

            Rectangle().fill(ObsidianTheme.hairline).frame(width: 0.7, height: 68)

            VStack(alignment: .leading, spacing: 5) {
                specLine(
                    l10n.t("功耗/温度", "Power"),
                    (s.batteryWatts.map { String(format: "%.1fW", $0) } ?? "--") +
                    (s.batteryTempC.map { String(format: " · %.0f°C", $0) } ?? ""),
                    tint: .white.opacity(0.92)
                )
                specLine(
                    l10n.t("实时网速", "Network"),
                    "↓\(PerformanceMonitor.formatSpeed(s.downloadBytesPerSec))",
                    tint: ObsidianTheme.geminiCyan
                )
                specLine(
                    l10n.t("内存占用", "Memory"),
                    String(format: "%.1f / %.0f GB", s.memoryUsedGB, s.memoryTotalGB),
                    tint: .white.opacity(0.84)
                )
                if let top = s.topProcesses.first {
                    specLine(
                        l10n.t("Top 进程", "Top Proc"),
                        "\(top.name) \(Int(top.cpuPercent.rounded()))%",
                        tint: ObsidianTheme.geminiViolet
                    )
                } else {
                    specLine(
                        l10n.t("磁盘剩余", "Storage"),
                        String(format: "%.0f GB", s.diskFreeGB),
                        tint: .white.opacity(0.76)
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Helpers

    private var batteryStatusTitle: String {
        if s.isCharging { return l10n.t("电池 · 充电中", "Battery · Charging") }
        if s.isPluggedIn { return l10n.t("电池 · 电源直供", "Battery · AC Power") }
        if let mins = s.batteryTimeRemainingMin {
            let h = mins / 60, m = mins % 60
            return l10n.t("电池 · 剩 \(h)h\(m)m", "Battery · \(h)h \(m)m")
        }
        return l10n.t("电池供电", "On Battery")
    }

    private var batteryHeadlineText: String {
        let pct = s.batteryLevel.map { "\(Int(($0 * 100).rounded()))%" } ?? "AC"
        if let w = s.batteryWatts { return String(format: "%@ · %.1fW", pct, w) }
        return pct
    }

    private var batterySublineText: String {
        var parts: [String] = []
        if let health = s.batteryHealthPercent {
            parts.append(l10n.t("健康 \(health)%", "\(health)% Health"))
        }
        if let temp = s.batteryTempC {
            parts.append(String(format: "%.0f°C", temp))
        } else if let cyc = s.batteryCycleCount {
            parts.append(l10n.t("\(cyc)循环", "\(cyc) cyc"))
        }
        return parts.isEmpty ? (s.isPluggedIn ? "AC" : "--") : parts.joined(separator: " · ")
    }

    private func memorySegmentedBar(height: CGFloat) -> some View {
        let total = max(1, s.memoryTotalGB)
        let activeF = min(1, s.memoryActiveGB / total)
        let wiredF = min(1 - activeF, s.memoryWiredGB / total)
        let compF = min(1 - activeF - wiredF, s.memoryCompressedGB / total)

        return GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.10))
                HStack(spacing: 1) {
                    Rectangle().fill(LinearGradient(colors: [ObsidianTheme.geminiCyan, ObsidianTheme.geminiBlue], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(0, w * activeF))
                    Rectangle().fill(ObsidianTheme.geminiViolet)
                        .frame(width: max(0, w * wiredF))
                    Rectangle().fill(ObsidianTheme.geminiPink)
                        .frame(width: max(0, w * compF))
                }
                .clipShape(Capsule())
            }
        }
        .frame(height: height)
    }

    private func legendDot(_ color: Color, _ label: String, _ value: String) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text("\(label) \(value)").lineLimit(1)
        }
    }

    private func specLine(_ label: String, _ value: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(Color.white.opacity(0.45))
            Spacer()
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(tint)
                .lineLimit(1)
                .monospacedDigit()
        }
    }
}

// MARK: - Rainbow Sparkline & Arc Ring Components

private struct TelemetrySparkline: View {
    let values: [Double]
    let maxValue: Double

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let pts: [CGPoint] = {
                let series = values.count >= 2 ? values : [0.05, values.first ?? 0.05]
                return series.enumerated().map { idx, val in
                    let x = w * CGFloat(idx) / CGFloat(max(1, series.count - 1))
                    let norm = min(max(val / max(0.01, maxValue), 0.04), 1.0)
                    let y = h - CGFloat(norm) * (h - 5) - 2.5
                    return CGPoint(x: x, y: y)
                }
            }()

            ZStack {
                Path { p in
                    guard let first = pts.first, let last = pts.last else { return }
                    p.move(to: first)
                    for pt in pts.dropFirst() { p.addLine(to: pt) }
                    p.addLine(to: CGPoint(x: last.x, y: h))
                    p.addLine(to: CGPoint(x: first.x, y: h))
                    p.closeSubpath()
                }
                .fill(
                    LinearGradient(
                        colors: [ObsidianTheme.geminiViolet.opacity(0.32), ObsidianTheme.geminiBlue.opacity(0.0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                Path { p in
                    guard let first = pts.first else { return }
                    p.move(to: first)
                    for pt in pts.dropFirst() { p.addLine(to: pt) }
                }
                .stroke(
                    LinearGradient(
                        colors: [ObsidianTheme.geminiCyan, ObsidianTheme.geminiViolet, ObsidianTheme.geminiPink],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                )

                if let last = pts.last {
                    Circle()
                        .fill(ObsidianTheme.geminiPink)
                        .frame(width: 5, height: 5)
                        .position(last)
                        .shadow(color: ObsidianTheme.geminiPink.opacity(0.8), radius: 3)
                }
            }
        }
    }
}

private struct TelemetryArcRing: View {
    let progress: Double
    let valueText: String
    let label: String
    let colors: [Color]

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.09), lineWidth: 5)

                Circle()
                    .trim(from: 0, to: CGFloat(min(max(progress, 0.03), 1.0)))
                    .stroke(
                        AngularGradient(colors: colors + [colors.first ?? .white], center: .center),
                        style: StrokeStyle(lineWidth: 5, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.45), value: progress)

                Text(valueText)
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .monospacedDigit()
            }
            .frame(width: 54, height: 54)

            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.52))
        }
    }
}
