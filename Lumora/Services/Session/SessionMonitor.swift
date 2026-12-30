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

    init() {
        SessionStore.shared.sessionsPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] sessions in
                self?.instances = sessions
                self?.pendingInstances = sessions.filter(\.needsAttention)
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
        Task { await SessionStore.shared.startPeriodicLivenessCheck() }
        let dispatch: @Sendable (SessionEvent) -> Void = { event in
            Task { await SessionStore.shared.process(event) }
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
    }

    func stopMonitoring() {
        CodexSessionWatcher.shared.stop()
        HookSocketServer.shared.stop()
        Task { await SessionStore.shared.stopPeriodicLivenessCheck() }
    }

    /// Approves ONLY the exact immutable permission request ID displayed to the user,
    /// committing state transition only after the socket response actually succeeds.
    func approvePermission(sessionId: String, toolUseId: String) {
        HookSocketServer.shared.respondToPermission(toolUseId: toolUseId, decision: "allow") { sent in
            guard sent else { return }
            Task { await SessionStore.shared.process(.permissionApproved(sessionId: sessionId, toolUseId: toolUseId)) }
        }
    }

    func denyPermission(sessionId: String, toolUseId: String, reason: String? = nil) {
        HookSocketServer.shared.respondToPermission(toolUseId: toolUseId, decision: "deny", reason: reason) { sent in
            guard sent else { return }
            Task { await SessionStore.shared.process(.permissionDenied(sessionId: sessionId, toolUseId: toolUseId, reason: reason)) }
        }
    }

    func archiveSession(sessionId: String) {
        Task { await SessionStore.shared.process(.sessionEnded(sessionId: sessionId)) }
    }

    func refreshPreview(sessionId: String) {
        Task { await SessionStore.shared.process(.refreshPreview(sessionId: sessionId)) }
    }
}
