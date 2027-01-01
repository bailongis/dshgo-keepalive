# All runtime files are private. Never source configuration or state.
clock() {
  read -r seconds _rest < /proc/uptime || return 1
  NOW=${seconds%%.*}
}
number() {
  case "$1" in ''|*[!0-9]*|0?*|???????????*) return 1 ;; esac
  [ "$1" -ge "$2" ] && [ "$1" -le "$3" ]
}
log() {
  if [ -f "$LOG" ] && [ "$(wc -c < "$LOG")" -ge 262144 ]; then
    mv -f "$LOG" "$LOG.1" || return 1
  fi
  printf '%s %s\n' "$(date '+%F %T')" "$*" >> "$LOG"
}
# flock releases the mutex even if the process crashes.
mutex() {
  exec 9>>"$D/mutex"
  if command -v flock >/dev/null 2>&1; then
    BB=
  else
    BB=$BUSYBOX
    [ -x "$BB" ] || { echo '缺少 flock，无法安全地写入状态' >&2; return 1; }
  fi
  tries=0
  until $BB flock -n 9 2>/dev/null; do
    tries=$((tries+1))
    [ "$tries" -lt 16 ] || { echo '模块忙或 flock 不可用，请稍后重试' >&2; return 1; }
    sleep 1
  done
}
release() { exec 9>&-; }
defaults() {
  STRATEGY=auto PHANTOM=0 DOZE=1 BATTERY=1 SWIPE=1 AUTOCHECK=1
  INTERVAL=300 SHOW_ADVANCED=1 APP_RELAUNCH=1 ENGINE_RESTART=0
  PORT=3080 GRACE=180 FAIL_THRESHOLD=2 RESTART_COOLDOWN=600
  MAX_RESTARTS=3 RESTART_WINDOW=1800 HTTP_CHECK=1
  PRESET=off
}
valid() {
  case "$1" in
    STRATEGY) case "$2" in auto|proot|tawcroot|direct) return 0;; esac ;;
    PHANTOM|DOZE|BATTERY|SWIPE|AUTOCHECK|SHOW_ADVANCED|APP_RELAUNCH|ENGINE_RESTART|HTTP_CHECK)
      case "$2" in 0|1) return 0;; esac ;;
    INTERVAL|GRACE) number "$2" 30 3600 && return 0 ;;
    PORT) number "$2" 1 65535 && return 0 ;;
    FAIL_THRESHOLD|MAX_RESTARTS) number "$2" 1 10 && return 0 ;;
    RESTART_COOLDOWN) number "$2" 60 86400 && return 0 ;;
    RESTART_WINDOW) number "$2" 300 86400 && return 0 ;;
  esac
  return 1
}
load_config() {
  defaults
  [ -f "$CONF" ] || return 0
  while IFS='=' read -r key value || [ -n "$key" ]; do
    if valid "$key" "$value"; then
      export "$key=$value"
    elif [ "$key" = PRESET ]; then
      case "$value" in [01][01][01][01][01]) PRESET=$value;; esac
    fi
  done < "$CONF"
}
save_config() {
  cat > "$CONF.new" <<EOF && mv -f "$CONF.new" "$CONF"
STRATEGY=$STRATEGY
PHANTOM=$PHANTOM
DOZE=$DOZE
BATTERY=$BATTERY
SWIPE=$SWIPE
AUTOCHECK=$AUTOCHECK
INTERVAL=$INTERVAL
SHOW_ADVANCED=$SHOW_ADVANCED
APP_RELAUNCH=$APP_RELAUNCH
ENGINE_RESTART=$ENGINE_RESTART
PORT=$PORT
GRACE=$GRACE
FAIL_THRESHOLD=$FAIL_THRESHOLD
RESTART_COOLDOWN=$RESTART_COOLDOWN
MAX_RESTARTS=$MAX_RESTARTS
RESTART_WINDOW=$RESTART_WINDOW
HTTP_CHECK=$HTTP_CHECK
PRESET=$PRESET
EOF
}
load_state() {
  BOOT=$(cat /proc/sys/kernel/random/boot_id) || return 1
  LAST_PID=0 START=0 FAILS=0 SEEN=0 HEART=0 NEXT=0 PAUSE=0
  LAST_TRY=0 HISTORY= LAST_SAMPLE=0 GOOD=0 REASON=idle TOTAL=0
  [ -f "$STATE" ] || return 0
  read -r saved_boot < "$STATE"
  [ "$saved_boot" = "$BOOT" ] || return 0
  while IFS='=' read -r key value; do
    case "$key" in
      LAST_PID|START|FAILS|SEEN|HEART|NEXT|PAUSE|LAST_TRY|LAST_SAMPLE|GOOD|TOTAL)
        number "$value" 0 2147483647 && export "$key=$value" ;;
      HISTORY) case "$value" in *[!0-9\ ]*) ;; *) HISTORY=$value;; esac ;;
      REASON) case "$value" in ''|*[!a-z_]*) ;; *) REASON=$value;; esac ;;
    esac
  done < "$STATE"
  return 0
}
save_state() {
  cat > "$STATE.new" <<EOF && mv -f "$STATE.new" "$STATE"
$BOOT
LAST_PID=$LAST_PID
START=$START
FAILS=$FAILS
SEEN=$SEEN
HEART=$HEART
NEXT=$NEXT
PAUSE=$PAUSE
LAST_TRY=$LAST_TRY
LAST_SAMPLE=$LAST_SAMPLE
GOOD=$GOOD
HISTORY=$HISTORY
REASON=$REASON
TOTAL=$TOTAL
EOF
}

user_unlocked() {
  [ "$(getprop sys.user.0.ce_available 2>/dev/null)" = true ] ||
    [ "$(am get-started-user-state 0 2>/dev/null)" = RUNNING_UNLOCKED ] ||
    [ "$(cmd user is-user-unlocked 0 2>/dev/null)" = true ]
}
