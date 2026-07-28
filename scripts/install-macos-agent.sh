#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
PROJECT_ROOT="${SCRIPT_DIR:h}"
AGENT_DIR="$PROJECT_ROOT/mac_agent"
SUPPORT_DIR="${HOME:?}/Library/Application Support/CodexOnCall"
LAUNCH_AGENT_DIR="${HOME:?}/Library/LaunchAgents"
PLIST_PATH="$LAUNCH_AGENT_DIR/app.codexoncall.agent.plist"
LABEL="app.codexoncall.agent"
BUILD_TMP="$(mktemp -d)"

cleanup() {
  rm -rf "$BUILD_TMP"
}
trap cleanup EXIT

mkdir -p "$SUPPORT_DIR" "$LAUNCH_AGENT_DIR"
cd "$AGENT_DIR"
dart pub get
dart compile exe bin/mac_agent.dart -o "$BUILD_TMP/codex-on-call-agent"
install -m 700 "$BUILD_TMP/codex-on-call-agent" "$SUPPORT_DIR/codex-on-call-agent"

sed \
  -e "s|__EXECUTABLE__|$SUPPORT_DIR/codex-on-call-agent|g" \
  -e "s|__WORKSPACE__|$PROJECT_ROOT|g" \
  -e "s|__LOG_DIR__|$SUPPORT_DIR|g" \
  "$PROJECT_ROOT/scripts/macos-agent.plist.template" > "$PLIST_PATH"
chmod 600 "$PLIST_PATH"

: > "$SUPPORT_DIR/agent.log"
: > "$SUPPORT_DIR/agent-error.log"
launchctl bootout "gui/$UID/$LABEL" >/dev/null 2>&1 || true
launchctl bootstrap "gui/$UID" "$PLIST_PATH"
launchctl kickstart -k "gui/$UID/$LABEL"

sleep 2
echo
echo "Codex On Call wurde installiert."
echo "Mac-Adresse fürs Handy:"
ipconfig getifaddr en0 || true
echo
tail -n 4 "$SUPPORT_DIR/agent.log" 2>/dev/null || true
