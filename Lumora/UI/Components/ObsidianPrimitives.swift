//
//  ObsidianPrimitives.swift
//  Lumora
//
//  Shared lightweight SwiftUI primitives: GeometryReader-free progress bars,
//  unified subpage navigation chrome, segmented controls, pills, empty states,
//  and Settings rows.
//

import SwiftUI

struct NotchBackButton: View {
    @ObservedObject private var l10n = LocalizationManager.shared
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left").font(.system(size: 9.5, weight: .bold))
                Text(l10n.t("返回", "Back")).font(.system(size: 11, weight: .semibold))
            }
            .lineLimit(1).fixedSize()
            .foregroundStyle(Color.white.opacity(0.84))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Color.white.opacity(0.08), in: Capsule())
        }
        .buttonStyle(TactileScaleButtonStyle())
    }
}

struct NotchNavChip: View {
    let icon: String
    let title: String
    var highlighted: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3.5) {
                Image(systemName: icon).font(.system(size: 9, weight: .semibold))
                Text(title).font(.system(size: 10, weight: .semibold))
            }
            .lineLimit(1).fixedSize()
            .foregroundStyle(highlighted ? ObsidianTheme.geminiCyan.opacity(0.86) : Color.white.opacity(0.62))
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(highlighted ? ObsidianTheme.geminiViolet.opacity(0.16) : Color.white.opacity(0.06), in: Capsule())
        }
        .buttonStyle(TactileScaleButtonStyle())
    }
}

/// GeometryReader-free horizontal progress bar using GPU scaleEffect (zero layout passes).
struct ObsidianProgressBar<Fill: ShapeStyle>: View {
    let ratio: Double
    let fill: Fill
    var trackOpacity: Double = 0.09
    var height: CGFloat = 4
    var minVisibleRatio: Double = 0.02

    var body: some View {
        let clamped = min(1.0, max(0.0, ratio))
        ZStack(alignment: .leading) {
            Capsule().fill(Color.white.opacity(trackOpacity))
            if clamped > 0 {
                Capsule().fill(fill)
                    .scaleEffect(x: CGFloat(max(minVisibleRatio, clamped)), y: 1, anchor: .leading)
            }
        }
        .frame(height: height)
    }
}

struct ObsidianSegmentedControl<Option: Identifiable & Equatable>: View {
    let options: [Option]
    let selection: Option
    var activeFill: Color = ObsidianTheme.geminiViolet.opacity(0.32)
    var fontSize: CGFloat = 10
    var hPad: CGFloat = 8
    var vPad: CGFloat = 3.5
    let label: (Option) -> String
    let onSelect: (Option) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { item in
                let selected = (selection == item)
                Button { onSelect(item) } label: {
                    Text(label(item))
                        .font(.system(size: fontSize, weight: .semibold))
                        .lineLimit(1).fixedSize()
                        .foregroundStyle(selected ? .white : Color.white.opacity(0.46))
                        .padding(.horizontal, hPad).padding(.vertical, vPad)
                        .background(Capsule().fill(selected ? activeFill : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Color.white.opacity(0.06), in: Capsule())
    }
}

struct ObsidianBadgePill: View {
    let text: String
    var foreground: Color = .white.opacity(0.85)
    var background: Color = .white.opacity(0.12)
    var fontSize: CGFloat = 9
    var monospaced: Bool = true

    var body: some View {
        Text(text)
            .font(.system(size: fontSize, weight: .semibold, design: monospaced ? .monospaced : .default))
            .lineLimit(1).fixedSize()
            .foregroundStyle(foreground)
            .padding(.horizontal, 5.5).padding(.vertical, 1.5)
            .background(background, in: Capsule())
    }
}

struct MetricDotLabel: View {
    let color: Color
    let text: String
    var dotSize: CGFloat = 4.5
    var fontSize: CGFloat = 9.5

    var body: some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: dotSize, height: dotSize)
            Text(text)
                .font(.system(size: fontSize, design: .monospaced))
                .foregroundStyle(.white.opacity(0.52))
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .monospacedDigit()
        }
    }
}

struct ObsidianEmptyStateCard: View {
    let icon: String
    let iconColor: Color
    let title: String
    let subtitle: String
    var minHeight: CGFloat = 164
    var highlighted: Bool = false
    var tint: Color? = nil

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(iconColor)
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.88))
            Text(subtitle)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.42))
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: minHeight)
        .obsidianCard(cornerRadius: 13, highlighted: highlighted, tint: tint)
    }
}

// MARK: - Shared Settings Primitives

struct SettingsActionRow<Trailing: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack {
            Label(title, systemImage: icon)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
            Spacer()
            trailing()
        }
        .padding(.horizontal, 13).padding(.vertical, 9)
    }
}

struct SettingsToggleRow: View {
    let title: String
    let icon: String
    @Binding var isOn: Bool

    var body: some View {
        SettingsActionRow(title: title, icon: icon) {
            Toggle("", isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
}

struct SettingsRowDivider: View {
    var leading: CGFloat = 38
    var body: some View {
        Rectangle().fill(.white.opacity(0.07)).frame(height: 0.6).padding(.leading, leading)
    }
}
