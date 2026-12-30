//
//  ObsidianDesignSystem.swift
//  Lumora
//
//  100% pure-SwiftUI GPU-composited Gemini Rainbow Pulse & Obsidian OLED system.
//  Zero idle TimelineViews, zero NSViewRepresentable frame snapping.
//

import AppKit
import SwiftUI

enum ObsidianTheme {
    static let hardwareBlack = Color.black
    static let velvetCore = Color(red: 0.008, green: 0.009, blue: 0.016)

    static let geminiBlue    = Color(red: 0.259, green: 0.522, blue: 0.957)
    static let geminiIndigo  = Color(red: 0.388, green: 0.400, blue: 0.945)
    static let geminiViolet  = Color(red: 0.659, green: 0.333, blue: 0.969)
    static let geminiPink    = Color(red: 0.925, green: 0.282, blue: 0.600)
    static let geminiCoral   = Color(red: 0.976, green: 0.451, blue: 0.086)
    static let geminiCyan    = Color(red: 0.133, green: 0.827, blue: 0.933)

    static let geminiLinear = LinearGradient(
        colors: [geminiBlue, geminiViolet, geminiPink, geminiCoral, geminiCyan],
        startPoint: .leading, endPoint: .trailing
    )

    static let emerald = Color(red: 0.20, green: 0.88, blue: 0.64)
    static let amber   = Color(red: 0.99, green: 0.76, blue: 0.26)
    static let coral   = Color(red: 0.98, green: 0.40, blue: 0.48)
    static let sky     = geminiCyan
    static let violet  = geminiViolet
    static let obsidianBase = velvetCore
    static let hairline = Color.white.opacity(0.095)

    static let specularCardBorder = LinearGradient(
        colors: [Color.white.opacity(0.18), Color.white.opacity(0.05), Color.white.opacity(0.10)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )

    static func providerTint(_ provider: SessionProvider) -> Color {
        switch provider {
        case .antigravity: return geminiPink
        case .claude:      return Color(red: 0.96, green: 0.56, blue: 0.38)
        case .codex:       return geminiBlue
        case .cursor:      return geminiViolet
        case .copilot:     return Color(red: 0.48, green: 0.72, blue: 1.00)
        case .pi:          return amber
        case .opencode:    return emerald
        case .gemini:      return geminiCyan
        case .windsurf:    return Color(red: 0.16, green: 0.86, blue: 0.78)
        case .droid:       return Color(red: 0.98, green: 0.45, blue: 0.25)
        }
    }
}

// MARK: - Pure-GPU Breathing Gemini Sparkle Icon (Zero TimelineView)

struct GeminiSparkleShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height, cx = rect.midX, cy = rect.midY
        var p = Path()
        p.move(to: CGPoint(x: cx, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: cy), control: CGPoint(x: cx + w * 0.08, y: cy - h * 0.08))
        p.addQuadCurve(to: CGPoint(x: cx, y: rect.maxY), control: CGPoint(x: cx + w * 0.08, y: cy + h * 0.08))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: cy), control: CGPoint(x: cx - w * 0.08, y: cy + h * 0.08))
        p.addQuadCurve(to: CGPoint(x: cx, y: rect.minY), control: CGPoint(x: cx - w * 0.08, y: cy - h * 0.08))
        p.closeSubpath()
        return p
    }
}

struct GeminiSparkleIcon: View {
    var size: CGFloat = 14
    var animate: Bool = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    private var active: Bool { animate && !reduceMotion }

    var body: some View {
        GeminiSparkleShape()
            .fill(
                LinearGradient(
                    colors: [ObsidianTheme.geminiBlue, ObsidianTheme.geminiViolet, ObsidianTheme.geminiPink, ObsidianTheme.geminiCoral],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
            )
            .frame(width: size, height: size)
            .scaleEffect(active && pulse ? 1.07 : 0.93)
            .rotationEffect(.degrees(active && pulse ? 7 : -7))
            .shadow(color: ObsidianTheme.geminiViolet.opacity(0.45), radius: 3.5)
            .animation(active ? .easeInOut(duration: 1.5).repeatForever(autoreverses: true) : .default, value: pulse)
            .onAppear { pulse = active }
            .onChange(of: active) { _, on in pulse = on }
    }
}

// MARK: - Pure-GPU Flowing Prism Bar (Zero TimelineView)

struct GeminiFlowingRibbonView: View {
    let isAnimating: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shift = false

