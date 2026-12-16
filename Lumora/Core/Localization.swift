//
//  Localization.swift
//  Lumora
//
//  Instant live Chinese / English localization with System auto-detection.
//

import Combine
import Foundation
import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable {
    case system = "system"
    case zh = "zh"
    case en = "en"

    var id: String { rawValue }

    var isChinese: Bool {
        switch self {
        case .zh: return true
        case .en: return false
        case .system:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
            return preferred.hasPrefix("zh")
        }
    }

    func displayName(in current: AppLanguage) -> String {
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
            UserDefaults.standard.set(language.rawValue, forKey: AppSettings.appLanguageKey)
        }
    }

    var isChinese: Bool { language.isChinese }

    private init() {
        let raw = UserDefaults.standard.string(forKey: AppSettings.appLanguageKey) ?? AppLanguage.system.rawValue
        self.language = AppLanguage(rawValue: raw) ?? .system
    }

    func t(_ zh: String, _ en: String) -> String {
        isChinese ? zh : en
    }

    func toggleQuickLanguage() {
        language = isChinese ? .en : .zh
    }
}
