#!/usr/bin/env zsh
# ai-session — AI pane 状态管理
# 状态：idle / busy / done / failed
# 可见状态：OSC 11 背景色 + tab title（不在 pane 内画任何东西）

setopt PIPE_FAIL

SCRIPT_DIR="${0:A:h}"

TOOL_KEY="${1:-ai}"
TOOL_LABEL="${2:-AI}"
TOOL_COMMAND="${3:-}"

if [[ -z "$TOOL_COMMAND" ]]; then
  echo "missing tool command"
  exit 1
fi

WORKSPACE_ID="${GHOSTTY_WORKSPACE_ID:-}"
STATE_DIR="${GHOSTTY_WORKSPACE_STATE_DIR:-}"
WORKSPACE_ROOT="${GHOSTTY_WORKSPACE_ROOT:-$PWD}"
WORKTREE_DIR="${GHOSTTY_WORKSPACE_WORKTREE:-$PWD}"
WORKTREE_NAME="$(basename "$WORKTREE_DIR")"
SESSION_ID="${TOOL_KEY}-$(date +%s)-$$"
SESSION_DIR="${STATE_DIR}/sessions"
SESSION_FILE="${SESSION_DIR}/${SESSION_ID}.state"
SESSION_PID="$$"

clean_label() { printf '%s' "$1" | tr -s ' '; }

branch_name() {
  git -C "$WORKTREE_DIR" symbolic-ref --short HEAD 2>/dev/null ||
    git -C "$WORKTREE_DIR" rev-parse --short HEAD 2>/dev/null
}

notify_done() { printf '\033]9;%s\a' "$(clean_label "$TOOL_LABEL") finished in ${WORKTREE_NAME}"; }
notify_fail()  { printf '\033]9;%s\a' "$(clean_label "$TOOL_LABEL") failed in ${WORKTREE_NAME}"; }
set_title()    { printf '\033]0;%s\a' "$1"; }

set_bg() {
  case "$1" in
    idle)
      printf '\033]11;#1a4d1a\a'
      printf '\033]12;#9be28f\a'
      ;;
    busy)
      printf '\033]11;#3d2e00\a'
      printf '\033]12;#ffbf47\a'
      ;;
    *)
      printf '\033]111\a'
      printf '\033]112\a'
      ;;
  esac
}

read_field() {
  local field="$1" val
  val=$(grep "^${field}=" "$SESSION_FILE" 2>/dev/null | head -1)
  val="${val#${field}=}"; val="${val#\'}"; val="${val%\'}"
  printf '%s' "$val"
}

heartbeat() {
  local target_pid="$1" label="$2" branch="$3"
  local spin=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
  local i=0
  local st ins dels last_tool s icon stats tool_hint

  while kill -0 "$target_pid" 2>/dev/null; do
    st="" ins="" dels="" last_tool=""
    if [[ -f "$SESSION_FILE" ]]; then
      st=$(read_field ACTIVITY_STATUS)
      ins=$(read_field GIT_INS)
      dels=$(read_field GIT_DEL)
      last_tool=$(read_field LAST_TOOL)
    fi
    [[ "$st" == "running" || -z "$st" ]] && st="idle"
    set_bg "$st"

    s="${spin[$((i % 10))]}"
    [[ "$st" == "busy" ]] && icon="$s" || icon="○"
    stats=""
    [[ -n "$ins" && ("$ins" != "0" || "$dels" != "0") ]] && stats="  +${ins} -${dels}"
    tool_hint=""
    [[ "$st" == "busy" && -n "$last_tool" ]] && tool_hint="  ${last_tool}"

    set_title "${icon} ${label} ${st} · ${branch}${stats}${tool_hint}"

    (( i++ ))
    (( i % 20 == 0 )) && write_state "running"
    sleep 0.3
  done
}

current_activity_status() {
  if [[ -f "$SESSION_FILE" ]]; then
    local v
    v=$(grep '^ACTIVITY_STATUS=' "$SESSION_FILE" 2>/dev/null | head -1)
    v="${v#ACTIVITY_STATUS=}"; v="${v#\'}"; v="${v%\'}"
    [[ -n "$v" ]] && printf '%s' "$v" && return
  fi
  printf 'idle'
}

