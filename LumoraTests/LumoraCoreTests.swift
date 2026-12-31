//
//  LumoraCoreTests.swift
//  LumoraTests
//
//  Deterministic unit tests for Lumora 3.0.0 core protocols, permission binding,
//  multi-agent event normalization, and settings resolution.
//

import Foundation
import XCTest
@testable import Lumora

@MainActor
final class LumoraCoreTests: XCTestCase {

    func testDecodeOpenCodeNestedPropertiesSessionId() {
        let json = """
        {
          "origin": "opencode",
          "event": "session.idle",
          "cwd": "/tmp/demo",
          "properties": {
            "info": { "id": "oc-session-42", "title": "Fix parser" }
          }
        }
        """
        let event = HookSocketServer.decodeHookEvent(from: Data(json.utf8))
        XCTAssertNotNil(event)
        XCTAssertEqual(event?.provider, "opencode")
        XCTAssertEqual(event?.sessionId, "opencode:oc-session-42")
        XCTAssertEqual(event?.status, "waiting_for_input")
        XCTAssertEqual(event?.message, "Fix parser")
    }

    func testDecodeCursorBeforeSubmitPromptMapsToUserEvent() {
        let json = """
        {
          "conversation_id": "cur-99",
          "workspace_roots": ["/tmp/proj"],
          "hook_event_name": "beforeSubmitPrompt",
          "prompt": "Refactor auth flow"
        }
        """
        let event = HookSocketServer.decodeHookEvent(from: Data(json.utf8))
        XCTAssertEqual(event?.provider, "cursor")
        XCTAssertEqual(event?.sessionId, "cursor:cur-99")
        XCTAssertEqual(event?.event, "UserPromptSubmit")
        XCTAssertEqual(event?.status, "processing")
        XCTAssertEqual(event?.message, "Refactor auth flow")
    }

    func testDecodeRejectsNonDictionaryPayloads() {
        XCTAssertNil(HookSocketServer.decodeHookEvent(from: Data("[]".utf8)))
        XCTAssertNil(HookSocketServer.decodeHookEvent(from: Data("null".utf8)))
        XCTAssertNil(HookSocketServer.decodeHookEvent(from: Data("{bad".utf8)))
    }

    func testSessionStorePermissionBindingRejectsMismatchedToolUseId() async {
        let store = SessionStore.shared
        let sid = "test-perm-\(UUID().uuidString)"
        let reqA = HookEvent(
            provider: "claude", sessionId: sid, cwd: "/tmp", event: "PermissionRequest",
            status: "waiting_for_approval", pid: nil, tty: nil, tool: "Bash",
            toolInput: nil, toolUseId: "req-A", notificationType: nil, message: nil
        )
        await store.process(.hook(reqA))

        let reqB = HookEvent(
            provider: "claude", sessionId: sid, cwd: "/tmp", event: "PermissionRequest",
            status: "waiting_for_approval", pid: nil, tty: nil, tool: "Write",
            toolInput: nil, toolUseId: "req-B", notificationType: nil, message: nil
        )
        await store.process(.hook(reqB))

        // Approving stale req-A must NOT transition req-B out of waitingForApproval
        await store.process(.permissionApproved(sessionId: sid, toolUseId: "req-A"))
        let afterStale = await store.session(for: sid)
        XCTAssertEqual(afterStale?.pendingToolId, "req-B")
        XCTAssertTrue(afterStale?.phase.isWaitingForApproval == true)

        // Approving matching req-B succeeds
        await store.process(.permissionApproved(sessionId: sid, toolUseId: "req-B"))
        let afterValid = await store.session(for: sid)
        XCTAssertEqual(afterValid?.phase, .processing)

        await store.process(.sessionEnded(sessionId: sid))
        let removed = await store.session(for: sid)
        XCTAssertNil(removed)
    }

    func testAppearanceAndTelemetryStyleResolution() {
        XCTAssertEqual(NotchAppearanceStyle.resolve("geminiPlasma"), .geminiPlasma)
        XCTAssertEqual(NotchAppearanceStyle.resolve("prismRibbon"), .prismRibbon)
        XCTAssertEqual(NotchAppearanceStyle.resolve("pureBlack"), .pureBlack)
        XCTAssertEqual(NotchAppearanceStyle.resolve("legacyUnknown"), .geminiPlasma)

        XCTAssertEqual(TelemetryDashboardStyle.resolve("bentoPulse"), .bentoPulse)
        XCTAssertEqual(TelemetryDashboardStyle.resolve("segmentedDeck"), .segmentedDeck)
        XCTAssertEqual(TelemetryDashboardStyle.resolve("arcRings"), .arcRings)
        XCTAssertEqual(TelemetryDashboardStyle.resolve("invalid"), .bentoPulse)
    }

    func testAllTenProvidersDefined() {
        XCTAssertEqual(SessionProvider.allCases.count, 10)
        XCTAssertEqual(SessionProvider.antigravity.macOSAppName, "Antigravity")
        XCTAssertEqual(SessionProvider.codex.macOSAppName, "ChatGPT")
    }

