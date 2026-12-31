//
//  SettingsWindow.swift
//  Lumora
//

import AppKit
import ApplicationServices
import Combine
import ServiceManagement
import SwiftUI

@MainActor
final class SettingsNavigationState: ObservableObject {
    static let shared = SettingsNavigationState()
    @Published var selectedTab: SettingsTab = .appearance
}

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    var isWindowVisible: Bool { window?.isVisible == true }

    func show(tab: SettingsTab? = nil) {
        if let tab { SettingsNavigationState.shared.selectedTab = tab }
        if window == nil {
            let panel = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 500, height: 470),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered, defer: false
            )
            panel.title = LocalizationManager.shared.t("Lumora 设置", "Lumora Settings")
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.isMovableByWindowBackground = true
            panel.isReleasedWhenClosed = false
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.appearance = NSAppearance(named: .darkAqua)
            panel.delegate = self
            panel.contentView = NSHostingView(rootView: LumoraSettingsView())
            panel.center()
            window = panel
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // Guarantee shortcut recording never remains stuck when Settings closes
        ShortcutManager.shared.isRecording = false
    }
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case appearance, agents, alerts, shortcuts
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .appearance: return "sparkles"
        case .agents:     return "cpu"
        case .alerts:     return "bell.badge"
        case .shortcuts:  return "command"
        }
    }
    func title(zh: Bool) -> String {
        switch self {
        case .appearance: return zh ? "外观" : "Appearance"
        case .agents:     return zh ? "AI 助手" : "Agents"
        case .alerts:     return zh ? "远程" : "Alerts"
        case .shortcuts:  return zh ? "快捷键" : "Keys"
        }
    }
}

struct LumoraSettingsView: View {
    @ObservedObject private var nav = SettingsNavigationState.shared
    @ObservedObject private var l10n = LocalizationManager.shared

    var body: some View {
        ZStack {
            VisualEffectBackdrop().ignoresSafeArea()
            ObsidianTheme.obsidianBase.opacity(0.68).ignoresSafeArea()
            VStack(spacing: 14) {
                headerBar
                Group {
                    switch nav.selectedTab {
                    case .appearance: AppearanceSettingsTab()
                    case .agents:     AgentsSettingsTab()
                    case .alerts:     WebhookSettingsTab()
                    case .shortcuts:  ShortcutsSettingsTab()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .padding(.horizontal, 20).padding(.top, 32).padding(.bottom, 18)
        }
        .frame(width: 500, height: 470)
        .preferredColorScheme(.dark)
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "sparkle").font(.system(size: 13, weight: .semibold)).foregroundStyle(ObsidianTheme.sky)
                Text("Lumora").font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(.white)
            }
            Spacer(minLength: 6)
            HStack(spacing: 8) {
                LiquidGlassSettingsTabBar(selectedTab: $nav.selectedTab, isChinese: l10n.isChinese)
                Button { withAnimation(.easeInOut(duration: 0.18)) { l10n.toggleQuickLanguage() } } label: {
                    Text(l10n.isChinese ? "EN" : "中")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.88))
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(LinearGradient(colors: [.white.opacity(0.12), .white.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing)))
                        .overlay(Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8))
                        .contentShape(Circle())
                }
                .buttonStyle(TactileScaleButtonStyle())
                .help(l10n.t("切换到 English", "Switch to 简体中文"))
            }
        }
    }
}

// MARK: - Liquid Glass Sliding Segmented Control

private struct LiquidGlassSettingsTabBar: View {
    @Binding var selectedTab: SettingsTab
    let isChinese: Bool

    @Namespace private var glassNamespace
    @State private var hoveredTab: SettingsTab?
    @State private var isScrubbing = false
    @State private var tabFrames: [SettingsTab: CGRect] = [:]

