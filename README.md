# Lumora

[中文说明](./readme/README.zh-CN.md)

A lightweight, pure-Swift macOS Dynamic Island for the MacBook notch — bringing live monitoring for **10 AI coding agents**, studio music playback controls, and a **3-style hardware telemetry dashboard** in a pitch-black Obsidian × Gemini Rainbow Pulse shell.

## Key Features

- **10 AI Coding Agents & Approval Safety**: Real-time status, tool activity, session elapsed timers, context window fill meter (`≥80%` compact warning), destructive command risk tagging, keyboard-first Allow/Deny (`⌘⏎` / `⌘Esc`), precision terminal/`tmux` focus, and dense multi-session project grouping across **Antigravity**, **Claude Code**, **Codex** (Desktop & CLI), **Cursor**, **GitHub Copilot**, **Pi Agent**, **OpenCode**, **Gemini CLI**, **Windsurf Cascade**, and **Factory Droid**.
- **AI Subscription Quotas & Usage Hub**: Dual-mode **Quotas ↔ Tokens** dashboard tracking **Claude**, **GPT · Codex** (offline 5h/7d `rate_limits`), **Antigravity** (native `agy usage --json` with disk cache), and **Cursor**, plus Today / 7-Day token & API cost analytics and a persistent 10-agent local activity ledger.
- **Developer Workflow Modules**: Open `/tmp/lumora.sock` Live Activity & Quota protocols (`scripts/lumora-activity.py`, `scripts/lumora-quota.py`), zero-fork native `libproc` **Dev Server Port Radar**, opt-in **Away Webhook Bridge** (Bark, ntfy, Feishu, Slack, Discord, Generic JSON), drag-to-notch **Drop Shelf** (drag-out, AirDrop, 1-click `@path` copy), and **Focus Pomodoro Timer**.
- **3 Switchable Island Styles & Multi-Display**: **Gemini Plasma**, **Prism Ribbon**, and **Pure OLED** with optional **Adaptive Artwork Aura**, Follow-Mouse-Screen mode, and opt-in event-driven **System HUD & Health Rim Alerts**. Closed state matches the physical notch with zero menu bar overlap.
- **3-Style Clickable Telemetry Dashboard**: Click the top-right `CPU · Battery` pill to toggle **Obsidian Bento**, **Segmented Deck** (with Top 3 CPU processes, RAM breakdown, battery wattage/temp/health/cycles, network), or **Arc Ring Studio**.
- **Studio Music Controls**: Real-time Now Playing artwork, source-app badge, tap-to-seek rainbow progress beam, hover swipe/scrub gestures, equalizer, and keyboard shortcuts (`Space`, `⌃⌘←/→`, `⌃O`) powered by `mediaremote-adapter`.
- **Live Bilingual UI**: Instant **English / 简体中文 / System** switching across the notch and native Settings window (`⌘,`).
- **Lean & Low-Power**: 100% pure Swift, zero external Swift package dependencies, off-main-thread on-demand telemetry sampling, and zero-idle-timer GPU animations.

## Requirements & Installation

- macOS 15.6 or later (Apple Silicon / Intel)
- Download `Lumora-3.1.0.dmg` from [GitHub Releases](https://github.com/Con-Benksl/Lumora/releases), open it, and drag `Lumora.app` to `Applications`.
- **First Launch (Ad-hoc Signed Build)**: Because Lumora is not notarized with a paid Apple Developer ID, macOS 15+ will show *"Apple could not verify Lumora.app is free of malware"* (`Done` / `Move to Trash`). Use either method to open it:
  1. **System Settings (GUI)**: Click **Done** (do not move to Trash) → open **System Settings → Privacy & Security** → scroll to the **Security** section → click **Open Anyway** next to `Lumora.app` and confirm.
  2. **Terminal (One-liner)**: After dragging `Lumora.app` into `/Applications`, run:
     ```bash
     xattr -cr /Applications/Lumora.app
     ```
     Then open `Lumora.app` normally.

## Development and AI disclosure

AI tools wrote the code. I completed all other aspects of the project, including defining the architecture and making technical decisions.

Here, “I” refers to the project author.

## License

Licensed under GPL-3.0. See [LICENSE](./LICENSE) and [THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md).
