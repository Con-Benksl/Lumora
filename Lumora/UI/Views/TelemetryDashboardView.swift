//
//  TelemetryDashboardView.swift
//  Lumora
//

import SwiftUI

private enum TelemetrySubTab: String, CaseIterable, Identifiable {
    case cpu, memory, battery, network
    var id: String { rawValue }
    func title(zh: Bool) -> String {
        switch self {
        case .cpu: return "CPU"
        case .memory: return zh ? "内存" : "RAM"
        case .battery: return zh ? "电池" : "Battery"
        case .network: return zh ? "网络" : "Network"
        }
    }
}

struct TelemetryDashboardView: View {
    @ObservedObject var monitor: PerformanceMonitor
    @ObservedObject var viewModel: NotchViewModel
    @ObservedObject private var l10n = LocalizationManager.shared
    @AppStorage(AppSettings.telemetryDashboardStyleKey) private var styleRaw = TelemetryDashboardStyle.bentoPulse.rawValue
    @State private var subTab: TelemetrySubTab = .cpu

    private var style: TelemetryDashboardStyle { TelemetryDashboardStyle.resolve(styleRaw) }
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
        .onAppear { viewModel.telemetryStyle = style }
    }

    private var topControlRow: some View {
        HStack(spacing: 6) {
            NotchBackButton { viewModel.navigateHome() }
            NotchNavChip(icon: "chart.bar.xaxis", title: l10n.t("用量", "AI"), highlighted: true) { viewModel.toggleUsage() }
            NotchNavChip(icon: "network", title: l10n.t("端口", "Ports")) { viewModel.togglePorts() }
            if let temp = s.batteryTempC {
                Text(String(format: "%.0f°C", temp) + (s.batteryWatts.map { String(format: " · %.1fW", $0) } ?? ""))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.45)).monospacedDigit().lineLimit(1)
            }
            Spacer(minLength: 4)
            ObsidianSegmentedControl(options: TelemetryDashboardStyle.allCases, selection: style, activeFill: .white.opacity(0.18),
                                     hPad: 7, label: { $0.shortTitle(isChinese: l10n.isChinese) }) { item in
                withAnimation(.spring(duration: 0.30, bounce: 0.08)) {
                    styleRaw = item.rawValue
                    viewModel.telemetryStyle = item
                }
            }
        }
    }

    // MARK: - Style A: Obsidian Bento Pulse

    private var bentoPulseView: some View {
        VStack(spacing: 10) {
            HStack(alignment: .bottom, spacing: 18) { bentoCPUColumn; bentoMemoryColumn }
            Rectangle().fill(ObsidianTheme.hairline).frame(height: 0.7)
            HStack(alignment: .top, spacing: 14) {
                statCol(batteryStatusTitle, batteryHeadlineText, batterySublineText,
                        valueColor: (s.isCharging || s.isPluggedIn) ? ObsidianTheme.emerald : .white)
                statCol(l10n.t("实时网络", "Network"), "↓ \(PerformanceMonitor.formatSpeed(s.downloadBytesPerSec))",
                        "↑ \(PerformanceMonitor.formatSpeed(s.uploadBytesPerSec))", valueColor: ObsidianTheme.geminiCyan)
                bentoDiskColumn
            }
        }
    }

    private var bentoCPUColumn: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(l10n.t("处理器 CPU", "CPU Load")).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.48))
                Spacer()
                Text("\(Int((s.cpuUsage * 100).rounded()))%").font(.system(size: 16, weight: .semibold, design: .monospaced)).foregroundStyle(.white).monospacedDigit()
            }
            TelemetrySparkline(values: s.cpuHistory, maxValue: 1.0).frame(height: 32)
            HStack {
                Text(cpuSplitText); Spacer()
                Text(String(format: l10n.t("负载 %.1f", "Load %.1f"), s.loadAverage1m))
            }
            .font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.42)).monospacedDigit()
        }
        .frame(maxWidth: .infinity)
    }

    private var bentoMemoryColumn: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(l10n.t("内存 RAM", "Memory")).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.48))
                Spacer()
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(String(format: "%.1f", s.memoryUsedGB)).font(.system(size: 15, weight: .semibold, design: .monospaced)).foregroundStyle(.white)
                    Text(String(format: "/ %.0f GB", s.memoryTotalGB)).font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.42))
                }.monospacedDigit()
            }
            memorySegmentedBar(height: 7)
            HStack(spacing: 8) {
                MetricDotLabel(color: ObsidianTheme.geminiCyan, text: "\(l10n.t("活跃", "Act")) \(String(format: "%.1fG", s.memoryActiveGB))", dotSize: 5)
                MetricDotLabel(color: ObsidianTheme.geminiViolet, text: "\(l10n.t("联动", "Wire")) \(String(format: "%.1fG", s.memoryWiredGB))", dotSize: 5)
                MetricDotLabel(color: ObsidianTheme.geminiPink, text: "\(l10n.t("压缩", "Cmp")) \(String(format: "%.1fG", s.memoryCompressedGB))", dotSize: 5)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var bentoDiskColumn: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(l10n.t("磁盘空间", "Storage")).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.45))
            Text(l10n.t(String(format: "剩 %.0f GB", s.diskFreeGB), String(format: "%.0f GB Free", s.diskFreeGB)))
                .font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(.white.opacity(0.92)).monospacedDigit()
            ObsidianProgressBar(ratio: s.diskUsedRatio, fill: ObsidianTheme.geminiLinear, trackOpacity: 0.10, height: 3.5).padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Style B: Segmented Telemetry Deck

    private var segmentedDeckView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ObsidianSegmentedControl(options: TelemetrySubTab.allCases, selection: subTab, activeFill: .white.opacity(0.15),
                                         fontSize: 11, hPad: 10, vPad: 4, label: { $0.title(zh: l10n.isChinese) }) { tab in
                    withAnimation(.easeInOut(duration: 0.16)) { subTab = tab }
                }
                Spacer()
            }
            switch subTab {
            case .cpu:     deckCPUView
            case .memory:  deckMemoryView
            case .battery: deckBatteryView
            case .network: deckNetworkView
            }
        }
    }

    private var deckCPUView: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(Int((s.cpuUsage * 100).rounded()))%").font(.system(size: 22, weight: .semibold, design: .monospaced)).foregroundStyle(.white).monospacedDigit()
                    Text(cpuSplitText).font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.46))
                }
                TelemetrySparkline(values: s.cpuHistory, maxValue: 1.0).frame(height: 34)
            }
            .frame(maxWidth: .infinity)
            Rectangle().fill(ObsidianTheme.hairline).frame(width: 0.7, height: 64)
            VStack(alignment: .leading, spacing: 5) {
                Text(l10n.t("Top 占用进程", "Top Processes")).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.45))
                if s.topProcesses.isEmpty {
                    Text(l10n.t("采样中…", "Sampling…")).font(.system(size: 11)).foregroundStyle(.white.opacity(0.4))
                } else {
                    ForEach(s.topProcesses) { proc in
                        HStack(spacing: 6) {
                            Text(proc.name).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.86)).lineLimit(1)
                            Spacer()
                            Text(String(format: "%.1f%%", proc.cpuPercent))
                                .font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(ObsidianTheme.geminiViolet).monospacedDigit()
                        }
                    }
                }
            }
            .frame(width: 175)
        }
    }

    private var deckMemoryView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(String(format: "%.1f GB", s.memoryUsedGB)).font(.system(size: 20, weight: .semibold, design: .monospaced)).foregroundStyle(.white)
                Text(String(format: "/ %.0f GB", s.memoryTotalGB)).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.white.opacity(0.45))
                Spacer()
                Text(l10n.t(String(format: "可用 %.1f GB", max(0, s.memoryTotalGB - s.memoryUsedGB)),
                            String(format: "%.1f GB Free", max(0, s.memoryTotalGB - s.memoryUsedGB))))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(ObsidianTheme.emerald)
            }.monospacedDigit()
            memorySegmentedBar(height: 8)
            HStack {
                MetricDotLabel(color: ObsidianTheme.geminiCyan, text: "\(l10n.t("活跃内存", "Active")) \(String(format: "%.1f GB", s.memoryActiveGB))", dotSize: 5, fontSize: 10.5)
                Spacer()
                MetricDotLabel(color: ObsidianTheme.geminiViolet, text: "\(l10n.t("系统联动", "Wired")) \(String(format: "%.1f GB", s.memoryWiredGB))", dotSize: 5, fontSize: 10.5)
                Spacer()
                MetricDotLabel(color: ObsidianTheme.geminiPink, text: "\(l10n.t("已压缩", "Compressed")) \(String(format: "%.1f GB", s.memoryCompressedGB))", dotSize: 5, fontSize: 10.5)
            }
        }
    }

    private var deckBatteryView: some View {
        HStack(alignment: .top, spacing: 16) {
            statCol(l10n.t("电量与电源", "Charge & Power"), s.batteryLevel.map { "\(Int(($0 * 100).rounded()))%" } ?? "AC", batteryStatusTitle, valueColor: ObsidianTheme.emerald, valueSize: 20)
            statCol(l10n.t("实时功耗与温度", "Power & Thermal"), s.batteryWatts.map { String(format: "%.1f W", $0) } ?? "-- W",
                    s.batteryTempC.map { String(format: l10n.t("电池温度 %.1f°C", "Temp %.1f°C"), $0) } ?? "--", valueColor: .white, valueSize: 17)
            statCol(l10n.t("电池寿命", "Battery Health"), s.batteryHealthPercent.map { l10n.t("\($0)% 健康", "\($0)% Health") } ?? "--",
                    s.batteryCycleCount.map { l10n.t("循环 \($0) 次", "\($0) cycles") } ?? "--", valueColor: ObsidianTheme.geminiCyan, valueSize: 16)
        }
    }

    private var deckNetworkView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("↓ \(l10n.t("下载", "Down")) \(PerformanceMonitor.formatSpeed(s.downloadBytesPerSec))").foregroundStyle(ObsidianTheme.geminiCyan)
                Spacer()
                Text("↑ \(l10n.t("上传", "Up")) \(PerformanceMonitor.formatSpeed(s.uploadBytesPerSec))").foregroundStyle(ObsidianTheme.geminiPink)
            }
            .font(.system(size: 12, weight: .semibold, design: .monospaced)).monospacedDigit()
            TelemetrySparkline(values: s.netDownHistory, maxValue: max(2.0, (s.netDownHistory.max() ?? 2.0) * 1.25)).frame(height: 38)
        }
    }

    // MARK: - Style C: Arc Ring Studio

    private var arcRingsView: some View {
        HStack(alignment: .center, spacing: 16) {
            HStack(spacing: 14) {
                TelemetryArcRing(progress: s.cpuUsage, valueText: "\(Int((s.cpuUsage * 100).rounded()))%", label: "CPU", colors: [ObsidianTheme.geminiCyan, ObsidianTheme.geminiViolet])
                TelemetryArcRing(progress: s.memoryRatio, valueText: "\(Int((s.memoryRatio * 100).rounded()))%", label: l10n.t("内存", "RAM"), colors: [ObsidianTheme.geminiViolet, ObsidianTheme.geminiPink])
                TelemetryArcRing(progress: s.batteryLevel ?? 1.0, valueText: s.batteryLevel.map { "\(Int(($0 * 100).rounded()))%" } ?? "AC", label: l10n.t("电池", "BAT"), colors: [ObsidianTheme.emerald, ObsidianTheme.geminiCyan])
            }
            Rectangle().fill(ObsidianTheme.hairline).frame(width: 0.7, height: 68)
            VStack(alignment: .leading, spacing: 5) {
                specLine(l10n.t("功耗/温度", "Power"), (s.batteryWatts.map { String(format: "%.1fW", $0) } ?? "--") + (s.batteryTempC.map { String(format: " · %.0f°C", $0) } ?? ""), tint: .white.opacity(0.92))
                specLine(l10n.t("实时网速", "Network"), "↓\(PerformanceMonitor.formatSpeed(s.downloadBytesPerSec))", tint: ObsidianTheme.geminiCyan)
                specLine(l10n.t("内存占用", "Memory"), String(format: "%.1f / %.0f GB", s.memoryUsedGB, s.memoryTotalGB), tint: .white.opacity(0.84))
                if let top = s.topProcesses.first {
                    specLine(l10n.t("Top 进程", "Top Proc"), "\(top.name) \(Int(top.cpuPercent.rounded()))%", tint: ObsidianTheme.geminiViolet)
                } else {
                    specLine(l10n.t("磁盘剩余", "Storage"), String(format: "%.0f GB", s.diskFreeGB), tint: .white.opacity(0.76))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Helpers

    private var cpuSplitText: String {
        let u = Int((s.cpuUserRatio * 100).rounded()), sys = Int((s.cpuSystemRatio * 100).rounded())
        return l10n.t("用户 \(u)% · 系统 \(sys)%", "User \(u)% · Sys \(sys)%")
    }

    private var batteryStatusTitle: String {
        if s.isCharging { return l10n.t("电池 · 充电中", "Battery · Charging") }
        if s.isPluggedIn { return l10n.t("电池 · 电源直供", "Battery · AC Power") }
        if let mins = s.batteryTimeRemainingMin { return l10n.t("电池 · 剩 \(mins / 60)h\(mins % 60)m", "Battery · \(mins / 60)h \(mins % 60)m") }
        return l10n.t("电池供电", "On Battery")
    }

    private var batteryHeadlineText: String {
        let pct = s.batteryLevel.map { "\(Int(($0 * 100).rounded()))%" } ?? "AC"
        return s.batteryWatts.map { String(format: "%@ · %.1fW", pct, $0) } ?? pct
    }

    private var batterySublineText: String {
        var parts: [String] = []
        if let h = s.batteryHealthPercent { parts.append(l10n.t("健康 \(h)%", "\(h)% Health")) }
        if let t = s.batteryTempC { parts.append(String(format: "%.0f°C", t)) }
        else if let c = s.batteryCycleCount { parts.append(l10n.t("\(c)循环", "\(c) cyc")) }
        return parts.isEmpty ? (s.isPluggedIn ? "AC" : "--") : parts.joined(separator: " · ")
    }

    private func statCol(_ title: String, _ value: String, _ sub: String, valueColor: Color, valueSize: CGFloat = 12) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
            Text(value).font(.system(size: valueSize, weight: .semibold, design: .monospaced)).foregroundStyle(valueColor).lineLimit(1).minimumScaleFactor(0.85).monospacedDigit()
            Text(sub).font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.45)).lineLimit(1).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func memorySegmentedBar(height: CGFloat) -> some View {
        let total = max(1, s.memoryTotalGB)
        let a = min(1, s.memoryActiveGB / total), wF = min(1 - a, s.memoryWiredGB / total), c = min(1 - a - wF, s.memoryCompressedGB / total)
        return Canvas { ctx, size in
            let fullRect = CGRect(origin: .zero, size: size)
            ctx.fill(Path(roundedRect: fullRect, cornerRadius: height / 2), with: .color(.white.opacity(0.10)))
            ctx.clip(to: Path(roundedRect: fullRect, cornerRadius: height / 2))
            let aw = size.width * a, ww = size.width * wF, cw = size.width * c
            ctx.fill(Path(CGRect(x: 0, y: 0, width: aw, height: size.height)),
                     with: .linearGradient(Gradient(colors: [ObsidianTheme.geminiCyan, ObsidianTheme.geminiBlue]), startPoint: .zero, endPoint: CGPoint(x: aw, y: 0)))
            ctx.fill(Path(CGRect(x: aw + 1, y: 0, width: max(0, ww - 1), height: size.height)), with: .color(ObsidianTheme.geminiViolet))
            ctx.fill(Path(CGRect(x: aw + ww + 1, y: 0, width: max(0, cw - 1), height: size.height)), with: .color(ObsidianTheme.geminiPink))
        }
        .frame(height: height)
    }

    private func specLine(_ label: String, _ value: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.45))
            Spacer()
            Text(value).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(tint).lineLimit(1).monospacedDigit()
        }
    }
}

