//
//  ShortcutBindings.swift
//  Lumora
//

import AppKit
import Carbon
import Combine
import Foundation

struct ModifierFlagsWrapper: Codable, Equatable, Hashable { var rawValue: UInt }

struct KeyCombination: Codable, Hashable {
    var keyCode: UInt16
    var flags: ModifierFlagsWrapper

    static let relevantModifierMask: UInt =
        NSEvent.ModifierFlags.command.rawValue | NSEvent.ModifierFlags.option.rawValue
        | NSEvent.ModifierFlags.control.rawValue | NSEvent.ModifierFlags.shift.rawValue

    var hasModifiers: Bool { (flags.rawValue & Self.relevantModifierMask) != 0 }

    static func == (lhs: KeyCombination, rhs: KeyCombination) -> Bool {
        lhs.keyCode == rhs.keyCode && (lhs.flags.rawValue & relevantModifierMask) == (rhs.flags.rawValue & relevantModifierMask)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(keyCode); hasher.combine(flags.rawValue & Self.relevantModifierMask)
    }

    var displayString: String {
        let f = flags.rawValue
        var s = ""
        if f & NSEvent.ModifierFlags.control.rawValue != 0 { s += "⌃" }
        if f & NSEvent.ModifierFlags.option.rawValue != 0  { s += "⌥" }
        if f & NSEvent.ModifierFlags.shift.rawValue != 0   { s += "⇧" }
        if f & NSEvent.ModifierFlags.command.rawValue != 0 { s += "⌘" }
        return s + (keyCodeToCharacter(keyCode) ?? Self.symbolMap[keyCode] ?? "Key\(keyCode)")
    }

    var carbonModifiers: UInt32 {
        var r: UInt32 = 0
        let f = flags.rawValue
        if f & NSEvent.ModifierFlags.command.rawValue != 0 { r |= UInt32(cmdKey) }
        if f & NSEvent.ModifierFlags.option.rawValue != 0  { r |= UInt32(optionKey) }
        if f & NSEvent.ModifierFlags.control.rawValue != 0 { r |= UInt32(controlKey) }
        if f & NSEvent.ModifierFlags.shift.rawValue != 0   { r |= UInt32(shiftKey) }
        return r
    }

    static func from(event: NSEvent) -> KeyCombination {
        KeyCombination(keyCode: event.keyCode, flags: ModifierFlagsWrapper(rawValue: event.modifierFlags.rawValue & relevantModifierMask))
    }

    private static let symbolMap: [UInt16: String] = [
        53: "Esc", 36: "⏎", 49: "Space", 51: "⌫", 117: "⌦",
        123: "←", 124: "→", 125: "↓", 126: "↑", 116: "PgUp", 121: "PgDn", 115: "Home", 119: "End",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"
    ]
}

enum ShortcutAction: String, CaseIterable, Codable {
    case toggleNotch, closeNotch, selectPrevious, selectNext, enterSession, navigateBack, approvePermission, denyPermission, openSettings

    var displayName: String { localizedName(isChinese: false) }

    func localizedName(isChinese: Bool) -> String {
        switch self {
        case .toggleNotch:       return isChinese ? "展开 / 收起灵动岛" : "Toggle Dynamic Island"
        case .closeNotch:        return isChinese ? "收起灵动岛" : "Close Notch"
        case .selectPrevious:    return isChinese ? "选择上一项" : "Select Previous"
        case .selectNext:        return isChinese ? "选择下一项" : "Select Next"
        case .enterSession:      return isChinese ? "打开当前会话" : "Open Session"
        case .navigateBack:      return isChinese ? "返回首页" : "Go Back"
        case .approvePermission: return isChinese ? "允许当前审批" : "Approve Permission"
        case .denyPermission:    return isChinese ? "拒绝当前审批" : "Deny Permission"
        case .openSettings:      return isChinese ? "打开设置" : "Open Settings"
        }
    }

    var sfSymbolName: String {
        switch self {
        case .toggleNotch:       return "rectangle.and.pencil.and.ellipsis"
        case .closeNotch:        return "xmark.circle"
        case .selectPrevious:    return "chevron.up"
        case .selectNext:        return "chevron.down"
        case .enterSession:      return "arrow.forward"
        case .navigateBack:      return "arrow.uturn.left"
        case .approvePermission: return "checkmark.shield"
        case .denyPermission:    return "xmark.shield"
        case .openSettings:      return "gearshape"
        }
    }

    var defaultCombinations: [KeyCombination] {
        let cmd = NSEvent.ModifierFlags.command.rawValue
        let ctrl = NSEvent.ModifierFlags.control.rawValue
        func k(_ c: UInt16, _ m: UInt = 0) -> KeyCombination { KeyCombination(keyCode: c, flags: ModifierFlagsWrapper(rawValue: m)) }
        switch self {
        case .toggleNotch:       return [k(37, cmd | ctrl)]
        case .closeNotch:        return [k(53)]
        case .selectPrevious:    return [k(35, ctrl), k(126), k(40)]
        case .selectNext:        return [k(45, ctrl), k(125), k(38)]
        case .enterSession:      return [k(36)]
        case .navigateBack:      return [k(4, ctrl)]
        case .approvePermission: return [k(36, cmd)]
        case .denyPermission:    return [k(53, cmd)]
        case .openSettings:      return [k(43, cmd)]
        }
    }
}

struct ShortcutBindings: Codable { var action: ShortcutAction; var combinations: [KeyCombination] }

@MainActor
final class ShortcutStore: ObservableObject {
    static let shared = ShortcutStore()
    @Published var bindings: [ShortcutAction: [KeyCombination]] = [:] {
        didSet { rebuildLookup() }
    }

    /// Precomputed O(1) lookup table for local keyDown dispatch.
    private(set) var comboToAction: [KeyCombination: ShortcutAction] = [:]

    private init() {
        load()
        rebuildLookup()
    }

    func load() {
        guard let data = UserDefaults.standard.data(forKey: AppSettings.shortcutsKey),
              let decoded = try? JSONDecoder().decode([ShortcutBindings].self, from: data) else {
            bindings = [:]
            return
        }
        bindings = Dictionary(uniqueKeysWithValues: decoded.map { ($0.action, $0.combinations) })
    }

    func save() {
        let items = bindings.map { ShortcutBindings(action: $0.key, combinations: $0.value) }
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: AppSettings.shortcutsKey)
        }
    }

    func combinations(for action: ShortcutAction) -> [KeyCombination] { bindings[action] ?? action.defaultCombinations }
    func resetToDefaults() { bindings = [:]; save() }

    private func rebuildLookup() {
        var map: [KeyCombination: ShortcutAction] = [:]
        map.reserveCapacity(16)
        for action in ShortcutAction.allCases {
            for combo in combinations(for: action) where map[combo] == nil {
                map[combo] = action
            }
        }
        comboToAction = map
    }
}

private let printableKeyMap: [UInt16: String] = [
    0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B",
    12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4",
    22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O",
    32: "U", 33: "[", 34: "I", 35: "P", 37: "L", 38: "J", 39: "\"", 40: "K", 41: ";", 42: "\\",
    43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 48: "Tab", 50: "`"
]

func keyCodeToCharacter(_ keyCode: UInt16) -> String? { printableKeyMap[keyCode] }
