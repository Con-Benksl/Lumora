//
//  AppDelegate.swift
//  Lumora
//

import AppKit
import SwiftUI

class AppDelegate: NSObject, NSApplicationDelegate {
    private var windowManager: WindowManager?
    private var screenObserver: ScreenObserver?
    private var screenSelectionObserver: NSObjectProtocol?

    static var shared: AppDelegate?
    var windowController: NotchWindowController? { windowManager?.windowController }

    private static var isRunningUnitTests: Bool {
        Foundation.ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    override init() {
        super.init()
        AppDelegate.shared = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !Self.isRunningUnitTests else { return }
        guard ensureSingleInstance() else {
            NSApplication.shared.terminate(nil)
            return
        }

        AppSettings.registerDefaults()
        if AppSettings.autoInstallHooks {
            AgentHookManager.installEnabledIfNeeded()
        }

        NSApplication.shared.setActivationPolicy(.accessory)
        windowManager = WindowManager()
        _ = windowManager?.setupNotchWindow()

        screenObserver = ScreenObserver { [weak self] in self?.handleScreenChange() }
        screenSelectionObserver = NotificationCenter.default.addObserver(
            forName: .lumoraScreenSelectionDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleScreenChange() }
        }
    }

    @MainActor
    private func handleScreenChange() {
        _ = windowManager?.setupNotchWindow()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let token = screenSelectionObserver { NotificationCenter.default.removeObserver(token) }
        screenSelectionObserver = nil
        screenObserver = nil
    }

    private func ensureSingleInstance() -> Bool {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.conbenksl.lumora"
        let running = NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == bundleID }
        if running.count > 1 {
            running.first(where: { $0.processIdentifier != getpid() })?.activate()
            return false
        }
        return true
    }
}