    var body: some View {
        HStack(spacing: 2) { ForEach(SettingsTab.allCases) { tabItemView($0) } }
            .padding(3)
            .background(Capsule().fill(Color.black.opacity(0.28))
                .overlay(Capsule().fill(LinearGradient(colors: [.white.opacity(0.06), .white.opacity(0.02)], startPoint: .top, endPoint: .bottom))))
            .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.18), .white.opacity(0.06), .white.opacity(0.12)], startPoint: .top, endPoint: .bottom), lineWidth: 0.75))
            .coordinateSpace(name: "liquidGlassTabTrack")
            .contentShape(Capsule())
            .gesture(scrubGesture)
    }

    private func tabItemView(_ item: SettingsTab) -> some View {
        let isSelected = (selectedTab == item)
        let isHovered = (hoveredTab == item && !isSelected)
        return Button { select(item) } label: {
            HStack(spacing: 5) {
                Image(systemName: item.icon).font(.system(size: 10.5, weight: .semibold))
                Text(item.title(zh: isChinese)).font(.system(size: 11.5, weight: .semibold))
            }
            .lineLimit(1).fixedSize()
            .foregroundStyle(isSelected ? .white : .white.opacity(isHovered ? 0.86 : 0.56))
            .padding(.horizontal, 11).padding(.vertical, 6.5)
            .background {
                ZStack {
                    if isHovered { Capsule().fill(.white.opacity(0.07)) }
                    if isSelected { liquidGlassThumb.matchedGeometryEffect(id: "liquidGlassThumb", in: glassNamespace) }
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("liquidGlassTabTrack")) } action: { tabFrames[item] = $0 }
        .onHover { h in withAnimation(.easeOut(duration: 0.14)) { hoveredTab = h ? item : (hoveredTab == item ? nil : hoveredTab) } }
    }

    private var liquidGlassThumb: some View {
        ZStack {
            Capsule().fill(LinearGradient(colors: [.white.opacity(isScrubbing ? 0.28 : 0.22), ObsidianTheme.geminiViolet.opacity(0.16), .white.opacity(0.09)], startPoint: .topLeading, endPoint: .bottomTrailing))
            Capsule().fill(LinearGradient(colors: [.white.opacity(0.24), .clear], startPoint: .top, endPoint: .center)).padding(1)
            Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(isScrubbing ? 0.68 : 0.52), .white.opacity(0.14), ObsidianTheme.sky.opacity(0.30)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.9)
        }
        .scaleEffect(x: isScrubbing ? 1.05 : 1.0, y: isScrubbing ? 1.04 : 1.0)
        .shadow(color: .black.opacity(0.32), radius: 6, y: 2)
    }

    private var scrubGesture: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("liquidGlassTabTrack"))
            .onChanged { value in
                if !isScrubbing { withAnimation(.spring(response: 0.24, dampingFraction: 0.74)) { isScrubbing = true } }
                if let hit = tabClosest(toX: value.location.x), hit != selectedTab { select(hit) }
            }
            .onEnded { value in
                if let hit = tabClosest(toX: value.location.x), hit != selectedTab { select(hit) }
                withAnimation(.spring(response: 0.30, dampingFraction: 0.76)) { isScrubbing = false }
            }
    }

    private func select(_ item: SettingsTab) { withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) { selectedTab = item } }
    private func tabClosest(toX x: CGFloat) -> SettingsTab? {
        tabFrames.first { x >= $0.value.minX && x <= $0.value.maxX }?.key
            ?? tabFrames.min { abs($0.value.midX - x) < abs($1.value.midX - x) }?.key
    }
}

// MARK: - Appearance Tab

private struct AppearanceSettingsTab: View {
    @AppStorage(AppSettings.notchAppearanceStyleKey) private var styleRaw = NotchAppearanceStyle.geminiPlasma.rawValue
    @AppStorage(AppSettings.telemetryDashboardStyleKey) private var telemetryStyleRaw = TelemetryDashboardStyle.bentoPulse.rawValue
    @AppStorage(AppSettings.musicEdgeGlowEnabledKey) private var musicGlow = true
    @AppStorage(AppSettings.adaptiveMusicAuraEnabledKey) private var adaptiveMusicAura = true
    @AppStorage(AppSettings.vibeGlowEnabledKey) private var vibeGlow = true
    @AppStorage(AppSettings.performanceMonitorEnabledKey) private var telemetry = true
    @AppStorage(AppSettings.systemHUDEnabledKey) private var systemHUD = false
    @AppStorage(AppSettings.healthAlertsEnabledKey) private var healthAlerts = true
    @AppStorage(AppSettings.notificationSoundKey) private var soundRaw = NotificationSound.pop.rawValue
    @AppStorage(AppSettings.dropShelfRetentionHoursKey) private var shelfRetentionHours = 24

