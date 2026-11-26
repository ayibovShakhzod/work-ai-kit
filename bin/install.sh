#!/usr/bin/env bash
# New machine, or a re-run (idempotent): private parts, rules, agent settings, links, repos, autosync.
# Whatever a link replaces is copied to ~/ai-kit-backup-<date>/ first.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

[ -d "$AIKIT/.git" ] || die "нет $AIKIT: сначала git clone <ваш репозиторий ai-kit> ~/ai-kit"

echo "1. Закрытые части: компания, память, репозитории"
if [ -f "$AIKIT/company/AGENTS.md" ]; then
  echo "  уже на месте"
elif ls "$AIKIT"/secrets/*.tar.enc >/dev/null 2>&1; then
  "$AIKIT/bin/secrets.sh" restore
else
  echo "  архивов нет, пропускаю"
fi

echo "2. Сборка правил"
if [ -f "$AIKIT/repos/registry.tsv" ]; then
  "$AIKIT/bin/build-agents.sh"
else
  echo "  нет реестра, пропускаю"
fi

echo "3. Настройка агентов"
found=0
for s in "$AIKIT"/bin/agents/*.sh; do
  if [ -x "$s" ]; then
    found=1
    "$s"
  fi
done
if [ "$found" = 0 ]; then echo "  скриптов агентов нет"; fi

echo "4. Ссылки из bin/links.tsv и company/links.tsv"
"$AIKIT/bin/links.sh"

echo "5. Репозитории из реестра"
while IFS=$'\t' read -r name path origin layer parts memory <&3; do
  if [ -d "$(expand_path "$path")" ]; then
    "$AIKIT/bin/link-repo.sh" "$name"
  else
    echo "  нет папки $path: склонируйте и запустите bin/link-repo.sh $name"
  fi
done 3< <(registry_rows)

echo "6. Автосинк"
if [ -x "$AIKIT/bin/autosync.sh" ]; then
  "$AIKIT/bin/autosync.sh" install || echo "  не включён: включите сами в своём терминале, bin/autosync.sh install"
else
  echo "  скрипта автосинка нет"
fi
