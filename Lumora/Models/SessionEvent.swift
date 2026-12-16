//
//  SessionEvent.swift
//  Lumora
//

import Foundation

enum SessionEvent: Sendable {
    case claudeHook(HookEvent)
    case codex(CodexSessionEvent)
    case opencode(OpencodeSessionEvent)
    case cursor(CursorSessionEvent)
    case permissionApproved(sessionId: String, toolUseId: String)
    case permissionDenied(sessionId: String, toolUseId: String, reason: String?)
    case permissionSocketFailed(sessionId: String, toolUseId: String)
    case sessionEnded(sessionId: String)
    case refreshPreview(sessionId: String)
}
