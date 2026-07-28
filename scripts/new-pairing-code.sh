#!/bin/zsh
set -euo pipefail

SUPPORT_DIR="${HOME:?}/Library/Application Support/CodexOnCall"
LABEL="app.codexoncall.agent"

mkdir -p "$SUPPORT_DIR"
touch "$SUPPORT_DIR/request-pairing"
: > "$SUPPORT_DIR/agent.log"
launchctl kickstart -k "gui/$UID/$LABEL"
sleep 2

echo "Neues Pairing-Fenster geöffnet:"
tail -n 4 "$SUPPORT_DIR/agent.log"
