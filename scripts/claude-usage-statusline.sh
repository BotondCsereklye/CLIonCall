#!/bin/zsh
# Wird von Claude Code als statusLine-Befehl aufgerufen (siehe
# scripts/install-claude-usage-statusline.sh). Claude Code liefert dabei
# JSON-Sitzungsdaten auf stdin, darunter ein optionales "rate_limits"-Feld mit
# dem 5-Stunden- und 7-Tage-Kontingent für Claude.ai-Abos. Dieses Skript
# schreibt genau dieses Feld in eine lokale Datei, damit mac_agent daraus eine
# echte Nutzungsmessung bauen kann, statt nur den Timer-Fallback anzuzeigen.
set -uo pipefail

SUPPORT_DIR="${HOME:?}/Library/Application Support/CodexOnCall"
OUTPUT_FILE="$SUPPORT_DIR/claude-usage.json"

input="$(cat)"

rate_limits="$(printf '%s' "$input" | jq -c '.rate_limits // empty' 2>/dev/null)"

if [[ -n "$rate_limits" && "$rate_limits" != "null" ]]; then
  mkdir -p "$SUPPORT_DIR"
  tmp_file="$(mktemp "$SUPPORT_DIR/.claude-usage.XXXXXX")"
  printf '%s' "$rate_limits" | jq \
    --arg checkedAt "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '. + {checkedAt: $checkedAt}' > "$tmp_file"
  chmod 600 "$tmp_file"
  mv "$tmp_file" "$OUTPUT_FILE"
fi

model="$(printf '%s' "$input" | jq -r '.model.display_name // "Claude"' 2>/dev/null)"
five_hour="$(printf '%s' "$input" | jq -r '.rate_limits.five_hour.used_percentage // empty' 2>/dev/null)"

if [[ -n "$five_hour" ]]; then
  printf '[%s] %d%% des 5h-Kontingents\n' "$model" "${five_hour%.*}"
else
  printf '[%s]\n' "$model"
fi
