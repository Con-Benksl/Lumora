//
//  ScreenObserver.swift
//  Lumora
//

import AppKit

@MainActor
final class ScreenObserver {
    private var observer: Any?
    private let onScreenChange: () -> Void
    private var pendingWork: DispatchWorkItem?
    private let debounceInterval: TimeInterval = 0.5

    init(onScreenChange: @escaping () -> Void) {
        self.onScreenChange = onScreenChange
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleScreenChange() }
        }
    }

    isolated deinit { stopObserving() }

    private func scheduleScreenChange() {
        pendingWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.onScreenChange() }
        pendingWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + debounceInterval, execute: work)
    }

    func stopObserving() {
        pendingWork?.cancel()
        pendingWork = nil
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
    }
}
