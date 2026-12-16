//
//  ObsidianDesignSystem.swift
//  Lumora
//
//  100% pure-SwiftUI Metal-rendered Gemini Rainbow Pulse & Prism Ribbon system.
//  Zero NSViewRepresentable so every border & halo locks frame-for-frame to the
//  morphing NotchShape spring animation at 120Hz.
//

import AppKit
import SwiftUI

enum ObsidianTheme {
    static let hardwareBlack = Color.black
    static let velvetCore = Color(red: 0.008, green: 0.009, blue: 0.016)

    // Signature Google Gemini chromatic spectrum
    static let geminiBlue    = Color(red: 0.259, green: 0.522, blue: 0.957) // #4285F4
    static let geminiIndigo  = Color(red: 0.388, green: 0.400, blue: 0.945) // #6366F1
    static let geminiViolet  = Color(red: 0.659, green: 0.333, blue: 0.969) // #A855F7
    static let geminiPink    = Color(red: 0.925, green: 0.282, blue: 0.600) // #EC4899
    static let geminiCoral   = Color(red: 0.976, green: 0.451, blue: 0.086) // #F97316
    static let geminiCyan    = Color(red: 0.133, green: 0.827, blue: 0.933) // #22D3EE

    static let geminiColors: [Color] = [
        geminiBlue, geminiIndigo, geminiViolet, geminiPink, geminiCoral, geminiCyan, geminiBlue
    ]

    static let geminiLinear = LinearGradient(
        colors: [geminiBlue, geminiViolet, geminiPink, geminiCoral, geminiCyan],
        startPoint: .leading,
        endPoint: .trailing
    )

    static let emerald = Color(red: 0.20, green: 0.88, blue: 0.64)
    static let amber   = Color(red: 0.99, green: 0.76, blue: 0.26)
    static let coral   = Color(red: 0.98, green: 0.40, blue: 0.48)
    static let sky     = geminiCyan
    static let violet  = geminiViolet
    static let obsidianBase = velvetCore

    static func providerTint(_ provider: SessionProvider) -> Color {
        switch provider {
        case .claude: return Color(red: 0.96, green: 0.56, blue: 0.38)
        case .codex: return geminiBlue
        case .opencode: return emerald
        case .cursor: return geminiViolet
        }
    }

    static let hairline = Color.white.opacity(0.095)

    static let specularCardBorder = LinearGradient(
        colors: [Color.white.opacity(0.18), Color.white.opacity(0.05), Color.white.opacity(0.10)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

// MARK: - Gemini 4-Point Breathing Sparkle Icon

struct GeminiSparkleIcon: View {
    var size: CGFloat = 14
    var animate: Bool = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: (animate && !reduceMotion) ? 1.0 / 15.0 : 1.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let pulse = (animate && !reduceMotion) ? sin(t * 2.4) * 0.5 + 0.5 : 0.65
            let angle = (animate && !reduceMotion) ? sin(t * 1.4) * 8.0 : 0

            GeminiSparkleShape()
                .fill(
                    LinearGradient(
                        colors: [ObsidianTheme.geminiBlue, ObsidianTheme.geminiViolet, ObsidianTheme.geminiPink, ObsidianTheme.geminiCoral],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: size, height: size)
                .scaleEffect(0.90 + 0.16 * pulse)
                .rotationEffect(.degrees(angle))
                .shadow(color: ObsidianTheme.geminiViolet.opacity(0.50 * pulse + 0.2), radius: 4)
        }
    }
}

struct GeminiSparkleShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        let cx = rect.midX, cy = rect.midY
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

// MARK: - Flowing Horizontal Prism Ribbon (Pure SwiftUI, Animatable)

struct GeminiFlowingRibbonView: View {
    let isAnimating: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: (isAnimating && !reduceMotion) ? 1.0 / 30.0 : 1.0)) { timeline in
            let t = (isAnimating && !reduceMotion) ? timeline.date.timeIntervalSinceReferenceDate : 0
            let shift = CGFloat((t * 0.30).truncatingRemainder(dividingBy: 1.0))

            LinearGradient(
                colors: [
                    ObsidianTheme.geminiBlue,
                    ObsidianTheme.geminiViolet,
                    ObsidianTheme.geminiPink,
                    ObsidianTheme.geminiCoral,
                    ObsidianTheme.geminiCyan,
                    ObsidianTheme.geminiBlue,
                    ObsidianTheme.geminiViolet,
                    ObsidianTheme.geminiPink,
                ],
                startPoint: UnitPoint(x: -1.0 + shift * 2.0, y: 0.5),
                endPoint: UnitPoint(x: 1.0 + shift * 2.0, y: 0.5)
            )
        }
    }
}