    @ObservedObject private var screenSelector = ScreenSelector.shared
    @ObservedObject private var l10n = LocalizationManager.shared
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var accessibilityGranted = AXIsProcessTrusted()

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 12) {
                stylePickerSection
                togglesCard
                preferencesCard
                quitRow
            }
        }
        .onAppear { screenSelector.refreshScreens(); accessibilityGranted = AXIsProcessTrusted() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if SettingsWindowController.shared.isWindowVisible { accessibilityGranted = AXIsProcessTrusted() }
        }
    }

    private var stylePickerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(l10n.t("灵动岛光效风格", "ISLAND MATERIAL"))
                .font(.system(size: 10, weight: .semibold)).tracking(1.0).foregroundStyle(.white.opacity(0.45))
            HStack(spacing: 10) { ForEach(NotchAppearanceStyle.allCases) { styleCard($0) } }
        }
    }

    private var togglesCard: some View {
        VStack(spacing: 0) {
            SettingsToggleRow(title: l10n.t("音乐脉动光晕", "Music Aura Edge Glow"), icon: "waveform.path.ecg", isOn: $musicGlow)
            SettingsRowDivider()
            SettingsToggleRow(title: l10n.t("专辑封面自适应光色", "Adaptive Artwork Aura Color"), icon: "paintpalette.fill", isOn: $adaptiveMusicAura)
            SettingsRowDivider()
            SettingsToggleRow(title: l10n.t("AI 运行星云光晕", "AI Processing Prism Glow"), icon: "sparkles", isOn: $vibeGlow)
            SettingsRowDivider()
            SettingsToggleRow(title: l10n.t("顶部系统状态（CPU / 电量）", "System Telemetry Bar"), icon: "gauge.with.dots.needle.33percent", isOn: $telemetry)
            SettingsRowDivider()
            SettingsToggleRow(title: l10n.t("轻量系统 HUD（音量 / 电源）", "Lightweight System HUD (Vol / Power)"), icon: "speaker.wave.2.circle", isOn: $systemHUD)
            SettingsRowDivider()
            SettingsToggleRow(title: l10n.t("硬件异常边缘轻提醒（低电 / 内存）", "Hardware Health Rim Alerts"), icon: "exclamationmark.triangle", isOn: $healthAlerts)
            SettingsRowDivider()
            SettingsToggleRow(title: l10n.t("开机自动启动", "Launch at Login"), icon: "power", isOn: Binding(
                get: { launchAtLogin },
                set: { on in
                    try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                    launchAtLogin = SMAppService.mainApp.status == .enabled
                }
            ))
        }
        .obsidianCard(cornerRadius: 14)
    }

    private var preferencesCard: some View {
        VStack(spacing: 0) {
            SettingsActionRow(title: l10n.t("硬件看板风格", "Telemetry Style"), icon: "chart.xyaxis.line") {
                Picker("", selection: $telemetryStyleRaw) {
                    ForEach(TelemetryDashboardStyle.allCases) { Text($0.fullTitle(isChinese: l10n.isChinese)).tag($0.rawValue) }
                }.labelsHidden().frame(width: 150)
            }
            SettingsRowDivider()
            SettingsActionRow(title: l10n.t("界面语言", "Language"), icon: "globe") {
                Picker("", selection: $l10n.language) {
                    ForEach(AppLanguage.allCases) { Text($0.displayName(in: l10n.language)).tag($0) }
                }.labelsHidden().frame(width: 130)
            }
            SettingsRowDivider()
            SettingsActionRow(title: l10n.t("完成提示音", "Notification Sound"), icon: "speaker.wave.2.fill") {
                Picker("", selection: $soundRaw) {
                    ForEach(NotificationSound.allCases) { Text($0 == .none ? l10n.t("无", "None") : $0.displayName).tag($0.rawValue) }
                }.labelsHidden().frame(width: 130)
                    .onChange(of: soundRaw) { _, val in if let s = NotificationSound(rawValue: val) { NotificationSoundPlayer.play(s) } }
            }
            SettingsRowDivider()
            SettingsActionRow(title: l10n.t("暂存架自动清理", "Shelf Auto-Cleanup"), icon: "tray.and.arrow.down") {
                Picker("", selection: $shelfRetentionHours) {
                    Text(l10n.t("1 小时", "1 Hour")).tag(1)
                    Text(l10n.t("6 小时", "6 Hours")).tag(6)
                    Text(l10n.t("24 小时", "24 Hours")).tag(24)
                    Text(l10n.t("72 小时", "72 Hours")).tag(72)
                }.labelsHidden().frame(width: 130)
            }
            SettingsRowDivider()
            SettingsActionRow(title: l10n.t("显示屏幕", "Display"), icon: "display") {
                Menu {
                    Button(l10n.t("自动跟随内建屏", "Automatic (Built-in)")) { screenSelector.selectAutomatic() }
                    Button(l10n.t("跟随鼠标所在屏幕", "Follow Mouse Screen")) { screenSelector.selectFollowMouse() }
                    Divider()
                    ForEach(screenSelector.availableScreens, id: \.self) { screen in Button(screen.localizedName) { screenSelector.selectScreen(screen) } }
                } label: { Text(displayModeLabel).font(.system(size: 12)) }.frame(width: 140)
            }
            SettingsRowDivider()
            SettingsActionRow(title: l10n.t("辅助功能权限", "Accessibility"), icon: "hand.raised.fill") {
                if accessibilityGranted {
                    Text(l10n.t("已授权", "Granted")).font(.system(size: 11, weight: .semibold)).foregroundStyle(ObsidianTheme.emerald)
                } else {
                    Button(l10n.t("前往授权", "Open Settings")) { WindowFocusService.openAccessibilitySettings() }.buttonStyle(.bordered).controlSize(.small)
                }
            }
        }
        .obsidianCard(cornerRadius: 14)
    }

    private var quitRow: some View {
        HStack {
            Spacer()
            Button(role: .destructive) { NSApplication.shared.terminate(nil) } label: {
                Label(l10n.t("退出 Lumora", "Quit Lumora"), systemImage: "power").font(.system(size: 12, weight: .semibold))
            }.buttonStyle(.bordered).tint(ObsidianTheme.coral)
        }
    }

    private var displayModeLabel: String {
        switch screenSelector.selectionMode {
        case .automatic:      return l10n.t("自动内建屏", "Automatic")
        case .followMouse:    return l10n.t("跟随鼠标屏幕", "Follow Mouse")
        case .specificScreen: return screenSelector.selectedScreen?.localizedName ?? l10n.t("自动内建屏", "Automatic")
        }
    }

    private func styleCard(_ style: NotchAppearanceStyle) -> some View {
        let selected = NotchAppearanceStyle.resolve(styleRaw) == style
        return Button { withAnimation(.spring(duration: 0.25)) { styleRaw = style.rawValue } } label: {
            VStack(spacing: 8) {
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(LinearGradient(colors: [Color(red: 0.11, green: 0.14, blue: 0.24), Color(red: 0.04, green: 0.05, blue: 0.09)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(height: 56)
                    NotchShape(topCornerRadius: 6, bottomCornerRadius: 12).fill(Color.black)
                        .overlay { stylePreviewRim(style) }
                        .frame(width: 98, height: 34)
                }
                Text(style.localizedTitle(isChinese: l10n.isChinese)).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(selected ? .white : .white.opacity(0.65))
            }
            .padding(8).frame(maxWidth: .infinity)
            .obsidianCard(cornerRadius: 14, highlighted: selected, tint: selected ? ObsidianTheme.geminiViolet : nil)
        }
        .buttonStyle(TactileScaleButtonStyle())
    }

    @ViewBuilder
    private func stylePreviewRim(_ style: NotchAppearanceStyle) -> some View {
        switch style {
        case .geminiPlasma:
            NotchBottomEdge(topCornerRadius: 6, bottomCornerRadius: 12).stroke(ObsidianTheme.geminiLinear, lineWidth: 2.0)
                .shadow(color: ObsidianTheme.geminiViolet.opacity(0.8), radius: 5)
        case .prismRibbon:
            NotchBottomEdge(topCornerRadius: 6, bottomCornerRadius: 12).stroke(ObsidianTheme.geminiLinear, lineWidth: 2.4)
                .mask(LinearGradient(colors: [.clear, .clear, .white], startPoint: .top, endPoint: .bottom))
                .shadow(color: ObsidianTheme.geminiPink.opacity(0.8), radius: 5)
        case .pureBlack:
            NotchBottomEdge(topCornerRadius: 6, bottomCornerRadius: 12).stroke(.white.opacity(0.22), lineWidth: 0.8)
        }
    }
}

// MARK: - AI Agents Tab

private struct AgentsSettingsTab: View {
    @AppStorage(AppSettings.antigravityLiveQuotaSyncEnabledKey) private var antigravityQuotaSync = true
    @AppStorage(AppSettings.claudeLiveQuotaSyncEnabledKey) private var claudeLiveQuotaSync = false
    @AppStorage(AppSettings.codexBarBridgeEnabledKey) private var codexBarBridge = false
    @ObservedObject private var l10n = LocalizationManager.shared
    @State private var installedApps: Set<SessionProvider> = []
    @State private var activeHooks: Set<SessionProvider> = []
    @State private var orderedProviders: [SessionProvider] = SessionProvider.allCases
    @State private var hasAgyCLI = false
    @State private var hasClaudeBridge = false
    @State private var hasCodexBar = false
    @State private var statusTask: Task<Void, Never>?

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 10) {
                quotaSyncCard
                HStack {
                    Text(l10n.t("支持的 AI 助手（\(SessionProvider.allCases.count)）", "SUPPORTED AGENTS (\(SessionProvider.allCases.count))"))
                        .font(.system(size: 10, weight: .semibold)).tracking(1.0).foregroundStyle(.white.opacity(0.45))
                    Spacer()
                    Text(l10n.t("\(activeHooks.count) 已接入 · \(installedApps.count) 已检测到", "\(activeHooks.count) Active · \(installedApps.count) Detected"))
                        .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(activeHooks.isEmpty ? .white.opacity(0.45) : ObsidianTheme.emerald)
                }
                .padding(.horizontal, 2)
                ForEach(orderedProviders, id: \.self) { agentRow($0) }
            }
        }
        .onAppear { refreshStatusesAsync() }
        .onDisappear { statusTask?.cancel(); statusTask = nil }
    }

    private var quotaSyncCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "lock.shield.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(ObsidianTheme.emerald)
                Text(l10n.t("零钥匙串 · 零密码弹窗：仅通过本地日志 / 原生 statusLine / 官方 CLI 获取额度",
                            "Zero Keychain · Zero password prompts: local logs, statusLine & official CLI only"))
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.58)).lineLimit(2)
            }
            .padding(.horizontal, 13).padding(.vertical, 7)

            SettingsRowDivider(leading: 0)
            quotaToggleRow(title: l10n.t("Antigravity 官方额度同步（agy）", "Antigravity Official Quota (agy)"),
                           icon: "sparkles", ok: hasAgyCLI, okText: l10n.t("已检测 agy", "agy Ready"),
                           offText: l10n.t("未安装 agy", "No agy"), isOn: $antigravityQuotaSync)
                .onChange(of: antigravityQuotaSync) { _, on in
                    if on { SubscriptionQuotaStore.shared.refresh(forceRemote: true) }
                    else { SubscriptionQuotaStore.shared.clearCache(for: .antigravity) }
                }

            SettingsRowDivider()
            quotaToggleRow(title: l10n.t("Claude 原生额度桥接（statusLine）", "Claude Native Quota (statusLine)"),
                           icon: "chart.bar.doc.horizontal", ok: hasClaudeBridge, okText: l10n.t("已桥接", "Bridged"),
                           offText: installedApps.contains(.claude) ? l10n.t("未开启", "Off") : l10n.t("未安装", "Not Found"),
                           isOn: $claudeLiveQuotaSync)
                .onChange(of: claudeLiveQuotaSync) { _, on in toggleClaudeBridge(on) }

            if hasCodexBar || codexBarBridge {
                SettingsRowDivider()
                quotaToggleRow(title: l10n.t("桥接本机 CodexBar CLI", "Bridge local CodexBar CLI"),
                               icon: "arrow.triangle.2.circlepath", ok: hasCodexBar, okText: l10n.t("已安装", "Installed"),
                               offText: l10n.t("未安装", "Missing"), isOn: $codexBarBridge)
                    .onChange(of: codexBarBridge) { _, on in SubscriptionQuotaStore.shared.refresh(forceRemote: on) }
            }
        }
        .obsidianCard(cornerRadius: 14)
    }

    private func quotaToggleRow(title: String, icon: String, ok: Bool, okText: String, offText: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Label(title, systemImage: icon).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.9))
            ObsidianBadgePill(text: ok ? okText : offText, foreground: ok ? ObsidianTheme.emerald : .white.opacity(0.45),
                              background: (ok ? ObsidianTheme.emerald : .white).opacity(0.12), monospaced: false)
            Spacer()
            Toggle("", isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
        .padding(.horizontal, 13).padding(.vertical, 8)
    }

    private func toggleClaudeBridge(_ on: Bool) {
        Task.detached(priority: .userInitiated) {
            if on { _ = AgentHookManager.installClaudeStatusLineQuotaBridge() }
            else { _ = AgentHookManager.uninstallClaudeStatusLineQuotaBridge() }
            let bridged = OptInQuotaFetcher.hasClaudeStatusLineBridge()
            await MainActor.run {
                hasClaudeBridge = bridged
                if on { SubscriptionQuotaStore.shared.refresh(forceRemote: true) }
                else { SubscriptionQuotaStore.shared.clearCache(for: .claude) }
            }
        }
    }

    private func refreshStatusesAsync() {
        statusTask?.cancel()
        statusTask = Task.detached(priority: .userInitiated) {
            AgentInstallCache.invalidate()
            let apps = Set(SessionProvider.allCases.filter { AgentInstallCache.isInstalled($0) })
            let hooks = Set(SessionProvider.allCases.filter { AgentHookManager.isInstalled(for: $0) })
            let agyOK = OptInQuotaFetcher.findAgyCLI() != nil
            let claudeBridged = OptInQuotaFetcher.hasClaudeStatusLineBridge()
            let barOK = OptInQuotaFetcher.findCodexBarCLI() != nil
            let sorted = SessionProvider.allCases.sorted { (apps.contains($0) ? 0 : 1) < (apps.contains($1) ? 0 : 1) }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                installedApps = apps; activeHooks = hooks; orderedProviders = sorted
                hasAgyCLI = agyOK; hasClaudeBridge = claudeBridged; hasCodexBar = barOK
            }
        }
    }

    private func agentRow(_ provider: SessionProvider) -> some View {
        let tint = ObsidianTheme.providerTint(provider)
        let appInstalled = installedApps.contains(provider)
        let hookInstalled = activeHooks.contains(provider)
        let badgeColor: Color = hookInstalled ? ObsidianTheme.emerald : (appInstalled ? ObsidianTheme.sky : .white)

        return HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tint.opacity(0.15)).frame(width: 34, height: 34)
                AgentIcon(provider: provider, size: 17, color: tint)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(provider.displayName).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    ObsidianBadgePill(
                        text: hookInstalled ? l10n.t("已接入", "Hook Active") : (appInstalled ? l10n.t("已检测", "Detected") : l10n.t("未安装", "Not Installed")),
                        foreground: hookInstalled ? ObsidianTheme.emerald : (appInstalled ? ObsidianTheme.sky : .white.opacity(0.42)),
                        background: badgeColor.opacity(0.12), fontSize: 9.5, monospaced: false
                    )
                }
                Text(AgentPathsResolver.displayPath(for: provider)).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.white.opacity(0.42))
            }
            Spacer()
            Toggle("", isOn: Binding(
                get: { AppSettings.isHooksEnabled(for: provider) },
                set: { on in
                    AppSettings.setHooksEnabled(on, for: provider)
                    Task.detached(priority: .userInitiated) {
                        if on { _ = AgentHookManager.installIfNeeded(for: provider) }
                        else { AgentHookManager.uninstall(for: provider) }
                        await MainActor.run { refreshStatusesAsync() }
                    }
                }
            ))
            .labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
        .padding(.horizontal, 14).padding(.vertical, 10).obsidianCard(cornerRadius: 14)
    }
}

