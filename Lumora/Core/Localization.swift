//
//  Localization.swift
//  Lumora
//
//  Instant live Chinese / English localization with cached system auto-detection.
//

import Combine
import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case system = "system"
    case zh = "zh"
    case en = "en"

    private nonisolated static let systemPrefersChinese: Bool = {
        Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") ?? false
    }()

    nonisolated var id: String { rawValue }

    nonisolated var isChinese: Bool {
        switch self {
        case .zh:     return true
        case .en:     return false
        case .system: return Self.systemPrefersChinese
        }
    }

    nonisolated func displayName(in current: AppLanguage) -> String {
        switch self {
        case .system: return current.isChinese ? "跟随系统" : "System"
        case .zh:     return "简体中文"
        case .en:     return "English"
        }
    }
}

@MainActor
final class LocalizationManager: ObservableObject {
    static let shared = LocalizationManager()

    @Published var language: AppLanguage {
        didSet {
            guard language != oldValue else { return }
            isChinese = language.isChinese
            UserDefaults.standard.set(language.rawValue, forKey: AppSettings.appLanguageKey)
        }
    }

    private(set) var isChinese: Bool

    private init() {
        let raw = UserDefaults.standard.string(forKey: AppSettings.appLanguageKey) ?? AppLanguage.system.rawValue
        let resolved = AppLanguage(rawValue: raw) ?? .system
        self.language = resolved
        self.isChinese = resolved.isChinese
    }

    func t(_ zh: String, _ en: String) -> String { isChinese ? zh : en }

    func toggleQuickLanguage() { language = isChinese ? .en : .zh }
}
