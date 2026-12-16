//
//  OpencodeHookAdapter.swift
//  Lumora
//
//  Lightweight OpenCode bus event normalizer.
//

import Foundation

final class OpencodeHookAdapter: @unchecked Sendable {
    static let shared = OpencodeHookAdapter()

    private let lock = NSLock()
    private var sessionCwd: [String: String] = [:]

    private init() {}

    nonisolated func adapt(_ envelope: OpencodeHookEnvelope) -> [OpencodeSessionEvent] {
        guard envelope.origin.lowercased() == "opencode" else { return [] }
        let props = envelope.properties ?? [:]

        switch envelope.type {
        case "session.created", "session.updated":
            let info = dict(props["info"])
            guard let id = str(info?["id"]) ?? str(props["sessionID"]) else { return [] }
            let cwd = rememberCwd(str(info?["directory"]) ?? str(props["directory"]), for: id)
            return [.sessionStart(sessionId: id, cwd: cwd)]

        case "session.idle":
            guard let id = str(props["sessionID"]) else { return [] }
            return [.stop(sessionId: id, cwd: cwdFor(id, fallback: str(props["directory"])))]

        case "session.status":
            guard let id = str(props["sessionID"]) else { return [] }
            let status = dict(props["status"])
            let kind = str(status?["type"])?.lowercased()
            let cwd = cwdFor(id, fallback: str(props["directory"]))
            if kind == "idle" { return [.stop(sessionId: id, cwd: cwd)] }
            if kind == "busy" { return [.processingStarted(sessionId: id, cwd: cwd)] }
            return []

        case "permission.asked", "question.asked":
            guard let id = str(props["sessionID"]) else { return [] }
            return [.waitingForUserInput(sessionId: id, cwd: cwdFor(id, fallback: str(props["directory"])))]

        case "message.part.updated":
            guard let part = dict(props["part"]),
                  let id = str(part["sessionID"]) ?? str(props["sessionID"]) else { return [] }
            let cwd = cwdFor(id, fallback: str(props["directory"]))
            let partType = str(part["type"])?.lowercased() ?? ""
            switch partType {
            case "tool":
                let tool = str(part["tool"]) ?? "tool"
                let state = dict(part["state"])
                let input = dict(state?["input"])
                let summary = str(input?["command"]) ?? str(input?["file_path"]) ?? str(input?["path"]) ?? str(state?["title"])
                return [.toolActivity(sessionId: id, cwd: cwd, toolName: tool, summary: summary)]
            case "text":
                if let text = str(part["text"]), !text.isEmpty {
                    let role = str(dict(props["info"])?["role"])?.lowercased()
                    if role == "user" {
                        return [.userPrompt(sessionId: id, cwd: cwd, prompt: text)]
                    }
                    return [.assistantText(sessionId: id, cwd: cwd, text: text)]
                }
                return [.processingStarted(sessionId: id, cwd: cwd)]
            default:
                return []
            }

        default:
            return []
        }
    }

    private nonisolated func rememberCwd(_ candidate: String?, for sessionId: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        if let candidate, !candidate.isEmpty {
            sessionCwd[sessionId] = candidate
            return candidate
        }
        return sessionCwd[sessionId] ?? FileManager.default.homeDirectoryForCurrentUser.path
    }

    private nonisolated func cwdFor(_ sessionId: String, fallback: String?) -> String {
        rememberCwd(fallback, for: sessionId)
    }

    private nonisolated func dict(_ raw: Any?) -> [String: Any]? {
        if let codable = raw as? AnyCodable { return codable.value as? [String: Any] }
        return raw as? [String: Any]
    }

    private nonisolated func str(_ raw: Any?) -> String? {
        let value = (raw as? AnyCodable)?.value ?? raw
        guard let s = value as? String else { return nil }
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
