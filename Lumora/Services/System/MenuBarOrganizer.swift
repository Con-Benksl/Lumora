//
//  MenuBarOrganizer.swift
//  Lumora
//

import AppKit
import ApplicationServices
import Combine
import Foundation

@MainActor
final class MenuBarOrganizer: ObservableObject {
    static let shared = MenuBarOrganizer()
    private static let enabledKey = "menuBarOrganizerEnabled"

    @Published private(set) var isEnabled = false
    @Published private(set) var isExpanded = false
    /// True when a left app menu or right status icon overlaps Lumora's closed wings.
    /// Lumora smoothly tucks its closed wings back to the physical notch width instead of hiding.
    @Published private(set) var isYieldingToSystem = false
    @Published private(set) var needsAccessibility = false
    @Published private(set) var trackedItemCount = 0

    var usesSystemMenuBar: Bool { true }

    private let systemMonitor = SystemMenuBarMonitor()
    private var avoidanceState = MenuBarAvoidanceState()
    private var systemItemFrames: [CGRect]?
    private var protectedMenuBarRect: CGRect?
    private var hasStarted = false

    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        guard UserDefaults.standard.bool(forKey: Self.enabledKey) else { return }
        isEnabled = true
        requestAccessibilityIfNeeded()
        startSystemMonitor()
    }

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        if enabled {
            startSystemMonitor()
        } else {
            stopSystemMonitor()
        }
    }

    func protectMenuBarRect(_ rect: CGRect) {
        guard protectedMenuBarRect != rect else { return }
        protectedMenuBarRect = rect
        updateSystemAvoidance()
    }

    private func startSystemMonitor() {
        avoidanceState.begin()
        isYieldingToSystem = avoidanceState.isYielding
        systemMonitor.start { [weak self] frames, trusted in
            guard let self, self.isEnabled else { return }
            self.systemItemFrames = frames
            self.trackedItemCount = frames?.count ?? 0
            self.needsAccessibility = !trusted
            self.updateSystemAvoidance()
        }
    }

    private func stopSystemMonitor() {
        systemMonitor.stop()
        systemItemFrames = nil
        needsAccessibility = false
        avoidanceState.stop()
        isYieldingToSystem = false
    }

    private func updateSystemAvoidance() {
        guard isEnabled else { return }
        isYieldingToSystem = avoidanceState.update(items: systemItemFrames, protectedRect: protectedMenuBarRect)
    }

    func requestAccessibilityIfNeeded() {
        if !AXIsProcessTrusted() {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        }
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func stop() {
        stopSystemMonitor()
        isEnabled = false
        hasStarted = false
    }
}
