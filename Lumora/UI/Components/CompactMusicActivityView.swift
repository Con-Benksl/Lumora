//
//  CompactMusicActivityView.swift
//  Lumora
//
//  Symmetric Dynamic Island closed-state music wings around the physical notch.
//

import AppKit
import SwiftUI

struct CompactMusicActivityView: View {
    @ObservedObject var musicManager: MusicManager

    private var accentColors: [Color] {
        musicManager.hasArtworkGradient
            ? musicManager.artworkGradient.map(Color.init(nsColor:))
            : [Color.white.opacity(0.95), Color.white.opacity(0.65)]
    }

    var body: some View {
        HStack(spacing: 0) {
            // Left Wing: luminous continuous-corner artwork
            artworkBadge
                .padding(.leading, 8)

            Spacer(minLength: 0)

            // Right Wing: organic fluid spectrum
            FluidWaveformView(
                isPlaying: musicManager.playbackState.isPlaying,
                colors: accentColors,
                barCount: 4,
                barWidth: 2.2,
                maxHeight: 12
            )
            .padding(.trailing, 9)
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
                Image(systemName: "music.note")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
        .frame(width: 19, height: 19)
        .background(Color.white.opacity(0.08))
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
        .scaleEffect(musicManager.playbackState.isPlaying ? 1.0 : 0.92)
        .animation(.spring(duration: 0.35, bounce: 0.25), value: musicManager.playbackState.isPlaying)
    }
}
