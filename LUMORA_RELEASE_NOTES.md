# Lumora Release Notes

## 3.2.0

Build: 2026123101.

Zero-Keychain Real-Time AI Quotas & Full-Stack Performance/Stability Overhaul — removing every Keychain/OAuth token touch, delivering live multi-agent quota & token accounting, eliminating idle polling and subprocess forks, and fixing critical concurrency, memory-safety, and system-scanner bugs across all 65 pure-Swift files (zero external dependencies, zero compiler warnings).

### Highlights

- **Zero-Keychain & Real-Time AI Quotas / Usage Hub**:
  - **Zero Keychain / Zero Password Prompts**: Removed all `Security` / Keychain / unofficial OAuth usage endpoints permanently (enforced by CI regression guard).
  - **Claude Code Native `statusLine` Quota Bridge**: Non-destructive passive quota capture (`lumora-statusline.py`) with transparent upstream chaining of any pre-existing user statusLine and clean restore on uninstall.
  - **Read-Only Local SQLite3 Scanners**: Local non-secret Windsurf `cachedPlanInfo`, Cursor subscription tier badge, and WAL-aware OpenCode `opencode.db` token usage (zero credentials read).
  - **Accurate Accounting & Live Updates**: Fixed Claude streaming `message.id`/`requestId` double-counting + recursive `subagents/` scanning, fixed Codex monotonic per-event delta attribution (preventing `cached_input_tokens` double-counting), and added live Codex `token_count`/`rate_limits` tailing.
- **Full-Stack Performance & Runtime Efficiency**:
  - **Incremental O(delta) Log Parsing**: `UsageAggregator` and `ConversationParser` now track byte offsets for active JSONL logs (**~90× faster** on 15 MB active logs: `40.45ms → 0.45ms`) with zero-copy byte scanning, LRU-bounded caches, and concurrent scan coalescing.
  - **Fast Lock-Free ISO-8601 Parser**: Pure UTF-8 `timegm` `FastDateParser` (**~59×–83× faster** than `ISO8601DateFormatter`).
  - **Zero Idle Polling & Minimal Wakeups**: Removed the always-on 8.3 Hz `EventMonitors` polling timer, merged 6 `NSEvent` monitors into 2, gated `NSPasteboard(.drag)` XPC calls strictly to notch/shelf hit zones, and added adaptive idle backoff (`2s` active / `12s` idle) in `CodexSessionWatcher`.
  - **Zero-Fork Native Telemetry & Precompiled Risk Rules**: Replaced `PerformanceMonitor`'s periodic `/bin/ps` subprocess fork with native Darwin `proc_pidinfo(PROC_PIDTASKINFO)` CPU deltas, switched `CommandRiskAnalyzer` to precompiled `NSRegularExpression` (`~4.1µs/call`), and moved `HookSocketServer` to single-pass JSON decoding with a reusable 16 KB buffer.
  - **Lean SwiftUI Rendering & Shared Primitives**: Extracted `ObsidianPrimitives` (`GeometryReader`-free `ObsidianProgressBar`, shared subpage/Settings components), isolated high-frequency `NotchView` leaf observers, unmounted `GeminiLockedBorderAndAura` when inactive, and replaced `TelemetrySparkline` with a single `Canvas`.
- **Critical Stability & Reliability Fixes**:
  - **Dev Port Radar (`proc_listallpids`)**: Fixed 75% PID truncation bug and pre-filtered system daemons before socket FD inspection (`~4.0ms` full-system scan).
  - **Window & Lifecycle Hardening**: Fixed `NotchPanel.isReleasedWhenClosed = false` double-release hazard, `sendEvent` repost race, `SettingsWindowController` shortcut-recording close cleanup, `NotchViewModel` hover-close & boot-animation races, and `SystemHUDMonitor` memory-pressure retain cycle & screen-switch stop race.
  - **Concurrency & IPC Safety**: Replaced `mmap` reads on live agent logs to eliminate `SIGBUS` crash risk, serialized `SessionStore` events via FIFO `AsyncStream` with PID `tmux` caching & preview generation guards, fixed `WindowFocusService` `tmux` pipe deadlock & off-main-thread `NSAppleScript`, fixed `HookSocketServer` FD cancel-handler close race & `EAGAIN` writes, and moved `NowPlayingController` stream/base64 decoding onto a serial background queue.

