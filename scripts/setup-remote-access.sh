#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
PROJECT_ROOT="${SCRIPT_DIR:h}"
LABEL="app.codexoncall.remote-ready"
LAUNCH_AGENT_DIR="${HOME:?}/Library/LaunchAgents"
PLIST_PATH="$LAUNCH_AGENT_DIR/$LABEL.plist"

if command -v tailscale >/dev/null 2>&1; then
  TAILSCALE_CLI="$(command -v tailscale)"
elif [[ -x /Applications/Tailscale.app/Contents/MacOS/Tailscale ]]; then
  TAILSCALE_CLI="/Applications/Tailscale.app/Contents/MacOS/Tailscale"
else
  echo "Tailscale ist nicht installiert."
  echo "Installiere Tailscale auf Mac und Handy und melde beide im selben Tailnet an."
  exit 1
fi

if ! /usr/bin/curl --fail --silent --max-time 3 \
  http://127.0.0.1:41234/v1/health >/dev/null; then
  echo "Der Codex-On-Call-Helfer läuft nicht."
  echo "Führe zuerst ./scripts/install-macos-agent.sh aus."
  exit 1
fi

STATUS_JSON="$("$TAILSCALE_CLI" status --json 2>/dev/null || true)"
BACKEND_STATE="$(
  /usr/bin/plutil -extract BackendState raw -o - - \
    <<< "$STATUS_JSON" 2>/dev/null || true
)"
DNS_NAME="$(
  /usr/bin/plutil -extract Self.DNSName raw -o - - \
    <<< "$STATUS_JSON" 2>/dev/null || true
)"
DNS_NAME="${DNS_NAME%.}"

if [[ "$BACKEND_STATE" != "Running" || -z "$DNS_NAME" ]]; then
  echo "Tailscale ist noch nicht verbunden."
  echo "Öffne Tailscale, melde dich an und starte dieses Skript erneut."
  exit 1
fi

echo "Richte den privaten HTTPS-Zugang im Tailnet ein …"
"$TAILSCALE_CLI" serve --bg 41234

mkdir -p "$LAUNCH_AGENT_DIR"
install -m 600 \
  "$PROJECT_ROOT/scripts/macos-remote-ready.plist.template" \
  "$PLIST_PATH"
launchctl bootout "gui/$UID/$LABEL" >/dev/null 2>&1 || true
launchctl bootstrap "gui/$UID" "$PLIST_PATH"
launchctl kickstart -k "gui/$UID/$LABEL"

REMOTE_ENDPOINT="https://$DNS_NAME"
if ! /usr/bin/curl --fail --silent --max-time 8 \
  "$REMOTE_ENDPOINT/v1/health" >/dev/null; then
  echo
  echo "Tailscale Serve wurde eingerichtet, der HTTPS-Test ist aber fehlgeschlagen."
  echo "Prüfe in Tailscale, ob HTTPS und MagicDNS für das Tailnet aktiviert sind."
  exit 1
fi

echo
echo "Fernzugriff ist bereit:"
echo "$REMOTE_ENDPOINT"
echo
echo "Öffne in der Handy-App beim Mac das Weltkugel-Symbol und trage diese"
echo "HTTPS-Adresse ein. Tailscale muss auch auf dem Handy aktiv sein."
echo
echo "Der aufgeklappte Mac bleibt am Netzteil netzwerkbereit; das Display darf"
echo "weiterhin schlafen. Auf Akku greift diese Bereitschaft bewusst nicht."
echo
echo "Deaktivieren:"
echo "  $TAILSCALE_CLI serve off"
echo "  launchctl bootout gui/$UID/$LABEL"
