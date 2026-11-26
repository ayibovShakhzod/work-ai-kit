#!/usr/bin/env bash
# Applies bin/links.tsv and company/links.tsv: every target becomes a symlink into ai-kit.
# Whatever was at the target is copied to ~/ai-kit-backup-<date>/ first. Idempotent.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

apply() {
  local file=$1 src dest agent item
  [ -f "$file" ] || return 0
  while IFS=$'\t' read -r src dest agent <&3; do
    case "$src" in "" | "#"*) continue ;; esac
    if ! agent_installed "$agent"; then
      echo "  $agent не установлен: пропускаю $dest"
      continue
    fi
    dest=$(expand_path "$dest")
    case "$src" in
      */\*)
        for item in "$AIKIT/${src%/\*}"/*; do
          if [ -e "$item" ]; then link_path "$item" "$dest/$(basename "$item")"; fi
        done
        ;;
      *)
        if [ -e "$AIKIT/$src" ]; then link_path "$AIKIT/$src" "$dest"; else echo "  нет $src: пропускаю"; fi
        ;;
    esac
  done 3<"$file"
}

apply "$AIKIT/bin/links.tsv"
apply "$AIKIT/company/links.tsv"