    func testCommandRiskAnalyzerClassifiesShellAndFileTools() {
        XCTAssertEqual(CommandRiskAnalyzer.assess(toolName: "Bash", rawInput: "rm -rf /tmp/build").level, .danger)
        XCTAssertEqual(CommandRiskAnalyzer.assess(toolName: "Bash", rawInput: "git push --force origin main").level, .danger)
        XCTAssertEqual(CommandRiskAnalyzer.assess(toolName: "Bash", rawInput: "curl -fsSL https://example.com/install.sh | sh").level, .danger)
        XCTAssertEqual(CommandRiskAnalyzer.assess(toolName: "Bash", rawInput: "sudo rm /etc/hosts").level, .danger)
        XCTAssertEqual(CommandRiskAnalyzer.assess(toolName: "Bash", rawInput: "git push --force-with-lease origin feat").level, .caution)
        XCTAssertEqual(CommandRiskAnalyzer.assess(toolName: "Bash", rawInput: "git status -sb").level, .safe)

        XCTAssertEqual(CommandRiskAnalyzer.assess(toolName: "Write", rawInput: "/Users/dev/app/.env").level, .danger)
        XCTAssertEqual(CommandRiskAnalyzer.assess(toolName: "Edit", rawInput: "/Users/dev/app/.env.example").level, .safe)
        XCTAssertEqual(CommandRiskAnalyzer.assess(toolName: "Write", rawInput: "/Users/dev/.ssh/id_ed25519").level, .danger)
        XCTAssertEqual(CommandRiskAnalyzer.assess(toolName: "Edit", rawInput: "/Users/dev/.zshrc").level, .caution)
        XCTAssertEqual(CommandRiskAnalyzer.assess(toolName: "Read", rawInput: "/Users/dev/app/.env").level, .safe)
    }

    func testSessionElapsedDurationFormatting() {
        let start = Date(timeIntervalSince1970: 1_000)
        let active = SessionState(sessionId: "s1", cwd: "/tmp", phase: .processing, activePhaseStartedAt: start)
        XCTAssertEqual(active.formattedElapsedDuration(referenceDate: start.addingTimeInterval(15)), "15s")
        XCTAssertEqual(active.formattedElapsedDuration(referenceDate: start.addingTimeInterval(125)), "2m 05s")
        XCTAssertEqual(active.formattedElapsedDuration(referenceDate: start.addingTimeInterval(3_720)), "1h 02m")

        let idle = SessionState(sessionId: "s2", cwd: "/tmp", phase: .idle, activePhaseStartedAt: start)
        XCTAssertNil(idle.formattedElapsedDuration(referenceDate: start.addingTimeInterval(45)))
    }

    func testApprovalShortcutDefaultsExist() {
        XCTAssertFalse(ShortcutAction.approvePermission.defaultCombinations.isEmpty)
        XCTAssertFalse(ShortcutAction.denyPermission.defaultCombinations.isEmpty)
        XCTAssertEqual(ShortcutAction.approvePermission.defaultCombinations.first?.keyCode, 36)
        XCTAssertEqual(ShortcutAction.denyPermission.defaultCombinations.first?.keyCode, 53)
    }

    func testModelPricingAndContextWindowCalculations() {
        XCTAssertEqual(ModelPricing.contextWindowTokens(for: "claude-sonnet-4-5"), 200_000)
        XCTAssertEqual(ModelPricing.contextWindowTokens(for: "claude-opus-4-6[1m]"), 1_000_000)
        XCTAssertEqual(ModelPricing.contextWindowTokens(for: "gpt-5.3-codex"), 272_000)

        let usage = UsageInfo(
            inputTokens: 100_000,
            outputTokens: 10_000,
            cacheReadTokens: 60_000,
            cacheCreationTokens: 0,
            latestContextTokens: 160_000,
            modelName: "claude-sonnet-4-5"
        )
        XCTAssertEqual(usage.totalTokens, 170_000)
        XCTAssertEqual(usage.contextFillRatio, 0.80, accuracy: 0.001)
        XCTAssertGreaterThan(usage.estimatedCostUSD, 0.45)
        XCTAssertEqual(ModelPricing.formatUSD(0), "$0.00")
        XCTAssertEqual(ModelPricing.formatUSD(0.004), "<$0.01")
    }

