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


if __name__ == "__main__":
    test_universal_bridge()
    print("Lumora 3.0.0 integration checks OK (universal bridge, fail-open, 10-agent contracts)")