/// Single-Canvas GPU sparkline (replaces GeometryReader + dual Paths + shadow).
private struct TelemetrySparkline: View {
    let values: [Double]
    let maxValue: Double

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            guard w > 2, h > 2 else { return }
            let series = values.count >= 2 ? values : [0.05, values.first ?? 0.05]
            let denom = max(0.01, maxValue)
            let pts = series.enumerated().map { idx, val -> CGPoint in
                let x = w * CGFloat(idx) / CGFloat(max(1, series.count - 1))
                let norm = min(max(val / denom, 0.04), 1.0)
                return CGPoint(x: x, y: h - CGFloat(norm) * (h - 5) - 2.5)
            }
            guard let first = pts.first, let last = pts.last else { return }

            var fill = Path()
            fill.move(to: first); pts.dropFirst().forEach { fill.addLine(to: $0) }
            fill.addLine(to: CGPoint(x: last.x, y: h)); fill.addLine(to: CGPoint(x: first.x, y: h)); fill.closeSubpath()
            ctx.fill(fill, with: .linearGradient(Gradient(colors: [ObsidianTheme.geminiViolet.opacity(0.32), ObsidianTheme.geminiBlue.opacity(0.0)]),
                                                 startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))

            var stroke = Path()
            stroke.move(to: first); pts.dropFirst().forEach { stroke.addLine(to: $0) }
            ctx.stroke(stroke, with: .linearGradient(Gradient(colors: [ObsidianTheme.geminiCyan, ObsidianTheme.geminiViolet, ObsidianTheme.geminiPink]),
                                                     startPoint: .zero, endPoint: CGPoint(x: w, y: 0)),
                       style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

            ctx.fill(Path(ellipseIn: CGRect(x: last.x - 2.5, y: last.y - 2.5, width: 5, height: 5)), with: .color(ObsidianTheme.geminiPink))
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
                Circle().stroke(.white.opacity(0.09), lineWidth: 5)
                Circle()
                    .trim(from: 0, to: CGFloat(min(max(progress, 0.03), 1.0)))
                    .stroke(AngularGradient(colors: colors + [colors.first ?? .white], center: .center), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.45), value: progress)
                Text(valueText).font(.system(size: 11.5, weight: .semibold, design: .monospaced)).foregroundStyle(.white).monospacedDigit()
            }
            .frame(width: 54, height: 54)
            Text(label).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.52))
        }
    }
}
