//
//  MusicCardView.swift
//  Lumora
//
//  Studio-grade Obsidian Liquid Glass now-playing card.
//

import AppKit
import SwiftUI

struct MusicCardView: View {
    @ObservedObject var musicManager: MusicManager
    let onOpenSourceApp: () -> Void

    @State private var isHoveringTrack = false
    @State private var keyMonitor: Any?

    private var accentColors: [Color] {
        musicManager.hasArtworkGradient
            ? musicManager.artworkGradient.map(Color.init(nsColor:))
            : [Color.white.opacity(0.95), Color.white.opacity(0.65)]
    }

    private var leadAccent: Color {
        accentColors.first ?? .white
    }

    var body: some View {
        HStack(spacing: 14) {
            artworkHero

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(primaryTitle)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.96))
                                .lineLimit(1)

                            if musicManager.playbackState.isPlaying {
                                FluidWaveformView(
                                    isPlaying: true,
                                    colors: accentColors,
                                    barCount: 4,
                                    barWidth: 2.0,
                                    maxHeight: 10
                                )
                            }
                        }

                        Text(secondarySubtitle)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.55))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    transportControls
                }

                progressRail
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 12)
        .obsidianCard(cornerRadius: 18, tint: musicManager.hasArtworkGradient ? leadAccent : nil)
        .onAppear { installKeyMonitor() }
        .onDisappear { removeKeyMonitor() }
    }

    // MARK: - Artwork Hero

    private var artworkHero: some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return Button(action: onOpenSourceApp) {
            ZStack {
                // Soft ambient chromatic bleed behind album cover
                if let image = musicManager.albumArt {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 64, height: 64)
                        .blur(radius: 14)
                        .opacity(musicManager.playbackState.isPlaying ? 0.55 : 0.25)
                        .scaleEffect(1.08)
                }

                ZStack(alignment: .bottomTrailing) {
                    Group {
                        if let image = musicManager.albumArt {
                            Image(nsImage: image)
                                .resizable()
                                .scaledToFill()
                        } else {
                            ZStack {
                                Color.white.opacity(0.08)
                                Image(systemName: musicManager.fallbackSymbolName)
                                    .font(.system(size: 22, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.7))
                            }
                        }
                    }
                    .frame(width: 66, height: 66)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(Color.white.opacity(0.20), lineWidth: 0.65))
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 4)

                    if let icon = musicManager.sourceApp?.icon {
                        Image(nsImage: icon)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 15, height: 15)
                            .padding(2.5)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
                            )
                            .padding(3)
                    }
                }
            }
            .frame(width: 66, height: 66)
        }
        .buttonStyle(TactileScaleButtonStyle())
        .help("Open \(musicManager.sourceApp?.displayName ?? "Music App") (⌃O)")
    }

    // MARK: - Transport Controls

    private var transportControls: some View {
        HStack(spacing: 7) {
            GlassCircleButton(
                systemName: "backward.fill",
                size: 26,
                iconSize: 10,
                helpText: "Previous (⌃⌘←)",
                action: musicManager.previousTrack
            )

            GlassCircleButton(
                systemName: musicManager.playbackState.isPlaying ? "pause.fill" : "play.fill",
                size: 34,
                iconSize: 13,
                prominent: true,
                helpText: "Play / Pause (Space)",
                action: { musicManager.togglePlayPause(displayedTime: displayedElapsedTime(at: Date())) }
            )

            GlassCircleButton(
                systemName: "forward.fill",
                size: 26,
                iconSize: 10,
                helpText: "Next (⌃⌘→)",
                action: musicManager.nextTrack
            )
        }
    }

    // MARK: - Precision Progress Rail

    private var progressRail: some View {
        TimelineView(.animation(minimumInterval: musicManager.playbackState.isPlaying ? 0.25 : 1.0)) { timeline in
            let elapsed = displayedElapsedTime(at: timeline.date)
            let fraction = progressFraction(for: elapsed)
            let barHeight: CGFloat = isHoveringTrack ? 4.5 : 3.0

            VStack(spacing: 5) {
                GeometryReader { geo in
                    let filledWidth = max(0, geo.size.width * fraction)
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.14))
                            .frame(height: barHeight)

                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: musicManager.hasArtworkGradient
                                        ? [leadAccent.opacity(0.85), Color.white.opacity(0.95)]
                                        : [Color.white.opacity(0.75), Color.white.opacity(0.98)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: filledWidth, height: barHeight)
                            .shadow(color: leadAccent.opacity(0.45), radius: 4)
                    }
                    .frame(maxHeight: .infinity, alignment: .center)
                }
                .frame(height: 8)
                .contentShape(Rectangle())
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.15)) { isHoveringTrack = hovering }
                }

                HStack {
                    Text(formatTime(elapsed))
                    Spacer()
                    Text(formatTime(musicManager.playbackState.duration))
                }
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.white.opacity(0.42))
            }
        }
    }

    // MARK: - Helpers & Keyboard Shortcuts

    private var primaryTitle: String {
        trimmed(musicManager.playbackState.title)
            ?? trimmed(musicManager.playbackState.artist)
            ?? "Nothing Playing"
    }

    private var secondarySubtitle: String {
        let candidates = [trimmed(musicManager.playbackState.artist), trimmed(musicManager.playbackState.album)]
            .compactMap { $0 }
            .filter { $0 != primaryTitle }
        return candidates.isEmpty ? "Unknown Artist" : candidates.joined(separator: " · ")
    }

    private func trimmed(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    private func displayedElapsedTime(at date: Date) -> TimeInterval {
        let s = musicManager.playbackState
        let raw = s.isPlaying ? s.currentTime + max(0, date.timeIntervalSince(s.lastUpdated)) * s.playbackRate : s.currentTime
        return s.duration > 0 ? min(max(0, raw), s.duration) : max(0, raw)
    }

    private func progressFraction(for elapsed: TimeInterval) -> Double {
        guard musicManager.playbackState.duration > 0 else { return 0 }
        return min(max(elapsed / musicManager.playbackState.duration, 0), 1)
    }

    private func formatTime(_ time: TimeInterval) -> String {
        let s = max(Int(time.rounded()), 0)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak musicManager] event in
            guard let musicManager, musicManager.isVisible, NSApp.keyWindow is NotchPanel else { return event }
            if let responder = event.window?.firstResponder,
               responder.isKind(of: NSTextView.self) || responder.isKind(of: NSTextField.self) {
                return event
            }
            if event.keyCode == 49 {
                musicManager.togglePlayPause()
                return nil
            }
            let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if mods == [.command, .control] {
                if event.keyCode == 123 { musicManager.previousTrack(); return nil }
                if event.keyCode == 124 { musicManager.nextTrack(); return nil }
            }
            if mods == .control && event.keyCode == 31 {
                onOpenSourceApp()
                return nil
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }
}
