#!/usr/bin/env python3

import json
import os
from pathlib import Path


SCRIPT_DIR = Path(__file__).resolve().parent
HOOK = str(SCRIPT_DIR / "agent-hook.py")
CLAUDE_SETTINGS = Path.home() / ".claude" / "settings.json"
GEMINI_SETTINGS = Path.home() / ".gemini" / "settings.json"


def load_json(path: Path) -> dict:
    if not path.exists():
        return {}
    try:
        data = json.loads(path.read_text())
    except json.JSONDecodeError:
        return {}
    return data if isinstance(data, dict) else {}


def write_json(path: Path, data: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n")


def ensure_claude_command(config: dict, event: str, command: str, matcher: str = ".*") -> bool:
    hooks = config.setdefault("hooks", {})
    entries = hooks.setdefault(event, [])
    if not isinstance(entries, list):
        entries = []
        hooks[event] = entries

    for entry in entries:
        if not isinstance(entry, dict):
            continue
        if entry.get("matcher") != matcher:
            continue
        hook_list = entry.setdefault("hooks", [])
        if not isinstance(hook_list, list):
            hook_list = []
            entry["hooks"] = hook_list
        for hook in hook_list:
            if isinstance(hook, dict) and hook.get("type") == "command" and hook.get("command") == command:
                return False
        hook_list.append({"type": "command", "command": command})
        return True

    entries.append(
        {
            "matcher": matcher,
            "hooks": [
                {
                    "type": "command",
                    "command": command,
                }
            ],
        }
    )
    return True


def ensure_gemini_command(config: dict, event: str, command: str) -> bool:
    hooks = config.setdefault("hooks", {})
    entries = hooks.setdefault(event, [])
    if not isinstance(entries, list):
        entries = []
        hooks[event] = entries

    for entry in entries:
        if not isinstance(entry, dict):
            continue
        hook_list = entry.setdefault("hooks", [])
        if not isinstance(hook_list, list):
            hook_list = []
            entry["hooks"] = hook_list
        for hook in hook_list:
            if isinstance(hook, dict) and hook.get("type") == "command" and hook.get("command") == command:
                return False

    entries.append({"hooks": [{"type": "command", "command": command}]})
    return True


def install_claude() -> bool:
    config = load_json(CLAUDE_SETTINGS)
    changed = False
    changed |= ensure_claude_command(config, "UserPromptSubmit", f"{HOOK} claude busy")
    changed |= ensure_claude_command(config, "PreToolUse", f"{HOOK} claude busy")
    changed |= ensure_claude_command(config, "Stop", f"{HOOK} claude idle")
    if changed:
        write_json(CLAUDE_SETTINGS, config)
    return changed


def install_gemini() -> bool:
    config = load_json(GEMINI_SETTINGS)
    changed = False
    changed |= ensure_gemini_command(config, "BeforeAgent", f"{HOOK} gemini busy")
    changed |= ensure_gemini_command(config, "AfterTool", f"{HOOK} gemini busy")
    changed |= ensure_gemini_command(config, "AfterAgent", f"{HOOK} gemini idle")
    if changed:
        write_json(GEMINI_SETTINGS, config)
    return changed


def main() -> int:
    claude_changed = install_claude()
    gemini_changed = install_gemini()
    summary = {
        "hook_script": HOOK,
        "claude_settings": str(CLAUDE_SETTINGS),
        "gemini_settings": str(GEMINI_SETTINGS),
        "claude_changed": claude_changed,
        "gemini_changed": gemini_changed,
    }
    print(json.dumps(summary, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
