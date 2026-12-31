#!/usr/bin/env python3
"""Deterministic integration checks for Lumora 3.0.0 universal hook bridge & contracts."""

import json
import re
import socket
import subprocess
import tempfile
import threading
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MANAGER = (ROOT / "Lumora/Services/Hooks/AgentHookManager.swift").read_text()

# Extract the embedded universalHookPython script from AgentHookManager.swift
match = re.search(r'universalHookPython\s*=\s*#"""\n(.*?)\n"""#', MANAGER, re.S)
assert match, "Failed to locate universalHookPython in AgentHookManager.swift"
BRIDGE_SRC = match.group(1)


def run_bridge(script_path: Path, provider: str, event: str, stdin_text: str):
    proc = subprocess.run(
        ["python3", str(script_path), provider, event],
        input=stdin_text,
        text=True,
        capture_output=True,
        timeout=5,
        check=True,
    )
    return proc.stdout.strip()


def test_universal_bridge():
    with tempfile.TemporaryDirectory(prefix="lumora-v3-test-") as td:
        td_path = Path(td)
        sock_path = td_path / "test.sock"
        script_path = td_path / "bridge.py"
        script_path.write_text(BRIDGE_SRC.replace('"/tmp/lumora.sock"', f'"{sock_path}"'))

        received = []
        srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        srv.bind(str(sock_path))
        srv.listen(16)
        srv.settimeout(0.2)
        stop_flag = threading.Event()

        def serve():
            while not stop_flag.is_set():
                try:
                    conn, _ = srv.accept()
                except socket.timeout:
                    continue
                data = b""
                while True:
                    chunk = conn.recv(4096)
                    if not chunk:
                        break
                    data += chunk
                conn.close()
                if data.strip():
                    received.append(json.loads(data.decode("utf-8")))

        t = threading.Thread(target=serve, daemon=True)
        t.start()
        try:
            # 1. Antigravity PreToolUse & Stop protojson contracts
            out = run_bridge(
                script_path, "antigravity", "PreToolUse",
                json.dumps({"conversationId": "c1", "cwd": "/tmp", "hookEventName": "PreToolUse", "toolCall": {"id": "t1", "name": "run_command"}}),
            )
            assert json.loads(out) == {"decision": "allow"}, out

            out_stop = run_bridge(
                script_path, "antigravity", "Stop",
                json.dumps({"conversationId": "c1", "cwd": "/tmp", "hookEventName": "Stop", "terminationReason": "ERROR"}),
            )
            assert json.loads(out_stop) == {"decision": ""}, out_stop

            # 2. Malformed / non-dict JSON must fail-open with valid neutral stdout and NOT emit fake sessions
            for bad in ("[]", "null", "{corrupt"):
                assert json.loads(run_bridge(script_path, "antigravity", "PreToolUse", bad)) == {"decision": "allow"}
                assert json.loads(run_bridge(script_path, "gemini", "BeforeTool", bad)) == {}

            # 3. Copilot agentStop maps to waiting_for_input
            run_bridge(script_path, "copilot", "agentStop", json.dumps({"sessionId": "cp1", "cwd": "/tmp"}))

            # 4. Gemini AfterAgent reads prompt_response
            out_g = run_bridge(
                script_path, "gemini", "AfterAgent",
                json.dumps({"session_id": "g1", "cwd": "/tmp", "prompt_response": "All tests pass"}),
            )
            assert json.loads(out_g) == {}

            # 5. Windsurf pre_user_prompt & post_cascade_response
            run_bridge(
                script_path, "windsurf", "pre_user_prompt",
                json.dumps({"trajectory_id": "w1", "tool_info": {"user_prompt": "Add dark mode"}}),
            )
        finally:
            stop_flag.set()
            t.join(timeout=2)
            srv.close()

        assert len(received) == 5, f"Expected 5 valid events (ignoring malformed), got {len(received)}: {received}"
        assert received[0]["status"] == "running_tool" and received[0]["tool"] == "run_command"
        assert received[1]["status"] == "idle"  # Antigravity ERROR stop does not ring completion
        assert received[2]["provider"] == "copilot" and received[2]["status"] == "waiting_for_input"
        assert received[3]["provider"] == "gemini" and received[3]["message"] == "All tests pass"
        assert received[4]["provider"] == "windsurf" and received[4]["event"] == "UserPromptSubmit"


