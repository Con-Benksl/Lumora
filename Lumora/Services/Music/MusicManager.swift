//
//  MusicManager.swift
//  Lumora
//
//  Lightweight Now Playing state coordinator with off-main-thread thumbnail decoding,
//  CPU adaptive artwork aura extraction, and cached source-app resolution.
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
    private var lastArtworkSignature: (count: Int, prefix: UInt64)?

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
            .sink { [weak self] state in
                guard let self else { return }
                let prevBundle = self.playbackState.bundleIdentifier
                self.playbackState = state
                let sig = Self.artworkSignature(state.artworkData)
                if sig?.count != self.lastArtworkSignature?.count || sig?.prefix != self.lastArtworkSignature?.prefix {
                    self.lastArtworkSignature = sig
                    self.updateArtwork(state.artworkData, trackKey: "\(state.title)|\(state.artist)|\(state.album)", signature: sig)
                }
                if state.bundleIdentifier != prevBundle {
                    self.sourceApp = self.resolveSourceApp(state.bundleIdentifier)
                }
            }
            .store(in: &cancellables)

        if controller != nil { self.controller.refresh() }
    }

    isolated deinit { artworkTask?.cancel() }

    var isVisible: Bool { playbackState.hasDisplayableContent }
    var fallbackSymbolName: String { playbackState.isPlaying ? "music.note" : "music.note.list" }

    func togglePlayPause(displayedTime: TimeInterval? = nil) { controller.togglePlayPause(displayedTime: displayedTime) }
    func nextTrack() { controller.nextTrack() }
    func previousTrack() { controller.previousTrack() }
    func openSourceApp() { controller.openSourceApp() }
    func seekTo(_ time: TimeInterval) { controller.seekTo(time) }

    private static func artworkSignature(_ data: Data?) -> (count: Int, prefix: UInt64)? {
        guard let data, !data.isEmpty else { return nil }
        var p: UInt64 = 0
        let sampleLen = min(8, data.count)
        data.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                withUnsafeMutableBytes(of: &p) { dest in
                    dest.copyMemory(from: UnsafeRawBufferPointer(start: base, count: sampleLen))
                }
            }
        }
        return (data.count, p)
    }

    private func updateArtwork(_ data: Data?, trackKey: String, signature: (count: Int, prefix: UInt64)?) {
        artworkTask?.cancel()
        guard let data, let signature else {
            artworkTask = nil; albumArt = nil; adaptivePalette = nil
            return
        }
        let cacheKey = "\(trackKey)#\(signature.count)#\(signature.prefix)"
        artworkTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard !Task.isCancelled, let thumb = Self.decodeThumbnail(data), !Task.isCancelled else { return }
            let palette = ArtworkColorExtractor.shared.extractPalette(from: thumb, cacheKey: cacheKey)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled,
                      self.lastArtworkSignature?.count == signature.count,
                      self.lastArtworkSignature?.prefix == signature.prefix else { return }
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
            ?? NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == id }?.icon
        let resolved = SourceApp(bundleIdentifier: id, displayName: name, icon: icon)
        sourceAppCache[id] = resolved
        return resolved
    }
}
