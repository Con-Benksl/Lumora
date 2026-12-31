//
//  FocusTimerManager.swift
//  Lumora
//

import Combine
import Foundation

nonisolated enum FocusPreset: Int, CaseIterable, Identifiable, Sendable {
    case shortBreak = 5, sprint = 15, pomodoro = 25, deepWork = 45

    var id: Int { rawValue }
    var durationSeconds: Int { rawValue * 60 }
    func shortTitle(isChinese: Bool) -> String { isChinese ? "\(rawValue)分" : "\(rawValue)m" }

    func label(isChinese: Bool) -> String {
        switch self {
        case .shortBreak: return isChinese ? "短休" : "Break"
        case .sprint:     return isChinese ? "冲刺" : "Sprint"
        case .pomodoro:   return isChinese ? "专注" : "Focus"
        case .deepWork:   return isChinese ? "深度" : "Deep"
        }
    }
}

nonisolated enum FocusTimerState: Equatable, Sendable { case idle, running, paused }

nonisolated enum FocusTimerFormatter {
    static func formatCountdown(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        return String(format: "%02d:%02d", clamped / 60, clamped % 60)
    }

    static func progress(totalSeconds: Int, remainingSeconds: Int) -> Double {
        guard totalSeconds > 0 else { return 0 }
        return min(1.0, max(0.0, Double(max(0, totalSeconds - max(0, remainingSeconds))) / Double(totalSeconds)))
    }
}

@MainActor
final class FocusTimerManager: ObservableObject {
    static let shared = FocusTimerManager()
    static let liveActivityId = "lumora-focus-timer"

    @Published private(set) var state: FocusTimerState = .idle
    @Published private(set) var activePreset: FocusPreset = .pomodoro
    @Published private(set) var totalSeconds: Int = FocusPreset.pomodoro.durationSeconds
    @Published private(set) var remainingSeconds: Int = FocusPreset.pomodoro.durationSeconds

    private var endDate: Date?
    private var tickTask: Task<Void, Never>?

    private init() {}

    var isRunning: Bool { state == .running }
    var isActive: Bool { state != .idle }
    var progress: Double { FocusTimerFormatter.progress(totalSeconds: totalSeconds, remainingSeconds: remainingSeconds) }
    var formattedRemaining: String { FocusTimerFormatter.formatCountdown(remainingSeconds) }

    func start(preset: FocusPreset, now: Date = Date()) {
        activePreset = preset
        totalSeconds = preset.durationSeconds
        remainingSeconds = preset.durationSeconds
        endDate = now.addingTimeInterval(TimeInterval(totalSeconds))
        state = .running
        syncLiveActivity()
        startTickLoop()
    }

    func togglePause(now: Date = Date()) {
        switch state {
        case .running:
            if let endDate {
                let left = Int(ceil(endDate.timeIntervalSince(now)))
                if left <= 0 { complete(); return }
                remainingSeconds = left
            }
            endDate = nil
            state = .paused
            stopTickLoop()
            syncLiveActivity()
        case .paused:
            endDate = now.addingTimeInterval(TimeInterval(remainingSeconds))
            state = .running
            syncLiveActivity()
            startTickLoop()
        case .idle:
            start(preset: activePreset, now: now)
        }
    }

    func stop() {
        stopTickLoop()
        endDate = nil
        state = .idle
        remainingSeconds = activePreset.durationSeconds
        totalSeconds = activePreset.durationSeconds
        LiveActivityStore.shared.dismiss(id: Self.liveActivityId)
    }

    func tick(now: Date = Date()) {
        guard state == .running, let endDate else { return }
        let left = Int(ceil(endDate.timeIntervalSince(now)))
        if left <= 0 {
            complete()
        } else if left != remainingSeconds {
            remainingSeconds = left
            syncLiveActivity()
        }
    }

    private func startTickLoop() {
        stopTickLoop()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                // Align wakeup to the next exact second boundary relative to endDate (zero drift)
                let delay: Double
                if let end = self?.endDate {
                    let rem = end.timeIntervalSinceNow
                    let frac = rem - floor(rem)
                    delay = max(0.05, frac > 0.02 ? frac : 1.0)
                } else {
                    delay = 1.0
                }
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                self?.tick(now: Date())
            }
        }
    }

    private func stopTickLoop() {
        tickTask?.cancel()
        tickTask = nil
    }

    private func complete() {
        stopTickLoop()
        endDate = nil
        remainingSeconds = 0
        state = .idle

        let isZh = LocalizationManager.shared.isChinese
        let label = activePreset.label(isChinese: isZh)
        publishActivity(
            title: isZh ? "\(label)已完成" : "\(label) Complete",
            subtitle: isZh ? "已完成 \(activePreset.rawValue) 分钟计时" : "Finished \(activePreset.rawValue)m session",
            progress: 1.0, status: .success, ttl: 10
        )
        NotificationSoundPlayer.play(AppSettings.notificationSound)
    }

    private func syncLiveActivity() {
        let isZh = LocalizationManager.shared.isChinese
        let label = activePreset.label(isChinese: isZh)
        let title = state == .paused
            ? (isZh ? "\(label) · 已暂停" : "\(label) · Paused")
            : (isZh ? "\(label)计时" : "\(label) Timer")
        publishActivity(title: title, subtitle: formattedRemaining, progress: progress, status: .running, ttl: Double(max(60, remainingSeconds + 60)))
    }

    private func publishActivity(title: String, subtitle: String, progress: Double, status: LiveActivityStatus, ttl: Double) {
        LiveActivityStore.shared.ingest(LiveActivityPayload(
            id: Self.liveActivityId, title: title, subtitle: subtitle,
            progress: progress, status: status, icon: "timer", ttlSeconds: ttl
        ))
    }
}