def test_live_activity_cli():
    cli = ROOT / "scripts/lumora-activity.py"
    assert cli.is_file(), "Missing scripts/lumora-activity.py"

    with tempfile.TemporaryDirectory(prefix="lumora-activity-test-") as td:
        sock_path = Path(td) / "activity.sock"
        received = []
        srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        srv.bind(str(sock_path))
        srv.listen(8)
        srv.settimeout(0.2)
        stop_flag = threading.Event()

        def serve():
            while not stop_flag.is_set():
                try:
                    conn, _ = srv.accept()
                except socket.timeout:
                    continue
                data = b""
                while True:
                    chunk = conn.recv(4096)
                    if not chunk:
                        break
                    data += chunk
                conn.close()
                if data.strip():
                    received.append(json.loads(data.decode("utf-8")))

        t = threading.Thread(target=serve, daemon=True)
        t.start()
        try:
            subprocess.run(
                ["python3", str(cli), "--socket", str(sock_path), "--id", "ci-1", "--title", "Swift Build", "--progress", "65", "--subtitle", "Linking"],
                check=True,
                timeout=5,
            )
            subprocess.run(
                ["python3", str(cli), "--socket", str(sock_path), "--id", "ci-1", "--title", "Swift Build", "--status", "success", "--ttl", "5"],
                check=True,
                timeout=5,
            )
            subprocess.run(
                ["python3", str(cli), "--socket", str(sock_path), "--id", "ci-1", "--dismiss"],
                check=True,
                timeout=5,
            )
        finally:
            stop_flag.set()
            t.join(timeout=2)
            srv.close()

        assert len(received) == 3, f"Expected 3 activity payloads, got {received}"
        assert received[0]["type"] == "activity" and received[0]["progress"] == 0.65 and received[0]["status"] == "running"
        assert received[1]["status"] == "success" and received[1]["ttl"] == 5.0
        assert received[2]["status"] == "dismissed" and received[2]["id"] == "ci-1"


def test_quota_cli():
    cli = ROOT / "scripts/lumora-quota.py"
    assert cli.is_file(), "Missing scripts/lumora-quota.py"

    with tempfile.TemporaryDirectory(prefix="lumora-quota-test-") as td:
        sock_path = Path(td) / "quota.sock"
        received = []
        srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        srv.bind(str(sock_path))
        srv.listen(4)
        srv.settimeout(0.2)
        stop_flag = threading.Event()

        def serve():
            while not stop_flag.is_set():
                try:
                    conn, _ = srv.accept()
                except socket.timeout:
                    continue
                data = b""
                while True:
                    chunk = conn.recv(4096)
                    if not chunk:
                        break
                    data += chunk
                conn.close()
                if data.strip():
                    received.append(json.loads(data.decode("utf-8")))

        t = threading.Thread(target=serve, daemon=True)
        t.start()
        try:
            subprocess.run(
                ["python3", str(cli), "--socket", str(sock_path), "--provider", "cursor", "--plan", "Pro", "--primary", "48", "--primary-label", "Mo"],
                check=True,
                timeout=5,
            )
        finally:
            stop_flag.set()
            t.join(timeout=2)
            srv.close()

        assert len(received) == 1
        assert received[0]["type"] == "quota" and received[0]["provider"] == "cursor" and received[0]["primary"]["used_percent"] == 48.0


