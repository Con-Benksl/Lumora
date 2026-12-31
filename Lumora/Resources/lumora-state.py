#!/usr/bin/env python3
"""
Lumora Hook
- Sends session state to Lumora.app via Unix socket
- For PermissionRequest: waits for user decision from the app
"""
import json
import os
import socket
import sys

SOCKET_PATH = "/tmp/lumora.sock"
FAST_TIMEOUT_SECONDS = 2.0
APPROVAL_TIMEOUT_SECONDS = 300.0


def get_tty():
    """Resolve TTY with fast os.ttyname before falling back to ps for parent."""
    for stream in (sys.stdin, sys.stdout):
        try:
            return os.ttyname(stream.fileno())
        except (OSError, AttributeError):
            pass

    import subprocess
    try:
        result = subprocess.run(
            ["ps", "-p", str(os.getppid()), "-o", "tty="],
            capture_output=True, text=True, timeout=1.5
        )
        tty = result.stdout.strip()
        if tty and tty not in ("??", "-"):
            return tty if tty.startswith("/dev/") else "/dev/" + tty
    except Exception:
        pass
    return None


def send_event(state, wait_response=False):
    """Send event to Lumora socket; optionally wait for approval response."""
    timeout = APPROVAL_TIMEOUT_SECONDS if wait_response else FAST_TIMEOUT_SECONDS
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
            sock.settimeout(timeout)
            sock.connect(SOCKET_PATH)
            sock.sendall(json.dumps(state).encode("utf-8"))
            if not wait_response:
                return None
            chunks = []
            while True:
                chunk = sock.recv(4096)
                if not chunk:
                    break
                chunks.append(chunk)
                if b"}" in chunk:
                    try:
                        return json.loads(b"".join(chunks).decode("utf-8"))
                    except json.JSONDecodeError:
                        continue
            if chunks:
                return json.loads(b"".join(chunks).decode("utf-8"))
            return None
    except (socket.error, OSError, json.JSONDecodeError):
        return None


def main():
    try:
        data = json.load(sys.stdin)
    except json.JSONDecodeError:
        sys.exit(1)

    event = data.get("hook_event_name", "")
    if event == "Notification" and data.get("notification_type") == "permission_prompt":
        sys.exit(0)

    tool_input = data.get("tool_input", {})
    state = {
        "session_id": data.get("session_id", "unknown"),
        "cwd": data.get("cwd", ""),
        "event": event,
        "pid": os.getppid(),
        "tty": get_tty(),
    }

    if event == "UserPromptSubmit":
        state["status"] = "processing"
    elif event == "PreToolUse":
        tool_name = data.get("tool_name")
        state["tool"] = tool_name
        state["tool_input"] = tool_input
        state["status"] = "waiting_for_input" if tool_name == "AskUserQuestion" else "running_tool"
        if data.get("tool_use_id"):
            state["tool_use_id"] = data["tool_use_id"]
    elif event == "PostToolUse":
        tool_name = data.get("tool_name")
        state["tool"] = tool_name
        state["tool_input"] = tool_input
        state["status"] = "waiting_for_input" if tool_name == "ExitPlanMode" else "processing"
        if data.get("tool_use_id"):
            state["tool_use_id"] = data["tool_use_id"]
    elif event == "PostToolUseFailure":
        state["status"] = "processing"
        state["tool"] = data.get("tool_name")
        state["tool_input"] = tool_input
        state["tool_error"] = data.get("error") or data.get("message")
        if data.get("tool_use_id"):
            state["tool_use_id"] = data["tool_use_id"]
    elif event == "PermissionDenied":
        state["status"] = "processing"
        state["tool"] = data.get("tool_name")
        state["tool_input"] = tool_input
        state["denial_reason"] = data.get("reason") or data.get("message")
    elif event == "PermissionRequest":
        state["status"] = "waiting_for_approval"
        state["tool"] = data.get("tool_name")
        state["tool_input"] = tool_input
        response = send_event(state, wait_response=True)
        if response:
            decision = response.get("decision", "ask")
            if decision == "allow":
                print(json.dumps({
                    "hookSpecificOutput": {
                        "hookEventName": "PermissionRequest",
                        "decision": {"behavior": "allow"},
                    }
                }))
            elif decision == "deny":
                print(json.dumps({
                    "hookSpecificOutput": {
                        "hookEventName": "PermissionRequest",
                        "decision": {
                            "behavior": "deny",
                            "message": response.get("reason") or "Denied by user via Lumora",
                        },
                    }
                }))
        sys.exit(0)
    elif event == "Notification":
        notification_type = data.get("notification_type")
        state["status"] = "idle" if notification_type == "idle_prompt" else "notification"
        state["notification_type"] = notification_type
        state["message"] = data.get("message")
    elif event == "Stop":
        state["status"] = "idle"
    elif event == "StopFailure":
        state["status"] = "idle"
        state["stop_error"] = data.get("error") or data.get("message")
    elif event in ("SubagentStart", "SubagentStop", "PostCompact"):
        state["status"] = "processing"
    elif event == "SessionStart":
        state["status"] = "idle"
    elif event == "SessionEnd":
        state["status"] = "ended"
    elif event == "PreCompact":
        state["status"] = "compacting"
    else:
        state["status"] = "unknown"

    send_event(state, wait_response=False)


if __name__ == "__main__":
    main()
