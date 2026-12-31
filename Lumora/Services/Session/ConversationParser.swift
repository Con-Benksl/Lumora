//
//  ConversationParser.swift
//  Lumora
//
//  Incremental byte-offset cached Claude JSONL parser (zero full-file String copies).
//

import Foundation

nonisolated enum ConversationParser {
    private static let maxPreviewTurns = 10
    private static let maxCacheEntries = 64

    private struct MsgUsage {
        var input: Int
        var output: Int
        var cacheRead: Int
        var cacheCreate: Int
    }

    private struct CachedParseState {
        var mtime: Date
        var size: UInt64
        var offset: UInt64
        var lineIndex: Int
        var anonymousCounter: Int
        var usageByKey: [String: MsgUsage]
        var info: ConversationInfo
        var lastAccess: Date
    }

    private static let lock = NSLock()
    private nonisolated(unsafe) static var cache: [String: CachedParseState] = [:]

    static func parse(sessionId: String, cwd: String) -> ConversationInfo {
        let encoded = cwd.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ".", with: "-")
        let url = ClaudePaths.projectsDir
            .appendingPathComponent(encoded)
            .appendingPathComponent("\(sessionId).jsonl")

        guard let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let mtime = vals.contentModificationDate,
              let sizeInt = vals.fileSize, sizeInt > 0 else {
            return ConversationInfo()
        }
        let fileSize = UInt64(sizeInt)
        let key = url.path

        lock.lock()
        var state = cache[key]
        if let existing = state, existing.mtime == mtime, existing.size == fileSize {
            state?.lastAccess = Date()
            cache[key] = state
            lock.unlock()
            return existing.info
        }
        lock.unlock()

        // If the file only grew since our last parse, read ONLY the appended bytes (O(delta)).
        let startOffset: UInt64
        if let existing = state, fileSize >= existing.offset {
            startOffset = existing.offset
        } else {
            state = CachedParseState(
                mtime: mtime, size: 0, offset: 0, lineIndex: 0, anonymousCounter: 0,
                usageByKey: [:], info: ConversationInfo(), lastAccess: Date()
            )
            startOffset = 0
        }

        guard let delta = JSONLByteScanner.readCompleteDelta(of: url, fromOffset: startOffset) else {
            return state?.info ?? ConversationInfo()
        }

        var updated = state ?? CachedParseState(
            mtime: mtime, size: 0, offset: 0, lineIndex: 0, anonymousCounter: 0,
            usageByKey: [:], info: ConversationInfo(), lastAccess: Date()
        )
        consume(delta.data, sessionId: sessionId, fallbackDate: mtime, state: &updated)
        updated.mtime = mtime
        updated.size = fileSize
        updated.offset = delta.newOffset
        updated.lastAccess = Date()

        // Recompute cumulative usage totals cleanly from deduplicated message map
        var totalIn = 0, totalOut = 0, totalRead = 0, totalCreate = 0
        for u in updated.usageByKey.values {
            totalIn += u.input
            totalOut += u.output
            totalRead += u.cacheRead
            totalCreate += u.cacheCreate
        }
        updated.info.usage.inputTokens = totalIn
        updated.info.usage.outputTokens = totalOut
        updated.info.usage.cacheReadTokens = totalRead
        updated.info.usage.cacheCreationTokens = totalCreate

        lock.lock()
        if cache.count >= maxCacheEntries, cache[key] == nil {
            if let oldest = cache.min(by: { $0.value.lastAccess < $1.value.lastAccess })?.key {
                cache.removeValue(forKey: oldest)
            }
        }
        cache[key] = updated
        lock.unlock()

        return updated.info
    }

    private static func consume(_ data: Data, sessionId: String, fallbackDate: Date, state: inout CachedParseState) {
        JSONLByteScanner.enumerateMatchingLines(in: data, needles: []) { lineData in
            state.lineIndex += 1
            guard let json = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let type = json["type"] as? String else { return }

            if type == "summary", let summary = json["summary"] as? String, !summary.isEmpty {
                state.info.summary = summary
                return
            }

            guard type == "user" || type == "assistant",
                  let message = json["message"] as? [String: Any] else { return }

            if let model = message["model"] as? String, !model.isEmpty {
                state.info.usage.modelName = model
            }

            if type == "assistant", let usage = message["usage"] as? [String: Any] {
                let rawIn = usage["input_tokens"] as? Int ?? 0
                let cacheRead = usage["cache_read_input_tokens"] as? Int ?? 0
                let cacheCreate = usage["cache_creation_input_tokens"] as? Int ?? 0
                let rawOut = usage["output_tokens"] as? Int ?? 0

                if (rawIn + cacheRead + cacheCreate + rawOut) > 0 {
                    let msgKey: String
                    if let mid = message["id"] as? String, !mid.isEmpty {
                        msgKey = "msg:\(mid)"
                    } else if let rid = json["requestId"] as? String, !rid.isEmpty {
                        msgKey = "req:\(rid)"
                    } else {
                        state.anonymousCounter += 1
                        msgKey = "anon:\(state.anonymousCounter)"
                    }

                    let candidate = MsgUsage(input: rawIn, output: rawOut, cacheRead: cacheRead, cacheCreate: cacheCreate)
                    if let prev = state.usageByKey[msgKey] {
                        let prevSum = prev.input + prev.output + prev.cacheRead + prev.cacheCreate
                        let newSum = rawIn + rawOut + cacheRead + cacheCreate
                        if rawOut >= prev.output || newSum >= prevSum {
                            state.usageByKey[msgKey] = candidate
                        }
                    } else {
                        state.usageByKey[msgKey] = candidate
                    }

                    let turnContext = rawIn + cacheRead + cacheCreate
                    if turnContext > 0 { state.info.usage.latestContextTokens = turnContext }
                }
            }

            if let extracted = extractText(from: message["content"]) {
                let role: PreviewTurn.Role = type == "user" ? .user : (extracted.toolName != nil ? .tool : .assistant)
                let cleaned = extracted.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty, !cleaned.hasPrefix("<command-") else { return }

                let ts = (json["timestamp"] as? String).flatMap(FastDateParser.parseISO8601) ?? fallbackDate
                if role == .user {
                    if state.info.firstUserMessage == nil { state.info.firstUserMessage = String(cleaned.prefix(80)) }
                    state.info.lastUserMessageDate = ts
                }
                state.info.lastMessage = String(cleaned.prefix(160))

                state.info.recentTurns.append(PreviewTurn(
                    id: "\(sessionId)-\(state.lineIndex)",
                    role: role,
                    title: extracted.toolName.map(ToolKind.displayName),
                    text: String(cleaned.prefix(400)),
                    timestamp: ts
                ))
                if state.info.recentTurns.count > maxPreviewTurns {
                    state.info.recentTurns.removeFirst(state.info.recentTurns.count - maxPreviewTurns)
                }
            }
        }
    }

    private static func extractText(from content: Any?) -> (text: String, toolName: String?)? {
        if let str = content as? String { return (str, nil) }
        guard let blocks = content as? [[String: Any]] else { return nil }

        for block in blocks.reversed() {
            let blockType = block["type"] as? String
            if blockType == "text", let text = block["text"] as? String,
               text.contains(where: { !$0.isWhitespace }) {
                return (text, nil)
            }
            if blockType == "tool_use", let name = block["name"] as? String {
                let input = block["input"] as? [String: Any]
                let detail = (input?["command"] as? String)
                    ?? (input?["file_path"] as? String).map { ($0 as NSString).lastPathComponent }
                    ?? (input?["pattern"] as? String)
                    ?? (input?["description"] as? String)
                    ?? ""
                return (detail.isEmpty ? "Running \(ToolKind.displayName(name))" : detail, name)
            }
        }
        return nil
    }
}
