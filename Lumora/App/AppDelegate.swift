//
//  AppDelegate.swift
//  Lumora
//

import AppKit
import SwiftUI
import os.log

class AppDelegate: NSObject, NSApplicationDelegate {
    private var windowManager: WindowManager?
    private var screenObserver: ScreenObserver?

    static var shared: AppDelegate?

    var windowController: NotchWindowController? {
        windowManager?.windowController
    }

    override init() {
        super.init()
        AppDelegate.shared = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !ensureSingleInstance() {
            NSApplication.shared.terminate(nil)
            return
        }

        AppSettings.registerDefaults()

        if AppSettings.debugLogEnabled {
            DebugLog.shared.enable()
        }

        if AppSettings.autoInstallHooks {
            if AppSettings.claudeHooksEnabled { HookInstaller.installIfNeeded() }
            if AppSettings.codexHooksEnabled { CodexHookInstaller.installIfNeeded() }
            if AppSettings.opencodeHooksEnabled { OpencodeHookInstaller.installIfNeeded() }
            if AppSettings.cursorHooksEnabled { CursorHookInstaller.installIfNeeded() }
            ExtendedAgentHookInstaller.installEnabledIfNeeded()
        }

        NSApplication.shared.setActivationPolicy(.accessory)

        windowManager = WindowManager()
        _ = windowManager?.setupNotchWindow()
        MenuBarOrganizer.shared.start()

        screenObserver = ScreenObserver { [weak self] in
            self?.handleScreenChange()
        }
    }

    @MainActor
    private func handleScreenChange() {
        _ = windowManager?.setupNotchWindow()
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard windowManager != nil else { return }
        MenuBarOrganizer.shared.stop()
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
