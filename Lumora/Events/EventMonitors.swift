//
//  EventMonitors.swift
//  Lumora
//
//  Global pointer monitor + lightweight cursor heartbeat for 100% reliable notch hover.
//

import AppKit
import Combine

final class EventMonitors {
    static let shared = EventMonitors()

    let mouseLocation = CurrentValueSubject<CGPoint, Never>(.zero)
    let mouseDown = PassthroughSubject<NSEvent, Never>()

    private var mouseMoveMonitor: EventMonitor?
    private var mouseDownMonitor: EventMonitor?
    private var mouseDraggedMonitor: EventMonitor?
    private var pollTimer: Timer?
    private var lastPolledPoint: CGPoint = .zero

    private init() {
        setupMonitors()
    }

    private func setupMonitors() {
        mouseMoveMonitor = EventMonitor(mask: .mouseMoved) { [weak self] _ in
            self?.publishLocation(NSEvent.mouseLocation)
        }
        mouseMoveMonitor?.start()

        mouseDownMonitor = EventMonitor(mask: .leftMouseDown) { [weak self] event in
            self?.mouseDown.send(event)
        }
        mouseDownMonitor?.start()

        mouseDraggedMonitor = EventMonitor(mask: .leftMouseDragged) { [weak self] _ in
            self?.publishLocation(NSEvent.mouseLocation)
        }
        mouseDraggedMonitor?.start()

        // Lightweight cursor heartbeat ensures top-edge hover works even across
        // menu bar / fullscreen spaces or without Accessibility permission.
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.publishLocation(NSEvent.mouseLocation)
            }
        }
        timer.tolerance = 0.02
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func publishLocation(_ point: CGPoint) {
        if abs(point.x - lastPolledPoint.x) > 0.5 || abs(point.y - lastPolledPoint.y) > 0.5 {
            lastPolledPoint = point
            mouseLocation.send(point)
        }
    }

    deinit {
        pollTimer?.invalidate()
        mouseMoveMonitor?.stop()
        mouseDownMonitor?.stop()
        mouseDraggedMonitor?.stop()
    }
}
