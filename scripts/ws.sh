#!/usr/bin/env zsh
# ws — worktree + model picker via fzf → exec ai-session.sh
SCRIPT_DIR="${0:A:h}"
TARGET_DIR="${1:-$PWD}"

repo_root=$(git -C "$TARGET_DIR" worktree list 2>/dev/null | awk 'NR==1{print $1}')

# ── Step 1: pick worktree ─────────────────────────────────────
while true; do
  worktree_list=$(git -C "$TARGET_DIR" worktree list 2>/dev/null)
  [[ -z "$worktree_list" ]] && { chosen_path="$TARGET_DIR"; break; }

  chosen=$(
    { echo "$worktree_list"; echo "+ New worktree…"; } |
    fzf --prompt="worktree> " \
        --height=~14 \
        --layout=reverse \
        --border=rounded \
        --border-label=" Select Worktree  (x=delete) " \
        --no-info \
        --expect='x' \
        --bind='esc:abort'
  )
  [[ -z "$chosen" ]] && exit 0

  pressed=$(echo "$chosen" | head -1)
  selected=$(echo "$chosen" | tail -1)
  [[ -z "$selected" ]] && exit 0

  sel_path="${selected%% *}"

  if [[ "$pressed" == "x" ]]; then
    # ignore main worktree and the "+ New" line
    [[ "$selected" == "+ New worktree…" || "$sel_path" == "$repo_root" ]] && continue

    dirty=$(git -C "$sel_path" status --porcelain 2>/dev/null)
    if [[ -n "$dirty" ]]; then
      printf 'worktree "%s" has uncommitted changes. Type "yes" to delete: ' "$(basename "$sel_path")"
      read -r confirm
      [[ "$confirm" != "yes" ]] && continue
    fi
    git worktree remove --force "$sel_path"
    continue
  fi

  if [[ "$selected" == "+ New worktree…" ]]; then
    printf 'feature branch name: '
    read -r feature_name
    [[ -z "$feature_name" ]] && exit 0

    slug="${feature_name:l}"
    slug="${slug// /-}"
    slug="${slug//[^a-z0-9-]/}"
    branch="feature/${slug}"
    worktree_path="$(dirname "$repo_root")/$(basename "$repo_root")-${slug}"

    base_ref=$(git -C "$TARGET_DIR" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's|origin/||')
    [[ -z "$base_ref" ]] && base_ref=$(git -C "$TARGET_DIR" symbolic-ref --short HEAD 2>/dev/null)

    if git -C "$TARGET_DIR" show-ref --verify --quiet "refs/heads/${branch}"; then
      git -C "$TARGET_DIR" worktree add "$worktree_path" "$branch" || exit 1
    else
      git -C "$TARGET_DIR" worktree add -b "$branch" "$worktree_path" "$base_ref" || exit 1
    fi
    chosen_path="$worktree_path"
    break
  fi

  chosen_path="$sel_path"
  break
done

# ── Step 2: pick model ────────────────────────────────────────
models=()
declare -A model_extra_args=(
  [claude]="--dangerously-skip-permissions"
  [gemini]="--yolo"
  [codex]='-c model_reasoning_effort="high" --dangerously-bypass-approvals-and-sandbox -c model_reasoning_summary="detailed" -c model_supports_reasoning_summaries=true'
)
for entry in "claude|Claude" "gemini|Gemini" "codex|Codex"; do
  key="${entry%%|*}"
  label="${entry#*|}"
  bin="$(command -v "$key" 2>/dev/null)"
  [[ -n "$bin" ]] && models+=("$label\t$key\t$bin ${model_extra_args[$key]}")
done

[[ ${#models[@]} -eq 0 ]] && { echo "no AI tools found (install claude / gemini / codex)"; exit 1; }

chosen_model=$(
  printf '%b\n' "${models[@]}" |
  fzf --prompt="model> " \
      --height=~8 \
      --layout=reverse \
      --border=rounded \
      --border-label=" Select Model  $(basename "$chosen_path") " \
      --no-info \
      --with-nth=1 \
      --delimiter='\t' \
      --bind='esc:abort'
)
[[ -z "$chosen_model" ]] && exit 0

model_key=$(echo "$chosen_model"   | cut -f2)
model_cmd=$(echo "$chosen_model"   | cut -f3)
model_label=$(echo "$chosen_model" | cut -f1)

# ── Launch ────────────────────────────────────────────────────
# Compute workspace state dir (same logic as workspace_tui.py)
_ws_key=$(git -C "$repo_root" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || echo "$repo_root")
_ws_checksum=$(python3 -c "import zlib,sys; print(zlib.crc32(sys.argv[1].encode())&0xFFFFFFFF)" "$_ws_key")
_ws_name=$(basename "${repo_root%/}")
_ws_id="${_ws_name}-${_ws_checksum}"
_state_dir="${XDG_CACHE_HOME:-$HOME/.cache}/ghostty/workspaces/${_ws_id}"

export GHOSTTY_WORKSPACE_ID="$_ws_id"
export GHOSTTY_WORKSPACE_STATE_DIR="$_state_dir"
export GHOSTTY_WORKSPACE_ROOT="$repo_root"
export GHOSTTY_WORKSPACE_WORKTREE="$chosen_path"

cd "$chosen_path" || exit 1
exec "$SCRIPT_DIR/ai-session.sh" "$model_key" "$model_label" "$model_cmd"
