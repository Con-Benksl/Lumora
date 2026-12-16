//
//  NotchGeometry.swift
//  Lumora
//

import CoreGraphics
import Foundation

struct NotchGeometry: Sendable {
    let deviceNotchRect: CGRect
    let screenRect: CGRect
    let windowHeight: CGFloat

    var notchScreenRect: CGRect {
        CGRect(
            x: screenRect.midX - deviceNotchRect.width / 2,
            y: screenRect.maxY - deviceNotchRect.height,
            width: deviceNotchRect.width,
            height: deviceNotchRect.height
        )
    }

    func openedScreenRect(for size: CGSize) -> CGRect {
        CGRect(
            x: screenRect.midX - size.width / 2,
            y: screenRect.maxY - size.height,
            width: size.width,
            height: size.height
        )
    }

    func closedPanelSize(expansionWidth: CGFloat = 0, auraRimOutset: CGFloat = 0) -> CGSize {
        CGSize(
            width: deviceNotchRect.width + expansionWidth + auraRimOutset * 2,
            height: max(26, deviceNotchRect.height) + auraRimOutset
        )
    }

    func closedScreenRect(expansionWidth: CGFloat = 0) -> CGRect {
        openedScreenRect(for: closedPanelSize(expansionWidth: expansionWidth))
    }

    /// Generous top-edge acquisition zone so moving cursor into the notch always feels effortless.
    func isPointInNotch(_ point: CGPoint, expansionWidth: CGFloat = 0) -> Bool {
        let base = closedScreenRect(expansionWidth: expansionWidth)
        let target = CGRect(
            x: base.minX - 14,
            y: base.minY - 10,
            width: base.width + 28,
            height: base.height + 16
        )
        return target.contains(point)
    }

    func isPointInOpenedPanel(_ point: CGPoint, size: CGSize) -> Bool {
        openedScreenRect(for: size).insetBy(dx: -12, dy: -12).contains(point)
    }

    func isPointOutsidePanel(_ point: CGPoint, size: CGSize) -> Bool {
        !openedScreenRect(for: size).contains(point)
    }
}
