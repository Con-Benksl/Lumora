//
//  Settings.swift
//  Lumora
//

import Foundation

enum NotificationSound: String, CaseIterable, Identifiable {
    case none = "None"
    case pop = "Pop"
    case ping = "Ping"
    case tink = "Tink"
    case glass = "Glass"
    case blow = "Blow"
    case bottle = "Bottle"
    case frog = "Frog"
    case funk = "Funk"
    case hero = "Hero"
    case morse = "Morse"
    case purr = "Purr"
    case sosumi = "Sosumi"
    case submarine = "Submarine"
    case basso = "Basso"

    nonisolated var id: String { rawValue }
    nonisolated var displayName: String { rawValue }
    nonisolated var soundName: String? { self == .none ? nil : rawValue }
}

enum NotchAppearanceStyle: String, CaseIterable, Identifiable {
    case geminiPlasma
    case prismRibbon
    case pureBlack

    nonisolated var id: String { rawValue }
    nonisolated static var availableCases: [NotchAppearanceStyle] { allCases }

    nonisolated static func resolve(_ raw: String) -> NotchAppearanceStyle {
        NotchAppearanceStyle(rawValue: raw) ?? .geminiPlasma
    }

    nonisolated var displayName: String {
        switch self {
        case .geminiPlasma: return "Gemini Plasma"
        case .prismRibbon: return "Prism Ribbon"
        case .pureBlack: return "Pure OLED"
        }
    }

    nonisolated var shortBadge: String {
        switch self {
        case .geminiPlasma: return "PLASMA"
        case .prismRibbon: return "RIBBON"
        case .pureBlack: return "OLED"
        }
    }

    nonisolated var subtitle: String {
        switch self {
        case .geminiPlasma: return "Rotating Gemini rainbow plasma aura & rhythmic pulse"
        case .prismRibbon: return "Compact wide layout with flowing bottom prism energy wave"
        case .pureBlack: return "Seamless matte hardware fusion with subtle hairline rim"
        }
    }
}

enum TelemetryDashboardStyle: String, CaseIterable, Identifiable {
    case bentoPulse
    case segmentedDeck
    case arcRings

    nonisolated var id: String { rawValue }

    nonisolated static func resolve(_ raw: String) -> TelemetryDashboardStyle {
        TelemetryDashboardStyle(rawValue: raw) ?? .bentoPulse
    }

    func shortTitle(isChinese: Bool) -> String {
        switch self {
        case .bentoPulse:    return isChinese ? "总览" : "Bento"
        case .segmentedDeck: return isChinese ? "分段" : "Deck"
        case .arcRings:      return isChinese ? "环表" : "Rings"
        }
    }

    func fullTitle(isChinese: Bool) -> String {
        switch self {
        case .bentoPulse:    return isChinese ? "极简流光总览" : "Obsidian Bento"
        case .segmentedDeck: return isChinese ? "分段深潜（含进程）" : "Segmented Deck"
        case .arcRings:      return isChinese ? "双环极客仪表" : "Arc Ring Studio"
        }
    }
}

enum AppSettings {
    private nonisolated(unsafe) static let defaults = UserDefaults.standard

    nonisolated static let appLanguageKey = "appLanguage"
    nonisolated static let notchAppearanceStyleKey = "notchAppearanceStyle"
    nonisolated static let telemetryDashboardStyleKey = "telemetryDashboardStyle"
    nonisolated static let musicEdgeGlowEnabledKey = "musicEdgeGlowEnabled"
    nonisolated static let adaptiveMusicAuraEnabledKey = "adaptiveMusicAuraEnabled"
    nonisolated static let vibeGlowEnabledKey = "vibeGlowEnabled"
    nonisolated static let performanceMonitorEnabledKey = "performanceMonitorEnabled"
    nonisolated static let shortcutsKey = "lumora_shortcut_bindings"
    nonisolated static let claudeDirectoryNameKey = "claudeDirectoryName"
    nonisolated static let notificationSoundKey = "notificationSound"
    nonisolated static let autoInstallHooksKey = "autoInstallHooks"
    nonisolated static let claudeHooksEnabledKey = "claudeHooksEnabled"
    nonisolated static let codexHooksEnabledKey = "codexHooksEnabled"
    nonisolated static let opencodeHooksEnabledKey = "opencodeHooksEnabled"
    nonisolated static let cursorHooksEnabledKey = "cursorHooksEnabled"
    nonisolated static let antigravityHooksEnabledKey = "antigravityHooksEnabled"
    nonisolated static let copilotHooksEnabledKey = "copilotHooksEnabled"
    nonisolated static let piHooksEnabledKey = "piHooksEnabled"
    nonisolated static let geminiHooksEnabledKey = "geminiHooksEnabled"
    nonisolated static let windsurfHooksEnabledKey = "windsurfHooksEnabled"
    nonisolated static let droidHooksEnabledKey = "droidHooksEnabled"
    nonisolated static let debugLogEnabledKey = "debugLogEnabled"
    nonisolated static let webhookEnabledKey = "webhookEnabled"
    nonisolated static let webhookURLKey = "webhookURL"
    nonisolated static let webhookPresetKey = "webhookPreset"
    nonisolated static let webhookApprovalDelaySecondsKey = "webhookApprovalDelaySeconds"
    nonisolated static let webhookNotifyOnCompleteKey = "webhookNotifyOnComplete"
    nonisolated static let webhookNotifyOnApprovalStallKey = "webhookNotifyOnApprovalStall"
    nonisolated static let webhookNotifyOnActivityErrorKey = "webhookNotifyOnActivityError"
    nonisolated static let dropShelfRetentionHoursKey = "dropShelfRetentionHours"
    nonisolated static let dropShelfStorageKey = "lumora_drop_shelf_items"
    nonisolated static let systemHUDEnabledKey = "systemHUDEnabled"
    nonisolated static let healthAlertsEnabledKey = "healthAlertsEnabled"
    nonisolated static let claudeLiveQuotaSyncEnabledKey = "claudeLiveQuotaSyncEnabled"
    nonisolated static let antigravityLiveQuotaSyncEnabledKey = "antigravityLiveQuotaSyncEnabled"
    nonisolated static let codexBarBridgeEnabledKey = "codexBarBridgeEnabled"

