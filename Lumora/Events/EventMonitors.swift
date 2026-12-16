//
//  EventMonitors.swift
//  Lumora
//
//  Event-driven global pointer monitor + coalesced fallback heartbeat.
//

import AppKit
import Combine

@MainActor
final class EventMonitors {
    static let shared = EventMonitors()

    let mouseLocation = CurrentValueSubject<CGPoint, Never>(.zero)
    let mouseDown = PassthroughSubject<NSEvent, Never>()

    private var monitors: [EventMonitor] = []
    private var pollTimer: Timer?
    private var lastPoint: CGPoint = .zero

    private init() {
        let move = EventMonitor(mask: .mouseMoved) { [weak self] _ in self?.publish(NSEvent.mouseLocation) }
        let down = EventMonitor(mask: .leftMouseDown) { [weak self] event in self?.mouseDown.send(event) }
        let drag = EventMonitor(mask: .leftMouseDragged) { [weak self] _ in self?.publish(NSEvent.mouseLocation) }
        monitors = [move, down, drag]
        monitors.forEach { $0.start() }

        // Coalesced low-power fallback ensures top-edge hover works over fullscreen/menu bar
        let timer = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.publish(NSEvent.mouseLocation) }
        }
        timer.tolerance = 0.04
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func publish(_ point: CGPoint) {
        guard abs(point.x - lastPoint.x) > 0.5 || abs(point.y - lastPoint.y) > 0.5 else { return }
        lastPoint = point
        mouseLocation.send(point)
    }

    isolated deinit {
        pollTimer?.invalidate()
        monitors.forEach { $0.stop() }
    }
}
