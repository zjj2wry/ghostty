#!/usr/bin/env python3

import json
import os
import shlex
import subprocess
import sys
import tempfile
import time
from pathlib import Path


COMPLETION_SOUND_EVENTS = {"Stop", "AfterAgent"}


def shell_quote(value: str) -> str:
    return shlex.quote(value)


def decode_shell_value(value: str) -> str:
    value = value.strip()
    if not value:
        return ""
    try:
        parts = shlex.split(value, posix=True)
        if len(parts) == 1:
            return parts[0]
    except ValueError:
        pass
    return value


def read_payload() -> dict:
    raw = sys.stdin.read()
    if not raw.strip():
        return {}
    try:
        payload = json.loads(raw)
    except json.JSONDecodeError:
        return {}
    return payload if isinstance(payload, dict) else {}


def play_sound() -> None:
    if os.environ.get("GHOSTTY_AGENT_SOUND_DISABLE", "").strip() == "1":
        return
    if sys.platform != "darwin":
        return
    sound = os.environ.get("GHOSTTY_AGENT_SOUND_FILE", "/System/Library/Sounds/Glass.aiff").strip()
    if not sound:
        return
    try:
        subprocess.Popen(
            ["afplay", sound],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
    except OSError:
        pass


def load_state_lines(path: Path) -> tuple[list[str], dict[str, str]]:
    lines = path.read_text().splitlines()
    data: dict[str, str] = {}
    for raw_line in lines:
        if "=" not in raw_line:
            continue
        key, value = raw_line.split("=", 1)
        data[key] = decode_shell_value(value)
    return lines, data


def rewrite_state(path: Path, data: dict[str, str], line_order: list[str]) -> None:
    seen: set[str] = set()
    output: list[str] = []

    for raw_line in line_order:
        if "=" not in raw_line:
            output.append(raw_line)
            continue
        key, _ = raw_line.split("=", 1)
        if key in data:
            output.append(f"{key}={shell_quote(data[key])}")
            seen.add(key)

    for key, value in data.items():
        if key not in seen:
            output.append(f"{key}={shell_quote(value)}")

    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile("w", dir=path.parent, delete=False) as tmp:
        tmp.write("\n".join(output) + "\n")
        tmp_path = tmp.name
    os.replace(tmp_path, path)


def git_diff_stats(worktree_dir: str) -> tuple[int, int]:
    """Return (insertions, deletions) since last commit in worktree."""
    if not worktree_dir or not os.path.isdir(worktree_dir):
        return 0, 0
    try:
        result = subprocess.run(
            ["git", "diff", "--stat", "HEAD"],
            cwd=worktree_dir,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=3,
        )
        last = result.stdout.strip().splitlines()[-1] if result.stdout.strip() else ""
        ins = dels = 0
        for part in last.split(","):
            part = part.strip()
            if "insertion" in part:
                ins = int(part.split()[0])
            elif "deletion" in part:
                dels = int(part.split()[0])
        return ins, dels
    except Exception:
        return 0, 0


def main() -> int:
    tool = sys.argv[1] if len(sys.argv) > 1 else "ai"
    activity_status = sys.argv[2] if len(sys.argv) > 2 else ""
    payload = read_payload()
    session_file = os.environ.get("GHOSTTY_AI_SESSION_FILE", "").strip()
    worktree_dir = os.environ.get("GHOSTTY_AI_WORKTREE_DIR", "").strip()

    event_name = payload.get("hook_event_name") or payload.get("event") or ""
    if activity_status == "idle" and event_name in COMPLETION_SOUND_EVENTS:
        play_sound()

    if not session_file or not activity_status:
        print("{}")
        return 0

    path = Path(session_file)
    if not path.exists():
        print("{}")
        return 0

    try:
        lines, data = load_state_lines(path)
        data["ACTIVITY_STATUS"] = activity_status
        data["LAST_SEEN"] = str(int(time.time()))
        data["HOOK_TOOL"] = tool

        if event_name:
            data["LAST_HOOK_EVENT"] = str(event_name)

        # tool name from PreToolUse payload
        tool_name = payload.get("tool_name") or ""
        if tool_name:
            data["LAST_TOOL"] = tool_name

        # git diff stats — only recalculate on Stop (idle) or occasionally on busy
        # to avoid slowing down every tool call
        if activity_status == "idle" or not data.get("GIT_INS"):
            ins, dels = git_diff_stats(worktree_dir or data.get("WORKTREE_DIR", ""))
            data["GIT_INS"] = str(ins)
            data["GIT_DEL"] = str(dels)

        rewrite_state(path, data, lines)
    except OSError:
        pass

    print("{}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
