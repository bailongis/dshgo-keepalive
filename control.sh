#!/system/bin/sh
# DSH Go Keep Alive control helper. All actions are called by webroot/app.js as root.
export PATH=/system/bin:/system/xbin:$PATH

if [ "${0%/*}" = "$0" ]; then
  MODDIR=$(pwd)
else
  MODDIR=${0%/*}
fi
CONF="$MODDIR/config.conf"
STATE="$MODDIR/watchdog.state"
PKG=io.github.ccch1mneyyy.dsh_app
LOG=/sdcard/Download/DSH-Go/keepalive.log

mkdir -p /sdcard/Download/DSH-Go 2>/dev/null
touch "$LOG" 2>/dev/null
chmod 644 "$LOG" 2>/dev/null

log() { echo "$(date '+%F %T') $*" >> "$LOG" 2>/dev/null; }

defaults() {
  STRATEGY=auto
  PHANTOM=1
  DOZE=1
  BATTERY=1
  SWIPE=1
  AUTOCHECK=1
  INTERVAL=300
  SHOW_ADVANCED=1
  APP_RELAUNCH=1
  ENGINE_RESTART=0
  PORT=3080
  GRACE=180
  FAIL_THRESHOLD=2
}

dec2hex() {
  n="$1"; h=""
  while [ "$n" -gt 0 ] 2>/dev/null; do
    r=$((n % 16))
    case "$r" in
      10) c=A ;; 11) c=B ;; 12) c=C ;; 13) c=D ;; 14) c=E ;; 15) c=F ;; *) c=$r ;;
    esac
    h="$c$h"
    n=$((n / 16))
  done
  [ -z "$h" ] && h=0
  while [ ${#h} -lt 4 ]; do h="0$h"; done
  echo "$h"
}

load() {
  defaults
  [ -f "$CONF" ] && . "$CONF"
  case "$STRATEGY" in
    auto|proot|tawcroot|direct) ;;
    *) STRATEGY=auto ;;
  esac
  case "$INTERVAL" in ''|*[!0-9]*) INTERVAL=300 ;; esac
  [ "$INTERVAL" -lt 30 ] && INTERVAL=30
  [ "$INTERVAL" -gt 3600 ] && INTERVAL=3600
  case "$PORT" in ''|*[!0-9]*) PORT=3080 ;; esac
  [ "$PORT" -lt 1 ] && PORT=3080
  [ "$PORT" -gt 65535 ] && PORT=3080
  case "$GRACE" in ''|*[!0-9]*) GRACE=180 ;; esac
  [ "$GRACE" -lt 30 ] && GRACE=30
  [ "$GRACE" -gt 3600 ] && GRACE=3600
  case "$FAIL_THRESHOLD" in ''|*[!0-9]*) FAIL_THRESHOLD=2 ;; esac
  [ "$FAIL_THRESHOLD" -lt 1 ] && FAIL_THRESHOLD=1
  [ "$FAIL_THRESHOLD" -gt 10 ] && FAIL_THRESHOLD=10
  case "$APP_RELAUNCH" in 0|1) ;; *) APP_RELAUNCH=1 ;; esac
  case "$ENGINE_RESTART" in 0|1) ;; *) ENGINE_RESTART=0 ;; esac
  PORT_HEX=$(dec2hex "$PORT")
}

save_key() {
  k="$1"; v="$2"
  if [ -f "$CONF" ] && grep -q "^$k=" "$CONF"; then
    sed -i "s#^$k=.*#$k=$v#" "$CONF" 2>/dev/null
  else
    echo "$k=$v" >> "$CONF" 2>/dev/null
  fi
  chmod 644 "$CONF" 2>/dev/null
}

app_running() { pidof "$PKG" >/dev/null 2>&1; }

# Under tawcroot the loader may not appear in ps at all, while the engine is
# still serving the configured port. Check the listening socket first, then
# fall back to process names.
port_open() {
  for f in /proc/net/tcp /proc/net/tcp6; do
    [ -r "$f" ] || continue
    while read -r line; do
      case "$line" in
        *":$PORT_HEX "*" 0A "*) return 0 ;;
      esac
    done < "$f"
  done
  return 1
}
has_tawcroot() { ps -A -o NAME 2>/dev/null | grep -q "tawcroot"; }
has_proot() { ps -A -o NAME 2>/dev/null | grep -q "proot"; }
backend() {
  if has_tawcroot; then
    echo tawcroot
  elif has_proot; then
    echo proot
  elif port_open; then
    echo direct
  else
    echo none
  fi
}
engine_running() {
  # When /proc/net/tcp is readable, the listening port is the only reliable
  # signal: a surviving tawcroot/proot process does not mean the engine is up.
  if [ -r /proc/net/tcp ] || [ -r /proc/net/tcp6 ]; then
    port_open
    return $?
  fi
  case "$STRATEGY" in
    proot) has_proot ;;
    tawcroot) has_tawcroot ;;
    direct) return 1 ;;
    *) has_tawcroot || has_proot ;;
  esac
}

strategy_mismatch() {
  BE=$(backend)
  [ "$STRATEGY" != "auto" ] && [ "$BE" != "none" ] && [ "$BE" != "$STRATEGY" ]
}

launch_app() {
  monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
  if ! app_running; then
    ACT=$(cmd package resolve-activity --brief "$PKG" 2>/dev/null | tail -1)
    case "$ACT" in
      */*) am start -n "$ACT" >/dev/null 2>&1 ;;
    esac
  fi
}