    private var active: Bool { isAnimating && !reduceMotion }

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            LinearGradient(
                colors: [
                    ObsidianTheme.geminiBlue, ObsidianTheme.geminiViolet, ObsidianTheme.geminiPink,
                    ObsidianTheme.geminiCoral, ObsidianTheme.geminiCyan, ObsidianTheme.geminiBlue,
                    ObsidianTheme.geminiViolet, ObsidianTheme.geminiPink
                ],
                startPoint: .leading, endPoint: .trailing
            )
            .frame(width: w * 2)
            .offset(x: active && shift ? -w : 0)
            .animation(active ? .linear(duration: 3.2).repeatForever(autoreverses: false) : .default, value: shift)
        }
        .clipped()
        .onAppear { shift = active }
        .onChange(of: active) { _, on in shift = on }
    }
}

// MARK: - Pitch-Black OLED Hardware Core

struct GeminiHardwareCore: View {
    let style: NotchAppearanceStyle
    let isOpened: Bool
    let isPulsing: Bool
    let topRadius: CGFloat
    let bottomRadius: CGFloat

    var body: some View {
        let shape = NotchShape(topCornerRadius: topRadius, bottomCornerRadius: bottomRadius)
        ZStack {
            shape.fill(isOpened ? ObsidianTheme.velvetCore : ObsidianTheme.hardwareBlack)

            if isOpened && style != .pureBlack {
                VStack {
                    Spacer()
                    if style == .prismRibbon {
                        ObsidianTheme.geminiLinear
                            .frame(height: 26)
                            .blur(radius: 16)
                            .opacity(0.24)
                    } else {
                        RadialGradient(
                            colors: [ObsidianTheme.geminiViolet.opacity(0.20), ObsidianTheme.geminiBlue.opacity(0.08), .clear],
                            center: UnitPoint(x: 0.5, y: 1.1), startRadius: 6, endRadius: 170
                        )
                        .frame(height: 70)
                    }
                }
                .clipShape(shape)
            }
        }
    }
}

// MARK: - 120Hz GPU Liquid-Glass Gemini Pulse Halo (Zero Idle Cost)

private struct LiquidAuraEdge: Shape {
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat
    var outwardOffset: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(topCornerRadius, bottomCornerRadius) }
        set { topCornerRadius = newValue.first; bottomCornerRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let topY = rect.minY, bottomY = rect.maxY + outwardOffset
        let leftX = rect.minX + topCornerRadius - outwardOffset
        let rightX = rect.maxX - topCornerRadius + outwardOffset

        path.move(to: CGPoint(x: rect.maxX + outwardOffset, y: topY))
        path.addQuadCurve(to: CGPoint(x: rightX, y: topY + topCornerRadius), control: CGPoint(x: rightX, y: topY))
        path.addLine(to: CGPoint(x: rightX, y: bottomY - bottomCornerRadius))
        path.addQuadCurve(to: CGPoint(x: rightX - bottomCornerRadius, y: bottomY), control: CGPoint(x: rightX, y: bottomY))
        path.addLine(to: CGPoint(x: leftX + bottomCornerRadius, y: bottomY))
        path.addQuadCurve(to: CGPoint(x: leftX, y: bottomY - bottomCornerRadius), control: CGPoint(x: leftX, y: bottomY))
        path.addLine(to: CGPoint(x: leftX, y: topY + topCornerRadius))
        path.addQuadCurve(to: CGPoint(x: rect.minX - outwardOffset, y: topY), control: CGPoint(x: leftX, y: topY))
        return path
    }
}