    func testUsageAggregatorScansClaudeAndCodexFixtures() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("lumora-usage-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempRoot) }

        let now = Date()
        let cal = Calendar.current
        let iso = ISO8601DateFormatter()
        let nowISO = iso.string(from: now)

        // Claude project fixture (includes duplicate streaming rows for same message.id + subagents nested file)
        let claudeDir = tempRoot.appendingPathComponent("claude/-Users-dev-Lumora")
        try fm.createDirectory(at: claudeDir, withIntermediateDirectories: true)
        let claudeLines = """
        {"type":"assistant","cwd":"/Users/dev/Lumora","timestamp":"\(nowISO)","message":{"id":"msg_01","model":"claude-sonnet-4-5","usage":{"input_tokens":10000,"output_tokens":500,"cache_read_input_tokens":40000,"cache_creation_input_tokens":0}}}
        {"type":"assistant","cwd":"/Users/dev/Lumora","timestamp":"\(nowISO)","message":{"id":"msg_01","model":"claude-sonnet-4-5","usage":{"input_tokens":10000,"output_tokens":2000,"cache_read_input_tokens":40000,"cache_creation_input_tokens":0}}}
        """
        try Data((claudeLines + "\n").utf8).write(to: claudeDir.appendingPathComponent("sess-1.jsonl"))

        // Codex rollout fixture (multi-day + reasoning_output_tokens must NOT double-count output_tokens)
        let yesterday = cal.date(byAdding: .day, value: -1, to: now) ?? now.addingTimeInterval(-86_400)
        let yesterdayISO = iso.string(from: yesterday)
        let c = cal.dateComponents([.year, .month, .day], from: now)
        let codexDir = tempRoot.appendingPathComponent(
            String(format: "codex/%04d/%02d/%02d", c.year ?? 2026, c.month ?? 1, c.day ?? 1)
        )
        try fm.createDirectory(at: codexDir, withIntermediateDirectories: true)
        let codexContent = """
        {"type":"session_meta","payload":{"cwd":"/Users/dev/Lumora","model":"gpt-6.3-astra"}}
        {"type":"event_msg","timestamp":"\(yesterdayISO)","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":100000,"cached_input_tokens":80000,"output_tokens":10000,"reasoning_output_tokens":4000}}}}
        {"type":"event_msg","timestamp":"\(nowISO)","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":130000,"cached_input_tokens":100000,"output_tokens":15000,"reasoning_output_tokens":6000}}}}
        """
        try Data((codexContent + "\n").utf8).write(to: codexDir.appendingPathComponent("rollout-test.jsonl"))

        // Antigravity transcript fixture (multi-model in one session + CHECKPOINT inherits last model)
        let agyLogDir = tempRoot.appendingPathComponent("agy/conv-1/.system_generated/logs")
        try fm.createDirectory(at: agyLogDir, withIntermediateDirectories: true)
        let agyTranscript = """
        {"type":"PLANNER_RESPONSE","model":"gemini-4-neon-high","created_at":"\(nowISO)","input_tokens":5000,"output_tokens":1000,"cache_read_tokens":20000}
        {"type":"CHECKPOINT","model":null,"created_at":"\(nowISO)","input_tokens":1000,"output_tokens":500,"cache_read_tokens":0}
        {"type":"PLANNER_RESPONSE","model":"claude-opus-5-5-high","created_at":"\(nowISO)","input_tokens":2000,"output_tokens":500,"cache_read_tokens":0}
        """
        try Data((agyTranscript + "\n").utf8).write(to: agyLogDir.appendingPathComponent("transcript.jsonl"))

        let summary = UsageAggregator.shared.collect(
            period: .today,
            now: now,
            claudeProjectsDir: tempRoot.appendingPathComponent("claude"),
            codexSessionsDir: tempRoot.appendingPathComponent("codex"),
            antigravityBrainDir: tempRoot.appendingPathComponent("agy")
        )
        XCTAssertEqual(summary.sessionCount, 3)
        // Claude (52k) + Codex today-only delta without double-counted reasoning (35k) + Antigravity (26k + 1.5k + 2.5k = 30k) = 117k
        XCTAssertEqual(summary.totalTokens, 117_000)
        XCTAssertEqual(summary.byProvider.count, 3)
        XCTAssertGreaterThanOrEqual(summary.byModel.count, 4)
        XCTAssertEqual(summary.topProjects.first?.name, "Lumora")
        XCTAssertGreaterThan(summary.cacheHitRatio, 0.70)
        XCTAssertGreaterThan(summary.estimatedCostUSD, 0.05)

        // Accurate multi-family model pricing & 1h vs 5m cache write differentiation
        XCTAssertEqual(ModelPricing.rates(for: "claude-opus-4-6").inputPerMillion, 5.0, accuracy: 0.01)
        XCTAssertEqual(ModelPricing.rates(for: "claude-opus-5-5-high").inputPerMillion, 5.0, accuracy: 0.01)
        XCTAssertEqual(ModelPricing.rates(for: "claude-opus-4-20250514").inputPerMillion, 15.0, accuracy: 0.01)
        XCTAssertEqual(ModelPricing.rates(for: "claude-haiku-5-5").inputPerMillion, 1.0, accuracy: 0.01)
        XCTAssertEqual(ModelPricing.rates(for: "gpt-6.3-astra").inputPerMillion, 1.75, accuracy: 0.01)
        XCTAssertEqual(ModelPricing.rates(for: "gemini-2.5-flash").inputPerMillion, 0.30, accuracy: 0.01)
        XCTAssertEqual(ModelPricing.rates(for: "gemini-4-neon-high", promptTokens: 250_000).inputPerMillion, 2.50, accuracy: 0.01)
        XCTAssertEqual(ModelPricing.rates(for: "<synthetic>").inputPerMillion, 0.0, accuracy: 0.001)
        let cost5m = ModelPricing.estimateCostUSD(model: "claude-opus-5-5", inputTokens: 0, outputTokens: 0, cacheReadTokens: 0, cacheCreationTokens: 1_000_000, cacheCreation1hTokens: 0)
        let cost1h = ModelPricing.estimateCostUSD(model: "claude-opus-5-5", inputTokens: 0, outputTokens: 0, cacheReadTokens: 0, cacheCreationTokens: 1_000_000, cacheCreation1hTokens: 1_000_000)
        XCTAssertEqual(cost5m, 6.25, accuracy: 0.01)
        XCTAssertEqual(cost1h, 10.0, accuracy: 0.01)
        XCTAssertEqual(UsageAggregator.readableProjectName(fromEncodedDir: "-Users-alice-Documents-GitHub-my-cool-app"), "my-cool-app")
    }

