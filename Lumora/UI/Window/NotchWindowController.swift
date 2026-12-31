//
//  NotchWindowController.swift
//  Lumora
//

import AppKit
import Combine
import SwiftUI

class NotchWindowController: NSWindowController {
    let viewModel: NotchViewModel
    private var cancellables = Set<AnyCancellable>()
    private var observers: [NSObjectProtocol] = []
    private var bootWorkItem: DispatchWorkItem?

    init(screen: NSScreen, animateOnLaunch: Bool = true) {
        let screenFrame = screen.frame
        let notchSize = screen.notchSize
        let windowHeight: CGFloat = 750
        let windowFrame = NSRect(
            x: screenFrame.origin.x,
            y: screenFrame.maxY - windowHeight,
            width: screenFrame.width,
            height: windowHeight
        )
        let deviceNotchRect = CGRect(
            x: (screenFrame.width - notchSize.width) / 2,
            y: 0,
            width: notchSize.width,
            height: notchSize.height
        )

        self.viewModel = NotchViewModel(
            deviceNotchRect: deviceNotchRect,
            screenRect: screenFrame,
            windowHeight: windowHeight,
            hasPhysicalNotch: screen.hasPhysicalNotch
        )

        let notchWindow = NotchPanel(
            contentRect: windowFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        super.init(window: notchWindow)

        notchWindow.contentViewController = NotchViewController(viewModel: viewModel)
        notchWindow.setFrame(windowFrame, display: true)
        notchWindow.ignoresMouseEvents = true

        viewModel.$status.combineLatest(viewModel.$isClosing)
            .sink { [weak notchWindow] status, isClosing in
                notchWindow?.ignoresMouseEvents = (status != .opened && !isClosing)
                notchWindow?.alphaValue = 1
            }
            .store(in: &cancellables)

        viewModel.$status
            .sink { [weak notchWindow, weak viewModel] status in
                switch status {
                case .opened:
                    if let reason = viewModel?.openReason, reason == .click || reason == .keyboard {
                        NSApp.activate(ignoringOtherApps: false)
                        notchWindow?.makeKey()
                    }
                case .closed:
                    notchWindow?.resignKey()
                }
            }
            .store(in: &cancellables)

        ShortcutManager.shared.startLocalMonitor()

        observers.append(NotificationCenter.default.addObserver(
            forName: .globalToggleNotch, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.viewModel.handleShortcutAction(.toggleNotch) }
        })

        observers.append(NotificationCenter.default.addObserver(
            forName: .shortcutAction, object: nil, queue: .main
        ) { [weak self] notification in
            guard let action = notification.object as? ShortcutAction else { return }
            MainActor.assumeIsolated { self?.viewModel.handleShortcutAction(action) }
        })

        if animateOnLaunch {
            let item = DispatchWorkItem { [weak self] in
                self?.viewModel.performBootAnimation()
            }
            bootWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: item)
        }
    }

    func teardown() {
        bootWorkItem?.cancel()
        bootWorkItem = nil
        cancellables.removeAll()
        for token in observers { NotificationCenter.default.removeObserver(token) }
        observers.removeAll()
        viewModel.teardown()
        window?.orderOut(nil)
        window?.close()
    }

    isolated deinit {
        bootWorkItem?.cancel()
        for token in observers { NotificationCenter.default.removeObserver(token) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