### Download and First Launch

Download `Lumora-3.2.0.dmg` from the GitHub release, open it, and drag `Lumora.app` to `Applications`.

This build is ad-hoc signed and not notarized with a paid Apple Developer ID. On macOS 15+, if Gatekeeper displays *"Apple could not verify Lumora.app"*, use either method:
- **System Settings**: Click **Done** → open **System Settings → Privacy & Security** → scroll down and click **Open Anyway** next to `Lumora.app`.
- **Terminal**: Run `xattr -cr /Applications/Lumora.app`, then launch `Lumora.app` normally.

## 3.1.0

Build: 2026123001.

Developer Command Center expansion — adding 4-provider AI subscription quota & usage telemetry, command risk safety tagging with keyboard-first approvals, open local Live Activity & Quota Unix socket protocols, a zero-fork Dev Server port radar, away-from-desk webhook alerts, adaptive artwork aura, a drag-to-notch Drop Shelf with `@path` quick copy, a Focus Pomodoro timer, follow-mouse multi-display support, and event-driven system HUD & hardware health alerts — all in 100% pure Swift with zero external dependencies and zero compiler warnings.

### Highlights

- **AI Subscription Quotas & Multi-Agent Usage Hub**: Dual-mode **Quotas ↔ Tokens** dashboard featuring a 2×2 grid for **Claude**, **GPT · Codex** (offline local `rate_limits` 5h/7d parser), **Antigravity** (native `agy usage --json` streaming reader with disk cache), and **Cursor** (plus a persistent 10-agent local activity ledger and open `/tmp/lumora.sock` `"type": "quota"` protocol via `scripts/lumora-quota.py`).
- **Approval Safety, Keyboard-First Actions & Session Telemetry**: Deterministic `CommandRiskAnalyzer` highlights destructive shell commands and sensitive file edits (`.env`, `.ssh`, etc.), supports keyboard Allow/Deny (`⌘⏎` / `⌘Esc`) inside the opened notch, tracks active session elapsed runtime, and displays a per-session context window fill meter (`≥80%` warning) in `SessionInspectorView`.
- **Precision Terminal / `tmux` Focus & Dense Session Grouping**: Zero-fork `sysctl` ancestor terminal/IDE resolution with fail-open Terminal.app/iTerm2/`tmux`/Accessibility targeting, plus All/Active filtering and collapsible project grouping when 4+ sessions run concurrently.
- **Open Local Live Activity Socket Protocol**: Backward-compatible `"type": "activity"` events on `/tmp/lumora.sock` and `scripts/lumora-activity.py` so builds, tests, and CI scripts can push real-time progress bars onto the notch.
- **Zero-Fork Local Dev Server Port Radar**: Native Darwin `libproc` on-demand scanner listing active localhost dev servers correlated with running AI agent directories — with 1-click Open URL, Copy URL, and 2-click confirmed `SIGTERM` stop.
- **Away-from-Desk Webhook Bridge**: Opt-in pure-`URLSession` alerts (Generic JSON, Bark, ntfy, Feishu, Slack, Discord) for task completion, unattended approval stalls, and Live Activity errors, with a dedicated **Alerts** Settings tab and live test button.
- **Flagship Polish & Native Micro-Tools**:
  - **Adaptive Artwork Aura & Music Gestures**: Off-main-thread CoreImage (`CIAreaAverage`) dominant color aura with per-track caching, plus hover-scoped swipe track switching and progress-rail scrubbing.
  - **Notch Drop Shelf**: Drag files/screenshots to the notch to stash, drag out across Spaces, share via native AirDrop, auto-clean on schedule (`1h/6h/24h/72h`), and 1-click copy `@/path` references for AI coding agents.
  - **Focus Pomodoro & Multi-Display**: 5/15/25/45m focus timer synced to Live Activity with a subtle closed-notch progress hairline, plus Follow Mouse Screen mode and refined non-notch pill geometry.
  - **Event-Driven System HUD & Health Rim Alerts**: Zero-polling CoreAudio volume/mute HUD, IOKit power/low-battery (`≤15%`) alerts, and Darwin kernel memory pressure rim alerts.

