#!/usr/bin/env bash
# Independent advisor through an installed CLI, strictly read-only.
#   advisor.sh <role> --task "<brief>" | --task @<file> --repo <path> --out <report> [--cli copilot|codex] [--model M] [--diff [BASE]]
#   advisor.sh --list
# The role text comes from company/advisors/<role>.md or company/agents/<role>.md (frontmatter is cut off).
# --diff adds the branch diff against BASE (default master): the advisor cannot run git itself.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

role_file() {
  local d
  for d in advisors agents; do
    if [ -f "$AIKIT/company/$d/$1.md" ]; then
      echo "$AIKIT/company/$d/$1.md"
      return 0
    fi
  done
  return 1
}

strip_frontmatter() {
  awk 'NR == 1 && $0 == "---" { fm = 1; next } fm && $0 == "---" { fm = 0; next } !fm' "$1"
}

describe() {
  awk 'NR == 1 && $0 != "---" { exit } /^description:/ { sub(/^description:[[:space:]]*/, ""); print; exit }' "$1"
}

if [ "${1:-}" = --list ]; then
  for d in advisors agents; do
    for f in "$AIKIT/company/$d"/[!_]*.md; do
      if [ -f "$f" ]; then printf '%-18s %s\n' "$(basename "$f" .md)" "$(describe "$f")"; fi
    done
  done
  exit 0
fi

ROLE=${1:-}
[ -n "$ROLE" ] && [ "${ROLE#-}" = "$ROLE" ] || die "использование: advisor.sh <роль> --task ... --repo ... --out ... | --list"
shift
TASK="" REPO="" OUT="" CLI="" MODEL="" DIFF_BASE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --task) TASK=${2:-}; shift 2 ;;
    --repo) REPO=${2:-}; shift 2 ;;
    --out) OUT=${2:-}; shift 2 ;;
    --cli) CLI=${2:-}; shift 2 ;;
    --model) MODEL=${2:-}; shift 2 ;;
    --diff)
      if [ -n "${2:-}" ] && [ "${2#-}" = "$2" ]; then DIFF_BASE=$2; shift 2; else DIFF_BASE=master; shift; fi
      ;;
    *) die "неизвестный параметр: $1" ;;
  esac
done
case "$ROLE" in _*) die "нет роли '$ROLE' (список: advisor.sh --list)" ;; esac
ROLE_FILE=$(role_file "$ROLE") || die "нет роли '$ROLE' (список: advisor.sh --list)"
FORMAT_FILE=$AIKIT/company/advisors/_report-format.md
[ -n "$TASK" ] && [ -n "$REPO" ] && [ -n "$OUT" ] || die "нужны --task, --repo и --out"
case "$TASK" in
  @*)
    [ -f "${TASK#@}" ] || die "нет файла задачи: ${TASK#@}"
    TASK=$(cat "${TASK#@}")
    ;;
