#!/usr/bin/env bash
# The only way to commit and push ai-kit; run it yourself when you decide, agents never do.
#   sync.sh "<message>"            rebuild rules, encrypt private parts, check for secrets, commit by parts, push
#   sync.sh --dry-run "<message>"  the same, but only shows what would be committed
# Nothing changed -> nothing is committed. An advisor session (AIKIT_NO_SYNC=1) never syncs.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

DRY=0
if [ "${1:-}" = --dry-run ]; then
  DRY=1
  shift
fi
MSG=${1:-sync}

if [ -n "${AIKIT_NO_SYNC:-}" ]; then exit 0; fi
if [ "$DRY" = 0 ] && in_agent_session && [ "${AIKIT_ALLOW_AGENT_GIT:-}" != 1 ]; then
  die "sync.sh запущен из сессии агента: коммит и пуш делает только пользователь"
fi
command -v age >/dev/null 2>&1 || die "нужен age: brew install age"
cd "$AIKIT"
[ -d .git ] || die "$AIKIT не git-репозиторий"

LOCK=$AIKIT/.git/aikit-sync.lock
if ! mkdir "$LOCK" 2>/dev/null; then
  if [ -n "$(find "$LOCK" -maxdepth 0 -mmin +60 2>/dev/null)" ]; then
    rm -rf "$LOCK"
    mkdir "$LOCK"
  else
    die "уже идёт другой sync ($LOCK)"
  fi
fi
trap 'rm -rf "$LOCK"' EXIT

if [ -f repos/registry.tsv ]; then "$AIKIT/bin/build-agents.sh"; fi

RECIPIENTS=secrets/recipients.txt
[ -s "$RECIPIENTS" ] || die "нет $RECIPIENTS: сначала bin/secrets.sh init"
mkdir -p "$AIKIT_STATE"

# $1 part, $2 marker that must exist (so an unrestored machine never overwrites a good archive), rest: paths.
encrypt_part() {
  local part=$1 marker=$2 out=secrets/$1.tar.enc state=$AIKIT_STATE/$1.sha256 hash p
  shift 2
  [ -e "$marker" ] || return 0
  local paths=()
  for p in "$@"; do
    if [ -e "$p" ]; then paths+=("$p"); fi
  done
  hash=$(content_hash "${paths[@]}")
  if [ -f "$out" ] && [ "$(cat "$state" 2>/dev/null)" = "$hash" ]; then return 0; fi
  archive_excludes
  tar -czf - "${EXCLUDES[@]}" "${paths[@]}" | age -R "$RECIPIENTS" -o "$out.tmp"
  mv "$out.tmp" "$out"
  echo "$hash" >"$state"
  echo "  зашифровано: $out"
}

encrypt_part company company/AGENTS.md company/AGENTS.md company/links.tsv company/skills company/knowledge repos/registry.tsv
encrypt_part user user/agents user/agents
# Notes and the tools/ folder are separate archives: notes change often, tools rarely.
for d in memory/*/; do
  [ -d "$d" ] || continue
  SKIP="${d}tools" encrypt_part "memory-$(basename "$d")" "${d}MEMORY.md" "${d%/}"
  encrypt_part "memory-$(basename "$d")-tools" "${d}tools" "${d}tools"
done
for d in repos/*/; do
  [ -d "$d" ] && encrypt_part "repo-$(basename "$d")" "${d%/}" "${d%/}"
done

# Open files only: everything else is inside the archives.
HITS=$(git ls-files --cached --others --exclude-standard | grep -v '\.enc$' | while IFS= read -r f; do
  if [ -f "$f" ]; then scan_secrets "$f"; fi
done)
if [ -n "$HITS" ]; then
  echo "Похоже на секреты (показаны только файл:строка):" >&2
  echo "$HITS" | sed 's/^/  /' >&2
  die "sync остановлен, ничего не закоммичено"
fi

COMMITTED=0
DONE_SPECS=()
commit_part() {
  local label=$1 specs=() p
  shift
  for p in "$@"; do
    case "$p" in
      :*) specs+=("$p") ;;
      *)
        if [ -e "$p" ] || [ -n "$(git ls-files -- "$p")" ]; then
          specs+=("$p")
          DONE_SPECS+=("$p")
        fi
        ;;
    esac
  done
  [ ${#specs[@]} -gt 0 ] || return 0
  git add -A -- "${specs[@]}"
  if git diff --cached --quiet -- "${specs[@]}"; then return 0; fi
  if [ "$DRY" = 1 ]; then
    echo "  [$label] будет закоммичено:"
    git diff --cached --name-status -- "${specs[@]}" | sed 's/^/    /'
    if git rev-parse -q --verify HEAD >/dev/null; then
      git reset -q -- "${specs[@]}"
    else
      git rm -r -q --cached --ignore-unmatch -- "${specs[@]}"
    fi
  else
    git commit -q -m "$MSG [$label]" -- "${specs[@]}"
    echo "  [$label] закоммичено"
    COMMITTED=1
  fi
}

commit_part core .gitignore README.md core bin user/.gitkeep user/programs.txt user/skills company/advisors company/agents \
  secrets/.gitkeep secrets/recipients.txt secrets/identity.enc
commit_part company secrets/company.tar.enc secrets/user.tar.enc
for f in secrets/memory-*.tar.enc; do
  [ -e "$f" ] && commit_part "$(basename "$f" .tar.enc)" "$f"
done
for f in secrets/repo-*.tar.enc; do
  [ -e "$f" ] && commit_part "$(basename "$f" .tar.enc)" "$f"
done
OTHER=(.)
for p in ${DONE_SPECS[@]+"${DONE_SPECS[@]}"}; do OTHER+=(":(exclude)$p"); done
commit_part other "${OTHER[@]}"

if [ "$DRY" = 1 ]; then
  echo "Проверка без коммита закончена."
elif git remote get-url origin >/dev/null 2>&1; then
  if ! git rev-parse --abbrev-ref '@{u}' >/dev/null 2>&1 || [ -n "$(git rev-list '@{u}..HEAD')" ]; then
    git push -q -u origin HEAD
    echo "Отправлено."
  elif [ "$COMMITTED" = 0 ]; then
    echo "Изменений нет."
  fi
fi
