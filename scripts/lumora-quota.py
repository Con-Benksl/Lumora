#!/usr/bin/env python3
"""Push subscription quota utilization to Lumora (/tmp/lumora.sock).

Examples:
  python3 scripts/lumora-quota.py --provider cursor --plan Pro --primary 42 --primary-label Mo
  python3 scripts/lumora-quota.py --provider antigravity --plan Pro --primary 28 --secondary 15
  python3 scripts/lumora-quota.py --provider claude --plan Max --primary 37 --secondary 26
"""

from __future__ import annotations

import argparse
import json
import socket
import sys


def main() -> int:
    parser = argparse.ArgumentParser(description="Push AI subscription quota data to Lumora.")
    parser.add_argument("--provider", required=True, help="Provider name (claude, codex, antigravity, cursor, ...)")
    parser.add_argument("--plan", default=None, help="Short plan badge (e.g. Pro, Max, Plus, Team)")
    parser.add_argument("--primary", type=float, required=True, help="Primary window used percentage (0..100)")
    parser.add_argument("--primary-label", default="5h", help="Primary window label (default: 5h)")
    parser.add_argument("--primary-resets", default=None, help="Primary reset timestamp (ISO-8601 or Unix epoch)")
    parser.add_argument("--secondary", type=float, default=None, help="Optional secondary window used percentage (0..100)")
    parser.add_argument("--secondary-label", default="7d", help="Secondary window label (default: 7d)")
    parser.add_argument("--secondary-resets", default=None, help="Secondary reset timestamp (ISO-8601 or Unix epoch)")
    parser.add_argument("--socket", default="/tmp/lumora.sock", help="Target Unix socket path")
    args = parser.parse_args()

    primary: dict[str, object] = {
        "label": args.primary_label,
        "used_percent": max(0.0, min(100.0, args.primary)),
    }
    if args.primary_resets:
        primary["resets_at"] = args.primary_resets

    payload: dict[str, object] = {
        "type": "quota",
        "provider": args.provider.strip().lower(),
        "primary": primary,
    }
    if args.plan:
        payload["plan"] = args.plan.strip()
    if args.secondary is not None:
        secondary: dict[str, object] = {
            "label": args.secondary_label,
            "used_percent": max(0.0, min(100.0, args.secondary)),
        }
        if args.secondary_resets:
            secondary["resets_at"] = args.secondary_resets
        payload["secondary"] = secondary

    raw = (json.dumps(payload, ensure_ascii=False) + "\n").encode("utf-8")
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.settimeout(2.0)
            client.connect(args.socket)
            client.sendall(raw)
    except OSError as exc:
        print(f"lumora-quota: unable to connect to {args.socket} ({exc})", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
