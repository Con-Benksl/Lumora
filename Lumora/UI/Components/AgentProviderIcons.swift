//
//  AgentProviderIcons.swift
//  Lumora
//
//  Zero-timer, pure-GPU vector icons for all 10 AI coding agent providers.
//

import SwiftUI

struct AgentIcon: View {
    let provider: SessionProvider
    var size: CGFloat = 14
    var color: Color = .white
    var animate: Bool = false

    @State private var pulse = false

    var body: some View {
        glyph
            .frame(width: size, height: size)
            .scaleEffect(animate && pulse ? 1.08 : 0.96)
            .opacity(animate && pulse ? 0.76 : 1.0)
            .animation(animate ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true) : .default, value: pulse)
            .onAppear { pulse = animate }
            .onChange(of: animate) { _, on in pulse = on }
    }

    @ViewBuilder
    private var glyph: some View {
        switch provider {
        case .antigravity:
            GeminiSparkleIcon(size: size, animate: animate)
        case .claude:
            ClaudeCrabMark(color: color)
        case .codex:
            Image("ChatGPTLogo")
                .resizable()
                .renderingMode(.template)
                .scaledToFit()
                .foregroundStyle(color)
        case .cursor:
            CursorCubeMark(color: color)
        case .opencode:
            OpenCodeRingMark(color: color)
        case .pi:
            Text("π")
                .font(.system(size: size * 0.95, weight: .bold, design: .serif))
                .foregroundStyle(color)
        case .gemini:
            GeminiSparkleShape()
                .fill(color)
                .scaleEffect(0.9)
        case .copilot, .windsurf, .droid:
            Image(systemName: provider.systemImage)
                .font(.system(size: size * 0.82, weight: .semibold))
                .foregroundStyle(color)
        }
    }
}

private struct ClaudeCrabMark: View {
    let color: Color
    var body: some View {
        Canvas { ctx, sz in
            let s = sz.width / 66.0
            let oy = (sz.height - 52 * s) / 2
            func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: Color) {
                ctx.fill(Path(CGRect(x: x * s, y: oy + y * s, width: w * s, height: h * s)), with: .color(c))
            }
            r(0, 13, 6, 13, color); r(60, 13, 6, 13, color); r(6, 0, 54, 39, color)
            for x in [6.0, 18.0, 42.0, 54.0] { r(x, 39, 6, 13, color) }
            r(12, 13, 6, 6.5, .black); r(48, 13, 6, 6.5, .black)
        }
    }
}

private struct CursorCubeMark: View {
    let color: Color
    var body: some View {
        Canvas { ctx, sz in
            let e = min(sz.width, sz.height), s = e / 100
            let ox = (sz.width - e) / 2, oy = (sz.height - e) / 2
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }
            func poly(_ pts: [CGPoint], _ c: Color) {
                var p = Path(); p.addLines(pts); p.closeSubpath()
                ctx.fill(p, with: .color(c))
            }
            let top = pt(50, 3), ur = pt(94, 27), lr = pt(94, 72), bot = pt(50, 97), ll = pt(6, 72), ul = pt(6, 27), c = pt(50, 52)
            poly([top, ur, lr, bot, ll, ul], .black.opacity(0.5))
            poly([ul, c, bot, ll], color.opacity(0.60))
            poly([c, lr, bot], color.opacity(0.42))
            poly([ul, ur, c], .white.opacity(0.92))
            poly([ur, pt(63, 91), c], .white.opacity(0.72))
        }
    }
}

private struct OpenCodeRingMark: View {
    let color: Color
    var body: some View {
        Canvas { ctx, sz in
            let s = min(sz.width / 16, sz.height / 20)
            let ox = (sz.width - 16 * s) / 2, oy = (sz.height - 20 * s) / 2
            var p = Path()
            p.addRect(CGRect(x: ox, y: oy, width: 16 * s, height: 20 * s))
            p.addRect(CGRect(x: ox + 4 * s, y: oy + 4 * s, width: 8 * s, height: 12 * s))
            ctx.fill(p, with: .color(color), style: FillStyle(eoFill: true))
        }
    }
}
