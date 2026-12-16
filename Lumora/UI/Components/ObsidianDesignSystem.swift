//
//  ObsidianDesignSystem.swift
//  Lumora
//
//  Flagship Obsidian Liquid Glass design system for macOS 26/27 Dynamic Island.
//

import AppKit
import SwiftUI

enum ObsidianTheme {
    static let obsidianBase = Color(red: 0.032, green: 0.038, blue: 0.056)
    static let pureOLED = Color(red: 0.012, green: 0.013, blue: 0.018)

    static let emerald = Color(red: 0.24, green: 0.90, blue: 0.64)
    static let amber = Color(red: 0.99, green: 0.76, blue: 0.28)
    static let coral = Color(red: 0.99, green: 0.43, blue: 0.50)
    static let sky = Color(red: 0.36, green: 0.80, blue: 1.00)
    static let violet = Color(red: 0.75, green: 0.64, blue: 1.00)

    static func providerTint(_ provider: SessionProvider) -> Color {
        switch provider {
        case .claude: return Color(red: 0.96, green: 0.56, blue: 0.38)
        case .codex: return sky
        case .opencode: return emerald
        case .cursor: return violet
        }
    }

    static let specularCardBorder = LinearGradient(
        colors: [Color.white.opacity(0.22), Color.white.opacity(0.06), Color.white.opacity(0.11)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static func shellRim(accent: Color?) -> LinearGradient {
        let mid = accent?.opacity(0.28) ?? Color.white.opacity(0.14)
        return LinearGradient(
            colors: [Color.white.opacity(0.34), mid, Color.white.opacity(0.20)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

// MARK: - Flagship Obsidian Liquid Glass Shell

struct ObsidianShellBackground: View {
    let style: NotchAppearanceStyle
    let isOpened: Bool
    let topRadius: CGFloat
    let bottomRadius: CGFloat
    let accentColors: [Color]
    let hasArtworkTint: Bool

    private var shape: NotchShape {
        NotchShape(topCornerRadius: topRadius, bottomCornerRadius: bottomRadius)
    }

    var body: some View {
        ZStack {
            // Continuous expanded material layer (fades smoothly in/out inside the SAME morphing shape)
            Group {
                switch style {
                case .liquidGlass:
                    liquidGlassSurface
                case .adaptiveArtwork:
                    ambientArtworkSurface
                case .pureBlack:
                    pureOLEDSurface
                }
            }
            .opacity(isOpened ? 1 : 0)

            // Hardware-matched pure black notch layer for closed state
            shape
                .fill(Color.black)
                .opacity(isOpened ? 0 : 1)
        }
        .clipShape(shape)
        .overlay {
            ZStack {
                NotchBottomEdge(topCornerRadius: topRadius, bottomCornerRadius: bottomRadius)
                    .stroke(Color.black.opacity(0.45), lineWidth: 1.6)

                NotchBottomEdge(topCornerRadius: topRadius, bottomCornerRadius: bottomRadius)
                    .stroke(
                        style == .pureBlack
                            ? LinearGradient(colors: [Color.white.opacity(0.20), Color.white.opacity(0.07)], startPoint: .top, endPoint: .bottom)
                            : ObsidianTheme.shellRim(accent: hasArtworkTint ? accentColors.first : nil),
                        lineWidth: 0.85
                    )
            }
            .opacity(isOpened ? 1 : 0)
        }
    }

    @ViewBuilder
    private var liquidGlassSurface: some View {
        ZStack {
            if #available(macOS 26.0, *) {
                #if compiler(>=6.2)
                shape
                    .fill(ObsidianTheme.obsidianBase.opacity(0.48))
                    .glassEffect(.regular.tint(ObsidianTheme.obsidianBase.opacity(0.38)), in: shape)
                #else
                shape.fill(.ultraThinMaterial)
                shape.fill(ObsidianTheme.obsidianBase.opacity(0.62))
                #endif
            } else {
                shape.fill(.ultraThinMaterial)
                shape.fill(ObsidianTheme.obsidianBase.opacity(0.66))
            }

            // Sculpted top specular dome gives physical curved-sapphire depth
            LinearGradient(
                colors: [Color.white.opacity(0.14), Color.white.opacity(0.03), Color.clear],
                startPoint: .top,
                endPoint: .init(x: 0.5, y: 0.45)
            )

            // Chromatic internal refraction bloom
            if hasArtworkTint, let lead = accentColors.first {
                let second = accentColors.dropFirst().first ?? ObsidianTheme.violet
                RadialGradient(
                    colors: [lead.opacity(0.34), second.opacity(0.12), .clear],
                    center: UnitPoint(x: 0.16, y: 0.22),
                    startRadius: 6,
                    endRadius: 270
                )
                .blendMode(.plusLighter)

                RadialGradient(
                    colors: [second.opacity(0.18), .clear],
                    center: UnitPoint(x: 0.86, y: 0.85),
                    startRadius: 8,
                    endRadius: 220
                )
                .blendMode(.plusLighter)
            } else {
                // Subtle sapphire-silver twilight sheen when idle
                RadialGradient(
                    colors: [ObsidianTheme.sky.opacity(0.12), ObsidianTheme.violet.opacity(0.06), .clear],
                    center: UnitPoint(x: 0.5, y: 0.0),
                    startRadius: 10,
                    endRadius: 260
                )
                .blendMode(.plusLighter)
            }
        }
    }

    @ViewBuilder
    private var ambientArtworkSurface: some View {
        ZStack {
            shape.fill(ObsidianTheme.obsidianBase)

            if hasArtworkTint, !accentColors.isEmpty {
                let c0 = accentColors[0]
                let c1 = accentColors.count > 1 ? accentColors[1] : c0
                let c2 = accentColors.count > 2 ? accentColors[2] : c1

                LinearGradient(
                    colors: [c0.opacity(0.58), c1.opacity(0.36), c2.opacity(0.24)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                RadialGradient(
                    colors: [c0.opacity(0.42), .clear],
                    center: UnitPoint(x: 0.20, y: 0.18),
                    startRadius: 10,
                    endRadius: 290
                )
                .blendMode(.plusLighter)

                LinearGradient(
                    colors: [Color.black.opacity(0.22), Color.black.opacity(0.56)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                LinearGradient(
                    colors: [Color(red: 0.10, green: 0.13, blue: 0.22), ObsidianTheme.obsidianBase],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
    }

    @ViewBuilder
    private var pureOLEDSurface: some View {
        ZStack {
            shape.fill(ObsidianTheme.pureOLED)
            LinearGradient(
                colors: [Color.white.opacity(0.065), Color.clear],
                startPoint: .top,
                endPoint: .init(x: 0.5, y: 0.30)
            )
        }
    }
}

// MARK: - Ambient Edge Prism Rim (Closed State)

struct ObsidianEdgeAura: View {
    let topRadius: CGFloat
    let bottomRadius: CGFloat
    let colors: [Color]
    let isAnimated: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: (isAnimated && !reduceMotion) ? 1.0 / 24.0 : 1.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let phase = (isAnimated && !reduceMotion) ? (sin(t * 1.5) * 0.5 + 0.5) : 0.6
            let resolved = colors.isEmpty ? [ObsidianTheme.sky, ObsidianTheme.violet, ObsidianTheme.emerald] : colors
            let gradient = LinearGradient(colors: resolved, startPoint: .leading, endPoint: .trailing)

            ZStack {
                NotchBottomEdge(topCornerRadius: topRadius, bottomCornerRadius: bottomRadius)
                    .stroke(gradient, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .blur(radius: 9)
                    .opacity(0.26 + phase * 0.30)

                NotchBottomEdge(topCornerRadius: topRadius, bottomCornerRadius: bottomRadius)
                    .stroke(gradient, style: StrokeStyle(lineWidth: 1.35, lineCap: .round))
                    .opacity(0.50 + phase * 0.38)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Sculpted Smoked Glass Card

struct GlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 16
    var isHighlighted: Bool = false
    var tint: Color? = nil

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                ZStack {
                    shape.fill(Color.white.opacity(isHighlighted ? 0.105 : 0.065))

                    // Delicate top glass sheen
                    LinearGradient(
                        colors: [Color.white.opacity(isHighlighted ? 0.09 : 0.055), .clear],
                        startPoint: .top,
                        endPoint: .init(x: 0.5, y: 0.42)
                    )
                    .clipShape(shape)

                    if let tint {
                        shape.fill(tint.opacity(isHighlighted ? 0.16 : 0.09))
                    }
                    shape.strokeBorder(ObsidianTheme.specularCardBorder, lineWidth: 0.75)
                }
            }
            .clipShape(shape)
    }
}

extension View {
    func obsidianCard(cornerRadius: CGFloat = 16, highlighted: Bool = false, tint: Color? = nil) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius, isHighlighted: highlighted, tint: tint))
    }
}

// MARK: - Tactile Glass Icon Button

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
                    prominent
                        ? Color.black.opacity(0.90)
                        : Color.white.opacity(isHovered ? 0.98 : 0.76)
                )
                .frame(width: size, height: size)
                .background {
                    if prominent {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(isHovered ? 1.0 : 0.95), Color.white.opacity(isHovered ? 0.90 : 0.82)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .shadow(color: Color.white.opacity(isHovered ? 0.32 : 0.18), radius: 8, y: 2)
                    } else {
                        Circle()
                            .fill(Color.white.opacity(isHovered ? 0.16 : 0.07))
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.white.opacity(isHovered ? 0.24 : 0.11), lineWidth: 0.65)
                            )
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(TactileScaleButtonStyle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) { isHovered = hovering }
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

// MARK: - Organic Fluid Waveform Equalizer

struct FluidWaveformView: View {
    let isPlaying: Bool
    let colors: [Color]
    var barCount: Int = 5
    var barWidth: CGFloat = 2.2
    var maxHeight: CGFloat = 13
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: (isPlaying && !reduceMotion) ? 1.0 / 30.0 : 1.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let gradientColors = colors.isEmpty ? [Color.white, Color.white.opacity(0.65)] : colors

            Canvas { ctx, size in
                let spacing: CGFloat = 2.0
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
                            endPoint: CGPoint(x: size.width, y: size.height)
                        )
                    )
                }
            }
        }
        .frame(width: CGFloat(barCount) * (barWidth + 2.0), height: maxHeight + 2)
    }
}
