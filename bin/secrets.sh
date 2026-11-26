#!/usr/bin/env bash
# Encrypted parts of ai-kit and personal keys. One password protects the age identity.
#   secrets.sh init                   new key pair: public -> secrets/recipients.txt, private -> secrets/identity.enc (password)
#   secrets.sh encrypt <file>         a personal secret -> secrets/<name>.enc (the source file stays)
#   secrets.sh decrypt <name> <out>   secrets/<name>.enc -> <out> (mode 600)
#   secrets.sh restore                unpack the company, user, memory and repo archives into ai-kit
# Decryption works only in your own terminal, never in an AI agent session.
# AIKIT_IDENTITY_FILE=<file> uses an already decrypted identity instead of asking for the password.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

command -v age >/dev/null 2>&1 || die "нужен age: brew install age (в Linux пакет age)"
cd "$AIKIT"
ID_ENC=secrets/identity.enc
RECIPIENTS=secrets/recipients.txt
WORK=""
trap 'if [ -n "$WORK" ]; then rm -rf "$WORK"; fi' EXIT

own_terminal_only() {
  if in_agent_session; then die "расшифровка только в вашем терминале, не в сессии агента"; fi
}

# Decrypted identity in a private temp folder, removed on exit; asks for the password once.
identity() {
  if [ -n "${AIKIT_IDENTITY_FILE:-}" ]; then
    echo "$AIKIT_IDENTITY_FILE"
    return 0
  fi
  [ -f "$ID_ENC" ] || die "нет $ID_ENC: сначала secrets.sh init"
  if [ -z "$WORK" ]; then
    WORK=$(mktemp -d)
    chmod 700 "$WORK"
  fi
  if [ ! -s "$WORK/identity" ]; then
    age -d -o "$WORK/identity" "$ID_ENC" || die "пароль не подошёл"
  fi
  echo "$WORK/identity"
}

case "${1:-}" in
  init)
    own_terminal_only
    [ ! -e "$ID_ENC" ] || die "$ID_ENC уже есть: ключ не перезаписываю"
    key=$(age-keygen 2>/dev/null)
    printf '%s\n' "$key" | sed -n 's/^# public key: //p' >"$RECIPIENTS"
    echo "Задайте пароль для закрытого ключа (без него архивы не расшифровать):"
    printf '%s\n' "$key" | age -p -o "$ID_ENC"
    unset key
    echo "Готово: $RECIPIENTS (открытый ключ), $ID_ENC (закрытый ключ под паролем)."
    ;;
  encrypt)
    f=${2:-}
    [ -f "$f" ] || die "использование: secrets.sh encrypt <файл>"
    [ -s "$RECIPIENTS" ] || die "нет $RECIPIENTS: сначала secrets.sh init"
    out=secrets/$(basename "$f").enc
    age -R "$RECIPIENTS" -o "$out" "$f"
    echo "Зашифровано: $out (исходный файл не удалён)"
    ;;
  decrypt)
    own_terminal_only
    name=${2:-}
    out=${3:-}
    [ -n "$name" ] && [ -n "$out" ] || die "использование: secrets.sh decrypt <имя> <куда>"
    id=$(identity)
    (umask 077 && age -d -i "$id" -o "$out" "secrets/${name%.enc}.enc")
    echo "Расшифровано: $out"
    ;;
  restore)
    own_terminal_only
    id=$(identity)
    if [ -z "$WORK" ]; then
      WORK=$(mktemp -d)
      chmod 700 "$WORK"
    fi
    # Decrypt to a private temp file: tar then detects compressed and older uncompressed archives alike.
    for archive in secrets/company.tar.enc secrets/user.tar.enc secrets/memory-*.tar.enc secrets/repo-*.tar.enc; do
      [ -f "$archive" ] || continue
      age -d -i "$id" -o "$WORK/part.tar" "$archive"
      tar -tf "$WORK/part.tar" | while IFS= read -r entry; do
        if [ -f "$entry" ]; then backup "$AIKIT/$entry" >/dev/null; fi
      done
      tar -xf "$WORK/part.tar"
      rm -f "$WORK/part.tar"
      echo "  восстановлено: $archive"
    done
    ;;
  *)
    sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'
    exit 1
    ;;
esac
