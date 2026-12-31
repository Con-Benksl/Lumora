//
//  NowPlayingController.swift
//  Lumora
//
//  Resilient macOS Now Playing controller with FIFO off-main-thread JSON & cached
//  base64 artwork decoding, clean pipe/process teardown, and bounded restart backoff.
//

import AppKit
import Combine
import CryptoKit
import Foundation
import OSLog

/// Serial off-main-thread stream decoder (guarantees FIFO chunk assembly & avoids
/// decoding multi-hundred-KB base64 artwork on MainActor on every tick).
private nonisolated final class MediaStreamDecoder: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.conbenksl.lumora.nowplaying-decode", qos: .utility)
    private var buffer = Data()
    private var lastState = PlaybackState()
    private var lastArtworkB64Length = 0
    private var lastArtworkB64Prefix = ""

    func reset() {
        queue.async { [weak self] in
            self?.buffer.removeAll(keepingCapacity: false)
        }
    }

    func enqueue(chunk: Data, onState: @escaping @Sendable (PlaybackState) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            if self.buffer.count + chunk.count > 4_000_000 { self.buffer.removeAll(keepingCapacity: false) }
            self.buffer.append(chunk)
            var scanStart = self.buffer.startIndex
            while let nl = self.buffer[scanStart...].firstIndex(of: 0x0A) {
                let lineData = self.buffer[scanStart..<nl]
                scanStart = self.buffer.index(after: nl)
                guard !lineData.isEmpty,
                      let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                      let payload = obj["payload"] as? [String: Any],
                      let next = self.decodePayload(payload) else { continue }
                onState(next)
            }
            if scanStart > self.buffer.startIndex {
                self.buffer.removeSubrange(self.buffer.startIndex..<scanStart)
            }
        }
    }

    func decodeSingle(_ payload: [String: Any], onState: @escaping @Sendable (PlaybackState) -> Void) {
        queue.async { [weak self] in
            guard let self, let next = self.decodePayload(payload) else { return }
            onState(next)
        }
    }

    private func decodePayload(_ payload: [String: Any]) -> PlaybackState? {
        if payload.isEmpty {
            guard lastState.hasDisplayableContent else { return nil }
            lastState = PlaybackState()
            lastArtworkB64Length = 0; lastArtworkB64Prefix = ""
            return lastState
        }

        let prev = lastState
        let title = (payload["title"] as? String) ?? ""
        let artist = (payload["artist"] as? String) ?? ""
        let album = (payload["album"] as? String) ?? ""
        let isPlaying = (payload["playing"] as? Bool) ?? ((payload["playbackRate"] as? Double ?? 0) > 0)

        if title.isEmpty && artist.isEmpty && !isPlaying {
            guard prev.hasDisplayableContent else { return nil }
            lastState = PlaybackState()
            lastArtworkB64Length = 0; lastArtworkB64Prefix = ""
            return lastState
        }

        let sameTrack = (title == prev.title && artist == prev.artist)
        let duration = (payload["duration"] as? Double) ?? (sameTrack ? prev.duration : 0)
        let rate = (payload["playbackRate"] as? Double) ?? (isPlaying ? 1.0 : 0.0)
        let elapsed = (payload["elapsedTimeNow"] as? Double) ?? (payload["elapsedTime"] as? Double) ?? (sameTrack ? prev.currentTime : 0)
        let bundleId = (payload["bundleIdentifier"] as? String) ?? (sameTrack ? prev.bundleIdentifier : nil)

        let artworkData: Data?
        if let b64 = payload["artworkData"] as? String, !b64.isEmpty {
            let prefix = String(b64.prefix(48))
            if sameTrack && b64.count == lastArtworkB64Length && prefix == lastArtworkB64Prefix {
                artworkData = prev.artworkData
            } else {
                artworkData = Data(base64Encoded: b64)
                lastArtworkB64Length = b64.count
                lastArtworkB64Prefix = prefix
            }
        } else {
            artworkData = sameTrack ? prev.artworkData : nil
            if !sameTrack { lastArtworkB64Length = 0; lastArtworkB64Prefix = "" }
        }

        let next = PlaybackState(
            bundleIdentifier: bundleId, isPlaying: isPlaying, title: title, artist: artist, album: album,
            currentTime: max(0, elapsed), duration: max(0, duration),
            playbackRate: rate > 0 ? rate : 1.0, lastUpdated: Date(), artworkData: artworkData
        )
        lastState = next
        return next
    }
}

@MainActor
final class NowPlayingController: MediaControllerProtocol {
    private let subject = CurrentValueSubject<PlaybackState, Never>(PlaybackState())
    private let logger = Logger(subsystem: "com.conbenksl.lumora", category: "NowPlaying")
    private let decoder = MediaStreamDecoder()

    private var streamProcess: Process?
    private var restartTask: Task<Void, Never>?
    private var adapterScriptURL: URL?
    private var frameworkURL: URL?
    private var isShuttingDown = false
    private var restartAttempt = 0
    private var terminateObserver: NSObjectProtocol?

    var playbackStatePublisher: AnyPublisher<PlaybackState, Never> {
        subject.removeDuplicates().eraseToAnyPublisher()
    }

