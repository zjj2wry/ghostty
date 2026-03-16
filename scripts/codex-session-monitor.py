#!/usr/bin/env python3

import json
import os
import subprocess
import sys
import time
from pathlib import Path


DISCOVERY_TIMEOUT_SECS = 30.0
POLL_INTERVAL_SECS = 0.25
DISCOVERY_SKEW_SECS = 2.0
STATUS_EVENT_MAP = {
    "task_started": "busy",
    "task_complete": "idle",
}


def session_roots() -> tuple[Path, set[str], float]:
    root = Path.home() / ".codex" / "sessions"
    targets = {
        os.environ.get("GHOSTTY_AI_WORKTREE_DIR", "").strip(),
        os.environ.get("GHOSTTY_AI_WORKSPACE_ROOT", "").strip(),
        os.getcwd(),
    }
    targets.discard("")
    return root, targets, time.time()


def known_session_files(root: Path) -> set[str]:
    if not root.exists():
        return set()
    return {str(path) for path in root.rglob("*.jsonl")}


def read_session_meta(path: Path) -> dict:
    try:
        with path.open("r", encoding="utf-8") as handle:
            first_line = handle.readline()
    except OSError:
        return {}
    if not first_line.strip():
        return {}
    try:
        entry = json.loads(first_line)
    except json.JSONDecodeError:
        return {}
    if entry.get("type") != "session_meta":
        return {}
    payload = entry.get("payload")
    return payload if isinstance(payload, dict) else {}


def matching_session_files(root: Path, cwd_targets: set[str]) -> list[Path]:
    if not root.exists():
        return []

    matches: list[tuple[float, Path]] = []
    for path in root.rglob("*.jsonl"):
        try:
            stat = path.stat()
        except OSError:
            continue
        meta = read_session_meta(path)
        cwd = str(meta.get("cwd") or "").strip()
        if cwd not in cwd_targets:
            continue
        matches.append((stat.st_mtime, path))

    matches.sort(key=lambda item: item[0], reverse=True)
    return [path for _, path in matches]


def find_session_file(root: Path, cwd_targets: set[str], start_time: float, existing: set[str]) -> Path | None:
    deadline = time.time() + DISCOVERY_TIMEOUT_SECS

    while time.time() < deadline:
        recent_match: Path | None = None

        for path in matching_session_files(root, cwd_targets):
            path_str = str(path)
            if path_str not in existing:
                return path

            try:
                modified_at = path.stat().st_mtime
            except OSError:
                continue
            if modified_at >= (start_time - DISCOVERY_SKEW_SECS) and recent_match is None:
                recent_match = path

        if recent_match is not None:
            return recent_match

        time.sleep(POLL_INTERVAL_SECS)

    return None


def status_from_line(raw_line: str) -> str:
    raw_line = raw_line.strip()
    if not raw_line:
        return ""
    try:
        entry = json.loads(raw_line)
    except json.JSONDecodeError:
        return ""
    if entry.get("type") != "event_msg":
        return ""
    payload = entry.get("payload")
    if not isinstance(payload, dict):
        return ""
    return STATUS_EVENT_MAP.get(str(payload.get("type") or ""), "")


def update_status(status: str) -> None:
    hook_script = os.environ.get("GHOSTTY_AI_HOOK_SCRIPT", "").strip()
    if not hook_script or not status:
        return
    try:
        subprocess.run(
            [sys.executable, hook_script, "codex", status],
            input="{}",
            text=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=3,
        )
    except Exception:
        pass


def monitor_session(path: Path) -> None:
    try:
        with path.open("r", encoding="utf-8") as handle:
            last_status = ""
            for raw_line in handle:
                status = status_from_line(raw_line)
                if status:
                    last_status = status

            if last_status:
                update_status(last_status)

            while True:
                raw_line = handle.readline()
                if not raw_line:
                    time.sleep(POLL_INTERVAL_SECS)
                    continue

                status = status_from_line(raw_line)
                if not status or status == last_status:
                    continue

                update_status(status)
                last_status = status
    except OSError:
        return


def main() -> int:
    root, cwd_targets, start_time = session_roots()
    existing = known_session_files(root)
    session_file = find_session_file(root, cwd_targets, start_time, existing)
    if session_file is None:
        return 0
    monitor_session(session_file)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
