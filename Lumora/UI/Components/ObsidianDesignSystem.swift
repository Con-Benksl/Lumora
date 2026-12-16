//
//  ObsidianDesignSystem.swift
//  Lumora
//
//  GPU-accelerated Gemini Rainbow Pulse & Prism Ribbon design system.
//

import AppKit
import QuartzCore
import SwiftUI

enum ObsidianTheme {
    // Seamless hardware velvet black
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

    static let geminiNSColors: [NSColor] = [
        NSColor(srgbRed: 0.259, green: 0.522, blue: 0.957, alpha: 1),
        NSColor(srgbRed: 0.388, green: 0.400, blue: 0.945, alpha: 1),
        NSColor(srgbRed: 0.659, green: 0.333, blue: 0.969, alpha: 1),
        NSColor(srgbRed: 0.925, green: 0.282, blue: 0.600, alpha: 1),
        NSColor(srgbRed: 0.976, green: 0.451, blue: 0.086, alpha: 1),
        NSColor(srgbRed: 0.133, green: 0.827, blue: 0.933, alpha: 1),
        NSColor(srgbRed: 0.259, green: 0.522, blue: 0.957, alpha: 1),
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
        TimelineView(.animation(minimumInterval: (animate && !reduceMotion) ? 1.0 / 30.0 : 1.0)) { timeline in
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
                .scaleEffect(0.90 + 0.18 * pulse)
                .rotationEffect(.degrees(angle))
                .shadow(color: ObsidianTheme.geminiViolet.opacity(0.55 * pulse + 0.2), radius: 5)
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

// MARK: - 120Hz CoreAnimation Conic Rainbow Spinner (Zero SwiftUI Timer Overhead)

struct GeminiConicGradientView: NSViewRepresentable {
    let isAnimating: Bool
    var cycleDuration: TimeInterval = 4.6

    func makeNSView(context: Context) -> ConicRainbowNSView {
        let view = ConicRainbowNSView(cycleDuration: cycleDuration)
        view.setAnimating(isAnimating)
        return view
    }

    func updateNSView(_ view: ConicRainbowNSView, context: Context) {
        view.setCycleDuration(cycleDuration)
        view.setAnimating(isAnimating)
    }

    static func dismantleNSView(_ view: ConicRainbowNSView, coordinator: ()) {
        view.setAnimating(false)
    }
}

final class ConicRainbowNSView: NSView {
    private let gradient = CAGradientLayer()
    private var isAnimating = false
    private var cycleDuration: TimeInterval

    init(cycleDuration: TimeInterval) {
        self.cycleDuration = cycleDuration
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        gradient.type = .conic
        gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        gradient.endPoint = CGPoint(x: 1.0, y: 0.5)
        gradient.colors = ObsidianTheme.geminiNSColors.map(\.cgColor)
        layer?.addSublayer(gradient)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let side = max(bounds.width, bounds.height) * 1.55
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        gradient.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncAnimation()
    }

    func setCycleDuration(_ duration: TimeInterval) {
        guard abs(cycleDuration - duration) > 0.1 else { return }
        cycleDuration = duration
        gradient.removeAnimation(forKey: "geminiSpin")
        syncAnimation()
    }

    func setAnimating(_ value: Bool) {
        isAnimating = value
        syncAnimation()
    }

    private func syncAnimation() {
        guard isAnimating, window != nil else {
            gradient.removeAnimation(forKey: "geminiSpin")
            return
        }
        guard gradient.animation(forKey: "geminiSpin") == nil else { return }
        let anim = CABasicAnimation(keyPath: "transform.rotation.z")
        anim.fromValue = 0
        anim.toValue = -2.0 * Double.pi
        anim.duration = cycleDuration
        anim.repeatCount = .infinity
        anim.timingFunction = CAMediaTimingFunction(name: .linear)
        let now = CACurrentMediaTime()
        anim.beginTime = gradient.convertTime(now - now.truncatingRemainder(dividingBy: cycleDuration), from: nil)
        gradient.add(anim, forKey: "geminiSpin")
    }
}

// MARK: - Flowing Horizontal Prism Ribbon (Style B)

struct GeminiFlowingRibbonView: View {
    let isAnimating: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: (isAnimating && !reduceMotion) ? 1.0 / 30.0 : 1.0)) { timeline in
            let t = (isAnimating && !reduceMotion) ? timeline.date.timeIntervalSinceReferenceDate : 0
            let shift = CGFloat((t * 0.28).truncatingRemainder(dividingBy: 1.0))

            GeometryReader { geo in
                let w = max(1, geo.size.width)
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
                .frame(width: w, height: geo.size.height)
            }
        }
    }
}

// MARK: - Expanding Rhythmic Pulse Wave (Style A Outer Heartbeat)

struct GeminiPulseWaveOverlay: View {
    let topRadius: CGFloat
    let bottomRadius: CGFloat
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if active && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                let period = 2.6
                let progress = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
                let eased = 1 - pow(1 - progress, 2.4)
                let fade = max(0, (1 - eased) * 0.52)

                NotchBottomEdge(topCornerRadius: topRadius, bottomCornerRadius: bottomRadius)
                    .stroke(ObsidianTheme.geminiLinear, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    .scaleEffect(x: 1.0 + 0.045 * eased, y: 1.0 + 0.09 * eased, anchor: .top)
                    .opacity(fade)
                    .blur(radius: 1.5 + 3.0 * eased)
            }
            .allowsHitTesting(false)
        }
    }
}

// MARK: - Inner Hardware Core & Internal Upward Light Sheen

