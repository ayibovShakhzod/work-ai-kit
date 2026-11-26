#!/usr/bin/env bash
# Snapshots of agent settings without secrets, and the list of installed programs.
#   user/programs.txt  open in git
#   user/agents/       encrypted (part "user"): settings may name work folders
# Auth files, tokens and agent project lists are never copied.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

command -v jq >/dev/null 2>&1 || die "нужен jq"
OUT=$AIKIT/user/agents
mkdir -p "$OUT"

# Values of secret-like keys and bearer strings become <redacted>.
redact_json() {
  jq 'walk(
        if type == "object" then
          with_entries(if (.key | test("token|secret|password|passwd|authorization|api[_-]?key|cookie|credential"; "i"))
                          and (.value | type == "string")
                       then .value = "<redacted>" else . end)
        elif type == "string" and test("^bearer\\s"; "i") then "<redacted>"
        else . end)' "$1"
}

snap() {
  local src=$1 dest=$OUT/$2
  if [ ! -f "$src" ] || [ -L "$src" ]; then return 0; fi
  mkdir -p "$(dirname "$dest")"
  case "$src" in
    *.json) redact_json "$src" >"$dest" ;;
    *) cp "$src" "$dest" ;;
  esac
  echo "  снимок: $2"
}

case "$(uname -s)" in
  Darwin) VSCODE="$HOME/Library/Application Support/Code/User" ;;
  *) VSCODE="${XDG_CONFIG_HOME:-$HOME/.config}/Code/User" ;;
esac

snap "$HOME/.claude/settings.json" claude/settings.json
snap "$HOME/.claude/CLAUDE.md" claude/CLAUDE.md
for f in "$HOME"/.claude/hooks/*.py; do
  [ -f "$f" ] && snap "$f" "claude/hooks/$(basename "$f")"
done
if [ -d "$HOME/.claude/skills" ]; then
  for s in "$HOME"/.claude/skills/*; do
    if [ -L "$s" ]; then echo "$(basename "$s") -> $(readlink "$s")"; else basename "$s"; fi
  done >"$OUT/claude/skills.txt"
fi
snap "$HOME/.copilot/settings.json" copilot/settings.json
snap "$HOME/.copilot/mcp-config.json" copilot/mcp-config.json
snap "$VSCODE/mcp.json" vscode/mcp.json
snap "$HOME/.agents/.skill-lock.json" agents/skill-lock.json
if command -v code >/dev/null 2>&1; then
  mkdir -p "$OUT/vscode"
  code --list-extensions >"$OUT/vscode/extensions.txt" 2>/dev/null || true
fi

{
  echo "# $(date +%Y-%m-%d) $(uname -s) $(uname -m)"
  if command -v brew >/dev/null 2>&1; then
    echo "## brew formulae"
    brew list --formula -1 2>/dev/null
    echo "## brew casks"
    brew list --cask -1 2>/dev/null
  fi
  if command -v npm >/dev/null 2>&1; then
    echo "## npm -g"
    npm ls -g --depth=0 --json 2>/dev/null | jq -r '.dependencies // {} | keys[]'
  fi
  if [ -d /Applications ]; then
    echo "## /Applications"
    ls /Applications | sed 's/\.app$//'
  fi
} >"$AIKIT/user/programs.txt"
echo "  список программ: user/programs.txt"

HITS=$(scan_secrets "$AIKIT/user/programs.txt" $(find "$OUT" -type f))
if [ -n "$HITS" ]; then
  echo "Похоже на секреты в снимках (файл:строка), проверьте и уберите:" >&2
  echo "$HITS" | sed "s#$AIKIT/##; s/^/  /" >&2
  exit 1
fi