    init() {
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.shutdown() }
        }
        Task { [weak self] in await self?.prepareAndStart() }
    }

    isolated deinit {
        if let token = terminateObserver { NotificationCenter.default.removeObserver(token) }
        stopStream()
    }

    func shutdown() {
        isShuttingDown = true
        stopStream()
    }

    func refresh() {
        guard let script = adapterScriptURL, let fw = frameworkURL else { return }
        let dec = decoder
        Task.detached(priority: .utility) { [weak self] in
            guard let data = Self.runAdapter(script: script, framework: fw, args: ["get", "--now"]),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            let target = self
            dec.decodeSingle(json) { state in
                Task { @MainActor in target?.subject.send(state) }
            }
        }
    }

    func togglePlayPause(displayedTime: TimeInterval?) {
        updateOptimistic { state in
            if let displayedTime { state.currentTime = displayedTime }
            state.isPlaying.toggle()
        }
        sendAdapterCommand(["send", "2"])
    }

    func nextTrack() { sendAdapterCommand(["send", "4"]) }
    func previousTrack() { sendAdapterCommand(["send", "5"]) }

    func seekTo(_ time: TimeInterval) {
        let clamped = max(0, min(time, max(0, subject.value.duration)))
        updateOptimistic { $0.currentTime = clamped }
        sendAdapterCommand(["seek", "\(Int64((clamped * 1_000_000).rounded()))"])
    }

    func openSourceApp() {
        let config = NSWorkspace.OpenConfiguration()
        if let bundleId = subject.value.bundleIdentifier,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in }
            return
        }
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Music.app"), configuration: config) { _, _ in }
    }

    private func updateOptimistic(_ mutate: (inout PlaybackState) -> Void) {
        var next = subject.value
        mutate(&next)
        next.lastUpdated = Date()
        subject.send(next)
    }

    private func prepareAndStart() async {
        guard let script = Bundle.main.url(forResource: "mediaremote-adapter", withExtension: "pl"),
              let zipURL = Bundle.main.url(forResource: "MediaRemoteAdapter.framework", withExtension: "zip") else {
            logger.error("Missing mediaremote-adapter resources in bundle")
            return
        }
        guard let framework = await Task.detached(priority: .userInitiated, operation: { Self.extractFrameworkIfNeeded(from: zipURL) }).value else {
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

        let dec = decoder
        pipe.fileHandleForReading.readabilityHandler = { [weak self, weak proc] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            let target = self
            let expectedProc = proc
            dec.enqueue(chunk: chunk) { state in
                Task { @MainActor in
                    guard let target, let expectedProc, target.streamProcess === expectedProc else { return }
                    target.restartAttempt = 0
                    target.subject.send(state)
                }
            }
        }

        proc.terminationHandler = { [weak self, weak proc] _ in
            Task { @MainActor [weak self, weak proc] in
                guard let self, let proc, self.streamProcess === proc else { return }
                let reader = (proc.standardOutput as? Pipe)?.fileHandleForReading
                reader?.readabilityHandler = nil
                try? reader?.close()
                self.streamProcess = nil
                guard !self.isShuttingDown, self.restartAttempt < 6 else { return }
                let delay = min(16.0, pow(2.0, Double(self.restartAttempt)))
                self.restartAttempt += 1
                self.restartTask?.cancel()
                self.restartTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(delay))
                    guard !Task.isCancelled, let self, !self.isShuttingDown, self.streamProcess == nil else { return }
                    self.startStream()
                }
            }
        }

        do {
            try proc.run()
            streamProcess = proc
            logger.notice("Started MediaRemote adapter stream (pid=\(proc.processIdentifier))")
        } catch {
            try? pipe.fileHandleForReading.close()
            logger.error("Failed to launch mediaremote-adapter stream: \(error.localizedDescription)")
        }
    }

    private func stopStream() {
        restartTask?.cancel()
        restartTask = nil
        if let proc = streamProcess {
            let reader = (proc.standardOutput as? Pipe)?.fileHandleForReading
            reader?.readabilityHandler = nil
            try? reader?.close()
            if proc.isRunning { proc.terminate() }
            streamProcess = nil
        }
        decoder.reset()
    }

    private func sendAdapterCommand(_ args: [String]) {
        guard let script = adapterScriptURL, let fw = frameworkURL else { return }
        let streamAlive = streamProcess?.isRunning == true
        Task.detached(priority: .userInitiated) { [weak self] in
            _ = Self.runAdapter(script: script, framework: fw, args: args)
            if !streamAlive {
                try? await Task.sleep(for: .milliseconds(250))
                await self?.refresh()
            }
        }
    }

    private nonisolated static func runAdapter(script: URL, framework: URL, args: [String], timeout: TimeInterval = 5.0) -> Data? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        proc.arguments = [script.path, framework.path] + args
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = FileHandle.nullDevice

        let killer = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: killer)
        defer {
            killer.cancel()
            try? out.fileHandleForReading.close()
        }

        guard (try? proc.run()) != nil else { return nil }
        let data = (try? out.fileHandleForReading.readToEnd()) ?? Data()
        proc.waitUntilExit()
        return data
    }

    private nonisolated static func extractFrameworkIfNeeded(from zipURL: URL) -> URL? {
        guard let zipData = try? Data(contentsOf: zipURL),
              let cachesBase = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let hash = SHA256.hash(data: zipData).map { String(format: "%02x", $0) }.joined()
        let cacheDir = cachesBase.appendingPathComponent("com.conbenksl.lumora/MusicAdapter/\(hash)", isDirectory: true)
        let fwURL = cacheDir.appendingPathComponent("MediaRemoteAdapter.framework", isDirectory: true)
        if FileManager.default.fileExists(atPath: fwURL.appendingPathComponent("MediaRemoteAdapter").path) { return fwURL }

        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-xk", zipURL.path, cacheDir.path]
        guard (try? unzip.run()) != nil else { return nil }
        unzip.waitUntilExit()
        return FileManager.default.fileExists(atPath: fwURL.appendingPathComponent("MediaRemoteAdapter").path) ? fwURL : nil
    }
}
