# Shared helpers for ai-kit scripts (sourced, not executed). Bash 3.2+, macOS and Linux.

AIKIT=${AIKIT:-$HOME/ai-kit}
AIKIT_STATE=${AIKIT_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/ai-kit}
BACKUP_DIR=${AIKIT_BACKUP_DIR:-$HOME/ai-kit-backup-$(date +%Y%m%d)}

die() {
  printf 'Ошибка: %s\n' "$*" >&2
  exit 1
}

# Agent sessions mark the environment of the shell commands they run.
in_agent_session() {
  [ -n "${AI_AGENT:-}" ] || [ -n "${CLAUDECODE:-}" ] || env | grep -q '^CODEX_SANDBOX'
}

agent_installed() {
  case "$1" in
    claude) [ -d "$HOME/.claude" ] || command -v claude >/dev/null 2>&1 ;;
    "" | any) return 0 ;;
    *) command -v "$1" >/dev/null 2>&1 ;;
  esac
}

# Global skill folders of installed agents. Copilot is left out on purpose:
# it sends what it reads to a third-party service.
agent_skill_dirs() {
  if agent_installed claude; then echo "$HOME/.claude/skills"; fi
  if agent_installed codex; then echo "$HOME/.codex/skills"; fi
}

expand_path() {
  case "$1" in
    "~") printf '%s\n' "$HOME" ;;
    "~/"*) printf '%s\n' "$HOME/${1#"~/"}" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

# Copy (never move) into the dated backup, keeping the path relative to HOME.
backup() {
  local src=$1 dest
  dest=$BACKUP_DIR/${src#"$HOME"/}
  if [ -e "$dest" ] || [ -L "$dest" ]; then return 0; fi
  mkdir -p "$(dirname "$dest")"
  cp -RP "$src" "$dest"
  echo "  копия: $src -> $dest"
}

# Make dest a symlink to src; whatever was at dest goes to the backup first.
link_path() {
  local src=$1 dest=$2
  [ -e "$src" ] || die "нет источника: $src"
  if [ -L "$dest" ] && [ "$(readlink "$dest")" = "$src" ]; then return 0; fi
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    backup "$dest"
    rm -rf "$dest"
  fi
  mkdir -p "$(dirname "$dest")"
  ln -s "$src" "$dest"
  echo "  ссылка: $dest -> $src"
}

# Add a line to the repo's .git/info/exclude once (worktrees share it with the main checkout).
exclude_add() {
  local file
  file=$(git -C "$1" rev-parse --path-format=absolute --git-path info/exclude)
  mkdir -p "$(dirname "$file")"
  if grep -qxF "$2" "$file" 2>/dev/null; then return 0; fi
  if [ -s "$file" ] && [ -n "$(tail -c 1 "$file")" ]; then echo >>"$file"; fi
  echo "$2" >>"$file"
}

# Registry rows without the header: name, path, origin, layer, parts, memory.
registry_rows() {
  [ -f "$AIKIT/repos/registry.tsv" ] || return 0
  tail -n +2 "$AIKIT/repos/registry.tsv" | grep -v '^[[:space:]]*$' || true
}

sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi
}

# Junk that never goes into archives; SKIP=<path> leaves out one more subtree.
archive_excludes() {
  EXCLUDES=(--exclude=.DS_Store --exclude='*.pyc' --exclude=__pycache__)
  if [ -n "${SKIP:-}" ]; then EXCLUDES+=("--exclude=$SKIP"); fi
}

# Fingerprint of files and folders (names and bytes), stable between runs. Honours SKIP.
content_hash() {
  local prune=(-name .DS_Store -o -name '*.pyc' -o -name __pycache__)
  if [ -n "${SKIP:-}" ]; then prune+=(-o -path "$SKIP"); fi
  find "$@" \( "${prune[@]}" \) -prune -o -type f -print 2>/dev/null | LC_ALL=C sort | while IFS= read -r f; do
    printf '%s\n' "$f"
    cat "$f"
  done | sha256
}

# Things that look like keys, tokens or passwords.
Q="[\"']"
KW='(password|passwd|pwd|secret|token|api[_-]?key)'
SECRET_RE="${KW}${Q}?[[:space:]]*[:=][[:space:]]*${Q}[^\"'[:space:]<][^\"'[:space:]]{2,}"
SECRET_RE+="|${KW}=[^[:space:]&\"'<>;,(){}\$=]{3,}"
SECRET_RE+="|BEGIN [A-Z ]*PRIVATE KEY|AGE-SECRET-KEY-1[0-9A-Z]{20,}"
SECRET_RE+="|key${Q}?[[:space:]]*[:=][[:space:]]*${Q}?[A-Za-z0-9+/]{32,}"
SECRET_RE+="|(ghp|gho|ghu|ghs|ghr|github_pat)_[A-Za-z0-9_]{20,}|sk-[A-Za-z0-9_-]{20,}|xox[abprs]-[A-Za-z0-9-]{10,}"
SECRET_RE+="|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{35}|bearer[[:space:]]+[A-Za-z0-9._~+/=:-]{20,}"

# Prints file:line of every suspicious line; the value itself is never shown.
scan_secrets() {
  grep -H -n -I -i -E -e "$SECRET_RE" -- "$@" 2>/dev/null | cut -d: -f1,2 || true
}