// MARK: - Webhook Alerts Tab

private struct WebhookSettingsTab: View {
    @AppStorage(AppSettings.webhookEnabledKey) private var enabled = false
    @AppStorage(AppSettings.webhookURLKey) private var urlString = ""
    @AppStorage(AppSettings.webhookPresetKey) private var presetRaw = WebhookPreset.generic.rawValue
    @AppStorage(AppSettings.webhookApprovalDelaySecondsKey) private var delaySeconds = 30
    @AppStorage(AppSettings.webhookNotifyOnCompleteKey) private var notifyComplete = true
    @AppStorage(AppSettings.webhookNotifyOnApprovalStallKey) private var notifyStall = true
    @AppStorage(AppSettings.webhookNotifyOnActivityErrorKey) private var notifyActivityErr = true

    @ObservedObject private var l10n = LocalizationManager.shared
    @State private var isTesting = false
    @State private var testStatus: (ok: Bool, text: String)?
    @State private var testTask: Task<Void, Never>?

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 12) {
                configCard
                triggersCard
                testActionRow
            }
        }
        .onDisappear { testTask?.cancel(); testTask = nil }
    }

    private var configCard: some View {
        VStack(spacing: 0) {
            SettingsToggleRow(title: l10n.t("启用离开工位 Webhook 通知", "Enable Away Webhook Bridge"), icon: "paperplane.fill", isOn: $enabled)
            SettingsRowDivider()
            SettingsActionRow(title: l10n.t("推送协议预设", "Payload Preset"), icon: "slider.horizontal.3") {
                Picker("", selection: $presetRaw) {
                    ForEach(WebhookPreset.allCases) { Text($0.displayName(isChinese: l10n.isChinese)).tag($0.rawValue) }
                }.labelsHidden().frame(width: 150)
            }
            SettingsRowDivider()
            VStack(alignment: .leading, spacing: 6) {
                Text(l10n.t("Webhook URL（默认关闭，仅主动配置后发出请求）", "Webhook URL (disabled by default; zero traffic until enabled)"))
                    .font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.55))
                TextField("https://api.day.app/... or https://ntfy.sh/...", text: $urlString)
                    .textFieldStyle(.roundedBorder).font(.system(size: 11.5, design: .monospaced))
            }
            .padding(.horizontal, 13).padding(.vertical, 10)
        }
        .obsidianCard(cornerRadius: 14)
    }

    private var triggersCard: some View {
        VStack(spacing: 0) {
            SettingsToggleRow(title: l10n.t("AI 任务完成时推送（非前台）", "On AI Task Completion (when away)"), icon: "checkmark.circle", isOn: $notifyComplete)
            SettingsRowDivider()
            SettingsToggleRow(title: l10n.t("权限审批超时无人处理时推送", "On Unattended Approval Stall"), icon: "exclamationmark.shield", isOn: $notifyStall)
            SettingsRowDivider()
            SettingsActionRow(title: l10n.t("审批等待超时阈值", "Approval Stall Delay"), icon: "clock") {
                Picker("", selection: $delaySeconds) {
                    Text("15s").tag(15); Text("30s").tag(30); Text("60s").tag(60); Text("120s").tag(120)
                }.labelsHidden().frame(width: 100)
            }
            SettingsRowDivider()
            SettingsToggleRow(title: l10n.t("Live Activity 任务失败时推送", "On Live Activity Error"), icon: "bolt.trianglebadge.exclamationmark", isOn: $notifyActivityErr)
        }
        .obsidianCard(cornerRadius: 14)
        .opacity(enabled ? 1.0 : 0.55)
    }

    private var testActionRow: some View {
        HStack(spacing: 10) {
            if let status = testStatus {
                Text(status.text).font(.system(size: 11, weight: .medium))
                    .foregroundStyle(status.ok ? ObsidianTheme.emerald : ObsidianTheme.coral).lineLimit(1)
            }
            Spacer()
            Button(action: runTestSend) {
                HStack(spacing: 5) {
                    if isTesting { ProgressView().controlSize(.mini) }
                    Text(l10n.t("发送测试通知", "Send Test Notification")).font(.system(size: 12, weight: .semibold))
                }
            }
            .buttonStyle(.borderedProminent).tint(ObsidianTheme.geminiViolet)
            .disabled(isTesting || urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func runTestSend() {
        testTask?.cancel()
        isTesting = true; testStatus = nil
        let targetURL = urlString, targetPreset = WebhookPreset.resolve(presetRaw), isZh = l10n.isChinese
        testTask = Task {
            let result = await WebhookBridge.shared.sendTest(urlString: targetURL, preset: targetPreset, isChinese: isZh)
            guard !Task.isCancelled else { return }
            isTesting = false
            switch result {
            case .success(let code):  testStatus = (true, isZh ? "发送成功 (HTTP \(code))" : "Delivered (HTTP \(code))")
            case .failure(let error): testStatus = (false, error.localizedDescription)
            }
        }
    }
}

// MARK: - Shortcuts Tab

private struct ShortcutsSettingsTab: View {
    @ObservedObject private var store = ShortcutStore.shared
    @ObservedObject private var l10n = LocalizationManager.shared
    @State private var recordingAction: ShortcutAction?

    var body: some View {
        VStack(spacing: 10) {
            VStack(spacing: 0) {
                ForEach(Array(ShortcutAction.allCases.enumerated()), id: \.element) { idx, action in
                    SettingsActionRow(title: action.localizedName(isChinese: l10n.isChinese), icon: action.sfSymbolName) {
                        if recordingAction == action {
                            ObsidianBadgePill(text: l10n.t("请按下快捷键…", "Press keys…"),
                                              foreground: ObsidianTheme.sky, background: ObsidianTheme.sky.opacity(0.18), fontSize: 11, monospaced: false)
                        } else {
                            Button { startRecording(action) } label: {
                                Text(store.combinations(for: action).first?.displayString ?? l10n.t("未设置", "None"))
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(.white.opacity(0.88))
                                    .padding(.horizontal, 9).padding(.vertical, 4)
                                    .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }.buttonStyle(.plain)
                        }
                    }
                    if idx < ShortcutAction.allCases.count - 1 { SettingsRowDivider() }
                }
            }
            .obsidianCard(cornerRadius: 14)

            HStack {
                Spacer()
                Button(l10n.t("恢复默认", "Restore Defaults")) { stopRecording(); store.resetToDefaults() }
                    .buttonStyle(.bordered).controlSize(.small)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .shortcutKeyDown)) { note in
            guard let action = recordingAction, let event = note.object as? NSEvent else { return }
            let combo = KeyCombination.from(event: event)
            let isPlainEscape = combo.keyCode == 53 && !combo.hasModifiers
            if !isPlainEscape {
                if action != .toggleNotch || combo.hasModifiers {
                    store.bindings[action] = [combo]; store.save()
                }
            }
            stopRecording()
        }
        .onDisappear { stopRecording() }
    }

    private func startRecording(_ action: ShortcutAction) { recordingAction = action; ShortcutManager.shared.isRecording = true }
    private func stopRecording() { recordingAction = nil; ShortcutManager.shared.isRecording = false }
}

private struct VisualEffectBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow; v.blendingMode = .behindWindow; v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
