//
//  MusicCardView.swift
//  Lumora
//
//  Cinematic Apple Music / visionOS Liquid Glass now-playing stage.
//

import AppKit
import SwiftUI

struct MusicCardView: View {
    @ObservedObject var musicManager: MusicManager
    let onOpenSourceApp: () -> Void

    @State private var isHoveringTrack = false
    @State private var isHoveringArtwork = false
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
        let cardShape = RoundedRectangle(cornerRadius: 20, style: .continuous)

        VStack(spacing: 12) {
            HStack(spacing: 14) {
                artworkHero

                VStack(alignment: .leading, spacing: 10) {
                    // Track identity + live equalizer
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2.5) {
                            Text(primaryTitle)
                                .font(.system(size: 14.5, weight: .semibold))
                                .tracking(-0.2)
                                .foregroundStyle(Color.white.opacity(0.98))
                                .lineLimit(1)

                            Text(secondarySubtitle)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.60))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        FluidWaveformView(
                            isPlaying: musicManager.playbackState.isPlaying,
                            colors: accentColors,
                            barCount: 5,
                            barWidth: 2.1,
                            maxHeight: 13
                        )
                        .padding(.top, 2)
                    }

                    // Sculpted transport cluster
                    HStack(spacing: 10) {
                        GlassCircleButton(
                            systemName: "backward.fill",
                            size: 28,
                            iconSize: 10.5,
                            helpText: "Previous (⌃⌘←)",
                            action: musicManager.previousTrack
                        )

                        GlassCircleButton(
                            systemName: musicManager.playbackState.isPlaying ? "pause.fill" : "play.fill",
                            size: 36,
                            iconSize: 13.5,
                            prominent: true,
                            helpText: "Play / Pause (Space)",
                            action: { musicManager.togglePlayPause(displayedTime: displayedElapsedTime(at: Date())) }
                        )

                        GlassCircleButton(
                            systemName: "forward.fill",
                            size: 28,
                            iconSize: 10.5,
                            helpText: "Next (⌃⌘→)",
                            action: musicManager.nextTrack
                        )

                        Spacer()

                        if let appName = musicManager.sourceApp?.displayName {
                            Button(action: onOpenSourceApp) {
                                Text(appName)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Color.white.opacity(0.56))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.white.opacity(0.08), in: Capsule())
                                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
                            }
                            .buttonStyle(TactileScaleButtonStyle())
                            .help("Open \(appName) (⌃O)")
                        }
                    }
                }
            }

            progressRail
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .background {
            ZStack {
                // Soft blurred album art ambience fused inside the glass card
                if let image = musicManager.albumArt {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: 28)
                        .scaleEffect(1.25)
                        .opacity(musicManager.playbackState.isPlaying ? 0.28 : 0.16)
                }

                cardShape.fill(Color.black.opacity(0.32))

                LinearGradient(
                    colors: [Color.white.opacity(0.10), Color.white.opacity(0.02), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )

                cardShape.strokeBorder(ObsidianTheme.specularCardBorder, lineWidth: 0.8)
            }
            .clipShape(cardShape)
        }
        .onAppear { installKeyMonitor() }
        .onDisappear { removeKeyMonitor() }
    }

    // MARK: - Artwork Hero

    private var artworkHero: some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        return Button(action: onOpenSourceApp) {
            ZStack {
                if let image = musicManager.albumArt {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 72, height: 72)
                        .blur(radius: 16)
                        .opacity(musicManager.playbackState.isPlaying ? 0.62 : 0.26)
                        .scaleEffect(1.10)
                }

                ZStack(alignment: .bottomTrailing) {
                    Group {
                        if let image = musicManager.albumArt {
                            Image(nsImage: image)
                                .resizable()
                                .scaledToFill()
                        } else {
                            ZStack {
                                Color.white.opacity(0.09)
                                Image(systemName: musicManager.fallbackSymbolName)
                                    .font(.system(size: 24, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.75))
                            }
                        }
                    }
                    .frame(width: 74, height: 74)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(Color.white.opacity(0.26), lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.42), radius: 10, y: 5)

                    if let icon = musicManager.sourceApp?.icon {
                        Image(nsImage: icon)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 16, height: 16)
                            .padding(2.5)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 5.5, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5)
                            )
                            .padding(3.5)
                    }
                }
            }
            .frame(width: 74, height: 74)
            .scaleEffect(isHoveringArtwork ? 1.035 : 1.0)
            .animation(.spring(duration: 0.26, bounce: 0.25), value: isHoveringArtwork)
        }
        .buttonStyle(TactileScaleButtonStyle())
        .onHover { isHoveringArtwork = $0 }
        .help("Open \(musicManager.sourceApp?.displayName ?? "Music App") (⌃O)")
    }

    // MARK: - Precision Glowing Progress Rail

    private var progressRail: some View {
        TimelineView(.animation(minimumInterval: musicManager.playbackState.isPlaying ? 0.25 : 1.0)) { timeline in
            let elapsed = displayedElapsedTime(at: timeline.date)
            let duration = musicManager.playbackState.duration
            let fraction = progressFraction(for: elapsed)
            let barHeight: CGFloat = isHoveringTrack ? 5.0 : 3.4

            HStack(spacing: 8) {
                Text(formatTime(elapsed))
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.50))
                    .frame(minWidth: 30, alignment: .leading)

                GeometryReader { geo in
                    let filledWidth = max(0, geo.size.width * fraction)
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.15))
                            .frame(height: barHeight)

                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: musicManager.hasArtworkGradient
                                        ? [leadAccent.opacity(0.90), Color.white.opacity(0.98)]
                                        : [Color.white.opacity(0.75), Color.white],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: filledWidth, height: barHeight)
                            .shadow(color: leadAccent.opacity(0.55), radius: 5)

                        if isHoveringTrack && duration > 0 {
                            Circle()
                                .fill(Color.white)
                                .frame(width: 9, height: 9)
                                .shadow(color: leadAccent.opacity(0.8), radius: 4)
                                .offset(x: max(0, min(geo.size.width - 9, filledWidth - 4.5)))
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .center)
                }
                .frame(height: 11)
                .contentShape(Rectangle())
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.15)) { isHoveringTrack = hovering }
                }

                Text(duration > 0 ? "-\(formatTime(max(0, duration - elapsed)))" : "0:00")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.44))
                    .frame(minWidth: 34, alignment: .trailing)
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
