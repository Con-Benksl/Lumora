//
//  Settings.swift
//  Lumora
//

import Foundation

enum NotificationSound: String, CaseIterable, Identifiable {
    case none = "None", pop = "Pop", ping = "Ping", tink = "Tink", glass = "Glass"
    case blow = "Blow", bottle = "Bottle", frog = "Frog", funk = "Funk", hero = "Hero"
    case morse = "Morse", purr = "Purr", sosumi = "Sosumi", submarine = "Submarine", basso = "Basso"

    nonisolated var id: String { rawValue }
    nonisolated var displayName: String { rawValue }
    nonisolated var soundName: String? { self == .none ? nil : rawValue }
}

enum NotchAppearanceStyle: String, CaseIterable, Identifiable {
    case geminiPlasma, prismRibbon, pureBlack

    nonisolated var id: String { rawValue }

    nonisolated static func resolve(_ raw: String) -> NotchAppearanceStyle {
        NotchAppearanceStyle(rawValue: raw) ?? .geminiPlasma
    }

    nonisolated var displayName: String {
        switch self {
        case .geminiPlasma: return "Gemini Plasma"
        case .prismRibbon:  return "Prism Ribbon"
        case .pureBlack:    return "Pure OLED"
        }
    }

    nonisolated var shortBadge: String {
        switch self {
        case .geminiPlasma: return "PLASMA"
        case .prismRibbon:  return "RIBBON"
        case .pureBlack:    return "OLED"
        }
    }

    nonisolated func localizedTitle(isChinese: Bool) -> String {
        guard isChinese else { return displayName }
        switch self {
        case .geminiPlasma: return "流光黑曜"
        case .prismRibbon:  return "棱镜丝带"
        case .pureBlack:    return "纯粹深邃"
        }
    }
}

enum TelemetryDashboardStyle: String, CaseIterable, Identifiable {
    case bentoPulse, segmentedDeck, arcRings

    nonisolated var id: String { rawValue }

    nonisolated static func resolve(_ raw: String) -> TelemetryDashboardStyle {
        TelemetryDashboardStyle(rawValue: raw) ?? .bentoPulse
    }

    nonisolated func shortTitle(isChinese: Bool) -> String {
        switch self {
        case .bentoPulse:    return isChinese ? "总览" : "Bento"
        case .segmentedDeck: return isChinese ? "分段" : "Deck"
        case .arcRings:      return isChinese ? "环表" : "Rings"
        }
    }

    nonisolated func fullTitle(isChinese: Bool) -> String {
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

    private nonisolated static func bool(_ key: String) -> Bool { defaults.bool(forKey: key) }
    private nonisolated static func set(_ key: String, _ value: Any) { defaults.set(value, forKey: key) }

    nonisolated static var notificationSound: NotificationSound {
        get { NotificationSound(rawValue: defaults.string(forKey: notificationSoundKey) ?? "") ?? .pop }
        set { set(notificationSoundKey, newValue.rawValue) }
    }

    nonisolated static var claudeDirectoryName: String {
        get {
            let v = defaults.string(forKey: claudeDirectoryNameKey) ?? ""
            return v.isEmpty ? ".claude" : v
        }
        set {
            set(claudeDirectoryNameKey, newValue.trimmingCharacters(in: .whitespaces))
            ClaudePaths.invalidateCache()
        }
    }

    nonisolated static var autoInstallHooks: Bool {
        get { bool(autoInstallHooksKey) }
        set { set(autoInstallHooksKey, newValue) }
    }

    nonisolated static var codexHooksEnabled: Bool {
        get { bool(codexHooksEnabledKey) }
        set { set(codexHooksEnabledKey, newValue) }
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

    nonisolated static func isHooksEnabled(for provider: SessionProvider) -> Bool { bool(hooksEnabledKey(for: provider)) }
    nonisolated static func setHooksEnabled(_ enabled: Bool, for provider: SessionProvider) { set(hooksEnabledKey(for: provider), enabled) }

    nonisolated static var webhookEnabled: Bool { get { bool(webhookEnabledKey) } set { set(webhookEnabledKey, newValue) } }
    nonisolated static var webhookURL: String {
        get { defaults.string(forKey: webhookURLKey) ?? "" }
        set { set(webhookURLKey, newValue.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
    nonisolated static var webhookPresetRaw: String {
        get { defaults.string(forKey: webhookPresetKey) ?? "generic" }
        set { set(webhookPresetKey, newValue) }
    }
    nonisolated static var webhookApprovalDelaySeconds: Int {
        get { let v = defaults.integer(forKey: webhookApprovalDelaySecondsKey); return v > 0 ? v : 30 }
        set { set(webhookApprovalDelaySecondsKey, max(5, newValue)) }
    }
    nonisolated static var webhookNotifyOnComplete: Bool { get { bool(webhookNotifyOnCompleteKey) } set { set(webhookNotifyOnCompleteKey, newValue) } }
    nonisolated static var webhookNotifyOnApprovalStall: Bool { get { bool(webhookNotifyOnApprovalStallKey) } set { set(webhookNotifyOnApprovalStallKey, newValue) } }
    nonisolated static var webhookNotifyOnActivityError: Bool { get { bool(webhookNotifyOnActivityErrorKey) } set { set(webhookNotifyOnActivityErrorKey, newValue) } }
    nonisolated static var dropShelfRetentionHours: Int {
        get { let v = defaults.integer(forKey: dropShelfRetentionHoursKey); return v > 0 ? v : 24 }
        set { set(dropShelfRetentionHoursKey, max(1, newValue)) }
    }
    nonisolated static var systemHUDEnabled: Bool { get { bool(systemHUDEnabledKey) } set { set(systemHUDEnabledKey, newValue) } }
    nonisolated static var healthAlertsEnabled: Bool { get { bool(healthAlertsEnabledKey) } set { set(healthAlertsEnabledKey, newValue) } }
    nonisolated static var claudeLiveQuotaSyncEnabled: Bool { get { bool(claudeLiveQuotaSyncEnabledKey) } set { set(claudeLiveQuotaSyncEnabledKey, newValue) } }
    nonisolated static var antigravityLiveQuotaSyncEnabled: Bool { get { bool(antigravityLiveQuotaSyncEnabledKey) } set { set(antigravityLiveQuotaSyncEnabledKey, newValue) } }
    nonisolated static var codexBarBridgeEnabled: Bool { get { bool(codexBarBridgeEnabledKey) } set { set(codexBarBridgeEnabledKey, newValue) } }
}
