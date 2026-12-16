//
//  SystemMenuBarMonitor.swift
//  Lumora
//
//  Reads BOTH right-side macOS status icons (MenuBarAgent) and left-side
//  frontmost-app menu items via Accessibility so Lumora smoothly tucks its
//  closed wings before touching any menu bar content.
//

import AppKit
import ApplicationServices

@MainActor
final class SystemMenuBarMonitor {
    private var timer: Timer?
    private var task: Task<Void, Never>?
    private var generation = UUID()

    func start(_ receive: @escaping @MainActor ([CGRect]?, Bool) -> Void) {
        stop()
        let token = generation

        func refresh() {
            guard task == nil else { return }
            let trusted = AXIsProcessTrusted()
            guard trusted else {
                receive(nil, false)
                return
            }

            let statusPid = NSRunningApplication.runningApplications(
                withBundleIdentifier: "com.apple.MenuBarAgent"
            ).first?.processIdentifier
                ?? NSRunningApplication.runningApplications(
                    withBundleIdentifier: "com.apple.controlcenter"
                ).first?.processIdentifier
            let frontPid = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let primaryTop = NSScreen.screens.first?.frame.maxY ?? 0

            task = Task { [weak self] in
                let worker = Task.detached(priority: .utility) {
                    Self.readAllMenuBarFrames(statusPid: statusPid, frontAppPid: frontPid)
                }
                let frames = await withTaskCancellationHandler {
                    await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard let self, self.generation == token else { return }
                self.task = nil
                let converted = frames.map {
                    CGRect(x: $0.minX, y: primaryTop - $0.maxY, width: $0.width, height: $0.height)
                }
                receive(converted, true)
            }
        }

        timer = Timer(timeInterval: 0.30, repeats: true) { _ in
            MainActor.assumeIsolated { refresh() }
        }
        timer?.tolerance = 0.06
        RunLoop.main.add(timer!, forMode: .common)
        refresh()
    }

    func stop() {
        generation = UUID()
        timer?.invalidate()
        timer = nil
        task?.cancel()
        task = nil
    }

    private nonisolated static func readAllMenuBarFrames(statusPid: pid_t?, frontAppPid: pid_t?) -> [CGRect] {
        var result: [CGRect] = []
        let deadline = Date().addingTimeInterval(0.22)

        // 1. Right-side system & third-party status items
        if let statusPid {
            let app = AXUIElementCreateApplication(statusPid)
            AXUIElementSetMessagingTimeout(app, 0.05)
            if let extras = elementAttribute(app, kAXExtrasMenuBarAttribute) {
                result.append(contentsOf: childFrames(of: extras, deadline: deadline))
            }
        }

        // 2. Left-side frontmost application menu bar items (Apple, App, File, Edit, ...)
        if let frontAppPid, Date() < deadline {
            let app = AXUIElementCreateApplication(frontAppPid)
            AXUIElementSetMessagingTimeout(app, 0.05)
            if let menuBar = elementAttribute(app, kAXMenuBarAttribute) {
                result.append(contentsOf: childFrames(of: menuBar, deadline: deadline))
            }
        }

        return result
    }

    private nonisolated static func childFrames(of container: AXUIElement, deadline: Date) -> [CGRect] {
        guard let children = attribute(container, kAXChildrenAttribute) as? [AXUIElement],
              children.count <= 150 else { return [] }
        var frames: [CGRect] = []
        for child in children {
            guard !Task.isCancelled, Date() < deadline else { break }
            if let f = frame(child), f.width > 0, f.width < 600, f.height > 0, f.height <= 64 {
                frames.append(f)
            }
        }
        return frames
    }

    private nonisolated static func elementAttribute(_ element: AXUIElement, _ key: String) -> AXUIElement? {
        guard let raw = attribute(element, key), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }

    private nonisolated static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }

    private nonisolated static func frame(_ element: AXUIElement) -> CGRect? {
        guard let pos = attribute(element, kAXPositionAttribute),
              let sz = attribute(element, kAXSizeAttribute),
              CFGetTypeID(pos) == AXValueGetTypeID(),
              CFGetTypeID(sz) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(pos as! AXValue, .cgPoint, &point),
              AXValueGetValue(sz as! AXValue, .cgSize, &size),
              point.x.isFinite, point.y.isFinite, size.width.isFinite, size.height.isFinite else { return nil }
        return CGRect(origin: point, size: size)
    }
}
