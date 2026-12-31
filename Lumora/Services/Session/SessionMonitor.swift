//
//  SessionMonitor.swift
//  Lumora
//

import Combine
import Foundation

@MainActor
final class SessionMonitor: ObservableObject {
    @Published var instances: [SessionState] = []
    @Published var pendingInstances: [SessionState] = []
    @Published var completionNotification: SessionCompletionNotification?

    private var cancellables = Set<AnyCancellable>()
    private var started = false

    init() {
        SessionStore.shared.sessionsPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] sessions in
                guard let self else { return }
                self.instances = sessions
                let pending = sessions.filter(\.needsAttention)
                if self.pendingInstances != pending {
                    self.pendingInstances = pending
                }
            }
            .store(in: &cancellables)

        SessionStore.shared.completionNotificationsPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                self?.completionNotification = notification
            }
            .store(in: &cancellables)
    }

    func startMonitoring() {
        guard !started else { return }
        started = true
        Task { await SessionStore.shared.startPeriodicLivenessCheck() }

        let dispatch: @Sendable (SessionEvent) -> Void = { event in
            SessionStore.shared.enqueue(event)
        }
        HookSocketServer.shared.start(
            onEvent: dispatch,
            onActivity: { activity in
                Task { @MainActor in
                    LiveActivityStore.shared.ingest(activity)
                    if activity.status == .error {
                        WebhookBridge.shared.notifyActivityError(activity)
                    }
                }
            },
            onQuota: { quota in
                Task { @MainActor in
                    SubscriptionQuotaStore.shared.ingestSocketQuota(quota)
                }
            }
        )
        CodexSessionWatcher.shared.start(onEvent: dispatch)
        // Warm up local quotas + dual-period (Today & 7-Day) usage cache in one single pass
        SubscriptionQuotaStore.shared.refresh(forceRemote: false)
    }

    func stopMonitoring() {
        started = false
        CodexSessionWatcher.shared.stop()
        HookSocketServer.shared.stop()
        Task { await SessionStore.shared.stopPeriodicLivenessCheck() }
    }

    func approvePermission(sessionId: String, toolUseId: String) {
        HookSocketServer.shared.respondToPermission(toolUseId: toolUseId, decision: "allow") { sent in
            guard sent else { return }
            SessionStore.shared.enqueue(.permissionApproved(sessionId: sessionId, toolUseId: toolUseId))
        }
    }

    func denyPermission(sessionId: String, toolUseId: String, reason: String? = nil) {
        HookSocketServer.shared.respondToPermission(toolUseId: toolUseId, decision: "deny", reason: reason) { sent in
            guard sent else { return }
            SessionStore.shared.enqueue(.permissionDenied(sessionId: sessionId, toolUseId: toolUseId, reason: reason))
        }
    }

    func archiveSession(sessionId: String) {
        SessionStore.shared.enqueue(.sessionEnded(sessionId: sessionId))
    }

    func refreshPreview(sessionId: String) {
        SessionStore.shared.enqueue(.refreshPreview(sessionId: sessionId))
    }
}
