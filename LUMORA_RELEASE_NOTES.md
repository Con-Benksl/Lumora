# Lumora Release Notes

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
