//
//  NotchViewModel.swift
//  Lumora
//

import AppKit
import Combine
import SwiftUI

enum NotchStatus: Equatable {
    case closed
    case opened
}

enum NotchOpenReason {
    case keyboard, click, hover, notification, boot, unknown
}

enum NotchContentType: Equatable {
    case home
    case telemetry
    case usage
    case ports
    case shelf
    case focus
    case inspect(SessionState)

    var id: String {
        switch self {
        case .home: return "home"
        case .telemetry: return "telemetry"
        case .usage: return "usage"
        case .ports: return "ports"
        case .shelf: return "shelf"
        case .focus: return "focus"
        case .inspect(let session): return "inspect-\(session.sessionId)"
        }
    }
}

@MainActor
final class NotchViewModel: ObservableObject {
    @Published var status: NotchStatus = .closed
    @Published private(set) var isClosing = false
    @Published var openReason: NotchOpenReason = .unknown
    @Published var contentType: NotchContentType = .home
    @Published var isExternalFileDragActive = false

    @Published var homeSessionCount: Int = 0
    @Published var homeActivityCount: Int = 0
    @Published var homeShowsMusic: Bool = false
    @Published var showsHUDBanner: Bool = false
    @Published var isCompactRibbonStyle: Bool = false
    @Published var telemetryStyle: TelemetryDashboardStyle = .bentoPulse

    @Published var keyboardSelectedIndex: Int = -1
    @Published var keyboardActivateTrigger: UUID?
    @Published var keyboardApprovalTrigger: (approve: Bool, token: UUID)?

    var animatedTopCornerRadius: CGFloat { status == .opened ? 16 : 6 }
    var animatedBottomCornerRadius: CGFloat { status == .opened ? 28 : 14 }

    private(set) var previousActiveApp: NSRunningApplication?

    let geometry: NotchGeometry
    let hasPhysicalNotch: Bool
    let panelPresentation = PanelPresentation()

    var deviceNotchRect: CGRect { geometry.deviceNotchRect }
    var screenRect: CGRect { geometry.screenRect }
    var windowHeight: CGFloat { geometry.windowHeight }

    var closedByTapAt: Date?

    private var isHovering = false
    private var cancellables = Set<AnyCancellable>()
    private let events = EventMonitors.shared
    private var hoverTimer: DispatchWorkItem?
    private var hoverCloseTimer: DispatchWorkItem?
    private var bootCloseTimer: DispatchWorkItem?
    private var lastMouseLocation: CGPoint?
    private var closingID: UUID?

    var headerHeight: CGFloat { max(30, deviceNotchRect.height) }

    var openedSize: CGSize {
        let standardWidth = min(screenRect.width * 0.45, 540)
        let width: CGFloat
        let height: CGFloat

        switch contentType {
        case .inspect:
            width = min(screenRect.width * 0.46, 548)
            height = 390
        case .telemetry:
            width = standardWidth
            switch telemetryStyle {
            case .bentoPulse:    height = headerHeight + 190
            case .segmentedDeck: height = headerHeight + 160
            case .arcRings:      height = headerHeight + 136
            }
        case .usage:
            width = standardWidth
            height = headerHeight + 232
        case .ports, .shelf:
            width = standardWidth
            height = headerHeight + 216
        case .focus:
            width = standardWidth
            height = headerHeight + 193
        case .home:
            width = standardWidth
            if isCompactRibbonStyle && homeShowsMusic && homeActivityCount == 0 {
                height = headerHeight + 96
            } else {
                let musicH: CGFloat = homeShowsMusic ? 82 : 0
                let activityH: CGFloat = homeActivityCount > 0 ? min(CGFloat(homeActivityCount), 2.0) * 44 + 8 : 0
                let denseBarH: CGFloat = homeSessionCount >= 4 ? 26 : 0
                let sessionsH: CGFloat = homeSessionCount > 0
                    ? min(CGFloat(homeSessionCount), homeSessionCount >= 4 ? 3.8 : 3.0) * 36 - 2 + denseBarH
                    : (homeShowsMusic || homeActivityCount > 0 ? 22 : 34)
                height = headerHeight + 20 + musicH + activityH + sessionsH
            }
        }

        let hudExtra: CGFloat = showsHUDBanner ? 36 : 0
        let cappedHeight = min(max(height + hudExtra, 96), max(160, windowHeight - 24))
        return CGSize(width: width, height: cappedHeight)
    }