apply_all() {
  load

  if [ "$PHANTOM" = "1" ]; then
    if ! settings put global settings_enable_monitor_phantom_procs false >/dev/null 2>&1; then
      log "warn: settings put phantom failed (possible Android 17 change)"
    fi
    if ! device_config put activity_manager max_phantom_processes 2147483647 >/dev/null 2>&1; then
      if ! cmd device_config put activity_manager max_phantom_processes 2147483647 >/dev/null 2>&1; then
        log "warn: device_config put max_phantom_processes failed"
      fi
    fi
  else
    settings put global settings_enable_monitor_phantom_procs true >/dev/null 2>&1
    device_config delete activity_manager max_phantom_processes >/dev/null 2>&1 \
      || cmd device_config delete activity_manager max_phantom_processes >/dev/null 2>&1
  fi

  if [ "$DOZE" = "1" ]; then
    dumpsys deviceidle whitelist +$PKG >/dev/null 2>&1
  else
    dumpsys deviceidle whitelist -$PKG >/dev/null 2>&1
  fi

  if [ "$BATTERY" = "1" ]; then
    cmd appops set "$PKG" RUN_ANY_IN_BACKGROUND allow >/dev/null 2>&1
    cmd appops set "$PKG" RUN_IN_BACKGROUND allow >/dev/null 2>&1
    am set-standby-bucket "$PKG" active >/dev/null 2>&1
  else
    cmd appops set "$PKG" RUN_ANY_IN_BACKGROUND default >/dev/null 2>&1
    cmd appops set "$PKG" RUN_IN_BACKGROUND default >/dev/null 2>&1
    am set-standby-bucket "$PKG" rare >/dev/null 2>&1
  fi

  if [ "$SWIPE" = "1" ]; then
    cmd appops set "$PKG" START_FOREGROUND allow >/dev/null 2>&1
    am set-inactive "$PKG" false >/dev/null 2>&1
  else
    cmd appops set "$PKG" START_FOREGROUND default >/dev/null 2>&1
    am set-inactive "$PKG" true >/dev/null 2>&1
  fi

  log "apply strategy=$STRATEGY backend=$(backend) phantom=$PHANTOM doze=$DOZE battery=$BATTERY swipe=$SWIPE autocheck=$AUTOCHECK interval=$INTERVAL app_relaunch=$APP_RELAUNCH engine_restart=$ENGINE_RESTART port=$PORT grace=$GRACE fail_threshold=$FAIL_THRESHOLD"
}

check_now() {
  load
  if ! app_running; then
    if [ "$APP_RELAUNCH" = "1" ]; then
      launch_app
      log "manual check: app missing, launched"
      sleep 3
    else
      log "manual check: app missing, app_relaunch disabled"
    fi
  fi
  if app_running && ! engine_running; then
    if strategy_mismatch; then
      log "manual check: strategy mismatch strategy=$STRATEGY backend=$(backend), skip restart"
    elif [ "$ENGINE_RESTART" != "1" ]; then
      log "manual check: engine missing, engine_restart disabled"
    else
      log "manual check: engine missing strategy=$STRATEGY backend=$(backend), force-stop + relaunch"
      am force-stop "$PKG" >/dev/null 2>&1
      sleep 2
      launch_app
      sleep 5
    fi
  fi
  echo "app=$(app_running && echo 1 || echo 0) engine=$(engine_running && echo 1 || echo 0) backend=$(backend) watchdog=$(watchdog_running && echo 1 || echo 0) strategy=$STRATEGY engine_restart=$ENGINE_RESTART"
}

