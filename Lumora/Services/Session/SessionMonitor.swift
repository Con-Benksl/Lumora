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
        HookSocketServer.shared.start { event in
            Task { await SessionStore.shared.process(event) }
        }
        CodexSessionWatcher.shared.start { event in
            Task { await SessionStore.shared.process(event) }
        }
    }

    func stopMonitoring() {
        CodexSessionWatcher.shared.stop()
        HookSocketServer.shared.stop()
        Task { await SessionStore.shared.stopPeriodicLivenessCheck() }
    }

    func approvePermission(sessionId: String) {
        Task {
            guard let session = await SessionStore.shared.session(for: sessionId),
                  let permission = session.activePermission else { return }
            HookSocketServer.shared.respondToPermission(toolUseId: permission.toolUseId, decision: "allow")
            await SessionStore.shared.process(.permissionApproved(sessionId: sessionId, toolUseId: permission.toolUseId))
        }
    }

    func denyPermission(sessionId: String, reason: String? = nil) {
        Task {
            guard let session = await SessionStore.shared.session(for: sessionId),
                  let permission = session.activePermission else { return }
            HookSocketServer.shared.respondToPermission(toolUseId: permission.toolUseId, decision: "deny", reason: reason)
            await SessionStore.shared.process(.permissionDenied(sessionId: sessionId, toolUseId: permission.toolUseId, reason: reason))
        }
    }

    func archiveSession(sessionId: String) {
        Task { await SessionStore.shared.process(.sessionEnded(sessionId: sessionId)) }
    }

    func refreshPreview(sessionId: String) {
        Task { await SessionStore.shared.process(.refreshPreview(sessionId: sessionId)) }
    }
}
