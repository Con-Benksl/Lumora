//
//  NotchWindow.swift
//  Lumora
//

import AppKit

class NotchPanel: NSPanel {
    override init(contentRect: NSRect, styleMask: NSWindow.StyleMask, backing: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        isOpaque = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        collectionBehavior = [.fullScreenAuxiliary, .stationary, .canJoinAllSpaces, .ignoresCycle]
        level = .mainMenu + 3
        allowsToolTipsWhenApplicationIsInactive = true
        ignoresMouseEvents = true
        isReleasedWhenClosed = true
        acceptsMouseMovedEvents = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp].contains(event.type),
           let contentView, contentView.hitTest(event.locationInWindow) == nil {
            let screenLocation = convertPoint(toScreen: event.locationInWindow)
            ignoresMouseEvents = true
            DispatchQueue.main.async { [weak self] in self?.repostMouseEvent(event, at: screenLocation) }
            return
        }
        super.sendEvent(event)
    }

    private func repostMouseEvent(_ event: NSEvent, at screenLocation: NSPoint) {
        // CGEvent coordinates use the primary display's (screens[0]) top-left origin across all monitors.
        guard let primary = NSScreen.screens.first ?? NSScreen.main else { return }
        let cgPoint = CGPoint(x: screenLocation.x, y: primary.frame.height - screenLocation.y)
        let mapping: [NSEvent.EventType: (CGEventType, CGMouseButton)] = [
            .leftMouseDown: (.leftMouseDown, .left), .leftMouseUp: (.leftMouseUp, .left),
            .rightMouseDown: (.rightMouseDown, .right), .rightMouseUp: (.rightMouseUp, .right),
        ]
        guard let (type, btn) = mapping[event.type],
              let cgEvent = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: cgPoint, mouseButton: btn) else { return }
        cgEvent.setIntegerValueField(.mouseEventClickState, value: Int64(event.clickCount))
        cgEvent.post(tap: .cghidEventTap)
    }
}
