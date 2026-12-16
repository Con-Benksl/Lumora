# Lumora

[中文说明](./readme/README.zh-CN.md)

A lightweight, pure-Swift macOS Dynamic Island for the MacBook notch — bringing live monitoring for **10 AI coding agents**, studio music playback controls, and a **3-style hardware telemetry dashboard** in a pitch-black Obsidian × Gemini Rainbow Pulse shell.

## Key Features

- **10 AI Coding Agents**: Real-time status, tool activity, and session preview for **Antigravity**, **Claude Code** (with live Allow/Deny permission approval), **Codex** (Desktop & CLI), **Cursor**, **GitHub Copilot**, **Pi Agent**, **OpenCode**, **Gemini CLI**, **Windsurf Cascade**, and **Factory Droid**.
- **3 Switchable Island Styles**: **Gemini Plasma** (full-surround liquid rainbow aura), **Prism Ribbon** (compact 2-column split with bottom energy wave), and **Pure OLED** (minimal matte black). Closed state matches the physical notch with zero menu bar overlap.
- **3-Style Clickable Telemetry Dashboard**: Click the top-right `CPU · Battery` pill to toggle **Obsidian Bento**, **Segmented Deck** (with Top 3 CPU processes, RAM breakdown, battery wattage/temp/health/cycles, network), or **Arc Ring Studio**.
- **Studio Music Controls**: Real-time Now Playing artwork, source-app badge, tap-to-seek rainbow progress beam, equalizer, and keyboard shortcuts (`Space`, `⌃⌘←/→`, `⌃O`) powered by `mediaremote-adapter`.
- **Live Bilingual UI**: Instant **English / 简体中文 / System** switching across the notch and native Settings window (`⌘,`).
- **Lean & Low-Power**: 100% pure Swift, zero external Swift package dependencies, off-main-thread on-demand telemetry sampling, and zero-idle-timer GPU animations.

## Requirements & Installation

- macOS 15.6 or later (Apple Silicon / Intel)
- Download `Lumora-3.0.0.dmg` from [GitHub Releases](https://github.com/Con-Benksl/Lumora/releases), open it, and drag `Lumora.app` to `Applications`.
- Because builds are ad-hoc signed, Control-click `Lumora.app` → **Open** on first launch.

## Development and AI disclosure

AI tools wrote the code. I completed all other aspects of the project, including defining the architecture and making technical decisions.

Here, “I” refers to the project author.

## License

Licensed under GPL-3.0. See [LICENSE](./LICENSE) and [THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md).
