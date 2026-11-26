#!/usr/bin/env bash
# Connects a work repo, its clone or worktree to ai-kit:
#   - AGENTS.md into the root only when the registry parts list "agents" and git has none there;
#   - repo skills into the global skill folders of installed agents, never into the repo;
#   - everything added goes to .git/info/exclude;
#   - agent guard hooks for company repos.
# Usage: link-repo.sh <name from the registry> | <path to the repo>
set -euo pipefail
. "$(dirname "$0")/lib.sh"

[ $# -eq 1 ] || die "использование: link-repo.sh <имя из реестра> | <путь к репозиторию>"
ARG=$1

# owner/repo of origin; the URL itself is never printed (it may hold a token).
origin_slug() {
  git -C "$1" config --get remote.origin.url 2>/dev/null |
    sed -nE 's#^.*[:/]([^/:@]+/[^/:@]+)$#\1#p' | sed 's/\.git$//' | tr '[:upper:]' '[:lower:]'
}

NAME="" LAYER="" ROOT="" PARTS=""
if [ -d "$(expand_path "$ARG")" ]; then
  ROOT=$(git -C "$(expand_path "$ARG")" rev-parse --show-toplevel 2>/dev/null) || die "не git-репозиторий: $ARG"
  REAL=$(cd "$ROOT" && pwd -P)
  SLUG=$(origin_slug "$ROOT")
  while IFS=$'\t' read -r name path origin layer parts memory <&3; do
    reg=$(cd "$(expand_path "$path")" 2>/dev/null && pwd -P || true)
    origin_lc=$(printf '%s' "$origin" | tr '[:upper:]' '[:lower:]')
    if [ "$reg" = "$REAL" ] || { [ -n "$SLUG" ] && [ "$origin_lc" = "$SLUG" ]; }; then
      NAME=$name LAYER=$layer PARTS=$parts
      break
    fi
  done 3< <(registry_rows)
else
  while IFS=$'\t' read -r name path origin layer parts memory <&3; do
    if [ "$name" = "$ARG" ]; then
      NAME=$name LAYER=$layer PARTS=$parts
      ROOT=$(git -C "$(expand_path "$path")" rev-parse --show-toplevel 2>/dev/null) || die "нет репозитория $name в $path"
      break
    fi
  done 3< <(registry_rows)
fi
[ -n "$NAME" ] || die "репозитория нет в repos/registry.tsv: $ARG"
echo "Репозиторий $NAME ($LAYER): $ROOT"

SRC=$AIKIT/repos/$NAME/AGENTS.md
if ! printf ',%s,' "$PARTS" | grep -q ',agents,'; then
  echo "  AGENTS.md не кладу: в реестре нет части agents (правила даёт маршрутизатор)"
elif git -C "$ROOT" ls-files --error-unmatch AGENTS.md >/dev/null 2>&1; then
  echo "  AGENTS.md есть в git: не трогаю, правила найдёт глобальный маршрутизатор"
elif [ -f "$SRC" ]; then
  link_path "$SRC" "$ROOT/AGENTS.md"
  exclude_add "$ROOT" "/AGENTS.md"
else
  echo "  нет $SRC: сначала bin/build-agents.sh"
fi

for skill in "$AIKIT/repos/$NAME/skills"/*/; do
  [ -d "$skill" ] || continue
  while IFS= read -r dir; do
    link_path "${skill%/}" "$dir/$NAME-$(basename "$skill")"
  done < <(agent_skill_dirs)
done

if [ "$LAYER" = company ]; then
  "$AIKIT/bin/git-agent-guard.sh" install "$ROOT"
fi