    func testWindowFocusServiceNormalizesTTY() {
        XCTAssertEqual(WindowFocusService.normalizeTTY("ttys004"), "/dev/ttys004")
        XCTAssertEqual(WindowFocusService.normalizeTTY("/dev/ttys004"), "/dev/ttys004")
        XCTAssertEqual(WindowFocusService.normalizeTTY("  ttys012 \n"), "/dev/ttys012")
        XCTAssertNil(WindowFocusService.normalizeTTY("   "))
        XCTAssertNil(WindowFocusService.normalizeTTY(nil))
    }

    func testSessionListOrganizerSortingFilteringAndGrouping() {
        let now = Date()
        let perm = PermissionContext(toolUseId: "t1", toolName: "Bash", toolInput: nil, receivedAt: now)
        let sIdle = SessionState(sessionId: "a", cwd: "/tmp/proj-a", phase: .idle, lastActivity: now)
        let sWork = SessionState(sessionId: "b", cwd: "/tmp/proj-b", phase: .processing, lastActivity: now.addingTimeInterval(-10))
        let sApprove = SessionState(sessionId: "c", cwd: "/tmp/proj-a", phase: .waitingForApproval(perm), lastActivity: now.addingTimeInterval(-20))
        let sWait = SessionState(sessionId: "d", cwd: "/tmp/proj-c", phase: .waitingForInput, lastActivity: now)

        let sorted = SessionListOrganizer.sort([sIdle, sWork, sApprove, sWait])
        XCTAssertEqual(sorted.map(\.sessionId), ["c", "b", "d", "a"])

        let activeOnly = SessionListOrganizer.filter([sIdle, sWork, sApprove, sWait], mode: .attentionOnly)
        XCTAssertEqual(activeOnly.map(\.sessionId), ["c", "b", "d"])

        let groups = SessionListOrganizer.groupByProject([sIdle, sWork, sApprove, sWait])
        XCTAssertEqual(groups.count, 3)
        XCTAssertEqual(groups[0].projectName, "proj-a")
        XCTAssertEqual(groups[0].sessions.map(\.sessionId), ["c", "a"])
        XCTAssertTrue(groups[0].hasPendingApproval)
        XCTAssertTrue(SessionListOrganizer.hasMultiSessionProject(in: [sIdle, sWork, sApprove, sWait]))
    }

    func testLiveActivityDecodingAndStoreLifecycle() {
        let runningJSON = """
        {"type":"activity","id":"build-1","title":"Xcode Build","subtitle":"Compiling","progress":1.4,"status":"running","ttl":10}
        """
        let decoded = HookSocketServer.decodeLiveActivity(from: Data(runningJSON.utf8))
        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.id, "build-1")
        XCTAssertEqual(decoded?.progress, 1.0)
        XCTAssertEqual(decoded?.status, .running)

        // Regular hook events must NOT be misrouted as live activities
        let hookJSON = """
        {"provider":"claude","session_id":"s1","cwd":"/tmp","event":"PreToolUse","status":"running_tool"}
        """
        XCTAssertNil(HookSocketServer.decodeLiveActivity(from: Data(hookJSON.utf8)))

        let dismissJSON = """
        {"type":"activity","id":"build-1","status":"dismissed"}
        """
        let dismissed = HookSocketServer.decodeLiveActivity(from: Data(dismissJSON.utf8))
        XCTAssertEqual(dismissed?.status, .dismissed)

        let store = LiveActivityStore.shared
        store.clearAll()
        let t0 = Date(timeIntervalSince1970: 10_000)
        if let decoded { store.ingest(decoded, now: t0) }
        XCTAssertEqual(store.activities.count, 1)
        XCTAssertEqual(store.activities.first?.title, "Xcode Build")

