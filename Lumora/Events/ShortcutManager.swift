//
//  ShortcutManager.swift
//  Lumora
//

import AppKit
import Carbon
import Combine

@MainActor
final class ShortcutManager {
    static let shared = ShortcutManager()

    private var hotKeyRefs: [EventHotKeyRef] = []
    private var hotKeyIDCounter: UInt32 = 0
    private var localMonitor: Any?
    private var cancellables = Set<AnyCancellable>()

    var isRecording = false
    var contentTypeProvider: (() -> NotchContentType)?

    private init() {
        installCarbonEventHandler()
        ShortcutStore.shared.$bindings
            .sink { [weak self] newBindings in
                let combo = (newBindings[.toggleNotch] ?? ShortcutAction.toggleNotch.defaultCombinations).first
                self?.registerGlobalHotkey(combo: combo)
            }
            .store(in: &cancellables)
    }

    private var toggleNotchCombo: KeyCombination? {
        ShortcutStore.shared.combinations(for: .toggleNotch).first
    }

    private func installCarbonEventHandler() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: OSType(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetEventDispatcherTarget(),
            { (_, event, _) -> OSStatus in
                guard let event else { return noErr }
                var hotKeyID = EventHotKeyID()
                GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                if hotKeyID.signature == 0x4E4F4F4B {
                    Task { @MainActor in
                        NotificationCenter.default.post(name: .globalToggleNotch, object: nil)
                    }
                }
                return noErr
            },
            1, &eventType, nil, nil
        )
    }

    func registerGlobalHotkey(combo: KeyCombination? = nil) {
        for ref in hotKeyRefs { UnregisterEventHotKey(ref) }
        hotKeyRefs.removeAll()
        guard let combo = combo ?? toggleNotchCombo else { return }

        hotKeyIDCounter += 1
        let hotKeyID = EventHotKeyID(signature: 0x4E4F4F4B, id: hotKeyIDCounter)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(combo.keyCode), combo.carbonModifiers, hotKeyID,
            GetEventDispatcherTarget(), 0, &ref
        )
        if status == noErr, let ref { hotKeyRefs.append(ref) }
    }

    func startLocalMonitor() {
        stopLocalMonitor()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if self.isRecording {
                NotificationCenter.default.post(name: .shortcutKeyDown, object: event)
                return nil
            }
            guard NSApp.modalWindow == nil, NSApp.keyWindow is NotchPanel else { return event }

            let combo = KeyCombination.from(event: event)
            let hasModifiers = (combo.flags.rawValue & KeyCombination.relevantModifierMask) != 0
            if combo.keyCode == 53 && !hasModifiers {
                NotificationCenter.default.post(name: .shortcutAction, object: ShortcutAction.closeNotch)
                return nil
            }

            for action in ShortcutAction.allCases {
                let combos = ShortcutStore.shared.combinations(for: action)
                guard combos.contains(combo) else { continue }
                if action == .toggleNotch, combo == combos.first { continue }
                NotificationCenter.default.post(name: .shortcutAction, object: action)
                return nil
            }
            return event
        }
    }

    func stopLocalMonitor() {
        if let monitor = localMonitor {
            NSEvent.removeMonitor(monitor)
            localMonitor = nil
        }
    }
}

extension Notification.Name {
    static let globalToggleNotch = Notification.Name("com.conbenksl.lumora.globalToggleNotch")
    static let shortcutAction = Notification.Name("com.conbenksl.lumora.shortcutAction")
    static let shortcutKeyDown = Notification.Name("com.conbenksl.lumora.shortcutKeyDown")
}
