//
//  MusicCardView.swift
//  Lumora
//

import AppKit
import SwiftUI

struct MusicCardView: View {
    @ObservedObject var musicManager: MusicManager
    @ObservedObject private var l10n = LocalizationManager.shared
    var compactHorizontal: Bool = false
    let onOpenSourceApp: () -> Void

    @AppStorage(AppSettings.adaptiveMusicAuraEnabledKey) private var adaptiveAuraEnabled = true
    @State private var isHoveringCard = false
    @State private var isHoveringTrack = false
    @State private var isHoveringArtwork = false
    @State private var keyMonitor: Any?
    @State private var scrollMonitor: Any?
    @State private var lastSwipeAt: Date = .distantPast
    @State private var swipeAccumX: CGFloat = 0
    @State private var gestureHintIcon: String?

    private var eqColors: [Color] {
        if adaptiveAuraEnabled, let palette = musicManager.adaptivePalette {
            return palette.equalizerColors
        }
        return [ObsidianTheme.geminiBlue, ObsidianTheme.geminiViolet, ObsidianTheme.geminiPink]
    }

    var body: some View {
        Group {
            if compactHorizontal { ribbonSplitLayout } else { plasmaFullLayout }
        }
        .overlay(alignment: .topTrailing) {
            if let icon = gestureHintIcon {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(ObsidianTheme.geminiViolet.opacity(0.65), in: Capsule())
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }
        }
        .contentShape(Rectangle())
        .onHover { isHoveringCard = $0 }
        .onAppear { installKeyMonitor(); installScrollMonitor() }
        .onDisappear { removeKeyMonitor(); removeScrollMonitor() }
    }

