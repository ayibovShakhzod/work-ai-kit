#!/usr/bin/env bash
# Hourly ai-kit sync that does not depend on any agent.
#   autosync.sh install    macOS: LaunchAgent, Linux: systemd user timer; both run "autosync.sh run" every hour
#   autosync.sh uninstall  stop and remove (the scheduler file goes to the backup)
#   autosync.sh status     is it installed, last log lines
#   autosync.sh run        one sync with a log entry; an error shows a notification
# Install it yourself in your own terminal: from then on it commits and pushes ai-kit for you.
# AIKIT_AUTOSYNC_DRY=<dir> makes install only write the scheduler files into <dir> (for checks).
set -euo pipefail
. "$(dirname "$0")/lib.sh"

LABEL=local.ai-kit.sync
UNIT=ai-kit-sync
INTERVAL=3600
LOG=$AIKIT_STATE/autosync.log
OS=${AIKIT_AUTOSYNC_OS:-$(uname -s)}
DRY=${AIKIT_AUTOSYNC_DRY:-}

notify() {
  local msg=${1//\"/\'}
  case "$OS" in
    Darwin) osascript -e "display notification \"$msg\" with title \"ai-kit sync\"" >/dev/null 2>&1 || true ;;
    *) if command -v notify-send >/dev/null 2>&1; then notify-send "ai-kit sync" "$msg" || true; fi ;;
  esac
}

xml_escape() {
  printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'
}

plist_body() {
  cat <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$(xml_escape "$AIKIT/bin/autosync.sh")</string>
    <string>run</string>
  </array>
  <key>StartInterval</key><integer>$INTERVAL</integer>
  <key>RunAtLoad</key><false/>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>$(xml_escape "$PATH")</string>
    <key>LANG</key><string>$(xml_escape "${LANG:-en_US.UTF-8}")</string>
    <key>AIKIT</key><string>$(xml_escape "$AIKIT")</string>
  </dict>
  <key>StandardOutPath</key><string>$(xml_escape "$AIKIT_STATE/autosync.scheduler.log")</string>
  <key>StandardErrorPath</key><string>$(xml_escape "$AIKIT_STATE/autosync.scheduler.log")</string>
</dict>
</plist>
EOF
}

service_body() {
  cat <<EOF
[Unit]
Description=ai-kit sync

[Service]
Type=oneshot
Environment="PATH=$PATH"
Environment="LANG=${LANG:-en_US.UTF-8}"
Environment="AIKIT=$AIKIT"
ExecStart=/bin/bash "$AIKIT/bin/autosync.sh" run
EOF
}

timer_body() {
  cat <<EOF
[Unit]
Description=ai-kit sync every hour

[Timer]
OnBootSec=10min
OnUnitActiveSec=1h
Persistent=true

[Install]
WantedBy=timers.target
EOF
}

case "$OS" in
  Darwin) TARGETS=("$HOME/Library/LaunchAgents/$LABEL.plist") ;;
  Linux) TARGETS=("${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/$UNIT.service" "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/$UNIT.timer") ;;
  *) TARGETS=() ;;
esac

case "${1:-}" in
  install)
    [ ${#TARGETS[@]} -gt 0 ] || die "поддерживаются macOS и Linux; в Windows заведите задачу в Планировщике вручную"
    if [ -n "$DRY" ]; then
      mkdir -p "$DRY"
      case "$OS" in
        Darwin) plist_body >"$DRY/$LABEL.plist" ;;
        Linux) service_body >"$DRY/$UNIT.service"; timer_body >"$DRY/$UNIT.timer" ;;
      esac
      echo "Проверочный режим: файлы планировщика записаны в $DRY, ничего не включено"
      exit 0
    fi
    if in_agent_session; then die "автосинк включает пользователь в своём терминале, не агент"; fi
    [ -s "$AIKIT/secrets/recipients.txt" ] || die "сначала bin/secrets.sh init"
    mkdir -p "$AIKIT_STATE"
    case "$OS" in
      Darwin)
        mkdir -p "$(dirname "${TARGETS[0]}")"
        plist_body >"${TARGETS[0]}"
        plutil -lint "${TARGETS[0]}" >/dev/null
        launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
        launchctl bootstrap "gui/$(id -u)" "${TARGETS[0]}"
        ;;
      Linux)
        mkdir -p "$(dirname "${TARGETS[0]}")"
        service_body >"${TARGETS[0]}"
        timer_body >"${TARGETS[1]}"
        systemctl --user daemon-reload
        systemctl --user enable --now "$UNIT.timer"
        ;;
    esac
    echo "Автосинк включён: раз в час, лог $LOG"
    ;;
  uninstall)
    case "$OS" in
      Darwin) launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true ;;
      Linux) systemctl --user disable --now "$UNIT.timer" 2>/dev/null || true ;;
    esac
    for f in ${TARGETS[@]+"${TARGETS[@]}"}; do
      if [ -f "$f" ]; then
        backup "$f"
        rm -f "$f"
      fi
    done
    if [ "$OS" = Linux ]; then systemctl --user daemon-reload 2>/dev/null || true; fi
    echo "Автосинк выключен"
    ;;
  status)
    case "$OS" in
      Darwin)
        if launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1; then echo "Автосинк: включён (launchd $LABEL)"; else echo "Автосинк: не включён"; fi
        ;;
      Linux)
        if systemctl --user is-active --quiet "$UNIT.timer" 2>/dev/null; then echo "Автосинк: включён ($UNIT.timer)"; else echo "Автосинк: не включён"; fi
        ;;
      *) echo "Автосинк: эта ОС не поддерживается скриптом" ;;
    esac
    if [ -f "$LOG" ]; then
      echo "Последние записи $LOG:"
      tail -n 6 "$LOG" | sed 's/^/  /'
    fi
    ;;
  run)
    mkdir -p "$AIKIT_STATE"
    rc=0
    {
      echo "== $(date '+%Y-%m-%d %H:%M:%S')"
      "$AIKIT/bin/sync.sh" "autosync $(date '+%Y-%m-%d %H:%M')" || rc=$?
      echo "exit $rc"
    } >>"$LOG" 2>&1
    if [ "$(wc -l <"$LOG")" -gt 4000 ]; then
      tail -n 2000 "$LOG" >"$LOG.tmp" && mv "$LOG.tmp" "$LOG"
    fi
    if [ "$rc" -ne 0 ]; then notify "Ошибка синхронизации (код $rc), подробности в $LOG"; fi
    exit "$rc"
    ;;
  *)
    sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'
    exit 1
    ;;
esac