struct GeminiLockedBorderAndAura: View {
    let style: NotchAppearanceStyle
    let isOpened: Bool
    let isClosing: Bool
    let showClosedAura: Bool
    let isFast: Bool
    let topRadius: CGFloat
    let bottomRadius: CGFloat
    var customColors: [Color]? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isSpinning = false
    @State private var isBreathing = false
    @State private var preserveRibbonMask = false

    private let glowPadding: CGFloat = 44

    private static let liquidGeminiColors: [Color] = [
        Color(red: 0.24, green: 0.78, blue: 1.00),
        Color(red: 0.32, green: 0.54, blue: 1.00),
        Color(red: 0.76, green: 0.42, blue: 1.00),
        Color(red: 1.00, green: 0.42, blue: 0.68),
        Color(red: 0.34, green: 0.92, blue: 0.74),
        Color(red: 0.24, green: 0.78, blue: 1.00),
    ]

    private var auraVisible: Bool {
        style != .pureBlack && (isOpened || showClosedAura)
    }

    private var shouldAnimate: Bool {
        auraVisible && !reduceMotion
    }

    private var effectiveRibbonStyle: Bool {
        switch style {
        case .prismRibbon: return true
        case .geminiPlasma: return false
        case .pureBlack: return preserveRibbonMask
        }
    }

    var body: some View {
        let isOpenedRibbon = effectiveRibbonStyle && isOpened
        let s0: Double = isOpenedRibbon ? 0.0 : (effectiveRibbonStyle ? 0.55 : 1.0)
        let s1: Double = isOpenedRibbon ? 0.0 : (effectiveRibbonStyle ? 0.88 : 1.0)
        let s2: Double = isOpenedRibbon ? 0.26 : 1.0

        ZStack {
            rotatingSpectrum
                .mask {
                    LiquidAuraEdge(topCornerRadius: topRadius, bottomCornerRadius: bottomRadius, outwardOffset: 9.0)
                        .stroke(.white, style: StrokeStyle(lineWidth: 18, lineCap: .round, lineJoin: .round))
                        .padding(glowPadding)
                }
                .blur(radius: 14)
                .opacity(isOpened ? 0.50 : 0.68)

            rotatingSpectrum
                .mask {
                    LiquidAuraEdge(topCornerRadius: topRadius, bottomCornerRadius: bottomRadius, outwardOffset: 3.5)
                        .stroke(.white, style: StrokeStyle(lineWidth: 8.5, lineCap: .round, lineJoin: .round))
                        .padding(glowPadding)
                }
                .blur(radius: 4.5)
                .opacity(isOpened ? 0.72 : 0.90)
        }
        .mask {
            LinearGradient(
                stops: [
                    .init(color: .white.opacity(s0), location: 0.00),
                    .init(color: .white.opacity(s1), location: 0.32),
                    .init(color: .white.opacity(s2), location: 0.54),
                    .init(color: .white, location: 0.72),
                    .init(color: .white, location: 1.00),
                ],
                startPoint: .top, endPoint: .bottom
            )
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.28), value: effectiveRibbonStyle)
        .opacity(auraVisible ? 1 : 0)
        .animation(reduceMotion ? nil : (auraVisible ? .easeOut(duration: 0.28) : .easeOut(duration: 0.14)), value: auraVisible)
        .opacity(isBreathing ? 0.80 : 1.0)
        .animation(isBreathing ? .easeInOut(duration: 2.0).repeatForever(autoreverses: true) : .default, value: isBreathing)
        .padding(-glowPadding)
        .allowsHitTesting(false)
        .onAppear {
            if style != .pureBlack { preserveRibbonMask = (style == .prismRibbon) }
            syncMotion(shouldAnimate)
        }
        .onChange(of: style) { _, newStyle in
            if newStyle != .pureBlack { preserveRibbonMask = (newStyle == .prismRibbon) }
        }
        .onChange(of: shouldAnimate) { _, active in
            syncMotion(active)
        }
    }

    private func syncMotion(_ active: Bool) {
        isSpinning = active
        isBreathing = active
    }

    private var rotatingSpectrum: some View {
        let colors = (customColors?.isEmpty == false) ? customColors! : Self.liquidGeminiColors
        return Color.clear
            .overlay {
                AngularGradient(colors: colors, center: .center)
                    .frame(width: 760, height: 760)
                    .rotationEffect(.degrees(isSpinning ? -360 : 0))
                    .animation(isSpinning ? .linear(duration: 6.2).repeatForever(autoreverses: false) : .default, value: isSpinning)
            }
            .clipped()
    }
}

