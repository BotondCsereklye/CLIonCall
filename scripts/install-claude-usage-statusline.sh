#!/bin/zsh
# Richtet die echte Claude-Kontingentmessung ein: installiert
# claude-usage-statusline.sh als Claude-Code-statusLine-Befehl, damit das von
# Claude Code gelieferte "rate_limits"-Feld (5h/7d, siehe
# https://code.claude.com/docs/en/statusline) laufend in
# ~/Library/Application Support/CodexOnCall/claude-usage.json landet.
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
PROJECT_ROOT="${SCRIPT_DIR:h}"
CLAUDE_DIR="${HOME:?}/.claude"
SETTINGS_FILE="$CLAUDE_DIR/settings.json"
STATUSLINE_SOURCE="$PROJECT_ROOT/scripts/claude-usage-statusline.sh"
STATUSLINE_TARGET="$CLAUDE_DIR/codex-on-call-statusline.sh"

command -v jq >/dev/null 2>&1 || {
  echo "jq wird benötigt, ist aber nicht installiert." >&2
  exit 1
}

mkdir -p "$CLAUDE_DIR"
install -m 700 "$STATUSLINE_SOURCE" "$STATUSLINE_TARGET"

if [[ ! -f "$SETTINGS_FILE" ]]; then
  echo '{}' > "$SETTINGS_FILE"
fi

existing_command="$(jq -r '.statusLine.command // empty' "$SETTINGS_FILE")"
if [[ -n "$existing_command" && "$existing_command" != "$STATUSLINE_TARGET" ]]; then
  echo "In $SETTINGS_FILE ist bereits eine andere statusLine konfiguriert:"
  echo "  $existing_command"
  echo "Bitte manuell ergänzen, damit dein bestehendes Skript erhalten bleibt,"
  echo "z.B. indem es am Ende zusätzlich folgendes ausführt:"
  echo "  \"$STATUSLINE_TARGET\""
  exit 1
fi

tmp_file="$(mktemp)"
jq --arg cmd "$STATUSLINE_TARGET" \
  '.statusLine = {"type": "command", "command": $cmd, "refreshInterval": 60}' \
  "$SETTINGS_FILE" > "$tmp_file"
mv "$tmp_file" "$SETTINGS_FILE"

echo "Claude-Kontingentmessung eingerichtet."
echo "Neue Claude-Code-Sitzung starten (oder eine laufende Sitzung eine Nachricht"
echo "senden lassen) – danach liefert 'rate_limits' echte Prozentwerte."