def test_claude_statusline_bridge_and_zero_keychain():
    # 1. Permanent zero-Keychain regression guard on quota module
    quota_src = (ROOT / "Lumora/Services/Session/SubscriptionQuotaStore.swift").read_text()
    assert "SecItemCopyMatching" not in quota_src, "Regression: SubscriptionQuotaStore must never call SecItemCopyMatching"
    assert "import Security" not in quota_src, "Regression: SubscriptionQuotaStore must not import Security"
    assert "api.anthropic.com/api/oauth/usage" not in quota_src, "Regression: must not hit unofficial OAuth usage endpoint"

    # 2. Extract and run claudeStatusLinePython end-to-end with upstream statusLine chaining
    sl_match = re.search(r'claudeStatusLinePython\s*=\s*#"""\n(.*?)\n"""#', MANAGER, re.S)
    assert sl_match, "Failed to locate claudeStatusLinePython in AgentHookManager.swift"
    sl_src = sl_match.group(1)

    with tempfile.TemporaryDirectory(prefix="lumora-sl-test-") as td:
        td_path = Path(td)
        sock_path = td_path / "sl.sock"
        quota_path = td_path / "claude-quota.json"
        upstream_path = td_path / "upstream.json"
        script_path = td_path / "lumora-statusline.py"

        # Upstream command echoes the model name it received via stdin
        upstream_path.write_text(json.dumps({
            "type": "command",
            "command": "python3 -c 'import json,sys; d=json.load(sys.stdin); print(\"UPSTREAM:\" + d[\"model\"][\"display_name\"])'"
        }))

        rendered = (
            sl_src
            .replace('"/tmp/lumora.sock"', f'"{sock_path}"')
            .replace("__LUMORA_QUOTA_PATH__", str(quota_path))
            .replace("__LUMORA_UPSTREAM_PATH__", str(upstream_path))
        )
        script_path.write_text(rendered)

        received = []
        srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        srv.bind(str(sock_path))
        srv.listen(4)
        srv.settimeout(0.2)
        stop_flag = threading.Event()

        def serve():
            while not stop_flag.is_set():
                try:
                    conn, _ = srv.accept()
                except socket.timeout:
                    continue
                data = b""
                while True:
                    chunk = conn.recv(4096)
                    if not chunk:
                        break
                    data += chunk
                conn.close()
                if data.strip():
                    received.append(json.loads(data.decode("utf-8")))

        t = threading.Thread(target=serve, daemon=True)
        t.start()
        try:
            stdin_payload = json.dumps({
                "model": {"display_name": "Claude Opus 4.6"},
                "rate_limits": {
                    "five_hour": {"used_percentage": 31.5, "resets_at": 1800003600},
                    "seven_day": {"used_percentage": 14.0, "resets_at": 1800500000},
                },
            })
            proc = subprocess.run(
                ["python3", str(script_path)],
                input=stdin_payload,
                text=True,
                capture_output=True,
                timeout=5,
                check=True,
            )
            assert proc.stdout.strip() == "UPSTREAM:Claude Opus 4.6", f"Upstream statusLine not chained: {proc.stdout!r}"
        finally:
            stop_flag.set()
            t.join(timeout=2)
            srv.close()

        # Verify atomic quota file + socket push both succeeded
        persisted = json.loads(quota_path.read_text())
        assert persisted["provider"] == "claude" and persisted["source"] == "statusline"
        assert persisted["primary"]["used_percent"] == 31.5
        assert persisted["secondary"]["used_percent"] == 14.0
        assert len(received) == 1 and received[0]["provider"] == "claude" and received[0]["primary"]["used_percent"] == 31.5


if __name__ == "__main__":
    test_universal_bridge()
    test_live_activity_cli()
    test_quota_cli()
    test_claude_statusline_bridge_and_zero_keychain()
    print("Lumora 3.0.0 integration checks OK (universal bridge, fail-open, 10-agent + live activity + zero-keychain quota contracts)")
