//
//  SessionEvent.swift
//  Lumora
//

import Foundation

enum SessionEvent: Sendable {
    case hook(HookEvent)
    case permissionApproved(sessionId: String, toolUseId: String)
    case permissionDenied(sessionId: String, toolUseId: String, reason: String?)
    case permissionSocketFailed(sessionId: String, toolUseId: String)
    case sessionEnded(sessionId: String)
    case refreshPreview(sessionId: String)
}
