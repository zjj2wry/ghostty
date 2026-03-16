#!/usr/bin/env zsh
set -e

SCRIPTS_DIR="$HOME/.config/ghostty/scripts"
BIN_DIR="$HOME/.local/bin"

echo "Installing ghostty-ai-session..."

# Copy scripts
mkdir -p "$SCRIPTS_DIR" "$BIN_DIR"
cp "$(dirname "$0:A")"/*.sh "$(dirname "$0:A")"/*.py "$SCRIPTS_DIR/"
chmod +x "$SCRIPTS_DIR"/*.sh "$SCRIPTS_DIR"/*.py

# Symlink ws into PATH
ln -sf "$SCRIPTS_DIR/ws.sh" "$BIN_DIR/ws"
echo "  ✓ ws → $BIN_DIR/ws"

# Check PATH
if [[ ":$PATH:" != *":$BIN_DIR:"* ]]; then
  echo ""
  echo "  Add to your shell profile (~/.zshrc or ~/.bashrc):"
  echo "    export PATH=\"\$HOME/.local/bin:\$PATH\""
fi

# Install Claude/Gemini hooks
python3 "$SCRIPTS_DIR/install-agent-hooks.py" >/dev/null
echo "  ✓ Claude/Gemini hooks installed"

echo ""
echo "Done. Run: ws"