    nonisolated static func registerDefaults() {
        defaults.register(defaults: [
            appLanguageKey: "system",
            notchAppearanceStyleKey: NotchAppearanceStyle.geminiPlasma.rawValue,
            telemetryDashboardStyleKey: TelemetryDashboardStyle.bentoPulse.rawValue,
            musicEdgeGlowEnabledKey: true,
            adaptiveMusicAuraEnabledKey: true,
            vibeGlowEnabledKey: true,
            performanceMonitorEnabledKey: true,
            autoInstallHooksKey: true,
            claudeHooksEnabledKey: true,
            codexHooksEnabledKey: true,
            opencodeHooksEnabledKey: false,
            cursorHooksEnabledKey: true,
            antigravityHooksEnabledKey: true,
            copilotHooksEnabledKey: true,
            piHooksEnabledKey: true,
            geminiHooksEnabledKey: true,
            windsurfHooksEnabledKey: true,
            droidHooksEnabledKey: true,
            debugLogEnabledKey: false,
            webhookEnabledKey: false,
            webhookURLKey: "",
            webhookPresetKey: "generic",
            webhookApprovalDelaySecondsKey: 30,
            webhookNotifyOnCompleteKey: true,
            webhookNotifyOnApprovalStallKey: true,
            webhookNotifyOnActivityErrorKey: true,
            dropShelfRetentionHoursKey: 24,
            systemHUDEnabledKey: false,
            healthAlertsEnabledKey: true,
            claudeLiveQuotaSyncEnabledKey: false,
            antigravityLiveQuotaSyncEnabledKey: true,
            codexBarBridgeEnabledKey: false,
        ])
    }

    nonisolated static var notificationSound: NotificationSound {
        get { NotificationSound(rawValue: defaults.string(forKey: notificationSoundKey) ?? "") ?? .pop }
        set { defaults.set(newValue.rawValue, forKey: notificationSoundKey) }
    }

