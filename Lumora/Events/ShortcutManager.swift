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

    private static let hotKeySignature: OSType = 0x4C4D5241 // 'LMRA'

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRef: EventHotKeyRef?
    private var registeredCombo: KeyCombination?
    private var hotKeyIDCounter: UInt32 = 0
    private var localMonitor: Any?
    private var cancellables = Set<AnyCancellable>()

    var isRecording = false

    private init() {
        installCarbonEventHandler()
        ShortcutStore.shared.$bindings
            .map { ($0[.toggleNotch] ?? ShortcutAction.toggleNotch.defaultCombinations).first }
            .removeDuplicates()
            .sink { [weak self] combo in
                self?.registerGlobalHotkey(combo: combo)
            }
            .store(in: &cancellables)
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
                if hotKeyID.signature == 0x4C4D5241 {
                    Task { @MainActor in
                        NotificationCenter.default.post(name: .globalToggleNotch, object: nil)
                    }
                }
                return noErr
            },
            1, &eventType, nil, &eventHandlerRef
        )
    }

    func registerGlobalHotkey(combo: KeyCombination? = nil) {
        let target = combo ?? ShortcutStore.shared.combinations(for: .toggleNotch).first
        if target == registeredCombo, hotKeyRef != nil { return }

        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        registeredCombo = nil

        // Never hijack a bare unmodified key globally across macOS
        guard let target, target.hasModifiers else { return }

        hotKeyIDCounter &+= 1
        let hotKeyID = EventHotKeyID(signature: Self.hotKeySignature, id: hotKeyIDCounter)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(target.keyCode), target.carbonModifiers, hotKeyID,
            GetEventDispatcherTarget(), 0, &ref
        )
        if status == noErr, let ref {
            hotKeyRef = ref
            registeredCombo = target
        }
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
            if let action = ShortcutStore.shared.comboToAction[combo] {
                if action == .toggleNotch, self.hotKeyRef != nil, combo == self.registeredCombo {
                    return event
                }
                NotificationCenter.default.post(name: .shortcutAction, object: action)
                return nil
            }
            if combo.keyCode == 53 && !combo.hasModifiers {
                NotificationCenter.default.post(name: .shortcutAction, object: ShortcutAction.closeNotch)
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

    func shutdown() {
        isRecording = false
        stopLocalMonitor()
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        registeredCombo = nil
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
        cancellables.removeAll()
    }
}

extension Notification.Name {
    static let globalToggleNotch = Notification.Name("com.conbenksl.lumora.globalToggleNotch")
    static let shortcutAction = Notification.Name("com.conbenksl.lumora.shortcutAction")
    static let shortcutKeyDown = Notification.Name("com.conbenksl.lumora.shortcutKeyDown")
}
