//
//  NowPlayingController.swift
//  Lumora
//
//  Real-time macOS Now Playing controller via Apple-signed /usr/bin/perl
//  mediaremote-adapter.pl (works reliably on macOS 15.4+ through macOS 27).
//

import AppKit
import Combine
import CryptoKit
import Foundation
import OSLog

@MainActor
final class NowPlayingController: MediaControllerProtocol {
    private let subject = CurrentValueSubject<PlaybackState, Never>(PlaybackState())
    private let logger = Logger(subsystem: "com.conbenksl.lumora", category: "NowPlaying")

    private var streamProcess: Process?
    private var streamBuffer = Data()
    private var adapterScriptURL: URL?
    private var frameworkURL: URL?
    private var isShuttingDown = false

    var playbackStatePublisher: AnyPublisher<PlaybackState, Never> {
        subject.removeDuplicates().eraseToAnyPublisher()
    }

    init() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.shutdown() }
        }

        Task { [weak self] in
            await self?.prepareAndStart()
        }
    }

    deinit {
        streamProcess?.terminate()
    }

    func shutdown() {
        isShuttingDown = true
        stopStream()
    }

    func refresh() {
        guard let script = adapterScriptURL, let fw = frameworkURL else { return }
        Task.detached(priority: .utility) { [weak self] in
            guard let data = Self.runAdapter(script: script, framework: fw, args: ["get", "--now"]),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            await self?.applyPayload(json)
        }
    }

    func restartStreaming() {
        stopStream()
        startStream()
        refresh()
    }

    func togglePlayPause(displayedTime: TimeInterval?) {
        var optimistic = subject.value
        if let displayedTime { optimistic.currentTime = displayedTime }
        optimistic.isPlaying.toggle()
        optimistic.lastUpdated = Date()
        subject.send(optimistic)
        sendAdapterCommand(["send", "2"])
    }

    func nextTrack() {
        sendAdapterCommand(["send", "4"])
    }

    func previousTrack() {
        sendAdapterCommand(["send", "5"])
    }

    func seekTo(_ time: TimeInterval) {
        let clamped = max(0, min(time, max(0, subject.value.duration)))
        var optimistic = subject.value
        optimistic.currentTime = clamped
        optimistic.lastUpdated = Date()
        subject.send(optimistic)
        let micros = Int64((clamped * 1_000_000).rounded())
        sendAdapterCommand(["seek", "\(micros)"])
    }

    func openSourceApp() {
        let config = NSWorkspace.OpenConfiguration()
        if let bundleId = subject.value.bundleIdentifier,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in }
            return
        }
        NSWorkspace.shared.openApplication(
            at: URL(fileURLWithPath: "/System/Applications/Music.app"),
            configuration: config
        ) { _, _ in }
    }

    // MARK: - Setup & Stream Lifecycle

    private func prepareAndStart() async {
        guard let script = Bundle.main.url(forResource: "mediaremote-adapter", withExtension: "pl"),
              let zipURL = Bundle.main.url(forResource: "MediaRemoteAdapter.framework", withExtension: "zip") else {
            logger.error("Missing mediaremote-adapter resources in bundle")
            return
        }

        let extracted = await Task.detached(priority: .userInitiated) {
            Self.extractFrameworkIfNeeded(from: zipURL)
        }.value

        guard let framework = extracted else {
            logger.error("Failed to prepare MediaRemoteAdapter.framework")
            return
        }

        adapterScriptURL = script
        frameworkURL = framework
        startStream()
        refresh()
    }

    private func startStream() {
        guard !isShuttingDown, let script = adapterScriptURL, let fw = frameworkURL else { return }
        stopStream()

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        proc.arguments = [script.path, fw.path, "stream", "--no-diff", "--debounce=80"]

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            Task { @MainActor [weak self] in
                self?.consumeStreamChunk(chunk)
            }
        }

        proc.terminationHandler = { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isShuttingDown else { return }
                try? await Task.sleep(for: .seconds(2))
                if !self.isShuttingDown && self.streamProcess == nil {
                    self.startStream()
                }
            }
        }

        do {
            try proc.run()
            streamProcess = proc
            logger.notice("Started MediaRemote adapter stream (pid=\(proc.processIdentifier))")
        } catch {
            logger.error("Failed to launch mediaremote-adapter stream: \(error.localizedDescription)")
        }
    }

    private func stopStream() {
        if let proc = streamProcess {
            (proc.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
            if proc.isRunning { proc.terminate() }
            streamProcess = nil
        }
        streamBuffer.removeAll(keepingCapacity: true)
    }

    private func consumeStreamChunk(_ chunk: Data) {
        if streamBuffer.count + chunk.count > 4_000_000 { streamBuffer.removeAll(keepingCapacity: false) }
        streamBuffer.append(chunk)
        let newline = UInt8(ascii: "\n")
        while let idx = streamBuffer.firstIndex(of: newline) {
            let lineData = streamBuffer[..<idx]
            streamBuffer.removeSubrange(...idx)
            guard !lineData.isEmpty,
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let payload = obj["payload"] as? [String: Any] else { continue }
            applyPayload(payload)
        }
    }

    private func applyPayload(_ payload: [String: Any]) {
        if payload.isEmpty {
            if subject.value.hasDisplayableContent {
                subject.send(PlaybackState())
            }
            return
        }

        let prev = subject.value
        let title = (payload["title"] as? String) ?? ""
        let artist = (payload["artist"] as? String) ?? ""
        let album = (payload["album"] as? String) ?? ""
        let isPlaying = (payload["playing"] as? Bool) ?? ((payload["playbackRate"] as? Double ?? 0) > 0)

        if title.isEmpty && artist.isEmpty && !isPlaying {
            if prev.hasDisplayableContent { subject.send(PlaybackState()) }
            return
        }

        let duration = (payload["duration"] as? Double) ?? prev.duration
        let rate = (payload["playbackRate"] as? Double) ?? (isPlaying ? 1.0 : 0.0)
        let elapsed = (payload["elapsedTimeNow"] as? Double)
            ?? (payload["elapsedTime"] as? Double)
            ?? prev.currentTime

        let bundleId = (payload["bundleIdentifier"] as? String) ?? prev.bundleIdentifier
        let artworkData: Data? = {
            if let b64 = payload["artworkData"] as? String, !b64.isEmpty {
                return Data(base64Encoded: b64)
            }
            if title == prev.title && artist == prev.artist {
                return prev.artworkData
            }
            return nil
        }()

        let updated = PlaybackState(
            bundleIdentifier: bundleId,
            isPlaying: isPlaying,
            title: title,
            artist: artist,
            album: album,
            currentTime: max(0, elapsed),
            duration: max(0, duration),
            playbackRate: rate > 0 ? rate : 1.0,
            lastUpdated: Date(),
            artworkData: artworkData
        )
        subject.send(updated)
    }

    private func sendAdapterCommand(_ args: [String]) {
        guard let script = adapterScriptURL, let fw = frameworkURL else { return }
        Task.detached(priority: .userInitiated) { [weak self] in
            _ = Self.runAdapter(script: script, framework: fw, args: args)
            try? await Task.sleep(for: .milliseconds(250))
            await self?.refresh()
        }
    }

    private nonisolated static func runAdapter(script: URL, framework: URL, args: [String]) -> Data? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        proc.arguments = [script.path, framework.path] + args
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return data
        } catch {
            return nil
        }
    }

    private nonisolated static func extractFrameworkIfNeeded(from zipURL: URL) -> URL? {
        guard let zipData = try? Data(contentsOf: zipURL) else { return nil }
        let hash = SHA256.hash(data: zipData).map { String(format: "%02x", $0) }.joined()
        let cacheDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("com.conbenksl.lumora/MusicAdapter/\(hash)", isDirectory: true)
        let fwURL = cacheDir.appendingPathComponent("MediaRemoteAdapter.framework", isDirectory: true)

        if FileManager.default.fileExists(atPath: fwURL.appendingPathComponent("MediaRemoteAdapter").path) {
            return fwURL
        }

        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-xk", zipURL.path, cacheDir.path]
        do {
            try unzip.run()
            unzip.waitUntilExit()
            return FileManager.default.fileExists(atPath: fwURL.appendingPathComponent("MediaRemoteAdapter").path) ? fwURL : nil
        } catch {
            return nil
        }
    }
}