    nonisolated static var claudeDirectoryName: String {
        get {
            let v = defaults.string(forKey: claudeDirectoryNameKey) ?? ""
            return v.isEmpty ? ".claude" : v
        }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespaces), forKey: claudeDirectoryNameKey) }
    }

    nonisolated static var notchAppearanceStyle: NotchAppearanceStyle {
        get { NotchAppearanceStyle.resolve(defaults.string(forKey: notchAppearanceStyleKey) ?? "") }
        set { defaults.set(newValue.rawValue, forKey: notchAppearanceStyleKey) }
    }

    nonisolated static var autoInstallHooks: Bool {
        get { defaults.bool(forKey: autoInstallHooksKey) }
        set { defaults.set(newValue, forKey: autoInstallHooksKey) }
    }

    nonisolated static var claudeHooksEnabled: Bool {
        get { defaults.bool(forKey: claudeHooksEnabledKey) }
        set { defaults.set(newValue, forKey: claudeHooksEnabledKey) }
    }

    nonisolated static var codexHooksEnabled: Bool {
        get { defaults.bool(forKey: codexHooksEnabledKey) }
        set { defaults.set(newValue, forKey: codexHooksEnabledKey) }
    }

    nonisolated static var opencodeHooksEnabled: Bool {
        get { defaults.bool(forKey: opencodeHooksEnabledKey) }
        set { defaults.set(newValue, forKey: opencodeHooksEnabledKey) }
    }

    nonisolated static var cursorHooksEnabled: Bool {
        get { defaults.bool(forKey: cursorHooksEnabledKey) }
        set { defaults.set(newValue, forKey: cursorHooksEnabledKey) }
    }

    nonisolated static func hooksEnabledKey(for provider: SessionProvider) -> String {
        switch provider {
        case .claude: return claudeHooksEnabledKey
        case .codex: return codexHooksEnabledKey
        case .opencode: return opencodeHooksEnabledKey
        case .cursor: return cursorHooksEnabledKey
        case .antigravity: return antigravityHooksEnabledKey
        case .copilot: return copilotHooksEnabledKey
        case .pi: return piHooksEnabledKey
        case .gemini: return geminiHooksEnabledKey
        case .windsurf: return windsurfHooksEnabledKey
        case .droid: return droidHooksEnabledKey
        }
    }

    nonisolated static func isHooksEnabled(for provider: SessionProvider) -> Bool {
        defaults.bool(forKey: hooksEnabledKey(for: provider))
    }

    nonisolated static func setHooksEnabled(_ enabled: Bool, for provider: SessionProvider) {
        defaults.set(enabled, forKey: hooksEnabledKey(for: provider))
    }

    nonisolated static var debugLogEnabled: Bool {
        get { defaults.bool(forKey: debugLogEnabledKey) }
        set { defaults.set(newValue, forKey: debugLogEnabledKey) }
    }

    nonisolated static var webhookEnabled: Bool {
        get { defaults.bool(forKey: webhookEnabledKey) }
        set { defaults.set(newValue, forKey: webhookEnabledKey) }
    }

    nonisolated static var webhookURL: String {
        get { defaults.string(forKey: webhookURLKey) ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: webhookURLKey) }
    }

    nonisolated static var webhookPresetRaw: String {
        get { defaults.string(forKey: webhookPresetKey) ?? "generic" }
        set { defaults.set(newValue, forKey: webhookPresetKey) }
    }

    nonisolated static var webhookApprovalDelaySeconds: Int {
        get {
            let val = defaults.integer(forKey: webhookApprovalDelaySecondsKey)
            return val > 0 ? val : 30
        }
        set { defaults.set(max(5, newValue), forKey: webhookApprovalDelaySecondsKey) }
    }

    nonisolated static var webhookNotifyOnComplete: Bool {
        get { defaults.bool(forKey: webhookNotifyOnCompleteKey) }
        set { defaults.set(newValue, forKey: webhookNotifyOnCompleteKey) }
    }

    nonisolated static var webhookNotifyOnApprovalStall: Bool {
        get { defaults.bool(forKey: webhookNotifyOnApprovalStallKey) }
        set { defaults.set(newValue, forKey: webhookNotifyOnApprovalStallKey) }
    }

    nonisolated static var webhookNotifyOnActivityError: Bool {
        get { defaults.bool(forKey: webhookNotifyOnActivityErrorKey) }
        set { defaults.set(newValue, forKey: webhookNotifyOnActivityErrorKey) }
    }

    nonisolated static var dropShelfRetentionHours: Int {
        get {
            let v = defaults.integer(forKey: dropShelfRetentionHoursKey)
            return v > 0 ? v : 24
        }
        set { defaults.set(max(1, newValue), forKey: dropShelfRetentionHoursKey) }
    }

    nonisolated static var systemHUDEnabled: Bool {
        get { defaults.bool(forKey: systemHUDEnabledKey) }
        set { defaults.set(newValue, forKey: systemHUDEnabledKey) }
    }

    nonisolated static var healthAlertsEnabled: Bool {
        get { defaults.bool(forKey: healthAlertsEnabledKey) }
        set { defaults.set(newValue, forKey: healthAlertsEnabledKey) }
    }

    nonisolated static var claudeLiveQuotaSyncEnabled: Bool {
        get { defaults.bool(forKey: claudeLiveQuotaSyncEnabledKey) }
        set { defaults.set(newValue, forKey: claudeLiveQuotaSyncEnabledKey) }
    }

    nonisolated static var antigravityLiveQuotaSyncEnabled: Bool {
        get { defaults.bool(forKey: antigravityLiveQuotaSyncEnabledKey) }
        set { defaults.set(newValue, forKey: antigravityLiveQuotaSyncEnabledKey) }
    }

    nonisolated static var codexBarBridgeEnabled: Bool {
        get { defaults.bool(forKey: codexBarBridgeEnabledKey) }
        set { defaults.set(newValue, forKey: codexBarBridgeEnabledKey) }
    }
}
