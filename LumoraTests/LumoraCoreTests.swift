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
}
