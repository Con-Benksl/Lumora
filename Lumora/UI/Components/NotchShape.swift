//
//  NotchShape.swift
//  Lumora
//

import SwiftUI

private func buildNotchPath(in rect: CGRect, top: CGFloat, bottom: CGFloat, closed: Bool) -> Path {
    var p = Path()
    p.move(to: CGPoint(x: rect.minX, y: rect.minY))
    p.addQuadCurve(to: CGPoint(x: rect.minX + top, y: rect.minY + top), control: CGPoint(x: rect.minX + top, y: rect.minY))
    p.addLine(to: CGPoint(x: rect.minX + top, y: rect.maxY - bottom))
    p.addQuadCurve(to: CGPoint(x: rect.minX + top + bottom, y: rect.maxY), control: CGPoint(x: rect.minX + top, y: rect.maxY))
    p.addLine(to: CGPoint(x: rect.maxX - top - bottom, y: rect.maxY))
    p.addQuadCurve(to: CGPoint(x: rect.maxX - top, y: rect.maxY - bottom), control: CGPoint(x: rect.maxX - top, y: rect.maxY))
    p.addLine(to: CGPoint(x: rect.maxX - top, y: rect.minY + top))
    p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.maxX - top, y: rect.minY))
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

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(topCornerRadius, bottomCornerRadius) }
        set { topCornerRadius = newValue.first; bottomCornerRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        buildNotchPath(in: rect, top: topCornerRadius, bottom: bottomCornerRadius, closed: false)
    }
}