esac
REPO=$(git -C "$(expand_path "$REPO")" rev-parse --show-toplevel 2>/dev/null) || die "не git-репозиторий: $REPO"
case "$OUT" in /*) ;; *) OUT=$PWD/$OUT ;; esac
mkdir -p "$(dirname "$OUT")"
if [ -z "$CLI" ]; then
  if command -v copilot >/dev/null 2>&1; then CLI=copilot; elif command -v codex >/dev/null 2>&1; then CLI=codex; fi
fi
case "$CLI" in copilot | codex) ;; *) die "нужен --cli copilot|codex (установленного CLI нет)" ;; esac
command -v "$CLI" >/dev/null 2>&1 || die "$CLI не установлен"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
PROMPT_FILE=$TMP/prompt.md
{
  strip_frontmatter "$ROLE_FILE"
  if [ -f "$FORMAT_FILE" ]; then
    echo
    strip_frontmatter "$FORMAT_FILE"
  fi
  echo
  echo "Rules for this run: you are an independent advisor. Read only: do not create, change or delete anything,"
  echo "do not run commands, do not start subagents, do not use MCP servers. The answer is the full report"
  echo "in the format of your role. Answer in Russian."
  echo
  echo "Task:"
  printf '%s\n' "$TASK"
  if [ -n "$DIFF_BASE" ]; then
    base_sha=$(git -C "$REPO" merge-base "$DIFF_BASE" HEAD) || die "нет общего предка с $DIFF_BASE"
    echo
    echo "Diff of the current branch against $DIFF_BASE:"
    git -C "$REPO" diff --no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/ "$base_sha"
    git -C "$REPO" ls-files -z --others --exclude-standard -- '*.java' '*.sql' '*.jsp' '*.js' '*.yml' '*.yaml' '*.xml' '*.py' '*.graphql' |
      while IFS= read -r -d '' f; do
        git -C "$REPO" diff --no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/ --no-index /dev/null "$f" || true
      done
  fi
} >"$PROMPT_FILE"

HITS=$(scan_secrets "$PROMPT_FILE")
if [ -n "$HITS" ]; then
  echo "Стоп: в задании есть строки, похожие на секреты (номера строк промпта):" >&2
  echo "$HITS" | cut -d: -f2 | tr '\n' ' ' >&2
  echo >&2
  exit 1
fi

# Clean environment; AIKIT_NO_SYNC keeps the advisor session from triggering ai-kit sync.
CLEAN_ENV=(env -i)
for v in HOME PATH USER LOGNAME SHELL TMPDIR LANG LC_ALL LC_CTYPE TERM COPILOT_HOME CODEX_HOME \
  XDG_CONFIG_HOME XDG_CACHE_HOME XDG_STATE_HOME XDG_DATA_HOME XDG_RUNTIME_DIR DBUS_SESSION_BUS_ADDRESS \
  HTTPS_PROXY HTTP_PROXY NO_PROXY https_proxy http_proxy no_proxy NODE_EXTRA_CA_CERTS SSL_CERT_FILE; do
  if [ -n "${!v:-}" ]; then CLEAN_ENV+=("$v=${!v}"); fi
done
CLEAN_ENV+=(NO_COLOR=1 AIKIT_NO_SYNC=1)

LINES=$(wc -l <"$PROMPT_FILE" | tr -d ' ')
echo "Советник $ROLE через $CLI: промпт $LINES строк..."
rc=0
case "$CLI" in
  copilot)
    LIMIT=$(($(getconf ARG_MAX 2>/dev/null || echo 262144) - 65536))
    if [ "$(uname -s)" = Linux ] && [ "$LIMIT" -gt 131000 ]; then LIMIT=131000; fi
    [ "$(wc -c <"$PROMPT_FILE")" -le "$LIMIT" ] || die "промпт больше, чем ОС передаёт в одном аргументе ($LIMIT байт)"
    MCP_OFF=()
    if command -v python3 >/dev/null 2>&1; then
      while IFS= read -r name; do
        if [ -n "$name" ]; then MCP_OFF+=(--disable-mcp-server "$name"); fi
      done < <(cd "$REPO" && "${CLEAN_ENV[@]}" copilot mcp list --json 2>/dev/null |
        python3 -I -c 'import json, sys
print("\n".join(json.load(sys.stdin).get("mcpServers", {})))' 2>/dev/null || true)
    fi
    (cd "$REPO" && "${CLEAN_ENV[@]}" copilot -p "$(cat "$PROMPT_FILE")" -s --model "${MODEL:-auto}" \
      --no-custom-instructions \
      --available-tools=view --available-tools=grep --available-tools=glob \
      --disable-builtin-mcps ${MCP_OFF[@]+"${MCP_OFF[@]}"} \
      --deny-tool='shell' --deny-tool='write' \
      --disallow-temp-dir </dev/null >"$OUT" 2>"$OUT.stderr.log") || rc=$?
    ;;
  codex)
    MODEL_ARGS=()
    if [ -n "$MODEL" ]; then MODEL_ARGS=(--model "$MODEL"); fi
    "${CLEAN_ENV[@]}" codex exec -s read-only -C "$REPO" -o "$OUT" ${MODEL_ARGS[@]+"${MODEL_ARGS[@]}"} - \
      <"$PROMPT_FILE" >"$OUT.stderr.log" 2>&1 || rc=$?
    ;;
esac
if [ "$rc" -ne 0 ]; then
  echo "$CLI завершился с ошибкой (код $rc), см. $OUT.stderr.log" >&2
  exit "$rc"
fi
if [ ! -s "$OUT.stderr.log" ]; then rm -f "$OUT.stderr.log"; fi
[ -s "$OUT" ] || die "пустой ответ, см. $OUT.stderr.log"
echo "Отчёт: $OUT ($(wc -l <"$OUT" | tr -d ' ') строк)"
