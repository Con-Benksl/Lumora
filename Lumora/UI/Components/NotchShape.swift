//
//  NotchShape.swift
//  Lumora
//

import SwiftUI

private func buildNotchPath(in rect: CGRect, top: CGFloat, bottom: CGFloat, outwardOffset: CGFloat = 0, closed: Bool) -> Path {
    let topY = rect.minY
    let bottomY = rect.maxY + outwardOffset
    let leftX = rect.minX + top - outwardOffset
    let rightX = rect.maxX - top + outwardOffset

    var p = Path()
    p.move(to: CGPoint(x: rect.minX - outwardOffset, y: topY))
    p.addQuadCurve(to: CGPoint(x: leftX, y: topY + top), control: CGPoint(x: leftX, y: topY))
    p.addLine(to: CGPoint(x: leftX, y: bottomY - bottom))
    p.addQuadCurve(to: CGPoint(x: leftX + bottom, y: bottomY), control: CGPoint(x: leftX, y: bottomY))
    p.addLine(to: CGPoint(x: rightX - bottom, y: bottomY))
    p.addQuadCurve(to: CGPoint(x: rightX, y: bottomY - bottom), control: CGPoint(x: rightX, y: bottomY))
    p.addLine(to: CGPoint(x: rightX, y: topY + top))
    p.addQuadCurve(to: CGPoint(x: rect.maxX + outwardOffset, y: topY), control: CGPoint(x: rightX, y: topY))
    if closed { p.closeSubpath() }
    return p
}

struct NotchShape: Shape {
    var topCornerRadius: CGFloat = 6
    var bottomCornerRadius: CGFloat = 14

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(topCornerRadius, bottomCornerRadius) }
        set { topCornerRadius = newValue.first; bottomCornerRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        buildNotchPath(in: rect, top: topCornerRadius, bottom: bottomCornerRadius, closed: true)
    }
}

struct NotchBottomEdge: Shape {
    var topCornerRadius: CGFloat = 6
    var bottomCornerRadius: CGFloat = 14
    var outwardOffset: CGFloat = 0

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(topCornerRadius, bottomCornerRadius) }
        set { topCornerRadius = newValue.first; bottomCornerRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        buildNotchPath(in: rect, top: topCornerRadius, bottom: bottomCornerRadius, outwardOffset: outwardOffset, closed: false)
    }
}