    var interactionSize: CGSize {
        if isClosing { return panelPresentation.size ?? openedSize }
        return status == .opened ? openedSize : geometry.closedPanelSize()
    }

    init(deviceNotchRect: CGRect, screenRect: CGRect, windowHeight: CGFloat, hasPhysicalNotch: Bool) {
        self.geometry = NotchGeometry(deviceNotchRect: deviceNotchRect, screenRect: screenRect, windowHeight: windowHeight)
        self.hasPhysicalNotch = hasPhysicalNotch
        setupEventHandlers()
    }

    func teardown() {
        cancelHoverTimers()
        bootCloseTimer?.cancel()
        bootCloseTimer = nil
        cancellables.removeAll()
    }

    // MARK: - Pointer Events

    private func setupEventHandlers() {
        events.mouseLocation
            .throttle(for: .milliseconds(45), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] in self?.handleMouseMove($0) }
            .store(in: &cancellables)

        events.mouseDown
            .sink { [weak self] in self?.handleMouseDown(at: $0) }
            .store(in: &cancellables)
    }

    private func handleMouseMove(_ location: CGPoint) {
        let previousLocation = lastMouseLocation
        lastMouseLocation = location
        guard NSApp.modalWindow == nil else {
            cancelHoverTimers()
            return
        }

        let currentSize = status == .opened ? openedSize : interactionSize
        if isClosing, let previousLocation,
           !geometry.isPointInOpenedPanel(previousLocation, size: currentSize),
           geometry.isPointInOpenedPanel(location, size: currentSize) {
            notchOpen(reason: .hover)
            return
        }

        let leftPressed = (NSEvent.pressedMouseButtons & 1) != 0
        if !leftPressed && isExternalFileDragActive {
            isExternalFileDragActive = false
        }

        // Only query NSPasteboard(name: .drag) XPC when left mouse is held AND cursor is near the notch or shelf.
        let inNotch = status != .opened && geometry.isPointInNotch(location)
        let isDraggingFiles: Bool
        if leftPressed && (inNotch || (status == .opened && contentType == .shelf)) {
            isDraggingFiles = Self.dragPasteboardHasFiles()
        } else {
            isDraggingFiles = false
        }

        if inNotch && isDraggingFiles {
            openShelfForDrag()
            return
        }

        let newHovering = status == .opened
            ? geometry.isPointInOpenedPanel(location, size: currentSize)
            : inNotch
        let wasHovering = status == .opened
            ? (previousLocation.map { geometry.isPointInOpenedPanel($0, size: currentSize) } ?? isHovering)
            : isHovering
        isHovering = newHovering
        guard newHovering != wasHovering else { return }

        cancelHoverTimers()

        if isHovering && status == .closed {
            let item = DispatchWorkItem { [weak self] in
                guard let self, self.isHovering, NSApp.modalWindow == nil, self.status != .opened else { return }
                self.notchOpen(reason: .hover)
            }
            hoverTimer = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.10, execute: item)
        } else if !isHovering && status == .opened {
            if isDraggingFiles && contentType == .shelf { return }
            scheduleHoverClose(exitSize: currentSize, exitPage: contentType.id)
        }
    }

    private func scheduleHoverClose(exitSize: CGSize, exitPage: String) {
        hoverCloseTimer?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.status == .opened, !self.isHovering, NSApp.modalWindow == nil else { return }
            let live = NSEvent.mouseLocation
            let liveSize = self.openedSize
            let inside = self.geometry.isPointInOpenedPanel(live, size: liveSize)
            if inside {
                self.lastMouseLocation = live
                self.isHovering = true
                return
            }
            if liveSize != exitSize || self.contentType.id != exitPage {
                self.lastMouseLocation = live
                self.scheduleHoverClose(exitSize: liveSize, exitPage: self.contentType.id)
                return
            }
            self.notchClose(restorePreviousApp: NSApp.isActive)
        }
        hoverCloseTimer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: item)
    }

    private func handleMouseDown(at location: CGPoint) {
        lastMouseLocation = location
        guard NSApp.modalWindow == nil else {
            cancelHoverTimers()
            return
        }
        if isClosing && geometry.isPointInOpenedPanel(location, size: interactionSize) {
            notchOpen(reason: .click)
            return
        }
        switch status {
        case .opened:
            let size = openedSize
            if geometry.isPointOutsidePanel(location, size: size) {
                notchClose()
            } else if geometry.notchScreenRect.contains(location) {
                notchClose()
                closedByTapAt = Date()
            }
        case .closed:
            if geometry.isPointInNotch(location) {
                notchOpen(reason: .click)
            }
        }
    }

    private func cancelHoverTimers() {
        hoverTimer?.cancel()
        hoverTimer = nil
        hoverCloseTimer?.cancel()
        hoverCloseTimer = nil
    }

    // MARK: - Open / Close / Navigation

    func notchOpen(reason: NotchOpenReason = .unknown) {
        cancelHoverTimers()
        guard status != .opened else { return }

        closingID = nil
        if isClosing { isClosing = false }
        openReason = reason
        keyboardActivateTrigger = nil
        if reason != .notification, previousActiveApp == nil {
            previousActiveApp = NSWorkspace.shared.frontmostApplication
        }
        if reason == .notification {
            contentType = .home
        }

        let location = NSEvent.mouseLocation
        lastMouseLocation = location
        isHovering = geometry.isPointInOpenedPanel(location, size: openedSize)

        withAnimation(.panelOpen) {
            status = .opened
        }
    }

    func notchClose(restorePreviousApp: Bool = false) {
        cancelHoverTimers()
        bootCloseTimer?.cancel()
        bootCloseTimer = nil
        guard status == .opened else { return }
        let id = UUID()
        closingID = id
        isClosing = true
        keyboardSelectedIndex = -1

        withAnimation(.panelClose, completionCriteria: .removed) {
            status = .closed
        } completion: { [weak self] in
            guard let self, self.closingID == id else { return }
            self.closingID = nil
            self.isClosing = false
            self.contentType = .home
        }

        let captured = previousActiveApp
        previousActiveApp = nil
        if restorePreviousApp, let app = captured {
            app.activate(options: [])
        }
    }

    func handleNotchTap() { notchOpen(reason: .click) }

    func inspect(_ session: SessionState) {
        withAnimation(.spring(duration: 0.30, bounce: 0.12)) {
            contentType = .inspect(session)
        }
    }

    private func toggleContent(_ target: NotchContentType) {
        withAnimation(.spring(duration: 0.32, bounce: 0.08)) {
            contentType = (contentType == target) ? .home : target
        }
    }

    func toggleTelemetry() { toggleContent(.telemetry) }
    func toggleUsage()     { toggleContent(.usage) }
    func togglePorts()     { toggleContent(.ports) }
    func toggleShelf()     { toggleContent(.shelf) }
    func toggleFocus()     { toggleContent(.focus) }

    func openShelfForDrag() {
        isExternalFileDragActive = true
        contentType = .shelf
        notchOpen(reason: .hover)
    }

    private static func dragPasteboardHasFiles() -> Bool {
        NSPasteboard(name: .drag).types?.contains(.fileURL) ?? false
    }

    func navigateHome() {
        keyboardActivateTrigger = nil
        withAnimation(.spring(duration: 0.28, bounce: 0.08)) {
            contentType = .home
        }
    }

    func openSettingsWindow(tab: SettingsTab? = nil) {
        notchClose()
        SettingsWindowController.shared.show(tab: tab)
    }

    func handleShortcutAction(_ action: ShortcutAction) {
        switch action {
        case .toggleNotch:
            if status == .opened { notchClose(restorePreviousApp: true) }
            else { notchOpen(reason: .keyboard) }
        case .closeNotch:
            if contentType != .home { navigateHome() }
            else { notchClose(restorePreviousApp: true) }
        case .selectPrevious:
            guard status == .opened, homeSessionCount > 0 else { return }
            keyboardSelectedIndex = keyboardSelectedIndex <= 0 ? homeSessionCount - 1 : keyboardSelectedIndex - 1
        case .selectNext:
            guard status == .opened, homeSessionCount > 0 else { return }
            keyboardSelectedIndex = (keyboardSelectedIndex < 0 || keyboardSelectedIndex >= homeSessionCount - 1) ? 0 : keyboardSelectedIndex + 1
        case .enterSession:
            guard status == .opened else { return }
            keyboardActivateTrigger = UUID()
        case .navigateBack:
            guard status == .opened else { return }
            navigateHome()
        case .approvePermission:
            guard status == .opened else { return }
            keyboardApprovalTrigger = (true, UUID())
        case .denyPermission:
            guard status == .opened else { return }
            keyboardApprovalTrigger = (false, UUID())
        case .openSettings:
            openSettingsWindow()
        }
    }

    func performBootAnimation() {
        guard status != .opened else { return }
        notchOpen(reason: .boot)
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.openReason == .boot else { return }
            self.notchClose()
        }
        bootCloseTimer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: item)
    }
}