watchdog_running() {
  [ -f "$MODDIR/watchdog.pid" ] || return 1
  WPID=$(cat "$MODDIR/watchdog.pid" 2>/dev/null)
  [ -n "$WPID" ] && kill -0 "$WPID" >/dev/null 2>&1
}

status_json() {
  load
  BE=$(backend)
  MATCH=1
  if [ "$STRATEGY" != "auto" ]; then
    [ "$BE" = "none" ] || [ "$BE" = "$STRATEGY" ] || MATCH=0
  fi
  PH_SET=$(settings get global settings_enable_monitor_phantom_procs 2>/dev/null | head -1)
  MAX_PH=$(device_config get activity_manager max_phantom_processes 2>/dev/null | head -1)
  [ -z "$MAX_PH" ] && MAX_PH=$(cmd device_config get activity_manager max_phantom_processes 2>/dev/null | head -1)
  BUCKET=$(am get-standby-bucket "$PKG" 2>/dev/null | tail -1)
  DOZE_LISTED=0
  dumpsys deviceidle whitelist 2>/dev/null | grep -q "$PKG" && DOZE_LISTED=1
  APP=0; app_running && APP=1
  ENG=0; engine_running && ENG=1
  WD=0; watchdog_running && WD=1
  FAIL_COUNT=0; APP_PID=""; APP_START=0
  if [ -f "$STATE" ]; then
    while IFS='=' read -r k v; do
      case "$k" in
        FAIL_COUNT) FAIL_COUNT="$v" ;;
        APP_PID) APP_PID="$v" ;;
        APP_START) APP_START="$v" ;;
      esac
    done < "$STATE"
  fi
  case "$FAIL_COUNT" in ''|*[!0-9]*) FAIL_COUNT=0 ;; esac
  case "$APP_START" in ''|*[!0-9]*) APP_START=0 ;; esac
  printf '{"strategy":"%s","backend":"%s","strategyMatch":%s,"phantom":%s,"doze":%s,"battery":%s,"swipe":%s,"autocheck":%s,"interval":%s,"showAdvanced":%s,"app":%s,"engine":%s,"watchdog":%s,"phantomSetting":"%s","maxPhantom":"%s","bucket":"%s","dozeListed":%s,"appRelaunch":%s,"engineRestart":%s,"port":%s,"grace":%s,"failThreshold":%s,"failCount":%s,"appPid":"%s","appStart":%s}' \
    "$STRATEGY" "$BE" "$MATCH" "$PHANTOM" "$DOZE" "$BATTERY" "$SWIPE" "$AUTOCHECK" "$INTERVAL" "$SHOW_ADVANCED" \
    "$APP" "$ENG" "$WD" "$PH_SET" "$MAX_PH" "$BUCKET" "$DOZE_LISTED" \
    "$APP_RELAUNCH" "$ENGINE_RESTART" "$PORT" "$GRACE" "$FAIL_THRESHOLD" "$FAIL_COUNT" "$APP_PID" "$APP_START"
}

