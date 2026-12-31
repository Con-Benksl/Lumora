//
//  WindowManager.swift
//  Lumora
//

import AppKit
import os.log

private let logger = Logger(subsystem: "com.conbenksl.lumora", category: "Window")

@MainActor
final class WindowManager {
    private struct ScreenSignature: Equatable {
        let frame: NSRect
        let visibleFrame: NSRect
        let safeTop: CGFloat
    }

    private(set) var windowController: NotchWindowController?
    private var isInitialLaunch = true
    private var currentSignature: ScreenSignature?

    func setupNotchWindow() -> NotchWindowController? {
        let screenSelector = ScreenSelector.shared
        screenSelector.refreshScreens()

        guard let screen = screenSelector.selectedScreen else {
            logger.warning("No screen found")
            return nil
        }

        let signature = ScreenSignature(
            frame: screen.frame,
            visibleFrame: screen.visibleFrame,
            safeTop: screen.safeAreaInsets.top
        )
        if let existingController = windowController, currentSignature == signature {
            return existingController
        }

        let shouldAnimate = isInitialLaunch
        isInitialLaunch = false

        windowController?.teardown()
        windowController = nil

        currentSignature = signature
        windowController = NotchWindowController(screen: screen, animateOnLaunch: shouldAnimate)
        windowController?.showWindow(nil)

        return windowController
    }

    func teardown() {
        windowController?.teardown()
        windowController = nil
        currentSignature = nil
    }
}
