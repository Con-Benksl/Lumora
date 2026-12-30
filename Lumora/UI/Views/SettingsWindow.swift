//
//  SettingsWindow.swift
//  Lumora
//

import AppKit
import ApplicationServices
import ServiceManagement
import SwiftUI

@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let panel = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 500, height: 470),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered, defer: false
            )
            panel.title = "Lumora Settings"
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.isMovableByWindowBackground = true
            panel.isReleasedWhenClosed = false
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.appearance = NSAppearance(named: .darkAqua)
            panel.contentView = NSHostingView(rootView: LumoraSettingsView())
            panel.center()
            window = panel
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

private enum SettingsTab: String, CaseIterable, Identifiable {
    case appearance, agents, alerts, shortcuts
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .appearance: return "sparkles"
        case .agents: return "cpu"
        case .alerts: return "bell.badge"
        case .shortcuts: return "command"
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
    @State private var tab: SettingsTab = .appearance
    @ObservedObject private var l10n = LocalizationManager.shared

    var body: some View {
        ZStack {
            VisualEffectBackdrop().ignoresSafeArea()
            ObsidianTheme.obsidianBase.opacity(0.68).ignoresSafeArea()
            VStack(spacing: 14) {
                headerBar
                Group {
                    switch tab {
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
        HStack {
            HStack(spacing: 8) {
                Image(systemName: "sparkle").font(.system(size: 13, weight: .semibold)).foregroundStyle(ObsidianTheme.sky)
                Text("Lumora").font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(.white)
            }
            Spacer()
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    ForEach(SettingsTab.allCases) { item in
                        Button { withAnimation(.spring(duration: 0.24, bounce: 0.15)) { tab = item } } label: {
                            HStack(spacing: 5) {
                                Image(systemName: item.icon).font(.system(size: 10.5, weight: .semibold))
                                Text(item.title(zh: l10n.isChinese)).font(.system(size: 11.5, weight: .semibold))
                            }
                            .lineLimit(1).fixedSize()
                            .foregroundStyle(tab == item ? .white : .white.opacity(0.55))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Capsule().fill(tab == item ? .white.opacity(0.16) : .clear))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(.white.opacity(0.06), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.6))

                Button { withAnimation(.easeInOut(duration: 0.18)) { l10n.toggleQuickLanguage() } } label: {
                    Text(l10n.isChinese ? "EN" : "中")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.84))
                        .frame(width: 28, height: 28)
                        .background(.white.opacity(0.08), in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.6))
                }
                .buttonStyle(TactileScaleButtonStyle())
                .help(l10n.t("切换到 English", "Switch to 简体中文"))
            }
        }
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
                VStack(alignment: .leading, spacing: 8) {
                    Text(l10n.t("灵动岛光效风格", "ISLAND MATERIAL"))
                        .font(.system(size: 10, weight: .semibold)).tracking(1.0).foregroundStyle(.white.opacity(0.45))
                    HStack(spacing: 10) {
                        ForEach(NotchAppearanceStyle.availableCases) { styleCard($0) }
                    }
                }

                VStack(spacing: 0) {
                    toggleRow(l10n.t("音乐脉动光晕", "Music Aura Edge Glow"), icon: "waveform.path.ecg", isOn: $musicGlow)
                    rowDivider
                    toggleRow(l10n.t("专辑封面自适应光色", "Adaptive Artwork Aura Color"), icon: "paintpalette.fill", isOn: $adaptiveMusicAura)
                    rowDivider
                    toggleRow(l10n.t("AI 运行星云光晕", "AI Processing Prism Glow"), icon: "sparkles", isOn: $vibeGlow)
                    rowDivider
                    toggleRow(l10n.t("顶部系统状态（CPU / 电量）", "System Telemetry Bar"), icon: "gauge.with.dots.needle.33percent", isOn: $telemetry)
                    rowDivider
                    toggleRow(l10n.t("轻量系统 HUD（音量 / 电源）", "Lightweight System HUD (Vol / Power)"), icon: "speaker.wave.2.circle", isOn: $systemHUD)
                    rowDivider
                    toggleRow(l10n.t("硬件异常边缘轻提醒（低电 / 内存）", "Hardware Health Rim Alerts"), icon: "exclamationmark.triangle", isOn: $healthAlerts)
                    rowDivider
                    toggleRow(l10n.t("开机自动启动", "Launch at Login"), icon: "power", isOn: Binding(
                        get: { launchAtLogin },
                        set: { on in
                            try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    ))
                }
                .obsidianCard(cornerRadius: 14)

                VStack(spacing: 0) {
                    settingRow(l10n.t("硬件看板风格", "Telemetry Style"), icon: "chart.xyaxis.line") {
                        Picker("", selection: $telemetryStyleRaw) {
                            ForEach(TelemetryDashboardStyle.allCases) { Text($0.fullTitle(isChinese: l10n.isChinese)).tag($0.rawValue) }
                        }.labelsHidden().frame(width: 150)
                    }
                    rowDivider
                    settingRow(l10n.t("界面语言", "Language"), icon: "globe") {
                        Picker("", selection: $l10n.language) {
                            ForEach(AppLanguage.allCases) { Text($0.displayName(in: l10n.language)).tag($0) }
                        }.labelsHidden().frame(width: 130)
                    }
                    rowDivider
                    settingRow(l10n.t("完成提示音", "Notification Sound"), icon: "speaker.wave.2.fill") {
                        Picker("", selection: $soundRaw) {
                            ForEach(NotificationSound.allCases) { Text($0 == .none ? l10n.t("无", "None") : $0.displayName).tag($0.rawValue) }
                        }.labelsHidden().frame(width: 130)
                            .onChange(of: soundRaw) { _, val in if let s = NotificationSound(rawValue: val) { NotificationSoundPlayer.play(s) } }
                    }
                    rowDivider
                    settingRow(l10n.t("暂存架自动清理", "Shelf Auto-Cleanup"), icon: "tray.and.arrow.down") {
                        Picker("", selection: $shelfRetentionHours) {
                            Text(l10n.t("1 小时", "1 Hour")).tag(1)
                            Text(l10n.t("6 小时", "6 Hours")).tag(6)
                            Text(l10n.t("24 小时", "24 Hours")).tag(24)
                            Text(l10n.t("72 小时", "72 Hours")).tag(72)
                        }.labelsHidden().frame(width: 130)
                    }
                    rowDivider
                    settingRow(l10n.t("显示屏幕", "Display"), icon: "display") {
                        Menu {
                            Button(l10n.t("自动跟随内建屏", "Automatic (Built-in)")) { screenSelector.selectAutomatic() }
                            Button(l10n.t("跟随鼠标所在屏幕", "Follow Mouse Screen")) { screenSelector.selectFollowMouse() }
                            Divider()
                            ForEach(screenSelector.availableScreens, id: \.self) { screen in
                                Button(screen.localizedName) { screenSelector.selectScreen(screen) }
                            }
                        } label: {
                            Text(displayModeLabel)
                                .font(.system(size: 12))
                        }.frame(width: 140)
                    }
                    rowDivider
                    settingRow(l10n.t("辅助功能权限", "Accessibility"), icon: "hand.raised.fill") {
                        if accessibilityGranted {
                            Text(l10n.t("已授权", "Granted")).font(.system(size: 11, weight: .semibold)).foregroundStyle(ObsidianTheme.emerald)
                        } else {
                            Button(l10n.t("前往授权", "Open Settings")) { WindowFocusService.openAccessibilitySettings() }
                                .buttonStyle(.bordered).controlSize(.small)
                        }
                    }
                }
                .obsidianCard(cornerRadius: 14)

                HStack {
                    Spacer()
                    Button(role: .destructive) { NSApplication.shared.terminate(nil) } label: {
                        Label(l10n.t("退出 Lumora", "Quit Lumora"), systemImage: "power").font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(.bordered).tint(ObsidianTheme.coral)
                }
            }
        }
        .onAppear { screenSelector.refreshScreens(); accessibilityGranted = AXIsProcessTrusted() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in accessibilityGranted = AXIsProcessTrusted() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in accessibilityGranted = AXIsProcessTrusted() }
    }

