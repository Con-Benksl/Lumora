//
//  OpencodeHookModels.swift
//  Lumora
//

import Foundation

struct OpencodeHookEnvelope: Decodable, Sendable {
    let origin: String
    let type: String
    let properties: [String: AnyCodable]?
}

enum OpencodeSessionEvent: Sendable {
    case sessionStart(sessionId: String, cwd: String)
    case userPrompt(sessionId: String, cwd: String, prompt: String)
    case assistantText(sessionId: String, cwd: String, text: String)
    case toolActivity(sessionId: String, cwd: String, toolName: String, summary: String?)
    case processingStarted(sessionId: String, cwd: String)
    case waitingForUserInput(sessionId: String, cwd: String)
    case stop(sessionId: String, cwd: String)
}
