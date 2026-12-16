//
//  CompactMusicActivityView.swift
//  Lumora
//
//  Symmetric Dynamic Island closed-state wings with Gemini rainbow spectrum.
//

import AppKit
import SwiftUI

struct CompactMusicActivityView: View {
    @ObservedObject var musicManager: MusicManager

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 5) {
                artworkBadge
            }
            .padding(.leading, 9)

            Spacer(minLength: 0)

            FluidWaveformView(
                isPlaying: musicManager.playbackState.isPlaying,
                colors: [ObsidianTheme.geminiBlue, ObsidianTheme.geminiViolet, ObsidianTheme.geminiPink],
                barCount: 4,
                barWidth: 2.2,
                maxHeight: 12
            )
            .padding(.trailing, 10)
        }
    }

    private var artworkBadge: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        return Group {
            if let image = musicManager.albumArt {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                LinearGradient(
                    colors: [ObsidianTheme.geminiBlue, ObsidianTheme.geminiViolet, ObsidianTheme.geminiPink],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .frame(width: 18, height: 18)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5))
        .scaleEffect(musicManager.playbackState.isPlaying ? 1.0 : 0.90)
        .animation(.spring(duration: 0.35, bounce: 0.25), value: musicManager.playbackState.isPlaying)
    }
}