    private var displayModeLabel: String {
        switch screenSelector.selectionMode {
        case .automatic:
            return l10n.t("自动内建屏", "Automatic")
        case .followMouse:
            return l10n.t("跟随鼠标屏幕", "Follow Mouse")
        case .specificScreen:
            return screenSelector.selectedScreen?.localizedName ?? l10n.t("自动内建屏", "Automatic")
        }
    }

    private func styleCard(_ style: NotchAppearanceStyle) -> some View {
        let selected = NotchAppearanceStyle.resolve(styleRaw) == style
        let title: String = switch style {
        case .geminiPlasma: l10n.t("星云脉冲", "Gemini Plasma")
        case .prismRibbon:  l10n.t("棱镜光带", "Prism Ribbon")
        case .pureBlack:    l10n.t("纯粹黑曜", "Pure OLED")
        }
        return Button { withAnimation(.spring(duration: 0.25)) { styleRaw = style.rawValue } } label: {
            VStack(spacing: 8) {
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(LinearGradient(colors: [Color(red: 0.11, green: 0.14, blue: 0.24), Color(red: 0.04, green: 0.05, blue: 0.09)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(height: 56)
                    NotchShape(topCornerRadius: 6, bottomCornerRadius: 12).fill(Color.black)
                        .overlay {
                            switch style {
                            case .geminiPlasma:
                                NotchBottomEdge(topCornerRadius: 6, bottomCornerRadius: 12).stroke(ObsidianTheme.geminiLinear, lineWidth: 2.0).shadow(color: ObsidianTheme.geminiViolet.opacity(0.8), radius: 5)
                            case .prismRibbon:
                                NotchBottomEdge(topCornerRadius: 6, bottomCornerRadius: 12).stroke(ObsidianTheme.geminiLinear, lineWidth: 2.4)
                                    .mask(LinearGradient(colors: [.clear, .clear, .white], startPoint: .top, endPoint: .bottom))
                                    .shadow(color: ObsidianTheme.geminiPink.opacity(0.8), radius: 5)
                            case .pureBlack:
                                NotchBottomEdge(topCornerRadius: 6, bottomCornerRadius: 12).stroke(.white.opacity(0.22), lineWidth: 0.8)
                            }
                        }
                        .frame(width: 98, height: 34)
                }
                Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(selected ? .white : .white.opacity(0.65))
            }
            .padding(8).frame(maxWidth: .infinity)
            .obsidianCard(cornerRadius: 14, highlighted: selected, tint: selected ? ObsidianTheme.geminiViolet : nil)
        }
        .buttonStyle(TactileScaleButtonStyle())
    }

    private func toggleRow(_ title: String, icon: String, isOn: Binding<Bool>) -> some View {
        settingRow(title, icon: icon) { Toggle("", isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.small) }
    }

    private func settingRow<Content: View>(_ title: String, icon: String, @ViewBuilder trailing: () -> Content) -> some View {
        HStack {
            Label(title, systemImage: icon).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.9))
            Spacer()
            trailing()
        }
        .padding(.horizontal, 13).padding(.vertical, 9)
    }