struct GeminiHardwareCore: View {
    let style: NotchAppearanceStyle
    let isOpened: Bool
    let isPulsing: Bool
    let topRadius: CGFloat
    let bottomRadius: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = NotchShape(topCornerRadius: topRadius, bottomCornerRadius: bottomRadius)
        ZStack {
            // Pure hardware-matched velvet black core — zero gray seam with MacBook notch
            shape.fill(isOpened ? ObsidianTheme.velvetCore : ObsidianTheme.hardwareBlack)

            // Delicate upward chromatic reflection from bottom edge when opened
            if isOpened && style != .pureBlack {
                if style == .prismRibbon {
                    VStack {
                        Spacer()
                        GeminiFlowingRibbonView(isAnimating: isPulsing)
                            .frame(height: 36)
                            .blur(radius: 20)
                            .opacity(0.24)
                    }
                    .clipShape(shape)
                } else {
                    VStack {
                        Spacer()
                        RadialGradient(
                            colors: [
                                ObsidianTheme.geminiViolet.opacity(0.18),
                                ObsidianTheme.geminiBlue.opacity(0.08),
                                .clear
                            ],
                            center: UnitPoint(x: 0.5, y: 1.15),
                            startRadius: 8,
                            endRadius: 180
                        )
                        .frame(height: 80)
                    }
                    .clipShape(shape)
                }
            }
        }
    }
}

// MARK: - Precision Inner Border & Outer Plasma Aura (Applied Around Clipped Panel)

struct GeminiShellBorderOverlay: View {
    let style: NotchAppearanceStyle
    let isOpened: Bool
    let isPulsing: Bool
    let isFast: Bool
    let topRadius: CGFloat
    let bottomRadius: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let edge = NotchBottomEdge(topCornerRadius: topRadius, bottomCornerRadius: bottomRadius)
        Group {
            switch style {
            case .geminiPlasma:
                if isOpened || isPulsing {
                    GeminiConicGradientView(isAnimating: !reduceMotion, cycleDuration: isFast ? 3.0 : 4.8)
                        .mask {
                            edge.stroke(.white, style: StrokeStyle(lineWidth: isOpened ? 1.8 : 1.5, lineCap: .round, lineJoin: .round))
                        }
                        .opacity(isOpened ? 0.95 : 0.88)
                }
            case .prismRibbon:
                if isOpened || isPulsing {
                    ZStack {
                        // Subtle titanium side contour
                        edge.stroke(
                            LinearGradient(
                                colors: [Color.white.opacity(0.14), Color.white.opacity(0.05), .clear],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.85
                        )

                        // Concentrated high-energy flowing Gemini ribbon along the bottom curve
                        GeminiFlowingRibbonView(isAnimating: !reduceMotion)
                            .mask {
                                edge.stroke(.white, style: StrokeStyle(lineWidth: isOpened ? 2.6 : 2.0, lineCap: .round, lineJoin: .round))
                                    .mask(
                                        LinearGradient(
                                            colors: [.clear, .clear, .white.opacity(0.65), .white],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                            }
                    }
                }
            case .pureBlack:
                if isOpened {
                    edge.stroke(
                        LinearGradient(colors: [Color.white.opacity(0.18), Color.white.opacity(0.06)], startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.75
                    )
                }
            }
        }
        .allowsHitTesting(false)
    }
}

struct GeminiOuterAuraBackground: View {
    let style: NotchAppearanceStyle
    let isOpened: Bool
    let isPulsing: Bool
    let isFast: Bool
    let topRadius: CGFloat
    let bottomRadius: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let edge = NotchBottomEdge(topCornerRadius: topRadius, bottomCornerRadius: bottomRadius)
        let pad: CGFloat = 34

        ZStack {
            if style == .geminiPlasma && (isOpened || isPulsing) {
                TimelineView(.animation(minimumInterval: !reduceMotion ? 1.0 / 24.0 : 1.0)) { timeline in
                    let breath = !reduceMotion ? (sin(timeline.date.timeIntervalSinceReferenceDate * 2.1) * 0.5 + 0.5) : 0.6
                    GeminiConicGradientView(isAnimating: !reduceMotion, cycleDuration: isFast ? 3.0 : 4.8)
                        .mask {
                            edge
                                .stroke(.white, style: StrokeStyle(lineWidth: isOpened ? 10 : 7, lineCap: .round, lineJoin: .round))
                                .padding(pad)
                        }
                        .blur(radius: isOpened ? 16 : 11)
                        .opacity((isOpened ? 0.34 : 0.46) + breath * 0.24)
                }

                GeminiPulseWaveOverlay(
                    topRadius: topRadius,
                    bottomRadius: bottomRadius,
                    active: isPulsing
                )
                .padding(pad)
            } else if style == .prismRibbon && (isOpened || isPulsing) {
                TimelineView(.animation(minimumInterval: !reduceMotion ? 1.0 / 24.0 : 1.0)) { timeline in
                    let breath = !reduceMotion ? (sin(timeline.date.timeIntervalSinceReferenceDate * 2.2) * 0.5 + 0.5) : 0.6
                    GeminiFlowingRibbonView(isAnimating: !reduceMotion)
                        .mask {
                            edge
                                .stroke(.white, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                                .mask(
                                    LinearGradient(
                                        colors: [.clear, .clear, .white.opacity(0.55), .white],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .padding(pad)
                        }
                        .blur(radius: 14)
                        .opacity(0.42 + breath * 0.28)
                }
            }
        }
        .padding(-pad)
        .allowsHitTesting(false)
    }
}

// MARK: - Subtle Surface Card Modifier (Only for Settings & Inspector)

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
        TimelineView(.animation(minimumInterval: (isPlaying && !reduceMotion) ? 1.0 / 30.0 : 1.0)) { timeline in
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
