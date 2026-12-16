//
//  MusicCardView.swift
//  Lumora
//
//  Borderless floating music controls for Gemini Plasma (A) and Prism Ribbon (B).
//

import AppKit
import SwiftUI

struct MusicCardView: View {
    @ObservedObject var musicManager: MusicManager
    @ObservedObject private var l10n = LocalizationManager.shared
    var compactHorizontal: Bool = false
    let onOpenSourceApp: () -> Void

    @State private var isHoveringTrack = false
    @State private var isHoveringArtwork = false
    @State private var keyMonitor: Any?

    private var eqColors: [Color] {
        [ObsidianTheme.geminiBlue, ObsidianTheme.geminiViolet, ObsidianTheme.geminiPink]
    }

    var body: some View {
        Group {
            if compactHorizontal {
                ribbonSplitLayout
            } else {
                plasmaFullLayout
            }
        }
        .onAppear { installKeyMonitor() }
        .onDisappear { removeKeyMonitor() }
    }

    // MARK: - Style A: Borderless Full-Width Studio Row

    private var plasmaFullLayout: some View {
        HStack(spacing: 14) {
            artworkHero(size: 58, radius: 14)

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 8) {
                    Text(primaryTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .tracking(-0.2)
                        .foregroundStyle(Color.white.opacity(0.96))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    FluidWaveformView(
                        isPlaying: musicManager.playbackState.isPlaying,
                        colors: eqColors,
                        barCount: 5,
                        barWidth: 2.2,
                        maxHeight: 13
                    )
                }

                Text(secondarySubtitle)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.52))
                    .lineLimit(1)

