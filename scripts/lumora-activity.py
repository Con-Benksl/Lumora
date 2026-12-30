#!/usr/bin/env python3
"""Push a Live Activity progress bar or completion badge to Lumora (/tmp/lumora.sock).

Examples:
  python3 scripts/lumora-activity.py --id build --title "Xcode Build" --subtitle "Compiling" --progress 0.65
  python3 scripts/lumora-activity.py --id build --title "Xcode Build" --status success --ttl 6
  python3 scripts/lumora-activity.py --id build --dismiss
"""

from __future__ import annotations

import argparse
import json
import socket
import sys


def main() -> int:
    parser = argparse.ArgumentParser(description="Send a Live Activity event to Lumora.")
    parser.add_argument("--id", required=True, help="Stable activity identifier (used for updates/dismissal)")
    parser.add_argument("--title", default="", help="Activity headline")
    parser.add_argument("--subtitle", default=None, help="Optional secondary detail")
    parser.add_argument("--progress", type=float, default=None, help="Progress in 0.0..1.0 (or 0..100)")
    parser.add_argument("--status", choices=("running", "success", "error", "dismissed"), default="running")
    parser.add_argument("--icon", default=None, help="Optional SF Symbol name (e.g. hammer.fill, terminal.fill)")
    parser.add_argument("--ttl", type=float, default=None, help="Auto-expiry duration in seconds")
    parser.add_argument("--dismiss", action="store_true", help="Dismiss the activity immediately")
    parser.add_argument("--socket", default="/tmp/lumora.sock", help="Target Unix socket path")
    args = parser.parse_args()

    status = "dismissed" if args.dismiss else args.status
    if status != "dismissed" and not args.title.strip():
        parser.error("--title is required unless --dismiss is specified")

    payload: dict[str, object] = {
        "type": "activity",
        "id": args.id,
        "status": status,
    }
    if args.title.strip():
        payload["title"] = args.title.strip()
    if args.subtitle is not None:
        payload["subtitle"] = args.subtitle
    if args.progress is not None:
        val = args.progress / 100.0 if args.progress > 1.0 else args.progress
        payload["progress"] = max(0.0, min(1.0, val))
    if args.icon:
        payload["icon"] = args.icon
    if args.ttl is not None:
        payload["ttl"] = args.ttl

    raw = (json.dumps(payload, ensure_ascii=False) + "\n").encode("utf-8")
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.settimeout(2.0)
            client.connect(args.socket)
            client.sendall(raw)
    except OSError as exc:
        print(f"lumora-activity: unable to connect to {args.socket} ({exc})", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
