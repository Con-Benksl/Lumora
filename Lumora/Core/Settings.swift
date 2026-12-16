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
    case liquidGlass
    case adaptiveArtwork
    case pureBlack

    nonisolated var id: String { rawValue }

    nonisolated static var availableCases: [NotchAppearanceStyle] {
        if #available(macOS 26.0, *) { return allCases }
        return allCases.filter { $0 != .liquidGlass }
    }

    nonisolated var resolvedForCurrentSystem: NotchAppearanceStyle {
        if self == .liquidGlass {
            if #available(macOS 26.0, *) { return self }
            return .adaptiveArtwork
        }
        return self
    }

    nonisolated var displayName: String {
        switch self {
        case .liquidGlass: return "Obsidian Glass"
        case .adaptiveArtwork: return "Ambient Art"
        case .pureBlack: return "Pure OLED"
        }
    }

    nonisolated var subtitle: String {
        switch self {
        case .liquidGlass: return "Translucent obsidian with macOS Liquid Glass depth"
        case .adaptiveArtwork: return "Atmospheric tint extracted from album artwork"
        case .pureBlack: return "Seamless matte hardware fusion with hairline rim"
        }
    }
}

enum AppSettings {
    private nonisolated(unsafe) static let defaults = UserDefaults.standard

    nonisolated static let notchAppearanceStyleKey = "notchAppearanceStyle"
    nonisolated static let musicEdgeGlowEnabledKey = "musicEdgeGlowEnabled"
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
    nonisolated static let debugLogEnabledKey = "debugLogEnabled"

    nonisolated static func registerDefaults() {
        let defaultStyle: NotchAppearanceStyle = {
            if #available(macOS 26.0, *) { return .liquidGlass }
            return .adaptiveArtwork
        }()
        defaults.register(defaults: [
            notchAppearanceStyleKey: defaultStyle.rawValue,
            musicEdgeGlowEnabledKey: true,
            vibeGlowEnabledKey: true,
            performanceMonitorEnabledKey: true,
            autoInstallHooksKey: true,
            claudeHooksEnabledKey: true,
            codexHooksEnabledKey: true,
            opencodeHooksEnabledKey: false,
            cursorHooksEnabledKey: true,
            debugLogEnabledKey: false,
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
        get {
            (NotchAppearanceStyle(rawValue: defaults.string(forKey: notchAppearanceStyleKey) ?? "") ?? .liquidGlass)
                .resolvedForCurrentSystem
        }
        set { defaults.set(newValue.resolvedForCurrentSystem.rawValue, forKey: notchAppearanceStyleKey) }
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

    nonisolated static var debugLogEnabled: Bool {
        get { defaults.bool(forKey: debugLogEnabledKey) }
        set { defaults.set(newValue, forKey: debugLogEnabledKey) }
    }
}