                progressRail(showTimestamps: true)
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 7) {
                GlassCircleButton(
                    systemName: "backward.fill",
                    size: 27,
                    iconSize: 10,
                    helpText: l10n.t("上一首 (⌃⌘←)", "Previous (⌃⌘←)"),
                    action: musicManager.previousTrack
                )

                GlassCircleButton(
                    systemName: musicManager.playbackState.isPlaying ? "pause.fill" : "play.fill",
                    size: 36,
                    iconSize: 13,
                    prominent: true,
                    helpText: l10n.t("播放 / 暂停 (空格)", "Play / Pause (Space)"),
                    action: { musicManager.togglePlayPause(displayedTime: displayedElapsedTime(at: Date())) }
                )

                GlassCircleButton(
                    systemName: "forward.fill",
                    size: 27,
                    iconSize: 10,
                    helpText: l10n.t("下一首 (⌃⌘→)", "Next (⌃⌘→)"),
                    action: musicManager.nextTrack
                )
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Style B: Compact Editorial Left Column

    private var ribbonSplitLayout: some View {
        HStack(spacing: 12) {
            artworkHero(size: 52, radius: 13)

            VStack(alignment: .leading, spacing: 4) {
                Text(primaryTitle)
                    .font(.system(size: 13.5, weight: .semibold))
                    .tracking(-0.15)
                    .foregroundStyle(Color.white.opacity(0.96))
                    .lineLimit(1)

                Text(secondarySubtitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.50))
                    .lineLimit(1)

                HStack(spacing: 7) {
                    GlassCircleButton(
                        systemName: "backward.fill",
                        size: 24,
                        iconSize: 9,
                        helpText: l10n.t("上一首 (⌃⌘←)", "Previous (⌃⌘←)"),
                        action: musicManager.previousTrack
                    )
                    GlassCircleButton(
                        systemName: musicManager.playbackState.isPlaying ? "pause.fill" : "play.fill",
                        size: 29,
                        iconSize: 11,
                        prominent: true,
                        helpText: l10n.t("播放 / 暂停 (空格)", "Play / Pause (Space)"),
                        action: { musicManager.togglePlayPause(displayedTime: displayedElapsedTime(at: Date())) }
                    )
                    GlassCircleButton(
                        systemName: "forward.fill",
                        size: 24,
                        iconSize: 9,
                        helpText: l10n.t("下一首 (⌃⌘→)", "Next (⌃⌘→)"),
                        action: musicManager.nextTrack
                    )

                    Spacer(minLength: 4)

                    FluidWaveformView(
                        isPlaying: musicManager.playbackState.isPlaying,
                        colors: eqColors,
                        barCount: 4,
                        barWidth: 2.0,
                        maxHeight: 11
                    )
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Artwork Hero

    private func artworkHero(size: CGFloat, radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return Button(action: onOpenSourceApp) {
            ZStack {
                if let image = musicManager.albumArt {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size, height: size)
                        .blur(radius: 13)
                        .opacity(musicManager.playbackState.isPlaying ? 0.58 : 0.25)
                        .scaleEffect(1.08)
                } else {
                    shape
                        .fill(ObsidianTheme.geminiLinear)
                        .frame(width: size, height: size)
                        .blur(radius: 12)
                        .opacity(0.42)
                }

                ZStack(alignment: .bottomTrailing) {
                    Group {
                        if let image = musicManager.albumArt {
                            Image(nsImage: image)
                                .resizable()
                                .scaledToFill()
                        } else {
                            ZStack {
                                LinearGradient(
                                    colors: [ObsidianTheme.geminiBlue.opacity(0.45), ObsidianTheme.geminiViolet.opacity(0.55), ObsidianTheme.geminiPink.opacity(0.45)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                                Image(systemName: musicManager.fallbackSymbolName)
                                    .font(.system(size: size * 0.34, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.9))
                            }
                        }
                    }
                    .frame(width: size, height: size)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(Color.white.opacity(0.24), lineWidth: 0.7))
                    .shadow(color: .black.opacity(0.5), radius: 8, y: 4)

                    if let icon = musicManager.sourceApp?.icon {
                        Image(nsImage: icon)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 14, height: 14)
                            .padding(2)
                            .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                            .padding(2.5)
                    }
                }
            }
            .frame(width: size, height: size)
            .scaleEffect(isHoveringArtwork ? 1.04 : 1.0)
            .animation(.spring(duration: 0.24, bounce: 0.25), value: isHoveringArtwork)
        }
        .buttonStyle(TactileScaleButtonStyle())
        .onHover { isHoveringArtwork = $0 }
        .help("Open \(musicManager.sourceApp?.displayName ?? "Music App") (⌃O)")
    }

    // MARK: - Flowing Rainbow Progress Beam

    private func progressRail(showTimestamps: Bool) -> some View {
        TimelineView(.animation(minimumInterval: musicManager.playbackState.isPlaying ? 0.25 : 1.0)) { timeline in
            let elapsed = displayedElapsedTime(at: timeline.date)
            let duration = musicManager.playbackState.duration
            let fraction = progressFraction(for: elapsed)
            let barHeight: CGFloat = isHoveringTrack ? 4.5 : 3.0

            HStack(spacing: 7) {
                if showTimestamps {
                    Text(formatTime(elapsed))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.42))
                }

                GeometryReader { geo in
                    let filledWidth = max(0, geo.size.width * fraction)
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.14))
                            .frame(height: barHeight)

                        GeminiFlowingRibbonView(isAnimating: musicManager.playbackState.isPlaying)
                            .frame(width: filledWidth, height: barHeight)
                            .clipShape(Capsule())
                            .shadow(color: ObsidianTheme.geminiViolet.opacity(0.55), radius: 4)
                    }
                    .frame(maxHeight: .infinity, alignment: .center)
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        guard duration > 0, geo.size.width > 0 else { return }
                        let ratio = min(max(location.x / geo.size.width, 0), 1)
                        musicManager.seekTo(ratio * duration)
                    }
                }
                .frame(height: 10)
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.14)) { isHoveringTrack = hovering }
                }

                if showTimestamps {
                    Text(duration > 0 ? "-\(formatTime(max(0, duration - elapsed)))" : "0:00")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.40))
                }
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
