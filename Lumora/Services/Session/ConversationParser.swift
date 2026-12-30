//
//  ConversationParser.swift
//  Lumora
//
//  Fast, lightweight Claude JSONL reader for session title, token usage, and recent preview turns.
//

import Foundation

enum ConversationParser {
    nonisolated private static let maxPreviewTurns = 10

    nonisolated static func parse(sessionId: String, cwd: String) -> ConversationInfo {
        let encoded = cwd.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ".", with: "-")
        let path = ClaudePaths.projectsDir
            .appendingPathComponent(encoded)
            .appendingPathComponent("\(sessionId).jsonl")

        guard let data = try? Data(contentsOf: path),
              let content = String(data: data, encoding: .utf8) else {
            return ConversationInfo()
        }

        var info = ConversationInfo()
        var turns: [PreviewTurn] = []
        let lines = content.split(separator: "\n", omittingEmptySubsequences: true)

        for (idx, line) in lines.enumerated() {
            guard let lineData = line.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let type = json["type"] as? String else { continue }

            if type == "summary", let summary = json["summary"] as? String, !summary.isEmpty {
                info.summary = summary
                continue
            }

            guard type == "user" || type == "assistant",
                  let message = json["message"] as? [String: Any] else { continue }

            if let model = message["model"] as? String, !model.isEmpty {
                info.usage.modelName = model
            }

            if let usage = message["usage"] as? [String: Any] {
                let rawIn = usage["input_tokens"] as? Int ?? 0
                let cacheRead = usage["cache_read_input_tokens"] as? Int ?? 0
                let cacheCreate = usage["cache_creation_input_tokens"] as? Int ?? 0
                let rawOut = usage["output_tokens"] as? Int ?? 0

                info.usage.inputTokens += rawIn
                info.usage.cacheReadTokens += cacheRead
                info.usage.cacheCreationTokens += cacheCreate
                info.usage.outputTokens += rawOut

                let turnContext = rawIn + cacheRead + cacheCreate
                if turnContext > 0 {
                    info.usage.latestContextTokens = turnContext
                }
            }

            if let extracted = extractText(from: message["content"]) {
                let role: PreviewTurn.Role = type == "user" ? .user : (extracted.toolName != nil ? .tool : .assistant)
                let cleaned = extracted.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty, !cleaned.hasPrefix("<command-") else { continue }

                if role == .user {
                    if info.firstUserMessage == nil {
                        info.firstUserMessage = String(cleaned.prefix(80))
                    }
                    info.lastUserMessageDate = Date()
                }

                info.lastMessage = String(cleaned.prefix(160))
                info.lastMessageRole = role.rawValue
                info.lastToolName = extracted.toolName

                turns.append(PreviewTurn(
                    id: "\(sessionId)-\(idx)",
                    role: role,
                    title: extracted.toolName.map(ToolKind.displayName),
                    text: String(cleaned.prefix(400)),
                    timestamp: Date()
                ))
            }
        }

        if turns.count > maxPreviewTurns {
            info.recentTurns = Array(turns.suffix(maxPreviewTurns))
        } else {
            info.recentTurns = turns
        }
        return info
    }

    private nonisolated static func extractText(from content: Any?) -> (text: String, toolName: String?)? {
        if let str = content as? String {
            return (str, nil)
        }
        guard let blocks = content as? [[String: Any]] else { return nil }

        for block in blocks.reversed() {
            let blockType = block["type"] as? String
            if blockType == "text", let text = block["text"] as? String,
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return (text, nil)
            }
            if blockType == "tool_use", let name = block["name"] as? String {
                let input = block["input"] as? [String: Any]
                let detail = (input?["command"] as? String)
                    ?? (input?["file_path"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent }
                    ?? (input?["pattern"] as? String)
                    ?? (input?["description"] as? String)
                    ?? ""
                return (detail.isEmpty ? "Running \(ToolKind.displayName(name))" : detail, name)
            }
        }
        return nil
    }
}
