#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
PROJECT_ROOT="${SCRIPT_DIR:h}"
cd "$PROJECT_ROOT"

CHECK_DIR="$(mktemp -d)"
FILE_LIST="$CHECK_DIR/files"
SCAN_FILE_LIST="$CHECK_DIR/scan-files"
trap 'rm -rf "$CHECK_DIR"' EXIT

git ls-files --cached --others --exclude-standard -z > "$FILE_LIST"
while IFS= read -r -d '' file; do
  if [[ "$file" != "scripts/check-public-source.sh" ]]; then
    printf '%s\0' "$file" >> "$SCAN_FILE_LIST"
  fi
done < "$FILE_LIST"

if [[ ! -s "$FILE_LIST" ]]; then
  print -u2 "Keine veröffentlichbaren Dateien gefunden."
  exit 1
fi

typeset -a forbidden_paths=(
  "mobile/.flutter-plugins-dependencies"
  "mobile/android/local.properties"
  "mobile/ios/Flutter/Generated.xcconfig"
  "mobile/ios/Flutter/flutter_export_environment.sh"
)

for forbidden_path in "${forbidden_paths[@]}"; do
  if tr '\0' '\n' < "$FILE_LIST" | grep -Fxq "$forbidden_path"; then
    print -u2 "Lokale Datei würde veröffentlicht: $forbidden_path"
    exit 1
  fi
done

set +e
xargs -0 rg -n -I \
  '(/Users/|DEVELOPMENT_TEAM = [A-Z0-9]+;|-----BEGIN ([A-Z]+ )?PRIVATE KEY-----|github_pat_[A-Za-z0-9_]{20,}|gh[pousr]_[A-Za-z0-9_]{20,}|sk-(proj-)?[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{35}|xox[baprs]-[A-Za-z0-9-]{10,}|[A-Za-z0-9._%+-]+@(gmail|icloud|outlook|protonmail)\.[A-Za-z]{2,})' \
  < "$SCAN_FILE_LIST"
scan_status=$?
set -e

if (( scan_status == 0 )); then
  print -u2 "Persönliche Pfade oder Zugangsdaten in veröffentlichbaren Dateien gefunden."
  exit 1
fi
if (( scan_status != 1 )); then
  print -u2 "Quelldatenprüfung konnte nicht vollständig ausgeführt werden."
  exit "$scan_status"
fi

if ! rg -q 'namespace = "app\.codexoncall\.mobile"' \
  mobile/android/app/build.gradle.kts; then
  print -u2 "Die Android-Namespace ist nicht neutral."
  exit 1
fi

if ! rg -q 'PRODUCT_BUNDLE_IDENTIFIER = app\.codexoncall\.mobile' \
  mobile/ios/Runner.xcodeproj/project.pbxproj; then
  print -u2 "Die iOS-Bundle-ID ist nicht neutral."
  exit 1
fi

if ! rg -q 'app\.codexoncall\.agent' scripts/macos-agent.plist.template; then
  print -u2 "Die LaunchAgent-ID ist nicht neutral."
  exit 1
fi

author_email="$(git config --local user.email || true)"
if [[ "$author_email" != *@users.noreply.github.com ]]; then
  print -u2 "Git-Autor verwendet keine GitHub-Noreply-Adresse."
  exit 1
fi

print "Öffentliche Quelldatenprüfung bestanden."
