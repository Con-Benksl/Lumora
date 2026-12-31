//
//  WebhookBridge.swift
//  Lumora
//
//  Opt-in pure-URLSession outbound webhook dispatcher (zero network traffic unless enabled).
//

import Foundation
import os.log

private nonisolated let webhookLogger = Logger(subsystem: "com.conbenksl.lumora", category: "Webhook")

nonisolated enum WebhookPreset: String, CaseIterable, Identifiable, Sendable {
    case generic, bark, ntfy, feishu, slack, discord

    var id: String { rawValue }
    static func resolve(_ raw: String) -> WebhookPreset { WebhookPreset(rawValue: raw) ?? .generic }

    func displayName(isChinese: Bool) -> String {
        switch self {
        case .generic: return isChinese ? "通用 JSON" : "Generic JSON"
        case .bark:    return "Bark"
        case .ntfy:    return "ntfy"
        case .feishu:  return isChinese ? "飞书 / Feishu" : "Feishu / Lark"
        case .slack:   return "Slack"
        case .discord: return "Discord"
        }
    }
}

nonisolated enum WebhookEventKind: String, Sendable {
    case sessionCompleted = "session_completed"
    case approvalStalled = "approval_stalled"
    case activityError = "activity_error"
    case test = "test"
}

nonisolated struct WebhookPayloadEvent: Equatable, Sendable {
    let kind: WebhookEventKind
    let title: String
    let body: String
    let provider: String?
    let project: String?
    let timestamp: Date
}

nonisolated enum WebhookFormatter {
    static func validateURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    static func buildRequest(url: URL, preset: WebhookPreset, event: WebhookPayloadEvent) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 8

        if preset == .ntfy {
            req.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
            let sanitizedTitle = event.title.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
            let headerTitle = sanitizedTitle.allSatisfy(\.isASCII)
                ? sanitizedTitle
                : "=?UTF-8?B?\(Data(sanitizedTitle.utf8).base64EncodedString())?="
            req.setValue(headerTitle, forHTTPHeaderField: "Title")
            req.setValue("sparkles,lumora", forHTTPHeaderField: "Tags")
            req.httpBody = Data(event.body.utf8)
            return req
        }

        let payload: [String: Any]
        switch preset {
        case .generic:
            var p: [String: Any] = [
                "source": "lumora", "event": event.kind.rawValue,
                "title": event.title, "body": event.body,
                "timestamp": event.timestamp.formatted(.iso8601)
            ]
            if let provider = event.provider { p["provider"] = provider }
            if let project = event.project { p["project"] = project }
            payload = p
        case .bark:
            payload = ["title": event.title, "body": event.body, "group": "Lumora"]
        case .feishu:
            payload = ["msg_type": "text", "content": ["text": "[Lumora] \(event.title)\n\(event.body)"]]
        case .slack:
            payload = ["text": "*[Lumora] \(event.title)*\n\(event.body)"]
        case .discord:
            payload = ["content": "**[Lumora] \(event.title)**\n\(event.body)"]
        case .ntfy:
            payload = [:]
        }
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        return req
    }
}

@MainActor
final class WebhookBridge {
    static let shared = WebhookBridge()

    private var stallTasks: [String: Task<Void, Never>] = [:]
    private var notifiedToolUseIds: Set<String> = []
    private let session: URLSession

