#!/usr/bin/env bash
# Git hooks that stop commits and pushes made from an AI agent session.
#   git-agent-guard.sh install <repo>    pre-commit and pre-push into the repo (a foreign hook is kept)
#   git-agent-guard.sh uninstall <repo>  remove ours (a copy goes to the backup)
#   git-agent-guard.sh status <repo>
# Bypass for one command: AIKIT_ALLOW_AGENT_GIT=1. Your own terminal and IDE are not affected.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

MARK="# ai-kit-agent-guard"
HOOKS="pre-commit pre-push"

hook_body() {
  cat <<EOF
#!/bin/sh
$MARK
[ "\${AIKIT_ALLOW_AGENT_GIT:-}" = 1 ] && exit 0
if [ -n "\${AI_AGENT:-}" ] || [ -n "\${CLAUDECODE:-}" ] || env | grep -q '^CODEX_SANDBOX'; then
  echo "git $1 is blocked: this shell belongs to an AI agent session. Run it in your own terminal or set AIKIT_ALLOW_AGENT_GIT=1." >&2
  exit 1
fi
exit 0
EOF
}

CMD=${1:-}
[ -n "$CMD" ] && [ -n "${2:-}" ] || die "использование: git-agent-guard.sh install|uninstall|status <repo>"
REPO=$(git -C "$(expand_path "$2")" rev-parse --show-toplevel 2>/dev/null) || die "не git-репозиторий: $2"
HOOKS_PATH=$(git -C "$REPO" config --get core.hooksPath || true)
if [ -n "$HOOKS_PATH" ]; then
  echo "  у репозитория свой core.hooksPath ($HOOKS_PATH): хуки не ставлю"
  exit 0
fi
DIR=$(git -C "$REPO" rev-parse --path-format=absolute --git-path hooks)

case "$CMD" in
  install)
    mkdir -p "$DIR"
    for h in $HOOKS; do
      f=$DIR/$h
      if [ -f "$f" ] && ! grep -qxF "$MARK" "$f"; then
        echo "  $h: чужой хук, не трогаю"
        continue
      fi
      body=$(hook_body "$h")
      if [ -f "$f" ] && [ "$(cat "$f")" = "$body" ]; then continue; fi
      printf '%s\n' "$body" >"$f"
      chmod +x "$f"
      echo "  $h: предохранитель поставлен"
    done
    ;;
  uninstall)
    for h in $HOOKS; do
      f=$DIR/$h
      if [ -f "$f" ] && grep -qxF "$MARK" "$f"; then
        backup "$f"
        rm -f "$f"
        echo "  $h: снят"
      fi
    done
    ;;
  status)
    for h in $HOOKS; do
      f=$DIR/$h
      if [ -f "$f" ] && grep -qxF "$MARK" "$f"; then
        echo "  $h: наш"
      elif [ -f "$f" ]; then
        echo "  $h: чужой"
      else
        echo "  $h: нет"
      fi
    done
    ;;
  *) die "неизвестная команда: $CMD" ;;
esac