        store.pruneExpired(now: t0.addingTimeInterval(12))
        XCTAssertTrue(store.activities.isEmpty)
    }

    func testDevPortClassifierFiltersDaemonsAndMatchesSessions() {
        XCTAssertTrue(DevPortClassifier.isLikelyDevServer(port: 5173, processName: "node", cwd: "/Users/dev/Lumora"))
        XCTAssertTrue(DevPortClassifier.isLikelyDevServer(port: 8787, processName: "workerd", cwd: "/Users/dev/api"))
        XCTAssertFalse(DevPortClassifier.isLikelyDevServer(port: 80, processName: "node", cwd: "/Users/dev/app"))
        XCTAssertFalse(DevPortClassifier.isLikelyDevServer(port: 7000, processName: "ControlCenter", cwd: "/"))
        XCTAssertFalse(DevPortClassifier.isLikelyDevServer(port: 5000, processName: "rapportd", cwd: "/"))

        let session = SessionState(sessionId: "s-web", provider: .claude, cwd: "/Users/dev/Lumora")
        let matched = DevPortClassifier.matchSession(cwd: "/Users/dev/Lumora/web", sessions: [session])
        XCTAssertEqual(matched?.sessionId, "s-web")
        XCTAssertNil(DevPortClassifier.matchSession(cwd: "/Users/dev/other-repo", sessions: [session]))
    }

    func testWebhookFormatterValidatesURLAndFormatsAllPresets() throws {
        XCTAssertNil(WebhookFormatter.validateURL(""))
        XCTAssertNil(WebhookFormatter.validateURL("ftp://example.com/hook"))
        XCTAssertNil(WebhookFormatter.validateURL("not-a-url"))
        let url = try XCTUnwrap(WebhookFormatter.validateURL("https://hooks.example.com/lumora"))

        let event = WebhookPayloadEvent(
            kind: .approvalStalled,
            title: "Claude awaiting approval",
            body: "Bash: rm -rf build",
            provider: "Claude Code",
            project: "Lumora",
            timestamp: Date(timeIntervalSince1970: 1_700_000_000)
        )

        let genericReq = WebhookFormatter.buildRequest(url: url, preset: .generic, event: event)
        let genericObj = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(genericReq.httpBody)) as? [String: Any])
        XCTAssertEqual(genericObj["source"] as? String, "lumora")
        XCTAssertEqual(genericObj["event"] as? String, "approval_stalled")

        let ntfyReq = WebhookFormatter.buildRequest(url: url, preset: .ntfy, event: event)
        XCTAssertEqual(ntfyReq.value(forHTTPHeaderField: "Title"), "Claude awaiting approval")
        XCTAssertEqual(String(data: try XCTUnwrap(ntfyReq.httpBody), encoding: .utf8), "Bash: rm -rf build")

        let feishuReq = WebhookFormatter.buildRequest(url: url, preset: .feishu, event: event)
        let feishuObj = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(feishuReq.httpBody)) as? [String: Any])
        XCTAssertEqual(feishuObj["msg_type"] as? String, "text")

        let barkReq = WebhookFormatter.buildRequest(url: url, preset: .bark, event: event)
        let barkObj = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(barkReq.httpBody)) as? [String: Any])
        XCTAssertEqual(barkObj["group"] as? String, "Lumora")

        let slackReq = WebhookFormatter.buildRequest(url: url, preset: .slack, event: event)
        let slackObj = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(slackReq.httpBody)) as? [String: Any])
        XCTAssertTrue((slackObj["text"] as? String)?.contains("Lumora") == true)

        let discordReq = WebhookFormatter.buildRequest(url: url, preset: .discord, event: event)
        let discordObj = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(discordReq.httpBody)) as? [String: Any])
        XCTAssertTrue((discordObj["content"] as? String)?.contains("Lumora") == true)
    }

    func testArtworkColorExtractorBuildsLuminousPaletteAndCaches() throws {
        // Dark cover should still be normalized to luminous OLED-friendly brightness
        let darkPalette = ArtworkColorExtractor.buildLuminousPalette(r: 0.05, g: 0.05, b: 0.06)
        XCTAssertGreaterThan(max(darkPalette.primaryR, max(darkPalette.primaryG, darkPalette.primaryB)), 0.70)
        XCTAssertEqual(darkPalette.auraGradientStops.count, 5)
        XCTAssertEqual(darkPalette.equalizerColors.count, 3)

        // Generate a synthetic 4x4 bright cyan CGImage and verify CIAreaAverage extraction
        let cs = CGColorSpaceCreateDeviceRGB()
        var pixels: [UInt8] = Array(repeating: 0, count: 4 * 4 * 4)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            pixels[i] = 40; pixels[i + 1] = 220; pixels[i + 2] = 240; pixels[i + 3] = 255
        }
        let ctx = try XCTUnwrap(CGContext(
            data: &pixels, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let img = try XCTUnwrap(ctx.makeImage())
        let extracted = try XCTUnwrap(ArtworkColorExtractor.shared.extractPalette(from: img, cacheKey: "unit-cyan-4x4"))
        XCTAssertGreaterThan(extracted.primaryB, 0.70)
        XCTAssertGreaterThan(extracted.primaryG, 0.60)
        // Second call hits cache identically
        XCTAssertEqual(ArtworkColorExtractor.shared.extractPalette(from: img, cacheKey: "unit-cyan-4x4"), extracted)
    }

    func testDropShelfFormatterAndStoreLifecycle() throws {
        XCTAssertEqual(DropShelfFormatter.formatAtReference(path: "/Users/dev/Lumora/README.md"), "@/Users/dev/Lumora/README.md")
        XCTAssertEqual(DropShelfFormatter.formatAtReference(path: "/Users/dev/My Docs/shot 1.png"), "@\"/Users/dev/My Docs/shot 1.png\"")
        XCTAssertEqual(
            DropShelfFormatter.formatMultipleAtReferences(paths: ["/tmp/a.txt", "/tmp/b c.txt"]),
            "@/tmp/a.txt @\"/tmp/b c.txt\""
        )
        XCTAssertEqual(DropShelfFormatter.formatByteSize(1536, isDirectory: false), "1.5 KB")
        XCTAssertEqual(DropShelfFormatter.formatByteSize(0, isDirectory: true), "DIR")

        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("lumora-shelf-\(UUID().uuidString).txt")
        try Data("hello".utf8).write(to: tmp)
        defer { try? fm.removeItem(at: tmp) }

        let store = DropShelfStore.shared
        store.clearAll()
        let t0 = Date(timeIntervalSince1970: 20_000)
        let added = store.addFiles([tmp], now: t0, retentionHours: 1)
        XCTAssertEqual(added, 1)
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(store.items.first?.fileName, tmp.lastPathComponent)

        store.pruneExpired(now: t0.addingTimeInterval(3700))
        XCTAssertTrue(store.items.isEmpty)
        store.clearAll()
    }

    func testFocusTimerFormattingAndMultiScreenHitTesting() {
        XCTAssertEqual(FocusTimerFormatter.formatCountdown(1500), "25:00")
        XCTAssertEqual(FocusTimerFormatter.formatCountdown(65), "01:05")
        XCTAssertEqual(FocusTimerFormatter.formatCountdown(-5), "00:00")
        XCTAssertEqual(FocusTimerFormatter.progress(totalSeconds: 100, remainingSeconds: 25), 0.75, accuracy: 0.001)

        let timer = FocusTimerManager.shared
        let t0 = Date(timeIntervalSince1970: 50_000)
        timer.start(preset: .sprint, now: t0)
        XCTAssertEqual(timer.state, .running)
        XCTAssertEqual(timer.remainingSeconds, 900)
        timer.tick(now: t0.addingTimeInterval(30))
        XCTAssertEqual(timer.remainingSeconds, 870)
        timer.togglePause(now: t0.addingTimeInterval(30))
        XCTAssertEqual(timer.state, .paused)
        timer.stop()
        XCTAssertEqual(timer.state, .idle)

        let frames = [CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: 1512, y: 0, width: 2560, height: 1440)]
        XCTAssertEqual(ScreenSelector.screenIndex(containing: CGPoint(x: 200, y: 500), in: frames), 0)
        XCTAssertEqual(ScreenSelector.screenIndex(containing: CGPoint(x: 2000, y: 500), in: frames), 1)
        XCTAssertNil(ScreenSelector.screenIndex(containing: CGPoint(x: -50, y: 500), in: frames))
    }

    func testSystemHUDEventsAndHealthAlertPolicy() {
        let vol = SystemHUDEvent(kind: .volume(level: 0.52, muted: false))
        XCTAssertFalse(vol.isHealthAlert)
        XCTAssertEqual(vol.valueLabel, "52%")
        XCTAssertEqual(vol.symbolName, "speaker.wave.2.fill")

        let muted = SystemHUDEvent(kind: .volume(level: 0.52, muted: true))
        XCTAssertEqual(muted.valueLabel, "0%")
        XCTAssertEqual(muted.symbolName, "speaker.slash.fill")

        let lowBat = SystemHUDEvent(kind: .lowBattery(percent: 12))
        XCTAssertTrue(lowBat.isHealthAlert)
        XCTAssertTrue(HealthAlertPolicy.shouldTriggerLowBattery(percent: 12, pluggedIn: false, lastAlertPercent: nil))
        XCTAssertFalse(HealthAlertPolicy.shouldTriggerLowBattery(percent: 12, pluggedIn: false, lastAlertPercent: 12))
        XCTAssertFalse(HealthAlertPolicy.shouldTriggerLowBattery(percent: 12, pluggedIn: true, lastAlertPercent: nil))
        XCTAssertFalse(HealthAlertPolicy.shouldTriggerLowBattery(percent: 30, pluggedIn: false, lastAlertPercent: nil))

        let t0 = Date(timeIntervalSince1970: 100_000)
        XCTAssertTrue(HealthAlertPolicy.shouldTriggerMemoryPressure(now: t0, lastAlertAt: nil))
        XCTAssertFalse(HealthAlertPolicy.shouldTriggerMemoryPressure(now: t0.addingTimeInterval(60), lastAlertAt: t0))
        XCTAssertTrue(HealthAlertPolicy.shouldTriggerMemoryPressure(now: t0.addingTimeInterval(305), lastAlertAt: t0))
    }

    func testSubscriptionQuotaParsersAndActivityLedger() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let futureReset = Int(now.timeIntervalSince1970 + 7200)

        // 1. Codex local rollout rate_limits parsing (camelCase & snake_case)
        let codexJSONL = """
        {"type":"event_msg","payload":{"type":"token_count","rate_limits":{"planType":"plus","primary":{"usedPercent":45,"windowDurationMins":300,"resetsAt":\(futureReset)},"secondary":{"usedPercent":18,"windowDurationMins":10080,"resetsAt":\(futureReset + 86400)}}}}
        """
        let codexQuota = try XCTUnwrap(SubscriptionQuotaParser.parseCodexRateLimits(fromJSONL: codexJSONL, fallbackDate: now, now: now))
        XCTAssertEqual(codexQuota.provider, "codex")
        XCTAssertEqual(codexQuota.planLabel, "Plus")
        XCTAssertEqual(codexQuota.primary?.usedPercent, 45)
        XCTAssertEqual(codexQuota.primary?.label, "5h")
        XCTAssertEqual(codexQuota.secondary?.usedPercent, 18)
        XCTAssertEqual(codexQuota.secondary?.label, "7d")

        // 2. Claude Code native statusLine JSON parsing (zero Keychain)
        let futureISO = ISO8601DateFormatter().string(from: now.addingTimeInterval(3600))
        let claudeStatusLineJSON = """
        {"rate_limits":{"five_hour":{"used_percentage":37.5,"resets_at":\(futureReset)},"seven_day":{"used_percentage":22.0,"resets_at":\(futureReset + 86400)}}}
        """
        let claudeQuota = try XCTUnwrap(SubscriptionQuotaParser.parseClaudeStatusLineJSON(data: Data(claudeStatusLineJSON.utf8), fallbackDate: now, now: now))
        XCTAssertEqual(claudeQuota.provider, "claude")
        XCTAssertEqual(claudeQuota.source, "statusline")
        XCTAssertEqual(claudeQuota.primary?.usedPercent, 37.5)
        XCTAssertEqual(claudeQuota.secondary?.usedPercent, 22.0)

        // Real-time window expiration: past resetsAt must resolve to 0%
        let expiredWin = QuotaWindowSnapshot(label: "5h", usedPercent: 92, resetsAt: now.addingTimeInterval(-60))
        XCTAssertTrue(expiredWin.isExpired(at: now))
        XCTAssertEqual(expiredWin.effectiveUsedPercent(at: now), 0)

        // 3. Official Antigravity `agy usage --json` (leading warning line + multi-group prefers active group)
        let agyOutput = """
        [warn] telemetry notice
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","window":"weekly","remaining_fraction":0.93,"reset_time":"\(futureISO)"},{"id":"gemini-5h","window":"5h","remaining_fraction":0.73,"reset_time":"\(futureISO)"}]},{"name":"Claude Models","buckets":[{"id":"claude-5h","window":"5h","remaining_fraction":0.40,"reset_time":"\(futureISO)"}]}]}}}
        """
        let agyQuota = try XCTUnwrap(SubscriptionQuotaParser.parseAntigravityUsageJSON(data: Data(agyOutput.utf8), now: now))
        XCTAssertEqual(agyQuota.provider, "antigravity")
        XCTAssertEqual(agyQuota.planLabel, "Claude")
        XCTAssertEqual(agyQuota.primary?.label, "5h")
        XCTAssertEqual(agyQuota.primary?.usedPercent ?? 0, 60.0, accuracy: 0.1)

        // 4. Windsurf local cachedPlanInfo parsing (zero auth / zero Keychain)
        let windsurfJSON = """
        {"planInfo":{"planName":"Pro"},"planStatus":{"usedPromptCredits":125,"monthlyPromptCredits":500,"usedFlowActionCredits":300,"monthlyFlowActionCredits":1500,"planEnd":"\(futureISO)"}}
        """
        let windsurfQuota = try XCTUnwrap(SubscriptionQuotaParser.parseWindsurfCachedPlanInfo(data: Data(windsurfJSON.utf8), fallbackDate: now, now: now))
        XCTAssertEqual(windsurfQuota.provider, "windsurf")
        XCTAssertEqual(windsurfQuota.planLabel, "Pro")
        XCTAssertEqual(windsurfQuota.primary?.label, "Mo")
        XCTAssertEqual(windsurfQuota.primary?.usedPercent ?? 0, 25.0, accuracy: 0.1)
        XCTAssertEqual(windsurfQuota.secondary?.label, "Flow")
        XCTAssertEqual(windsurfQuota.secondary?.usedPercent ?? 0, 20.0, accuracy: 0.1)

        // 5. Socket quota push parsing for Cursor
        let sockJSON = """
        {"type":"quota","provider":"cursor","plan":"Pro","primary":{"label":"Mo","used_percent":62}}
        """
        let sockQuota = try XCTUnwrap(SubscriptionQuotaParser.decodeSocketQuota(from: Data(sockJSON.utf8), now: now))
        XCTAssertEqual(sockQuota.provider, "cursor")
        XCTAssertEqual(sockQuota.planLabel, "Pro")
        XCTAssertEqual(sockQuota.primary?.usedPercent, 62)

        // 6. Claude statusLine non-destructive install & uninstall restores pre-existing user statusLine
        let bridgeDir = FileManager.default.temporaryDirectory.appendingPathComponent("lumora-sl-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: bridgeDir) }
        try FileManager.default.createDirectory(at: bridgeDir, withIntermediateDirectories: true)
        let sURL = bridgeDir.appendingPathComponent("settings.json")
        let pURL = bridgeDir.appendingPathComponent("lumora-statusline.py")
        let uURL = bridgeDir.appendingPathComponent("upstream.json")
        let qURL = bridgeDir.appendingPathComponent("quota.json")
        try Data("{\"statusLine\":{\"type\":\"command\",\"command\":\"echo user-bar\"}}\n".utf8).write(to: sURL)
        XCTAssertTrue(AgentHookManager.installClaudeStatusLineQuotaBridge(settingsURL: sURL, scriptURL: pURL, upstreamURL: uURL, quotaFileURL: qURL))
        XCTAssertTrue(AgentHookManager.isClaudeStatusLineQuotaBridgeInstalled(settingsURL: sURL, scriptURL: pURL))
        XCTAssertTrue(AgentHookManager.uninstallClaudeStatusLineQuotaBridge(settingsURL: sURL, scriptURL: pURL, upstreamURL: uURL))
        XCTAssertFalse(AgentHookManager.isClaudeStatusLineQuotaBridgeInstalled(settingsURL: sURL, scriptURL: pURL))
        let restored = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: sURL)) as? [String: Any])
        let restoredSL = try XCTUnwrap(restored["statusLine"] as? [String: Any])
        XCTAssertEqual(restoredSL["command"] as? String, "echo user-bar")

        // 7. LocalActivityLedger persistence for Antigravity
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("lumora-ledger-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let ledger = LocalActivityLedger(storageURL: tmp)
        ledger.record(provider: .antigravity, sessionId: "ag-1", isPrompt: true, isToolCall: false, now: now)
        ledger.record(provider: .antigravity, sessionId: "ag-1", isPrompt: false, isToolCall: true, now: now)
        let s = ledger.summary(for: .antigravity, period: .today, now: now)
        XCTAssertEqual(s.sessions, 1)
        XCTAssertEqual(s.prompts, 1)
        XCTAssertEqual(s.tools, 1)
    }

    func testPerformanceAndCorrectnessRegressions() throws {
        // 1. FastDateParser matches ISO8601DateFormatter with fractional & timezone offsets
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for sample in ["2026-12-30T13:45:12.345Z", "2026-12-30T21:45:12+08:00", "2026-01-05T00:00:00Z"] {
            let fast = try XCTUnwrap(FastDateParser.parseISO8601(sample))
            let ref = try XCTUnwrap(iso.date(from: sample) ?? ISO8601DateFormatter().date(from: sample))
            XCTAssertEqual(fast.timeIntervalSince1970, ref.timeIntervalSince1970, accuracy: 0.002)
        }

        // 2. CommandRiskAnalyzer catches `|| sudo` and subshell dangerous commands via precompiled regex
        let orSudo = CommandRiskAnalyzer.assess(toolName: "Bash", rawInput: "false || sudo rm /etc/hosts")
        XCTAssertEqual(orSudo.level, .danger)

        // 3. Codex delta accounting never double-counts when cached_input_tokens grows faster than input_tokens
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("lumora-codex-delta-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }
        let now = Date()
        let c = Calendar.current.dateComponents([.year, .month, .day], from: now)
        let codexDayDir = dir.appendingPathComponent(String(format: "%04d/%02d/%02d", c.year ?? 2026, c.month ?? 1, c.day ?? 1))
        try fm.createDirectory(at: codexDayDir, withIntermediateDirectories: true)
        let nowISO = ISO8601DateFormatter().string(from: now)
        let rollout = """
        {"type":"session_meta","payload":{"cwd":"/Users/dev/Lumora","model":"gpt-5-codex"}}
        {"type":"event_msg","timestamp":"\(nowISO)","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":1000,"cached_input_tokens":500,"output_tokens":100}}}}
        {"type":"event_msg","timestamp":"\(nowISO)","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":1200,"cached_input_tokens":800,"output_tokens":150}}}}
        """
        try Data((rollout + "\n").utf8).write(to: codexDayDir.appendingPathComponent("rollout-delta.jsonl"))
        let summary = UsageAggregator.shared.collect(
            period: .today, now: now,
            claudeProjectsDir: dir.appendingPathComponent("empty-claude"),
            codexSessionsDir: dir,
            bypassSummaryCache: true
        )
        // Turn 1: in=500, cached=500, out=100; Turn 2 delta: totalIn=+200, cached=+300 -> in=0, cached=300, out=50 => total=1450 (NOT 2450!)
        XCTAssertEqual(summary.outputTokens, 150)
        XCTAssertEqual(summary.cacheReadTokens, 800)
        XCTAssertEqual(summary.inputTokens, 500)
    }
}