    private init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 10
        self.session = URLSession(configuration: config)
    }

    func syncPendingApprovals(_ sessions: [SessionState]) {
        guard AppSettings.webhookEnabled, AppSettings.webhookNotifyOnApprovalStall else {
            if !stallTasks.isEmpty { cancelAllStallTasks() }
            if !notifiedToolUseIds.isEmpty { notifiedToolUseIds.removeAll() }
            return
        }

        let waiting = sessions.filter { $0.phase.isWaitingForApproval }
        let activeToolIds = Set(waiting.compactMap(\.pendingToolId))

        for (toolId, task) in stallTasks where !activeToolIds.contains(toolId) {
            task.cancel()
            stallTasks.removeValue(forKey: toolId)
        }
        notifiedToolUseIds.formIntersection(activeToolIds)

        let delaySeconds = AppSettings.webhookApprovalDelaySeconds
        let isZh = LocalizationManager.shared.isChinese

        for item in waiting {
            guard let permission = item.activePermission else { continue }
            let toolId = permission.toolUseId
            guard stallTasks[toolId] == nil, !notifiedToolUseIds.contains(toolId) else { continue }

            let providerName = item.provider.displayName
            let projectName = item.projectName
            let toolDisplay = ToolKind.displayName(permission.toolName)
            let inputPreview = permission.formattedInput ?? toolDisplay
            let riskPrefix = permission.riskAssessment.level == .danger ? (isZh ? "【高危】" : "[DANGER] ") : ""

            let title = isZh
                ? "\(riskPrefix)\(providerName) 等待审批 (\(projectName))"
                : "\(riskPrefix)\(providerName) awaiting approval (\(projectName))"
            let body = isZh
                ? "工具：\(toolDisplay) · \(inputPreview)（已等待 \(delaySeconds) 秒）"
                : "Tool: \(toolDisplay) · \(inputPreview) (waiting \(delaySeconds)s)"

            stallTasks[toolId] = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delaySeconds))
                guard !Task.isCancelled, let self else { return }
                self.stallTasks.removeValue(forKey: toolId)
                guard AppSettings.webhookEnabled, AppSettings.webhookNotifyOnApprovalStall else { return }
                self.notifiedToolUseIds.insert(toolId)
                self.dispatchIfConfigured(WebhookPayloadEvent(
                    kind: .approvalStalled, title: title, body: body,
                    provider: providerName, project: projectName, timestamp: Date()
                ))
            }
        }
    }

    func notifySessionCompleted(_ sessionState: SessionState) {
        guard AppSettings.webhookEnabled, AppSettings.webhookNotifyOnComplete,
              !WindowFocusService.isFrontmostApp(for: sessionState.pid) else { return }
        let isZh = LocalizationManager.shared.isChinese
        let title = isZh ? "\(sessionState.provider.displayName) 任务已完成" : "\(sessionState.provider.displayName) finished task"
        let body = "\(sessionState.projectName) · \(sessionState.lastMessage ?? sessionState.displayTitle)"
        dispatchIfConfigured(WebhookPayloadEvent(
            kind: .sessionCompleted, title: title, body: body,
            provider: sessionState.provider.displayName, project: sessionState.projectName, timestamp: Date()
        ))
    }

    func notifyActivityError(_ payload: LiveActivityPayload) {
        guard AppSettings.webhookEnabled, AppSettings.webhookNotifyOnActivityError else { return }
        let isZh = LocalizationManager.shared.isChinese
        dispatchIfConfigured(WebhookPayloadEvent(
            kind: .activityError,
            title: isZh ? "任务失败：\(payload.title)" : "Activity failed: \(payload.title)",
            body: payload.subtitle ?? payload.id,
            provider: "LiveActivity", project: nil, timestamp: Date()
        ))
    }

    func sendTest(urlString: String, preset: WebhookPreset, isChinese: Bool) async -> Result<Int, Error> {
        guard let url = WebhookFormatter.validateURL(urlString) else {
            return .failure(makeError(-1, isChinese ? "无效的 HTTP/HTTPS 地址" : "Invalid HTTP/HTTPS URL"))
        }
        let event = WebhookPayloadEvent(
            kind: .test,
            title: isChinese ? "Lumora 远程通知测试" : "Lumora Webhook Test",
            body: isChinese ? "连接成功！当 AI 任务完成或审批超时未响应时，你会收到类似推送。" : "Connected! You will receive alerts here when AI tasks finish or approvals stall.",
            provider: "Lumora", project: nil, timestamp: Date()
        )
        do {
            let (_, response) = try await session.data(for: WebhookFormatter.buildRequest(url: url, preset: preset, event: event))
            let code = (response as? HTTPURLResponse)?.statusCode ?? 200
            return (200...299).contains(code) ? .success(code) : .failure(makeError(code, "HTTP \(code)"))
        } catch {
            return .failure(error)
        }
    }

    private func makeError(_ code: Int, _ message: String) -> NSError {
        NSError(domain: "com.conbenksl.lumora.webhook", code: code, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private func cancelAllStallTasks() {
        for task in stallTasks.values { task.cancel() }
        stallTasks.removeAll()
    }

    private func dispatchIfConfigured(_ event: WebhookPayloadEvent) {
        guard AppSettings.webhookEnabled, let url = WebhookFormatter.validateURL(AppSettings.webhookURL) else { return }
        let request = WebhookFormatter.buildRequest(url: url, preset: WebhookPreset.resolve(AppSettings.webhookPresetRaw), event: event)
        let urlSession = session
        Task.detached(priority: .utility) {
            do {
                _ = try await urlSession.data(for: request)
            } catch {
                webhookLogger.debug("Webhook dispatch failed: \(error.localizedDescription)")
            }
        }
    }
}