// MARK: - Surface Card, Tactile Controls & Equalizer

struct GlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 14
    var isHighlighted: Bool = false
    var tint: Color? = nil

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                ZStack {
                    shape.fill(Color.white.opacity(isHighlighted ? 0.095 : 0.055))
                    if let tint { shape.fill(tint.opacity(isHighlighted ? 0.16 : 0.09)) }
                    shape.strokeBorder(ObsidianTheme.specularCardBorder, lineWidth: 0.7)
                }
            }
            .clipShape(shape)
    }
}

extension View {
    func obsidianCard(cornerRadius: CGFloat = 14, highlighted: Bool = false, tint: Color? = nil) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius, isHighlighted: highlighted, tint: tint))
    }
}

struct GlassCircleButton: View {
    let systemName: String
    var size: CGFloat = 26
    var iconSize: CGFloat = 11
    var prominent: Bool = false
    var helpText: String? = nil
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(prominent ? Color.black.opacity(0.92) : Color.white.opacity(isHovered ? 0.98 : 0.76))
                .frame(width: size, height: size)
                .background {
                    if prominent {
                        Circle()
                            .fill(Color.white.opacity(isHovered ? 1.0 : 0.94))
                            .shadow(color: ObsidianTheme.geminiViolet.opacity(isHovered ? 0.55 : 0.35), radius: 10, y: 1)
                    } else {
                        Circle().fill(Color.white.opacity(isHovered ? 0.16 : 0.08))
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(TactileScaleButtonStyle())
        .onHover { hovering in withAnimation(.easeOut(duration: 0.13)) { isHovered = hovering } }
        .help(helpText ?? "")
    }
}

struct TactileScaleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.90 : 1.0)
            .animation(.spring(duration: 0.18, bounce: 0.35), value: configuration.isPressed)
    }
}

struct FluidWaveformView: View {
    let isPlaying: Bool
    let colors: [Color]
    var barCount: Int = 5
    var barWidth: CGFloat = 2.3
    var maxHeight: CGFloat = 14
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let active = isPlaying && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 16.0, paused: !active)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let gradientColors = colors.isEmpty ? [ObsidianTheme.geminiBlue, ObsidianTheme.geminiViolet, ObsidianTheme.geminiPink] : colors

            Canvas { ctx, size in
                let spacing: CGFloat = 2.2
                let totalW = CGFloat(barCount) * barWidth + CGFloat(max(0, barCount - 1)) * spacing
                let startX = (size.width - totalW) / 2
                let freqs: [Double] = [5.4, 7.2, 6.1, 8.3, 5.9, 6.8]
                let phases: [Double] = [0.2, 1.5, 2.7, 0.9, 3.6, 2.1]

                for i in 0..<barCount {
                    let level: CGFloat
                    if active {
                        let f = freqs[i % 6], p = phases[i % 6]
                        let wave = 0.5 * sin(t * f + p) + 0.3 * sin(t * f * 1.63 + p * 1.9) + 0.2 * cos(t * 2.9 + Double(i))
                        level = CGFloat(max(0.20, min(1.0, (wave + 1.0) * 0.5)))
                    } else {
                        level = isPlaying ? [0.45, 0.85, 0.65, 0.90, 0.50][i % 5] : 0.22
                    }
                    let h = max(barWidth, maxHeight * level)
                    let rect = CGRect(x: startX + CGFloat(i) * (barWidth + spacing), y: (size.height - h) / 2, width: barWidth, height: h)
                    ctx.fill(
                        Path(roundedRect: rect, cornerRadius: barWidth / 2),
                        with: .linearGradient(Gradient(colors: gradientColors), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height))
                    )
                }
            }
        }
        .frame(width: CGFloat(barCount) * (barWidth + 2.2), height: maxHeight + 2)
    }
}
