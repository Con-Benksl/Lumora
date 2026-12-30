//
//  MusicManager.swift
//  Lumora
//
//  Lightweight Now Playing state coordinator with cached Retina artwork decoding
//  and cached source-app resolution (zero unused CoreImage color extraction).
//

import AppKit
import Combine
import Foundation
import ImageIO

@MainActor
final class MusicManager: ObservableObject {
    @Published private(set) var playbackState = PlaybackState()
    @Published private(set) var albumArt: NSImage?
    @Published private(set) var adaptivePalette: AdaptiveAuraPalette?
    @Published private(set) var sourceApp: SourceApp?

    private var cancellables = Set<AnyCancellable>()
    private var sourceAppCache: [String: SourceApp] = [:]
    private let controller: MediaControllerProtocol
    private var artworkTask: Task<Void, Never>?

    struct SourceApp {
        let bundleIdentifier: String
        let displayName: String
        let icon: NSImage?
    }

    private static let nameOverrides: [String: String] = [
        "com.apple.Music": "Apple Music",
        "com.tencent.qqmusic": "QQ Music",
        "com.tencent.qqmusicmac": "QQ Music",
        "com.microsoft.edgemac": "Microsoft Edge",
        "com.microsoft.microsoftedge": "Microsoft Edge",
    ]

    init(controller: MediaControllerProtocol? = nil) {
        self.controller = controller ?? NowPlayingController()

        self.controller.playbackStatePublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                guard let self else { return }
                let prev = self.playbackState
                self.playbackState = state
                if state.artworkData != prev.artworkData {
                    self.updateArtwork(state.artworkData, trackKey: "\(state.title)|\(state.artist)|\(state.album)")
                }
                if state.bundleIdentifier != prev.bundleIdentifier { self.sourceApp = self.resolveSourceApp(state.bundleIdentifier) }
            }
            .store(in: &cancellables)

        if controller != nil { self.controller.refresh() }
    }

    deinit { artworkTask?.cancel() }

    var isVisible: Bool { playbackState.hasDisplayableContent }
    var fallbackSymbolName: String { playbackState.isPlaying ? "music.note" : "music.note.list" }

    func refresh() { controller.refresh() }
    func restartStreaming() { controller.restartStreaming() }
    func togglePlayPause(displayedTime: TimeInterval? = nil) { controller.togglePlayPause(displayedTime: displayedTime) }
    func nextTrack() { controller.nextTrack() }
    func previousTrack() { controller.previousTrack() }
    func openSourceApp() { controller.openSourceApp() }
    func seekTo(_ time: TimeInterval) { controller.seekTo(time) }

    private func updateArtwork(_ data: Data?, trackKey: String) {
        artworkTask?.cancel()
        guard let data else {
            artworkTask = nil
            albumArt = nil
            adaptivePalette = nil
            return
        }
        let cacheKey = "\(trackKey)#\(data.count)"
        artworkTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard !Task.isCancelled, let thumb = Self.decodeThumbnail(data), !Task.isCancelled else { return }
            let palette = ArtworkColorExtractor.shared.extractPalette(from: thumb, cacheKey: cacheKey)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled, self.playbackState.artworkData == data else { return }
                self.albumArt = NSImage(cgImage: thumb, size: .zero)
                self.adaptivePalette = palette
                self.artworkTask = nil
            }
        }
    }

    nonisolated private static func decodeThumbnail(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 180,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
    }

    private func resolveSourceApp(_ rawId: String?) -> SourceApp? {
        guard let id = rawId?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        if let cached = sourceAppCache[id] { return cached }

        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        let name: String = Self.nameOverrides[id]
            ?? url.flatMap { Bundle(url: $0)?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? Bundle(url: $0)?.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? $0.deletingPathExtension().lastPathComponent }
            ?? id.split(separator: ".").last.map(String.init)
            ?? id
        let icon = url.map { NSWorkspace.shared.icon(forFile: $0.path) }
            ?? NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == id })?.icon
        let resolved = SourceApp(bundleIdentifier: id, displayName: name, icon: icon)
        sourceAppCache[id] = resolved
        return resolved
    }
}