    private var plasmaFullLayout: some View {
        HStack(spacing: 14) {
            artworkHero(size: 58, radius: 14)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 8) {
                    Text(primaryTitle)
                        .font(.system(size: 14, weight: .semibold)).tracking(-0.2)
                        .foregroundStyle(.white.opacity(0.96)).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    FluidWaveformView(isPlaying: musicManager.playbackState.isPlaying, colors: eqColors, barCount: 5, barWidth: 2.2, maxHeight: 13)
                }
                Text(secondarySubtitle).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.52)).lineLimit(1)
                progressRail(showTimestamps: true).padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            transportButtons(small: false)
        }
        .padding(.vertical, 2)
    }

    private var ribbonSplitLayout: some View {
        HStack(spacing: 12) {
            artworkHero(size: 52, radius: 13)
            VStack(alignment: .leading, spacing: 4) {
                Text(primaryTitle).font(.system(size: 13.5, weight: .semibold)).tracking(-0.15).foregroundStyle(.white.opacity(0.96)).lineLimit(1)
                Text(secondarySubtitle).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.50)).lineLimit(1)
                HStack(spacing: 7) {
                    transportButtons(small: true)
                    Spacer(minLength: 4)
                    FluidWaveformView(isPlaying: musicManager.playbackState.isPlaying, colors: eqColors, barCount: 4, barWidth: 2.0, maxHeight: 11)
                }
                .padding(.top, 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func transportButtons(small: Bool) -> some View {
        HStack(spacing: 7) {
            GlassCircleButton(systemName: "backward.fill", size: small ? 24 : 27, iconSize: small ? 9 : 10,
                              helpText: l10n.t("上一首 (⌃⌘←)", "Previous (⌃⌘←)"), action: musicManager.previousTrack)
            GlassCircleButton(systemName: musicManager.playbackState.isPlaying ? "pause.fill" : "play.fill",
                              size: small ? 29 : 36, iconSize: small ? 11 : 13, prominent: true,
                              helpText: l10n.t("播放 / 暂停 (空格)", "Play / Pause (Space)")) {
                musicManager.togglePlayPause(displayedTime: displayedElapsedTime(at: Date()))
            }
            GlassCircleButton(systemName: "forward.fill", size: small ? 24 : 27, iconSize: small ? 9 : 10,
                              helpText: l10n.t("下一首 (⌃⌘→)", "Next (⌃⌘→)"), action: musicManager.nextTrack)
        }
    }

    private func artworkHero(size: CGFloat, radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return Button(action: onOpenSourceApp) {
            ZStack {
                Group {
                    if let image = musicManager.albumArt {
                        Image(nsImage: image).resizable().scaledToFill()
                    } else {
                        shape.fill(ObsidianTheme.geminiLinear)
                    }
                }
                .frame(width: size, height: size).clipShape(shape)
                .blur(radius: 12).opacity(musicManager.playbackState.isPlaying ? 0.54 : 0.25).scaleEffect(1.06)

                ZStack(alignment: .bottomTrailing) {
                    Group {
                        if let image = musicManager.albumArt {
                            Image(nsImage: image).resizable().scaledToFill()
                        } else {
                            ZStack {
                                LinearGradient(colors: [ObsidianTheme.geminiBlue.opacity(0.45), ObsidianTheme.geminiViolet.opacity(0.55), ObsidianTheme.geminiPink.opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing)
                                Image(systemName: musicManager.fallbackSymbolName).font(.system(size: size * 0.34, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                            }
                        }
                    }
                    .frame(width: size, height: size).clipShape(shape)
                    .overlay(shape.strokeBorder(.white.opacity(0.24), lineWidth: 0.7))
                    .shadow(color: .black.opacity(0.5), radius: 8, y: 4)

                    if let icon = musicManager.sourceApp?.icon {
                        Image(nsImage: icon).resizable().scaledToFit().frame(width: 14, height: 14)
                            .padding(2).background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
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
        .help("\(l10n.t("打开", "Open")) \(musicManager.sourceApp?.displayName ?? "Music") (⌃O)")
    }

    private func progressRail(showTimestamps: Bool) -> some View {
        TimelineView(.animation(minimumInterval: 0.5, paused: !musicManager.playbackState.isPlaying)) { timeline in
            let elapsed = displayedElapsedTime(at: timeline.date)
            let duration = musicManager.playbackState.duration
            let fraction = duration > 0 ? min(max(elapsed / duration, 0), 1) : 0
            let barHeight: CGFloat = isHoveringTrack ? 4.5 : 3.0

            HStack(spacing: 7) {
                if showTimestamps {
                    Text(formatTime(elapsed)).font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(.white.opacity(0.42))
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.14)).frame(height: barHeight)
                        GeminiFlowingRibbonView(isAnimating: musicManager.playbackState.isPlaying)
                            .frame(width: max(0, geo.size.width * fraction), height: barHeight)
                            .clipShape(Capsule())
                            .shadow(color: ObsidianTheme.geminiViolet.opacity(0.55), radius: 4)
                    }
                    .frame(maxHeight: .infinity, alignment: .center)
                    .contentShape(Rectangle())
                    .onTapGesture { loc in
                        guard duration > 0, geo.size.width > 0 else { return }
                        musicManager.seekTo(min(max(loc.x / geo.size.width, 0), 1) * duration)
                    }
                }
                .frame(height: 10)
                .onHover { hovering in withAnimation(.easeOut(duration: 0.14)) { isHoveringTrack = hovering } }

                if showTimestamps {
                    Text(duration > 0 ? "-\(formatTime(max(0, duration - elapsed)))" : "0:00")
                        .font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(.white.opacity(0.40))
                }
            }
        }
    }

    private var primaryTitle: String { trimmed(musicManager.playbackState.title) ?? trimmed(musicManager.playbackState.artist) ?? l10n.t("未在播放", "Nothing Playing") }
    private var secondarySubtitle: String {
        let items = [trimmed(musicManager.playbackState.artist), trimmed(musicManager.playbackState.album)].compactMap { $0 }.filter { $0 != primaryTitle }
        return items.isEmpty ? l10n.t("未知艺术家", "Unknown Artist") : items.joined(separator: " · ")
    }
    private func trimmed(_ text: String) -> String? { let t = text.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? nil : t }
    private func displayedElapsedTime(at date: Date) -> TimeInterval {
        let s = musicManager.playbackState
        let raw = s.isPlaying ? s.currentTime + max(0, date.timeIntervalSince(s.lastUpdated)) * s.playbackRate : s.currentTime
        return s.duration > 0 ? min(max(0, raw), s.duration) : max(0, raw)
    }
    private func formatTime(_ time: TimeInterval) -> String { let s = max(Int(time.rounded()), 0); return String(format: "%d:%02d", s / 60, s % 60) }

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak musicManager] event in
            guard let musicManager, musicManager.isVisible, NSApp.keyWindow is NotchPanel else { return event }
            if let r = event.window?.firstResponder, r.isKind(of: NSTextView.self) || r.isKind(of: NSTextField.self) { return event }
            if event.keyCode == 49 { musicManager.togglePlayPause(); return nil }
            let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if mods == [.command, .control] {
                if event.keyCode == 123 { musicManager.previousTrack(); return nil }
                if event.keyCode == 124 { musicManager.nextTrack(); return nil }
            }
            if mods == .control && event.keyCode == 31 { onOpenSourceApp(); return nil }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
    }

    private func installScrollMonitor() {
        removeScrollMonitor()
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            guard isHoveringCard, musicManager.isVisible else { return event }
            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY

            // Horizontal trackpad/mouse swipe over the music card switches tracks
            if abs(dx) > abs(dy) * 1.4, abs(dx) > 1.5 {
                let now = Date()
                if now.timeIntervalSince(lastSwipeAt) > 0.55 {
                    swipeAccumX += dx
                    if abs(swipeAccumX) >= 28 {
                        let goNext = swipeAccumX < 0
                        swipeAccumX = 0
                        lastSwipeAt = now
                        if goNext {
                            musicManager.nextTrack()
                            flashGestureHint("forward.fill")
                        } else {
                            musicManager.previousTrack()
                            flashGestureHint("backward.fill")
                        }
                    }
                }
                return nil
            }

            // Vertical wheel over the progress rail scrubs +/- 5s
            if isHoveringTrack, abs(dy) > 1.5 {
                let duration = musicManager.playbackState.duration
                guard duration > 0 else { return event }
                let now = Date()
                if now.timeIntervalSince(lastSwipeAt) > 0.14 {
                    lastSwipeAt = now
                    let current = displayedElapsedTime(at: now)
                    let delta: TimeInterval = dy > 0 ? 5.0 : -5.0
                    let target = min(max(0, current + delta), duration)
                    musicManager.seekTo(target)
                }
                return nil
            }

            if event.phase == .ended || event.phase == .cancelled {
                swipeAccumX = 0
            }
            return event
        }
    }

    private func removeScrollMonitor() {
        if let m = scrollMonitor { NSEvent.removeMonitor(m); scrollMonitor = nil }
    }

    private func flashGestureHint(_ symbol: String) {
        withAnimation(.easeOut(duration: 0.16)) { gestureHintIcon = symbol }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
            if gestureHintIcon == symbol {
                withAnimation(.easeOut(duration: 0.2)) { gestureHintIcon = nil }
            }
        }
    }
}
