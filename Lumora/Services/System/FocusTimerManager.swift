//
//  FocusTimerManager.swift
//  Lumora
//
//  Pure-Swift Pomodoro / Focus countdown manager integrated with LiveActivityStore.
//  Zero idle timers: tick Task runs strictly while countdown is active.
//

import Combine
import Foundation

nonisolated enum FocusPreset: Int, CaseIterable, Identifiable, Sendable {
    case shortBreak = 5
    case sprint = 15
    case pomodoro = 25
    case deepWork = 45

    var id: Int { rawValue }
    var durationSeconds: Int { rawValue * 60 }

    func shortTitle(isChinese: Bool) -> String {
        switch self {
        case .shortBreak: return isChinese ? "5分" : "5m"
        case .sprint:     return isChinese ? "15分" : "15m"
        case .pomodoro:   return isChinese ? "25分" : "25m"
        case .deepWork:   return isChinese ? "45分" : "45m"
        }
    }

    func label(isChinese: Bool) -> String {
        switch self {
        case .shortBreak: return isChinese ? "短休" : "Break"
        case .sprint:     return isChinese ? "冲刺" : "Sprint"
        case .pomodoro:   return isChinese ? "专注" : "Focus"
        case .deepWork:   return isChinese ? "深度" : "Deep"
        }
    }
}

nonisolated enum FocusTimerState: Equatable, Sendable {
    case idle
    case running
    case paused
}

nonisolated enum FocusTimerFormatter {
    static func formatCountdown(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let m = clamped / 60
        let s = clamped % 60
        return String(format: "%02d:%02d", m, s)
    }

    static func progress(totalSeconds: Int, remainingSeconds: Int) -> Double {
        guard totalSeconds > 0 else { return 0 }
        let elapsed = max(0, totalSeconds - max(0, remainingSeconds))
        return min(1.0, max(0.0, Double(elapsed) / Double(totalSeconds)))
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

    var progress: Double {
        FocusTimerFormatter.progress(totalSeconds: totalSeconds, remainingSeconds: remainingSeconds)
    }

    var formattedRemaining: String {
        FocusTimerFormatter.formatCountdown(remainingSeconds)
    }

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
                remainingSeconds = max(1, Int(ceil(endDate.timeIntervalSince(now))))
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
                try? await Task.sleep(for: .seconds(1))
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
        let title = isZh ? "\(activePreset.label(isChinese: true))已完成" : "\(activePreset.label(isChinese: false)) Complete"
        let sub = isZh ? "已完成 \(activePreset.rawValue) 分钟计时" : "Finished \(activePreset.rawValue)m session"
        LiveActivityStore.shared.ingest(LiveActivityPayload(
            id: Self.liveActivityId,
            title: title,
            subtitle: sub,
            progress: 1.0,
            status: .success,
            icon: "timer",
            ttlSeconds: 10
        ))
        NotificationSoundPlayer.play(AppSettings.notificationSound)
    }

    private func syncLiveActivity() {
        let isZh = LocalizationManager.shared.isChinese
        let title = state == .paused
            ? (isZh ? "\(activePreset.label(isChinese: true)) · 已暂停" : "\(activePreset.label(isChinese: false)) · Paused")
            : (isZh ? "\(activePreset.label(isChinese: true))计时" : "\(activePreset.label(isChinese: false)) Timer")
        LiveActivityStore.shared.ingest(LiveActivityPayload(
            id: Self.liveActivityId,
            title: title,
            subtitle: formattedRemaining,
            progress: progress,
            status: .running,
            icon: "timer",
            ttlSeconds: Double(max(60, remainingSeconds + 60))
        ))
    }
}
