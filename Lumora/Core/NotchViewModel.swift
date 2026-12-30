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
    case popping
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
    @Published var isHovering = false
    @Published var isExternalFileDragActive = false

    @Published var homeSessionCount: Int = 0
    @Published var homeActivityCount: Int = 0
    @Published var homeShowsMusic: Bool = false
    @Published var homeShowsTelemetry: Bool = true
    @Published var showsHUDBanner: Bool = false
    @Published var isCompactRibbonStyle: Bool = false
    @Published var telemetryStyle: TelemetryDashboardStyle = .bentoPulse

    @Published var animatedTopCornerRadius: CGFloat = 6
    @Published var animatedBottomCornerRadius: CGFloat = 14
    @Published var closedNotchExpansionWidth: CGFloat = 0
    @Published var desiredClosedExpansionWidth: CGFloat = 0

    @Published var keyboardSelectedIndex: Int = -1
    @Published var keyboardActivateTrigger: UUID?
    @Published var keyboardApprovalTrigger: (approve: Bool, token: UUID)?

    private(set) var previousActiveApp: NSRunningApplication?

    let geometry: NotchGeometry
    let hasPhysicalNotch: Bool
    let panelPresentation = PanelPresentation()

    var deviceNotchRect: CGRect { geometry.deviceNotchRect }
    var screenRect: CGRect { geometry.screenRect }
    var windowHeight: CGFloat { geometry.windowHeight }

    var closedByTapAt: Date?
    var suppressMouseDownClose = false

    private var cancellables = Set<AnyCancellable>()
    private let events = EventMonitors.shared
    private var hoverTimer: DispatchWorkItem?
    private var hoverCloseTimer: DispatchWorkItem?
    private var lastMouseLocation: CGPoint?
    private var closingID: UUID?

    var headerHeight: CGFloat {
        max(30, deviceNotchRect.height)
    }

    var openedSize: CGSize {
        let width: CGFloat
        let height: CGFloat

        switch contentType {
        case .inspect:
            width = min(screenRect.width * 0.46, 548)
            height = 390
        case .telemetry:
            width = min(screenRect.width * 0.45, 540)
            switch telemetryStyle {
            case .bentoPulse:    height = headerHeight + 190
            case .segmentedDeck: height = headerHeight + 160
            case .arcRings:      height = headerHeight + 136
            }
        case .usage:
            width = min(screenRect.width * 0.45, 540)
            height = headerHeight + 232
        case .ports, .shelf:
            width = min(screenRect.width * 0.45, 540)
            height = headerHeight + 216
        case .focus:
            width = min(screenRect.width * 0.45, 540)
            height = headerHeight + 193
        case .home:
            // Includes 16pt concave shoulder inset + 20pt breathing margin per side (= 72pt total),
            // leaving >= 136pt strictly clear on each side of the 179pt physical camera notch.
            width = min(screenRect.width * 0.45, 540)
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
        return status == .opened ? openedSize : geometry.closedPanelSize(expansionWidth: closedNotchExpansionWidth)
    }

    init(deviceNotchRect: CGRect, screenRect: CGRect, windowHeight: CGFloat, hasPhysicalNotch: Bool) {
        self.geometry = NotchGeometry(deviceNotchRect: deviceNotchRect, screenRect: screenRect, windowHeight: windowHeight)
        self.hasPhysicalNotch = hasPhysicalNotch
        setupEventHandlers()
    }

    // MARK: - Pointer Events

    private func setupEventHandlers() {
        events.mouseLocation
            .throttle(for: .milliseconds(45), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] in self?.handleMouseMove($0) }
            .store(in: &cancellables)

        events.mouseDown
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.handleMouseDown() }
            .store(in: &cancellables)
    }

    private func handleMouseMove(_ location: CGPoint) {
        let previousLocation = lastMouseLocation
        lastMouseLocation = location
        guard NSApp.modalWindow == nil else {
            cancelHoverTimers()
            return
        }
        if isClosing, let previousLocation,
           !geometry.isPointInOpenedPanel(previousLocation, size: interactionSize),
           geometry.isPointInOpenedPanel(location, size: interactionSize) {
            notchOpen(reason: .hover)
            return
        }

        let isDraggingFiles = (NSEvent.pressedMouseButtons & 1) != 0 && Self.dragPasteboardHasFiles()
        if !isDraggingFiles && isExternalFileDragActive {
            isExternalFileDragActive = false
        }

        if status != .opened && isDraggingFiles && geometry.isPointInNotch(location, expansionWidth: closedNotchExpansionWidth) {
            openShelfForDrag()
            return
        }

        let newHovering = status == .opened
            ? geometry.isPointInOpenedPanel(location, size: openedSize)
            : geometry.isPointInNotch(location, expansionWidth: closedNotchExpansionWidth)
        let wasHovering = status == .opened
            ? (previousLocation.map { geometry.isPointInOpenedPanel($0, size: openedSize) } ?? isHovering)
            : isHovering
        if newHovering != isHovering { isHovering = newHovering }
        guard newHovering != wasHovering else { return }

        cancelHoverTimers()

        if isHovering && (status == .closed || status == .popping) {
            let item = DispatchWorkItem { [weak self] in
                guard let self, self.isHovering, NSApp.modalWindow == nil,
                      self.status != .opened else { return }
                self.notchOpen(reason: .hover)
            }
            hoverTimer = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.10, execute: item)
        } else if !isHovering && status == .opened {
            if isDraggingFiles && contentType == .shelf { return }
            let exitSize = openedSize
            let exitPage = contentType.id
            let item = DispatchWorkItem { [weak self] in
                guard let self, self.status == .opened, !self.isHovering,
                      NSApp.modalWindow == nil else { return }
                let live = NSEvent.mouseLocation
                let inside = self.geometry.isPointInOpenedPanel(live, size: self.openedSize)
                if inside || self.openedSize != exitSize || self.contentType.id != exitPage {
                    self.lastMouseLocation = live
                    self.isHovering = inside
                    return
                }
                self.notchClose(restorePreviousApp: NSApp.isActive)
            }
            hoverCloseTimer = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: item)
        }
    }

    private func handleMouseDown() {
        let location = NSEvent.mouseLocation
        lastMouseLocation = location
        guard NSApp.modalWindow == nil else {
            cancelHoverTimers()
            return
        }
        if suppressMouseDownClose {
            suppressMouseDownClose = false
            return
        }
        if isClosing && geometry.isPointInOpenedPanel(location, size: interactionSize) {
            notchOpen(reason: .click)
            return
        }
        switch status {
        case .opened:
            if geometry.isPointOutsidePanel(location, size: openedSize) {
                notchClose()
            } else if geometry.notchScreenRect.contains(location) {
                notchClose()
                closedByTapAt = Date()
            }
        case .closed, .popping:
            if geometry.isPointInNotch(location, expansionWidth: closedNotchExpansionWidth) {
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
        closingID = nil
        isClosing = false
        openReason = reason
        guard status != .opened else { return }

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
            animatedTopCornerRadius = 16
            animatedBottomCornerRadius = 28
        }
    }

    func notchClose(restorePreviousApp: Bool = false) {
        cancelHoverTimers()
        guard status == .opened else { return }
        let id = UUID()
        closingID = id
        isClosing = true

        withAnimation(.panelClose, completionCriteria: .removed) {
            status = .closed
            animatedTopCornerRadius = 6
            animatedBottomCornerRadius = 14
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

    func toggleTelemetry() {
        withAnimation(.spring(duration: 0.32, bounce: 0.08)) {
            contentType = (contentType == .telemetry) ? .home : .telemetry
        }
    }

    func toggleUsage() {
        withAnimation(.spring(duration: 0.32, bounce: 0.08)) {
            contentType = (contentType == .usage) ? .home : .usage
        }
    }

    func togglePorts() {
        withAnimation(.spring(duration: 0.32, bounce: 0.08)) {
            contentType = (contentType == .ports) ? .home : .ports
        }
    }

    func toggleShelf() {
        withAnimation(.spring(duration: 0.32, bounce: 0.08)) {
            contentType = (contentType == .shelf) ? .home : .shelf
        }
    }

    func toggleFocus() {
        withAnimation(.spring(duration: 0.32, bounce: 0.08)) {
            contentType = (contentType == .focus) ? .home : .focus
        }
    }

    func openShelfForDrag() {
        isExternalFileDragActive = true
        contentType = .shelf
        notchOpen(reason: .hover)
    }

    private static func dragPasteboardHasFiles() -> Bool {
        guard let types = NSPasteboard(name: .drag).types else { return false }
        return types.contains(.fileURL)
    }

    func navigateHome() {
        keyboardActivateTrigger = nil
        withAnimation(.spring(duration: 0.28, bounce: 0.08)) {
            contentType = .home
        }
    }

    func openSettingsWindow() {
        notchClose()
        SettingsWindowController.shared.show()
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
            keyboardSelectedIndex = keyboardSelectedIndex < 0 ? 0 : min(homeSessionCount - 1, keyboardSelectedIndex + 1)
        case .enterSession:
            keyboardActivateTrigger = UUID()
        case .navigateBack:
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
        notchOpen(reason: .boot)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            guard let self, self.openReason == .boot else { return }
            self.notchClose()
        }
    }
}
