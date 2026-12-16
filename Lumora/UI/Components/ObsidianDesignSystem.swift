//
//  ObsidianDesignSystem.swift
//  Lumora
//
//  Obsidian Liquid Glass design system for macOS 26/27 Dynamic Island.
//

import AppKit
import SwiftUI

enum ObsidianTheme {
    // Deep smoked obsidian bases
    static let obsidianBase = Color(red: 0.035, green: 0.040, blue: 0.055)
    static let pureOLED = Color(red: 0.015, green: 0.016, blue: 0.022)

    // Refined semantic accents
    static let emerald = Color(red: 0.25, green: 0.88, blue: 0.62)
    static let amber = Color(red: 0.98, green: 0.75, blue: 0.28)
    static let coral = Color(red: 0.98, green: 0.44, blue: 0.50)
    static let sky = Color(red: 0.36, green: 0.78, blue: 0.99)
    static let violet = Color(red: 0.74, green: 0.64, blue: 1.00)

    static func providerTint(_ provider: SessionProvider) -> Color {
        switch provider {
        case .claude: return Color(red: 0.95, green: 0.55, blue: 0.38)
        case .codex: return sky
        case .opencode: return emerald
        case .cursor: return violet
        }
    }

    // Specular glass borders
    static let specularCardBorder = LinearGradient(
        colors: [Color.white.opacity(0.16), Color.white.opacity(0.05), Color.white.opacity(0.09)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let specularShellRim = LinearGradient(
        colors: [Color.white.opacity(0.28), Color.white.opacity(0.10), Color.white.opacity(0.18)],
        startPoint: .top,
        endPoint: .bottom
    )
}

// MARK: - Obsidian Glass Shell Background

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
            if !isOpened {
                shape.fill(Color.black)
            } else {
                switch style {
                case .liquidGlass:
                    liquidGlassSurface
                case .adaptiveArtwork:
                    ambientArtworkSurface
                case .pureBlack:
                    pureOLEDSurface
                }
            }
        }
        .clipShape(shape)
        .overlay {
            if isOpened {
                NotchBottomEdge(topCornerRadius: topRadius, bottomCornerRadius: bottomRadius)
                    .stroke(
                        style == .pureBlack
                            ? LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.06)], startPoint: .top, endPoint: .bottom)
                            : ObsidianTheme.specularShellRim,
                        lineWidth: 0.75
                    )
            }
        }
    }

    @ViewBuilder
    private var liquidGlassSurface: some View {
        ZStack {
            if #available(macOS 26.0, *) {
                #if compiler(>=6.2)
                shape
                    .fill(ObsidianTheme.obsidianBase.opacity(0.76))
                    .glassEffect(.regular.tint(ObsidianTheme.obsidianBase.opacity(0.55)), in: shape)
                #else
                shape.fill(.ultraThinMaterial)
                shape.fill(ObsidianTheme.obsidianBase.opacity(0.76))
                #endif
            } else {
                shape.fill(.ultraThinMaterial)
                shape.fill(ObsidianTheme.obsidianBase.opacity(0.80))
            }

            // Atmospheric top sheen for optical glass thickness
            LinearGradient(
                colors: [Color.white.opacity(0.09), Color.white.opacity(0.02), Color.clear],
                startPoint: .top,
                endPoint: .center
            )

            // Subtle album-art chromatic refraction inside smoked glass
            if hasArtworkTint, let lead = accentColors.first {
                let secondary = accentColors.dropFirst().first ?? lead
                RadialGradient(
                    colors: [lead.opacity(0.24), secondary.opacity(0.09), .clear],
                    center: UnitPoint(x: 0.18, y: 0.25),
                    startRadius: 8,
                    endRadius: 240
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
                    colors: [c0.opacity(0.45), c1.opacity(0.28), c2.opacity(0.18)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                RadialGradient(
                    colors: [c0.opacity(0.32), .clear],
                    center: .topLeading,
                    startRadius: 10,
                    endRadius: 280
                )
                .blendMode(.plusLighter)

                // Smoked velvet vignette keeps typography ultra-legible
                LinearGradient(
                    colors: [Color.black.opacity(0.28), Color.black.opacity(0.58)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                LinearGradient(
                    colors: [Color.white.opacity(0.07), Color.clear],
                    startPoint: .top,
                    endPoint: .center
                )
            }
        }
    }

    @ViewBuilder
    private var pureOLEDSurface: some View {
        ZStack {
            shape.fill(ObsidianTheme.pureOLED)
            LinearGradient(
                colors: [Color.white.opacity(0.045), Color.clear],
                startPoint: .top,
                endPoint: .init(x: 0.5, y: 0.35)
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
            let phase = (isAnimated && !reduceMotion) ? (sin(t * 1.4) * 0.5 + 0.5) : 0.55
            let resolved = colors.isEmpty ? [ObsidianTheme.sky, ObsidianTheme.violet, ObsidianTheme.emerald] : colors
            let gradient = LinearGradient(colors: resolved, startPoint: .leading, endPoint: .trailing)

            ZStack {
                // Soft downward ambient spill
                NotchBottomEdge(topCornerRadius: topRadius, bottomCornerRadius: bottomRadius)
                    .stroke(gradient, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .blur(radius: 8)
                    .opacity(0.24 + phase * 0.28)

                // Crisp jewel-like optical hairline
                NotchBottomEdge(topCornerRadius: topRadius, bottomCornerRadius: bottomRadius)
                    .stroke(gradient, style: StrokeStyle(lineWidth: 1.25, lineCap: .round))
                    .opacity(0.45 + phase * 0.35)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Smoked Glass Surface Card Modifier

struct GlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 16
    var isHighlighted: Bool = false
    var tint: Color? = nil

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                ZStack {
                    shape.fill(Color.white.opacity(isHighlighted ? 0.09 : 0.055))
                    if let tint {
                        shape.fill(tint.opacity(isHighlighted ? 0.14 : 0.08))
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
                .foregroundStyle(Color.white.opacity(prominent ? 0.98 : (isHovered ? 0.96 : 0.72)))
                .frame(width: size, height: size)
                .background {
                    Circle()
                        .fill(Color.white.opacity(prominent ? (isHovered ? 0.24 : 0.16) : (isHovered ? 0.13 : 0.05)))
                        .overlay(
                            Circle()
                                .strokeBorder(
                                    Color.white.opacity(prominent ? 0.26 : (isHovered ? 0.18 : 0.08)),
                                    lineWidth: 0.65
                                )
                        )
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
            .scaleEffect(configuration.isPressed ? 0.91 : 1.0)
            .animation(.spring(duration: 0.20, bounce: 0.35), value: configuration.isPressed)
    }
}

// MARK: - Organic Fluid Waveform Equalizer (Pure SwiftUI Canvas)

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
                        let normalized = max(0.18, min(1.0, (wave + 1.0) * 0.5))
                        level = CGFloat(normalized)
                    } else if isPlaying {
                        level = [0.45, 0.85, 0.65, 0.90, 0.50][i % 5]
                    } else {
                        level = 0.22
                    }

                    let h = max(barWidth, maxHeight * level)
                    let x = startX + CGFloat(i) * (barWidth + spacing)
                    let y = (size.height - h) / 2
                    let rect = CGRect(x: x, y: y, width: barWidth, height: h)
                    let path = Path(roundedRect: rect, cornerRadius: barWidth / 2)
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
