//
//  Ext+NSScreen.swift
//  Lumora
//

import AppKit

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    var notchSize: CGSize {
        guard safeAreaInsets.top > 0 else {
            return CGSize(width: 188, height: max(26, min(menuBarHeight, 30)))
        }
        let notchHeight = safeAreaInsets.top
        let leftPadding = auxiliaryTopLeftArea?.width ?? 0
        let rightPadding = auxiliaryTopRightArea?.width ?? 0
        guard leftPadding > 0, rightPadding > 0 else {
            return CGSize(width: 180, height: notchHeight)
        }
        return CGSize(width: frame.width - leftPadding - rightPadding + 4, height: notchHeight)
    }

    var isBuiltinDisplay: Bool {
        displayID.map { CGDisplayIsBuiltin($0) != 0 } ?? false
    }

    static var builtin: NSScreen? {
        screens.first(where: \.isBuiltinDisplay) ?? NSScreen.main
    }

    var hasPhysicalNotch: Bool { safeAreaInsets.top > 0 }

    var menuBarHeight: CGFloat { max(frame.maxY - visibleFrame.maxY, 24) }
}
