#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
PROJECT_ROOT="${SCRIPT_DIR:h}"

cd "$PROJECT_ROOT/mac_agent"
exec dart run bin/mac_agent.dart \
  --pair \
  --workspace "$PROJECT_ROOT"