    private var rowDivider: some View {
        Rectangle().fill(.white.opacity(0.07)).frame(height: 0.6).padding(.leading, 38)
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
    @State private var hasAgyCLI = false
    @State private var hasClaudeCreds = false
    @State private var hasCodexBar = false

    private var sortedProviders: [SessionProvider] {
        SessionProvider.allCases.sorted { (installedApps.contains($0) ? 0 : 1) < (installedApps.contains($1) ? 0 : 1) }
    }

    var body: some View {
        let connected = activeHooks.count
        let detected = installedApps.count

        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 10) {
                quotaSyncCard

                HStack {
                    Text(l10n.t("支持的 AI 助手（\(SessionProvider.allCases.count)）", "SUPPORTED AGENTS (\(SessionProvider.allCases.count))"))
                        .font(.system(size: 10, weight: .semibold)).tracking(1.0).foregroundStyle(.white.opacity(0.45))
                    Spacer()
                    Text(l10n.t("\(connected) 已接入 · \(detected) 已检测到", "\(connected) Active · \(detected) Detected"))
                        .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(connected > 0 ? ObsidianTheme.emerald : .white.opacity(0.45))
                }
                .padding(.horizontal, 2)

                ForEach(sortedProviders, id: \.self) { agentRow($0) }
            }
        }
        .onAppear { refreshStatusesAsync() }
    }

    private var quotaSyncCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label(l10n.t("Antigravity 原生额度同步（agy）", "Antigravity Native Quota (agy)"), systemImage: "sparkles")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.9))
                statusChip(ok: hasAgyCLI, okText: l10n.t("已检测 agy", "agy Ready"), offText: l10n.t("未安装 agy", "No agy"))
                Spacer()
                Toggle("", isOn: $antigravityQuotaSync).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            .padding(.horizontal, 13).padding(.vertical, 8)
            .onChange(of: antigravityQuotaSync) { _, on in
                if on { SubscriptionQuotaStore.shared.refresh(forceRemote: true) }
            }

            Rectangle().fill(.white.opacity(0.07)).frame(height: 0.6).padding(.leading, 38)

            HStack {
                Label(l10n.t("Claude 订阅额度同步（5h / 7d）", "Claude Live Quota (5h / 7d)"), systemImage: "chart.bar.doc.horizontal")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.9))
                statusChip(ok: hasClaudeCreds, okText: l10n.t("凭证就绪", "Auth OK"), offText: l10n.t("未登录", "No Auth"))
                Spacer()
                Toggle("", isOn: $claudeLiveQuotaSync).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            .padding(.horizontal, 13).padding(.vertical, 8)
            .onChange(of: claudeLiveQuotaSync) { _, on in
                if on { SubscriptionQuotaStore.shared.refresh(forceRemote: true) }
            }

            if hasCodexBar || codexBarBridge {
                Rectangle().fill(.white.opacity(0.07)).frame(height: 0.6).padding(.leading, 38)
                HStack {
                    Label(l10n.t("桥接本机 CodexBar CLI", "Bridge local CodexBar CLI"), systemImage: "arrow.triangle.2.circlepath")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.9))
                    statusChip(ok: hasCodexBar, okText: l10n.t("已安装", "Installed"), offText: l10n.t("未安装", "Missing"))
                    Spacer()
                    Toggle("", isOn: $codexBarBridge).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                .padding(.horizontal, 13).padding(.vertical, 8)
                .onChange(of: codexBarBridge) { _, on in
                    if on { SubscriptionQuotaStore.shared.refresh(forceRemote: true) }
                }
            }
        }
        .obsidianCard(cornerRadius: 14)
    }

    private func statusChip(ok: Bool, okText: String, offText: String) -> some View {
        Text(ok ? okText : offText)
            .font(.system(size: 9, weight: .semibold))
            .lineLimit(1).fixedSize()
            .foregroundStyle(ok ? ObsidianTheme.emerald : .white.opacity(0.45))
            .padding(.horizontal, 5.5).padding(.vertical, 1.5)
            .background((ok ? ObsidianTheme.emerald : .white).opacity(0.12), in: Capsule())
    }

    private func refreshStatusesAsync() {
        Task.detached(priority: .userInitiated) {
            let apps = Set(SessionProvider.allCases.filter { AgentPathsResolver.isInstalled($0) })
            let hooks = Set(SessionProvider.allCases.filter { AgentHookManager.isInstalled(for: $0) })
            let agyOK = OptInQuotaFetcher.findAgyCLI() != nil
            let claudeOK = OptInQuotaFetcher.hasClaudeCredentials()
            let barOK = OptInQuotaFetcher.findCodexBarCLI() != nil
            await MainActor.run {
                installedApps = apps
                activeHooks = hooks
                hasAgyCLI = agyOK
                hasClaudeCreds = claudeOK
                hasCodexBar = barOK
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
                    Text(hookInstalled ? l10n.t("已接入", "Hook Active") : (appInstalled ? l10n.t("已检测", "Detected") : l10n.t("未安装", "Not Installed")))
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(hookInstalled ? ObsidianTheme.emerald : (appInstalled ? ObsidianTheme.sky : .white.opacity(0.42)))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(badgeColor.opacity(0.12), in: Capsule())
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

    private var preset: WebhookPreset { WebhookPreset.resolve(presetRaw) }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 12) {
                VStack(spacing: 0) {
                    webhookToggleRow(
                        l10n.t("启用离开工位 Webhook 通知", "Enable Away Webhook Bridge"),
                        icon: "paperplane.fill",
                        isOn: $enabled
                    )
                    rowDivider
                    HStack {
                        Label(l10n.t("推送协议预设", "Payload Preset"), systemImage: "slider.horizontal.3")
                            .font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.9))
                        Spacer()
                        Picker("", selection: $presetRaw) {
                            ForEach(WebhookPreset.allCases) { item in
                                Text(item.displayName(isChinese: l10n.isChinese)).tag(item.rawValue)
                            }
                        }
                        .labelsHidden().frame(width: 150)
                    }
                    .padding(.horizontal, 13).padding(.vertical, 9)
                    rowDivider
                    VStack(alignment: .leading, spacing: 6) {
                        Text(l10n.t("Webhook URL（默认关闭，仅主动配置后发出请求）", "Webhook URL (disabled by default; zero traffic until enabled)"))
                            .font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.55))
                        TextField("https://api.day.app/... or https://ntfy.sh/...", text: $urlString)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                    }
                    .padding(.horizontal, 13).padding(.vertical, 10)
                }
                .obsidianCard(cornerRadius: 14)

                VStack(spacing: 0) {
                    webhookToggleRow(l10n.t("AI 任务完成时推送（非前台）", "On AI Task Completion (when away)"), icon: "checkmark.circle", isOn: $notifyComplete)
                    rowDivider
                    webhookToggleRow(l10n.t("权限审批超时无人处理时推送", "On Unattended Approval Stall"), icon: "exclamationmark.shield", isOn: $notifyStall)
                    rowDivider
                    HStack {
                        Label(l10n.t("审批等待超时阈值", "Approval Stall Delay"), systemImage: "clock")
                            .font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.9))
                        Spacer()
                        Picker("", selection: $delaySeconds) {
                            Text("15s").tag(15)
                            Text("30s").tag(30)
                            Text("60s").tag(60)
                            Text("120s").tag(120)
                        }
                        .labelsHidden().frame(width: 100)
                    }
                    .padding(.horizontal, 13).padding(.vertical, 9)
                    rowDivider
                    webhookToggleRow(l10n.t("Live Activity 任务失败时推送", "On Live Activity Error"), icon: "bolt.trianglebadge.exclamationmark", isOn: $notifyActivityErr)
                }
                .obsidianCard(cornerRadius: 14)
                .opacity(enabled ? 1.0 : 0.55)

                HStack(spacing: 10) {
                    if let status = testStatus {
                        Text(status.text)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(status.ok ? ObsidianTheme.emerald : ObsidianTheme.coral)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        runTestSend()
                    } label: {
                        HStack(spacing: 5) {
                            if isTesting { ProgressView().controlSize(.mini) }
                            Text(l10n.t("发送测试通知", "Send Test Notification"))
                                .font(.system(size: 12, weight: .semibold))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ObsidianTheme.geminiViolet)
                    .disabled(isTesting || urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func runTestSend() {
        isTesting = true
        testStatus = nil
        let targetURL = urlString
        let targetPreset = preset
        let isZh = l10n.isChinese
        Task {
            let result = await WebhookBridge.shared.sendTest(urlString: targetURL, preset: targetPreset, isChinese: isZh)
            isTesting = false
            switch result {
            case .success(let code):
                testStatus = (true, isZh ? "发送成功 (HTTP \(code))" : "Delivered (HTTP \(code))")
            case .failure(let error):
                testStatus = (false, error.localizedDescription)
            }
        }
    }

    private func webhookToggleRow(_ title: String, icon: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Label(title, systemImage: icon).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.9))
            Spacer()
            Toggle("", isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
        .padding(.horizontal, 13).padding(.vertical, 9)
    }

    private var rowDivider: some View {
        Rectangle().fill(.white.opacity(0.07)).frame(height: 0.6).padding(.leading, 38)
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
                    HStack {
                        Label(action.localizedName(isChinese: l10n.isChinese), systemImage: action.sfSymbolName)
                            .font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.9))
                        Spacer()
                        if recordingAction == action {
                            Text(l10n.t("请按下快捷键…", "Press keys…"))
                                .font(.system(size: 11, weight: .semibold)).foregroundStyle(ObsidianTheme.sky)
                                .padding(.horizontal, 10).padding(.vertical, 4).background(ObsidianTheme.sky.opacity(0.18), in: Capsule())
                        } else {
                            Button { startRecording(action) } label: {
                                Text(store.combinations(for: action).first?.displayString ?? l10n.t("未设置", "None"))
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(.white.opacity(0.88))
                                    .padding(.horizontal, 9).padding(.vertical, 4)
                                    .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }.buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    if idx < ShortcutAction.allCases.count - 1 {
                        Rectangle().fill(.white.opacity(0.07)).frame(height: 0.6).padding(.leading, 38)
                    }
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
            let isPlainEscape = combo.keyCode == 53 && (combo.flags.rawValue & KeyCombination.relevantModifierMask) == 0
            if !isPlainEscape { store.bindings[action] = [combo]; store.save() }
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
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
