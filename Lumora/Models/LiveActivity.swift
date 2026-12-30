//
//  LiveActivity.swift
//  Lumora
//
//  Data model and MainActor store for local Live Activities pushed over /tmp/lumora.sock
//  (builds, tests, CI watchers, or user scripts). Uses single-shot expiry scheduling with
//  zero idle background timers.
//

import Combine
import Foundation

nonisolated enum LiveActivityStatus: String, Codable, Equatable, Sendable {
    case running
    case success
    case error
    case dismissed
}

nonisolated struct LiveActivityPayload: Codable, Equatable, Sendable {
    let type: String
    let id: String
    let title: String
    let subtitle: String?
    let progress: Double?
    let status: LiveActivityStatus
    let icon: String?
    let ttlSeconds: Double?

    init(
        type: String = "activity",
        id: String,
        title: String,
        subtitle: String? = nil,
        progress: Double? = nil,
        status: LiveActivityStatus = .running,
        icon: String? = nil,
        ttlSeconds: Double? = nil
    ) {
        self.type = type
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.progress = progress.map { min(1.0, max(0.0, $0)) }
        self.status = status
        self.icon = icon
        self.ttlSeconds = ttlSeconds
    }
}

struct LiveActivityItem: Equatable, Identifiable, Sendable {
    let id: String
    var title: String
    var subtitle: String?
    var progress: Double?
    var status: LiveActivityStatus
    var icon: String
    var updatedAt: Date
    var expiresAt: Date
}

@MainActor
final class LiveActivityStore: ObservableObject {
    static let shared = LiveActivityStore()

    private static let maxConcurrentItems = 6
    private static let defaultRunningTTL: Double = 300
    private static let defaultTerminalTTL: Double = 8
    private nonisolated static let allowedIcons: Set<String> = [
        "hammer.fill", "terminal.fill", "shippingbox.fill", "bolt.fill",
        "timer", "checkmark.circle.fill", "exclamationmark.triangle.fill",
        "arrow.triangle.2.circlepath", "cloud.fill", "sparkles", "wrench.and.screwdriver.fill"
    ]

    @Published private(set) var activities: [LiveActivityItem] = []

    private var expiryTask: Task<Void, Never>?

    private init() {}

    func ingest(_ payload: LiveActivityPayload, now: Date = Date()) {
        if payload.status == .dismissed {
            dismiss(id: payload.id)
            return
        }

        let defaultTTL = payload.status == .running ? Self.defaultRunningTTL : Self.defaultTerminalTTL
        let ttl = min(3600, max(1, payload.ttlSeconds ?? defaultTTL))
        let icon = Self.resolveIcon(payload.icon, status: payload.status)

        let item = LiveActivityItem(
            id: payload.id,
            title: payload.title,
            subtitle: payload.subtitle,
            progress: payload.progress.map { min(1.0, max(0.0, $0)) },
            status: payload.status,
            icon: icon,
            updatedAt: now,
            expiresAt: now.addingTimeInterval(ttl)
        )

        var next = activities.filter { $0.id != payload.id && $0.expiresAt > now }
        next.append(item)
        next.sort { a, b in
            let aRun = a.status == .running
            let bRun = b.status == .running
            if aRun != bRun { return aRun }
            return a.updatedAt > b.updatedAt
        }
        if next.count > Self.maxConcurrentItems {
            next = Array(next.prefix(Self.maxConcurrentItems))
        }
        activities = next
        rescheduleExpiry(now: now)
    }

    func dismiss(id: String) {
        let filtered = activities.filter { $0.id != id }
        guard filtered.count != activities.count else { return }
        activities = filtered
        rescheduleExpiry(now: Date())
    }

    func pruneExpired(now: Date = Date()) {
        let remaining = activities.filter { $0.expiresAt > now }
        if remaining.count != activities.count {
            activities = remaining
        }
        rescheduleExpiry(now: now)
    }

    func clearAll() {
        expiryTask?.cancel()
        expiryTask = nil
        activities.removeAll()
    }

    private func rescheduleExpiry(now: Date) {
        expiryTask?.cancel()
        expiryTask = nil
        guard let soonest = activities.map(\.expiresAt).min() else { return }
        let delay = max(0.1, soonest.timeIntervalSince(now))
        expiryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.pruneExpired(now: Date())
        }
    }

    nonisolated private static func resolveIcon(_ raw: String?, status: LiveActivityStatus) -> String {
        if let raw, allowedIcons.contains(raw) { return raw }
        switch status {
        case .running:   return "bolt.fill"
        case .success:   return "checkmark.circle.fill"
        case .error:     return "exclamationmark.triangle.fill"
        case .dismissed: return "bolt.fill"
        }
    }
}