watch_loop() {
  echo $$ > "$MODDIR/watchdog.pid"
  APP_START=$(date +%s)
  LAST_APP_PID=""
  FAIL_COUNT=0
  log "watchdog started pid=$$"
  while true; do
    load
    NOW=$(date +%s)
    if [ "$AUTOCHECK" = "1" ]; then
      CUR_PID=$(pidof "$PKG" 2>/dev/null)
      CUR_PID=${CUR_PID%% *}
      if [ -z "$CUR_PID" ]; then
        FAIL_COUNT=0
        if [ "$APP_RELAUNCH" = "1" ]; then
          launch_app
          APP_START=$NOW
          LAST_APP_PID=""
          log "watchdog relaunch app strategy=$STRATEGY"
        fi
      else
        if [ "$CUR_PID" != "$LAST_APP_PID" ]; then
          LAST_APP_PID="$CUR_PID"
          APP_START=$NOW
          FAIL_COUNT=0
          log "watchdog app pid=$CUR_PID, reset grace"
        fi
        if engine_running; then
          FAIL_COUNT=0
        elif [ $((NOW - APP_START)) -gt "$GRACE" ]; then
          if strategy_mismatch; then
            log "engine missing but strategy mismatch strategy=$STRATEGY backend=$(backend), skip restart"
          elif [ "$ENGINE_RESTART" = "1" ]; then
            FAIL_COUNT=$((FAIL_COUNT + 1))
            if [ "$FAIL_COUNT" -ge "$FAIL_THRESHOLD" ]; then
              log "engine missing strategy=$STRATEGY backend=$(backend) fail=$FAIL_COUNT/$FAIL_THRESHOLD, force-stop and relaunch"
              am force-stop "$PKG" >/dev/null 2>&1
              sleep 2
              launch_app
              APP_START=$(date +%s)
              LAST_APP_PID=""
              FAIL_COUNT=0
            else
              log "engine missing strategy=$STRATEGY backend=$(backend) fail=$FAIL_COUNT/$FAIL_THRESHOLD, waiting"
            fi
          fi
        fi
      fi
    fi
    {
      echo "FAIL_COUNT=$FAIL_COUNT"
      echo "APP_PID=$LAST_APP_PID"
      echo "APP_START=$APP_START"
    } > "$MODDIR/watchdog.state.tmp" 2>/dev/null && mv "$MODDIR/watchdog.state.tmp" "$MODDIR/watchdog.state" 2>/dev/null
    sleep "$INTERVAL"
  done
}

case "$1" in
  status)
    status_json
    ;;
  set)
    load
    key="$2"; val="$3"
    case "$key" in
      strategy) ckey=STRATEGY;;
      phantom) ckey=PHANTOM;;
      doze) ckey=DOZE;;
      battery) ckey=BATTERY;;
      swipe) ckey=SWIPE;;
      autocheck) ckey=AUTOCHECK;;
      interval) ckey=INTERVAL;;
      show_advanced) ckey=SHOW_ADVANCED;;
      app_relaunch) ckey=APP_RELAUNCH;;
      engine_restart) ckey=ENGINE_RESTART;;
      port) ckey=PORT;;
      grace) ckey=GRACE;;
      fail_threshold) ckey=FAIL_THRESHOLD;;
      *) echo "unknown key: $key" >&2; exit 2;;
    esac
    case "$key" in
      strategy)
        case "$val" in
          auto|proot|tawcroot|direct) ;;
          *) echo "invalid strategy: $val" >&2; exit 2 ;;
        esac
        save_key "$ckey" "$val"
        ;;
      phantom|doze|battery|swipe|autocheck|show_advanced|app_relaunch|engine_restart)
        [ "$val" = "1" ] && val=1 || val=0
        save_key "$ckey" "$val"
        ;;
      interval)
        case "$val" in ''|*[!0-9]*) val=300 ;; esac
        [ "$val" -lt 30 ] && val=30
        [ "$val" -gt 3600 ] && val=3600
        save_key "$ckey" "$val"
        ;;
      port)
        case "$val" in ''|*[!0-9]*) echo "invalid port: $val" >&2; exit 2 ;; esac
        if [ "$val" -lt 1 ] || [ "$val" -gt 65535 ]; then
          echo "invalid port: $val" >&2
          exit 2
        fi
        save_key "$ckey" "$val"
        ;;
      grace)
        case "$val" in ''|*[!0-9]*) val=180 ;; esac
        [ "$val" -lt 30 ] && val=30
        [ "$val" -gt 3600 ] && val=3600
        save_key "$ckey" "$val"
        ;;
      fail_threshold)
        case "$val" in ''|*[!0-9]*) val=2 ;; esac
        [ "$val" -lt 1 ] && val=1
        [ "$val" -gt 10 ] && val=10
        save_key "$ckey" "$val"
        ;;
      *)
        echo "unknown key: $key" >&2
        exit 2
        ;;
    esac
    [ "$key" != "show_advanced" ] && apply_all
    ;;
  apply)
    apply_all
    echo ok
    ;;
  check)
    check_now
    ;;
  launch)
    launch_app
    echo ok
    ;;
  log)
    tail -n 60 "$LOG" 2>/dev/null
    ;;
  watch)
    watch_loop
    ;;
  *)
    echo "usage: control.sh status|set <key> <value>|apply|check|launch|log|watch" >&2
    exit 2
    ;;
esac