### Download and First Launch

Download `Lumora-3.1.0.dmg` from the GitHub release, open it, and drag `Lumora.app` to `Applications`.

This build is ad-hoc signed and not notarized with a paid Apple Developer ID. On macOS 15+, if Gatekeeper displays *"Apple could not verify Lumora.app"*, use either method:
- **System Settings**: Click **Done** → open **System Settings → Privacy & Security** → scroll down and click **Open Anyway** next to `Lumora.app`.
- **Terminal**: Run `xattr -cr /Applications/Lumora.app`, then launch `Lumora.app` normally.

## 3.0.0

Build: 2026121630.

Major Obsidian × Gemini Rainbow Pulse architecture overhaul — cutting codebase size by over **80%** from v1 (`34,586 → ~6,800` lines of 100% pure Swift with zero external dependencies) while expanding AI agent coverage, hardware telemetry, and runtime efficiency.

### Highlights

- **Obsidian × Gemini Rainbow Pulse UI**: Pitch-black OLED hardware fusion paired with 120Hz pure-GPU liquid-glass rainbow aura across 3 switchable styles (**Gemini Plasma**, **Prism Ribbon**, **Pure OLED**). Closed state stays strictly within the physical MacBook notch with zero menu bar intrusion.
- **10 AI Coding Agents**: Live monitoring for **Antigravity**, **Claude Code** (with request-bound Allow/Deny approval), **Codex** (hooks + zero-hook Desktop/CLI incremental watcher), **Cursor**, **GitHub Copilot**, **Pi Agent**, **OpenCode**, **Gemini CLI**, **Windsurf Cascade**, and **Factory Droid**.
- **3-Style Clickable Hardware Telemetry**: Click the top-right `CPU · Battery` pill to expand **Obsidian Bento**, **Segmented Deck** (CPU with Top 3 processes, RAM breakdown, Battery wattage/temperature/health/cycles, Network), or **Arc Ring Studio** — sampled off the main thread only while open.
- **Instant Live Bilingual UI**: One-click **简体中文 / English / System** live language switching across the Dynamic Island and native Settings window.
- **Hardened Reliability & Zero-Warning Build**: Non-blocking async Unix socket server with immutable permission request binding, sibling-preserving fail-open hook installer, Mach port & Timer leak fixes, resilient Now Playing stream auto-restart, and native `sysctl` window focus with zero subprocess forks.

### Download and First Launch

Download `Lumora-3.0.0.dmg` from the GitHub release, open it, and drag `Lumora.app` to `Applications`.

This build is ad-hoc signed and not notarized. On first launch, Control-click `Lumora.app`, choose **Open**, and confirm.

## 1.0.0

Build: 2026092303.

First public Lumora release. The app brings live AI coding sessions, music controls, and system status to the MacBook notch.

- Supports Claude Code, Codex, OpenCode, and Cursor session monitoring.
- Includes now-playing metadata, artwork, playback controls, and performance status.
- Supports macOS 15.6 and later; Glass appearance requires macOS 26, and automatic menu bar avoidance requires macOS 27.

### Download and first launch

Download `Lumora-1.0.0.dmg` from the GitHub release, open it, then drag `Lumora.app` to Applications.

This build is ad-hoc signed and is not notarized. On first launch, Control-click `Lumora.app`, choose Open, and confirm. macOS permissions may need to be granted when you first use Accessibility or system audio features.
