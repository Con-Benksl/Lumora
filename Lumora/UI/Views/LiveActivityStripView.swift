//
//  LiveActivityStripView.swift
//  Lumora
//

import SwiftUI

struct LiveActivityStripView: View {
    @ObservedObject var store: LiveActivityStore

    var body: some View {
        VStack(spacing: 6) {
            ForEach(store.activities.prefix(2)) { item in
                LiveActivityCardRow(item: item) {
                    withAnimation(.easeOut(duration: 0.18)) { store.dismiss(id: item.id) }
                }
            }
        }
    }
}

private struct LiveActivityCardRow: View {
    let item: LiveActivityItem
    let onDismiss: () -> Void
    @State private var isHovered = false

    private var accent: Color {
        switch item.status {
        case .running:   return ObsidianTheme.geminiCyan
        case .success:   return ObsidianTheme.emerald
        case .error:     return ObsidianTheme.coral
        case .dismissed: return .white
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Image(systemName: item.icon).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(accent)
                Text(item.title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(0.92)).lineLimit(1)
                if let sub = item.subtitle, !sub.isEmpty {
                    Text("· \(sub)").font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.48)).lineLimit(1)
                }
                Spacer(minLength: 6)
                if isHovered {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold)).foregroundStyle(.white.opacity(0.65))
                            .frame(width: 18, height: 18).background(.white.opacity(0.10), in: Circle())
                    }.buttonStyle(.plain)
                } else if let progress = item.progress {
                    Text("\(Int((progress * 100).rounded()))%").font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(accent).monospacedDigit()
                }
            }

            if let progress = item.progress {
                ObsidianProgressBar(
                    ratio: progress,
                    fill: item.status == .running ? AnyShapeStyle(ObsidianTheme.geminiLinear) : AnyShapeStyle(accent),
                    trackOpacity: 0.08, height: 3.5
                )
                .animation(.easeOut(duration: 0.22), value: progress)
            } else if item.status == .running {
                GeminiFlowingRibbonView(isAnimating: true).frame(height: 3.5).clipShape(Capsule())
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .obsidianCard(cornerRadius: 11, highlighted: item.status != .running, tint: accent)
        .onHover { hovering in withAnimation(.easeOut(duration: 0.12)) { isHovered = hovering } }
    }
}