// MARK: - Pure-SwiftUI Hardware Core (Morphs Smoothly at 120Hz)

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

            // Subtle upward chromatic glow inside the bottom of the velvet cavity
            VStack {
                Spacer()
                Group {
                    if style == .prismRibbon {
                        GeminiFlowingRibbonView(isAnimating: isOpened && isPulsing)
                            .frame(height: 28)
                            .blur(radius: 18)
                            .opacity(isOpened ? 0.24 : 0)
                    } else if style == .geminiPlasma {
                        RadialGradient(
                            colors: [
                                ObsidianTheme.geminiViolet.opacity(0.20),
                                ObsidianTheme.geminiBlue.opacity(0.08),
                                .clear
                            ],
                            center: UnitPoint(x: 0.5, y: 1.1),
                            startRadius: 6,
                            endRadius: 170
                        )
                        .frame(height: 70)
                        .opacity(isOpened ? 1 : 0)
                    }
                }
            }
            .clipShape(shape)
        }
    }
}

// MARK: - Pure-SwiftUI Locked-Geometry Rainbow Border + Outer Halo
//
// CRITICAL: Uses pure SwiftUI Shape.stroke(AngularGradient / LinearGradient)
// with ZERO NSViewRepresentable and ZERO conditional view teardown.
// That guarantees the crisp rainbow rim AND blurred outer plasma halo
// expand and retract in exact pixel-lockstep with NotchShape at 120Hz!

struct GeminiLockedBorderAndAura: View {
    let style: NotchAppearanceStyle
    let isOpened: Bool
    let isClosing: Bool
    let showClosedAura: Bool
    let isFast: Bool
    let topRadius: CGFloat
    let bottomRadius: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isVisible: Bool {
        switch style {
        case .geminiPlasma, .prismRibbon:
            return isOpened || showClosedAura
        case .pureBlack:
            return isOpened
        }
    }

