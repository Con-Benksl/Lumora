//
//  EventMonitors.swift
//  Lumora
//
//  Single merged event-driven pointer monitor (zero idle polling timers).
//

import AppKit
import Combine

@MainActor
final class EventMonitors {
    static let shared = EventMonitors()

    let mouseLocation = CurrentValueSubject<CGPoint, Never>(.zero)
    let mouseDown = PassthroughSubject<CGPoint, Never>()

    private var pointerMonitor: EventMonitor?
    private var lastPoint: CGPoint = .zero

    private init() {
        let monitor = EventMonitor(mask: [.mouseMoved, .leftMouseDragged, .leftMouseDown]) { [weak self] event in
            guard let self else { return }
            let loc = NSEvent.mouseLocation
            if event.type == .leftMouseDown {
                self.lastPoint = loc
                self.mouseDown.send(loc)
            } else {
                self.publish(loc)
            }
        }
        monitor.start()
        pointerMonitor = monitor
    }

    private func publish(_ point: CGPoint) {
        guard abs(point.x - lastPoint.x) > 0.5 || abs(point.y - lastPoint.y) > 0.5 else { return }
        lastPoint = point
        mouseLocation.send(point)
    }

    func stop() {
        pointerMonitor?.stop()
        pointerMonitor = nil
    }

    isolated deinit { stop() }
}