write_state() {
  [[ -z "$STATE_DIR" ]] && return
  mkdir -p "$SESSION_DIR"
  local session_status="${1:-running}" exit_code="${2:-}" activity_status="${3:-}"
  local tmp="${SESSION_FILE}.tmp.$$" cur_branch
  cur_branch="$(branch_name)"
  [[ -z "$activity_status" ]] && activity_status="$(current_activity_status)"
  {
    printf 'SESSION_ID=%q\n'      "$SESSION_ID"
    printf 'WORKSPACE_ID=%q\n'    "$WORKSPACE_ID"
    printf 'TOOL_KEY=%q\n'        "$TOOL_KEY"
    printf 'TOOL_LABEL=%q\n'      "$(clean_label "$TOOL_LABEL")"
    printf 'SESSION_STATUS=%q\n'  "$session_status"
    printf 'WORKSPACE_ROOT=%q\n'  "$WORKSPACE_ROOT"
    printf 'WORKTREE_DIR=%q\n'    "$WORKTREE_DIR"
    printf 'BRANCH_NAME=%q\n'     "$cur_branch"
    printf 'SESSION_PID=%q\n'     "$SESSION_PID"
    printf 'ACTIVITY_STATUS=%q\n' "$activity_status"
    printf 'LAST_SEEN=%q\n'       "$(date +%s)"
    printf 'EXIT_CODE=%q\n'       "$exit_code"
  } >"$tmp" && mv "$tmp" "$SESSION_FILE"
}

# ── 启动 ───────────────────────────────────────────────────────
CURRENT_BRANCH="$(branch_name)"
[[ -z "$CURRENT_BRANCH" ]] && CURRENT_BRANCH="$WORKTREE_NAME"
LABEL="$(clean_label "$TOOL_LABEL")"

printf '\033[2J\033[H'
set_bg "busy"
set_title "⠋ ${LABEL} busy · ${CURRENT_BRANCH}"

export GHOSTTY_AI_SESSION_ID="$SESSION_ID"
export GHOSTTY_AI_SESSION_FILE="$SESSION_FILE"
export GHOSTTY_AI_TOOL="$TOOL_KEY"
export GHOSTTY_AI_TOOL_LABEL="$TOOL_LABEL"
export GHOSTTY_AI_WORKTREE_DIR="$WORKTREE_DIR"
export GHOSTTY_AI_WORKSPACE_ROOT="$WORKSPACE_ROOT"
export GHOSTTY_AI_HOOK_SCRIPT="${SCRIPT_DIR}/agent-hook.py"

write_state "running" "" "idle"

heartbeat "$SESSION_PID" "$LABEL" "$CURRENT_BRANCH" &
HEARTBEAT_PID=$!

MONITOR_PID=""
if [[ "$TOOL_KEY" == "codex" ]]; then
  python3 "$SCRIPT_DIR/codex-session-monitor.py" >/dev/null 2>&1 &
  MONITOR_PID=$!
fi

"${SHELL:-/bin/zsh}" -lc "$TOOL_COMMAND"
EXIT_CODE=$?

kill "$HEARTBEAT_PID" 2>/dev/null
wait "$HEARTBEAT_PID" 2>/dev/null
if [[ -n "$MONITOR_PID" ]]; then
  kill "$MONITOR_PID" 2>/dev/null
  wait "$MONITOR_PID" 2>/dev/null
fi

if [[ "$EXIT_CODE" == "0" ]]; then
  write_state "exited" "$EXIT_CODE" "done"
  set_bg ""; set_title "✓ ${LABEL} done · ${CURRENT_BRANCH}"; notify_done
else
  write_state "exited" "$EXIT_CODE" "failed"
  set_bg ""; set_title "✗ ${LABEL} failed · ${CURRENT_BRANCH}"; notify_fail
fi

exit "$EXIT_CODE"