    var body: some View {
        let edge = NotchBottomEdge(topCornerRadius: topRadius, bottomCornerRadius: bottomRadius)
        let shouldTick = (isVisible || isClosing) && !reduceMotion && style != .pureBlack

        TimelineView(.animation(minimumInterval: shouldTick ? 1.0 / 24.0 : 1.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let period = isFast ? 3.2 : 5.0
            let angle = Angle.degrees(shouldTick ? (t / period).truncatingRemainder(dividingBy: 1.0) * 360.0 : 0)
            let breath = shouldTick ? (sin(t * 2.2) * 0.5 + 0.5) : 0.6
            let shift = CGFloat(shouldTick ? (t * 0.30).truncatingRemainder(dividingBy: 1.0) : 0)

            let conic = AngularGradient(
                colors: ObsidianTheme.geminiColors,
                center: .center,
                angle: angle
            )

            let ribbon = LinearGradient(
                colors: [
                    ObsidianTheme.geminiBlue,
                    ObsidianTheme.geminiViolet,
                    ObsidianTheme.geminiPink,
                    ObsidianTheme.geminiCoral,
                    ObsidianTheme.geminiCyan,
                    ObsidianTheme.geminiBlue,
                    ObsidianTheme.geminiViolet,
                ],
                startPoint: UnitPoint(x: -1.0 + shift * 2.0, y: 0.5),
                endPoint: UnitPoint(x: 1.0 + shift * 2.0, y: 0.5)
            )

            ZStack {
                switch style {
                case .geminiPlasma:
                    // Zero-blur multi-pass Metal vector pulse halo (extra luminous rhythmic pulse when closed!)
                    edge
                        .stroke(conic, style: StrokeStyle(lineWidth: isOpened ? 11 : 10, lineCap: .round, lineJoin: .round))
                        .opacity(isVisible ? (isOpened ? (0.09 + breath * 0.08) : (0.12 + breath * 0.16)) : 0)

                    edge
                        .stroke(conic, style: StrokeStyle(lineWidth: isOpened ? 5.5 : 5.0, lineCap: .round, lineJoin: .round))
                        .opacity(isVisible ? (isOpened ? (0.20 + breath * 0.14) : (0.24 + breath * 0.24)) : 0)

                    edge
                        .stroke(conic, style: StrokeStyle(lineWidth: isOpened ? 1.8 : 2.0, lineCap: .round, lineJoin: .round))
                        .opacity(isVisible ? (isOpened ? 0.96 : (0.68 + breath * 0.32)) : 0)

                case .prismRibbon:
                    edge
                        .stroke(
                            LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0.05), .clear], startPoint: .top, endPoint: .bottom),
                            lineWidth: 0.85
                        )
                        .opacity(isOpened ? 1 : 0)

                    edge
                        .stroke(ribbon, style: StrokeStyle(lineWidth: isOpened ? 9 : 8, lineCap: .round))
                        .mask(
                            LinearGradient(colors: [.clear, .clear, .white.opacity(0.6), .white], startPoint: .top, endPoint: .bottom)
                        )
                        .opacity(isVisible ? (0.16 + breath * 0.22) : 0)

                    edge
                        .stroke(ribbon, style: StrokeStyle(lineWidth: isOpened ? 2.4 : 2.2, lineCap: .round))
                        .mask(
                            LinearGradient(colors: [.clear, .clear, .white.opacity(0.75), .white], startPoint: .top, endPoint: .bottom)
                        )
                        .opacity(isVisible ? (isOpened ? 0.98 : (0.72 + breath * 0.28)) : 0)

                case .pureBlack:
                    edge
                        .stroke(
                            LinearGradient(colors: [Color.white.opacity(0.18), Color.white.opacity(0.06)], startPoint: .top, endPoint: .bottom),
                            lineWidth: 0.75
                        )
                        .opacity(isOpened ? 1 : 0)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Subtle Surface Card Modifier (Settings & Inspector only)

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
                    if let tint {
                        shape.fill(tint.opacity(isHighlighted ? 0.16 : 0.09))
                    }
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

// MARK: - Tactile Controls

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
                .foregroundStyle(
                    prominent ? Color.black.opacity(0.92) : Color.white.opacity(isHovered ? 0.98 : 0.76)
                )
                .frame(width: size, height: size)
                .background {
                    if prominent {
                        Circle()
                            .fill(Color.white.opacity(isHovered ? 1.0 : 0.94))
                            .shadow(color: ObsidianTheme.geminiViolet.opacity(isHovered ? 0.55 : 0.35), radius: 10, y: 1)
                    } else {
                        Circle()
                            .fill(Color.white.opacity(isHovered ? 0.16 : 0.08))
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(TactileScaleButtonStyle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.13)) { isHovered = hovering }
        }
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

// MARK: - Rainbow Fluid Waveform Equalizer

struct FluidWaveformView: View {
    let isPlaying: Bool
    let colors: [Color]
    var barCount: Int = 5
    var barWidth: CGFloat = 2.3
    var maxHeight: CGFloat = 14
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: (isPlaying && !reduceMotion) ? 1.0 / 20.0 : 1.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let gradientColors = colors.isEmpty
                ? [ObsidianTheme.geminiBlue, ObsidianTheme.geminiViolet, ObsidianTheme.geminiPink]
                : colors

            Canvas { ctx, size in
                let spacing: CGFloat = 2.2
                let totalW = CGFloat(barCount) * barWidth + CGFloat(max(0, barCount - 1)) * spacing
                let startX = (size.width - totalW) / 2
                let freqs: [Double] = [5.4, 7.2, 6.1, 8.3, 5.9, 6.8]
                let phases: [Double] = [0.2, 1.5, 2.7, 0.9, 3.6, 2.1]

                for i in 0..<barCount {
                    let level: CGFloat
                    if isPlaying && !reduceMotion {
                        let f = freqs[i % freqs.count]
                        let p = phases[i % phases.count]
                        let wave = 0.5 * sin(t * f + p) + 0.3 * sin(t * f * 1.63 + p * 1.9) + 0.2 * cos(t * 2.9 + Double(i))
                        level = CGFloat(max(0.20, min(1.0, (wave + 1.0) * 0.5)))
                    } else if isPlaying {
                        level = [0.45, 0.85, 0.65, 0.90, 0.50][i % 5]
                    } else {
                        level = 0.22
                    }

                    let h = max(barWidth, maxHeight * level)
                    let x = startX + CGFloat(i) * (barWidth + spacing)
                    let y = (size.height - h) / 2
                    let path = Path(roundedRect: CGRect(x: x, y: y, width: barWidth, height: h), cornerRadius: barWidth / 2)
                    ctx.fill(
                        path,
                        with: .linearGradient(
                            Gradient(colors: gradientColors),
                            startPoint: CGPoint(x: 0, y: 0),
                            endPoint: CGPoint(x: 0, y: size.height)
                        )
                    )
                }
            }
        }
        .frame(width: CGFloat(barCount) * (barWidth + 2.2), height: maxHeight + 2)
    }
}
