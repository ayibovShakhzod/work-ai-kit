#!/usr/bin/env bash
# Claude Code: lets it read and edit the memory that now lives in ~/ai-kit/memory.
# settings.json is copied to the backup before the first change. Idempotent.
set -euo pipefail
. "$(dirname "$0")/../lib.sh"

agent_installed claude || exit 0
SETTINGS=$HOME/.claude/settings.json
MEM=$AIKIT/memory
RULE="Edit(/$MEM/**)"
mkdir -p "$(dirname "$SETTINGS")"
[ -f "$SETTINGS" ] || echo '{}' >"$SETTINGS"

TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT
jq --arg d "$MEM" --arg r "$RULE" '
  .permissions.additionalDirectories = ((.permissions.additionalDirectories // []) | if index($d) then . else . + [$d] end)
  | .permissions.allow = ((.permissions.allow // []) | if index($r) then . else . + [$r] end)' "$SETTINGS" >"$TMP"
if cmp -s <(jq -S . "$SETTINGS") <(jq -S . "$TMP"); then
  echo "  Claude Code: доступ к $MEM уже есть"
  exit 0
fi
backup "$SETTINGS"
cp "$TMP" "$SETTINGS"
echo "  Claude Code: разрешены чтение и правка $MEM"
