# Lumora — Agent Development Harness

Lumora is a pure-Swift macOS Dynamic Island app (`com.conbenksl.lumora`, macOS 15.6+) with zero external Swift package dependencies, 10 AI coding agent integrations, studio music controls, live bilingual UI (`zh-Hans` / `en`), and a 3-style hardware telemetry dashboard.

## Startup Workflow

Before writing code in any session:
1. Run `git status -sb` and `git log --oneline -n 5` to confirm branch and baseline.
2. Read local state files if present (gitignored in this public repo): `session-handoff.md`, `feature_list.json`, and `progress.md`.
3. Run `./init.sh` to verify branding, localization, integration contracts, and a clean local build before changing anything.
4. Confirm which single feature or fix is in scope before editing files.

## Scope & Working Rules

- **One feature at a time**: Keep at most one `in_progress` item in `feature_list.json` unless explicit parallel worktree ownership is assigned.
- **Stay in scope**: Only modify files required for the active feature or bugfix; avoid opportunistic refactors outside the approved task.
- **Zero external dependencies**: Keep Lumora 100% pure Swift / Apple system frameworks (no SwiftPM dependencies).
- **Explicit status**: Track feature `status` (`pending`, `in_progress`, `done`, `blocked`) and `dependencies` in `feature_list.json`.

## Architecture & Safety Invariants

- **Closed-state notch boundary**: Closed island width must stay strictly within the physical MacBook notch with zero menu bar overlap.
- **Physical notch clearance**: Keep `deviceNotchRect.width + 16pt` reserved in `Lumora/UI/Views/NotchView.swift` (`headerRow`) so telemetry pills are never clipped.
- **SwiftUI Debug type-checker safety**: Keep `NotchView.body` and large views split into small computed subviews (<= 6 chained modifiers per expression) so `xcodebuild test` (`-Onone`) never hits compiler type-check timeout.
- **Swift concurrency flags**: Target uses `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` and `SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY = YES`. Always `import Foundation` explicitly when using Foundation types; mark non-UI utility enums/servers `nonisolated` where needed.
- **Non-destructive hook installation (`AgentHookManager.swift`)**: Never overwrite corrupt or JSONC user configs; create `.lumora.bak` before writes; preserve sibling third-party hooks in the same matcher group.
- **Permission safety (`HookSocketServer.swift` / `SessionStore.swift`)**: Bind every `PermissionRequest` to an immutable UUID request ID; only advance session state after socket write succeeds.
- **Resource hygiene**: Always pair Mach host ports with `defer { mach_port_deallocate(...) }`; keep hardware telemetry off the main thread and active only while the island/telemetry view is open; avoid idle `TimelineView` or background polling timers.

## Verification Commands

Local macOS machines may have Command Line Tools only (without full `Xcode.app`). Use:

```bash
# Full local verification gate (branding + localization + v3 contracts + zero-warning swiftc build)
./init.sh

# Build, ad-hoc sign, verify bundle, and hot-relaunch /Applications/Lumora.app
./init.sh --install

# Full Xcode unit tests (on machines with Xcode.app or GitHub Actions macos-26)
xcodebuild test -project Lumora.xcodeproj -scheme Lumora -configuration Debug -derivedDataPath build/CI -destination 'platform=macOS' CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=YES
```

See [docs/testing.md](docs/testing.md) for detailed test contracts and release validation.

## Definition of Done

A feature or fix is done only when:
1. `./init.sh` passes with zero errors and zero compiler warnings.
2. Any new user-facing copy is added to `Lumora/Core/Localization.swift` (and `Localizable.xcstrings` if applicable) and passes `scripts/check-localization.py`.
3. Any protocol, state, or hook change adds/updates deterministic coverage in `LumoraTests/LumoraCoreTests.swift` and/or `LumoraTests/check_lumora_v3.py`.
4. Verification evidence (exact command and output summary) is recorded in `progress.md` / `feature_list.json`.
5. For pushed changes to `main`, GitHub Actions `Lumora CI` (`macos-26`) is green before tagging `release/x.y.z`.

## Release Checklist

1. Ensure `MARKETING_VERSION` in `Lumora.xcodeproj/project.pbxproj` has a single unique `x.y.z` value and bump `CURRENT_PROJECT_VERSION`.
2. Add a matching `## x.y.z` section to `LUMORA_RELEASE_NOTES.md`.
3. Push `main`, confirm `Lumora CI` passes, then tag `release/x.y.z` on that commit and push the tag to trigger `.github/workflows/release.yml`.

## End of Session

Before ending a session so the next session stays clean and restartable:
1. Re-run `./init.sh` and confirm `git status -sb` has no stray temp files.
2. Update local `feature_list.json`, `progress.md`, and `session-handoff.md` with current state, verification evidence, blockers, touched files, and the recommended next step.
