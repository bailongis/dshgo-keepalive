#!/system/bin/sh
umask 077
export PATH=/system/bin:/system/xbin:/data/adb/ksu/bin:$PATH
MOD=/data/adb/modules/dsh_keepalive
D=/data/adb/dsh_keepalive
PKG=io.github.ccch1mneyyy.dsh_app
CONF=$D/config.conf
STATE=$D/watch.state
LOG=$D/keepalive.log
mkdir -p "$D/original" || exit 1
chmod 700 "$D" "$D/original" || exit 1
# A standalone Android sh does not always inherit the manager's applets.
BUSYBOX=
for candidate in /data/adb/ksu/bin/busybox /data/adb/magisk/busybox \
    /data/adb/ap/bin/busybox /system/bin/busybox /system/xbin/busybox; do
  if [ -x "$candidate" ]; then BUSYBOX=$candidate; break; fi
done
if ! command -v awk >/dev/null 2>&1; then
  [ -n "$BUSYBOX" ] || { echo '需要 awk 或管理器自带的 BusyBox' >&2; exit 1; }
  awk() { "$BUSYBOX" awk "$@"; }
fi
for lib in storage policy probe watch; do . "$MOD/lib/$lib.sh" || exit 1; done
die() { echo "$*" >&2; exit 1; }
status_json() {
  probe
  WD=0 STALE=0 AGE=0 UP=0 REMAIN=0 UNTIL=0
  if watcher; then
    WD=1
    if [ "$HEART" -gt 0 ] && [ "$NOW" -ge "$HEART" ]; then AGE=$((NOW-HEART)); fi
    if [ "$NEXT" -gt 0 ] && [ "$NOW" -gt "$((NEXT+60))" ]; then STALE=1; fi
  fi
  if [ "$PID" -gt 0 ] && [ "$PID" = "$LAST_PID" ]; then UP=$((NOW-START)); fi
  if [ "$NEXT" -gt "$NOW" ] && [ "$WD" = 1 ]; then UNTIL=$((NEXT-NOW)); fi
  if [ "$PAUSE" -gt "$NOW" ]; then REMAIN=$((PAUSE-NOW)); fi
  if [ "$PAUSE" = 2147483647 ]; then REMAIN=-1; fi
  LAST_REASON=$REASON
  decide preview
  real_monitor=$(get_value monitor 2>/dev/null) || real_monitor=unknown
  real_limit=$(get_value limit 2>/dev/null) || real_limit=unknown
  real_doze=$(get_value doze 2>/dev/null) || real_doze=unknown
  real_bucket=$(get_value bucket 2>/dev/null) || real_bucket=unknown
  locked=0 warning=0 migrate=0
  [ "$PRESET" = off ] || locked=1
  [ ! -s "$D/policy.error" ] || warning=1
  [ ! -f "$D/migrated" ] || migrate=1
  cat <<EOF
{"version":"1.6.3","appPid":$PID,"uptime":$UP,"health":"$HEALTH","backend":"$BACKEND","actualPort":$ACTUAL,"match":$MATCH,
"watchdog":$WD,"stale":$STALE,"age":$AGE,"next":$UNTIL,"paused":$REMAIN,"failures":$FAILS,"reason":"$REASON","last":"$LAST_REASON",
"count":$COUNT,"total":$TOTAL,"left":$LEFT,"locked":$locked,"warning":$warning,"migrated":$migrate,
"monitor":"$real_monitor","limit":"$real_limit","whitelist":"$real_doze","bucket":"$real_bucket",
"config":{"STRATEGY":"$STRATEGY","PHANTOM":$PHANTOM,"DOZE":$DOZE,"BATTERY":$BATTERY,"SWIPE":$SWIPE,"AUTOCHECK":$AUTOCHECK,
"INTERVAL":$INTERVAL,"SHOW_ADVANCED":$SHOW_ADVANCED,"APP_RELAUNCH":$APP_RELAUNCH,"ENGINE_RESTART":$ENGINE_RESTART,
"PORT":$PORT,"GRACE":$GRACE,"FAIL_THRESHOLD":$FAIL_THRESHOLD,"RESTART_COOLDOWN":$RESTART_COOLDOWN,"MAX_RESTARTS":$MAX_RESTARTS,
"RESTART_WINDOW":$RESTART_WINDOW,"HTTP_CHECK":$HTTP_CHECK}}
EOF
}
[ "$1" != watch ] || { watch_loop; exit $?; }
mutex || exit 1
load_config
load_state && clock || die '读取开机时间失败'
scope=none rc=0
case "$1" in
  status|check) status_json; exit $? ;;
  log) tail -n 80 "$LOG" 2>/dev/null; exit 0 ;;
  set)
    k=$(printf '%s' "$2" | tr '[:lower:]' '[:upper:]')
    valid "$k" "$3" || die '配置项或数值不合法'
    case "$k" in
      DOZE|BATTERY|SWIPE|AUTOCHECK|APP_RELAUNCH)
        [ "$PRESET" = off ] || die '请先撤销一键保护' ;;
    esac
    export "$k=$3"
    case "$k" in
      DOZE|BATTERY|SWIPE|PHANTOM) scope=$k ;;
      PORT|STRATEGY|HTTP_CHECK) reset_track 0 ;;
      ENGINE_RESTART|AUTOCHECK|GRACE|FAIL_THRESHOLD) FAILS=0 LAST_SAMPLE=0 ;;
    esac
    log "set $k=$3" ;;
  preset)
    if [ "$PRESET" = off ]; then
      PRESET="$DOZE$BATTERY$SWIPE$AUTOCHECK$APP_RELAUNCH"
      DOZE=1 BATTERY=1 SWIPE=1 AUTOCHECK=1 APP_RELAUNCH=1
    else
      DOZE=${PRESET%????}
      rest=${PRESET#?}; BATTERY=${rest%???}
      rest=${rest#?}; SWIPE=${rest%??}
      rest=${rest#?}; AUTOCHECK=${rest%?}
      APP_RELAUNCH=${rest#?}
      PRESET=off
    fi
    scope=preset ;;
  pause)
    case "$2" in
      900|3600) PAUSE=$((NOW+$2)) ;;
      boot) PAUSE=2147483647 ;;
      0) PAUSE=0 ;;
      *) die '暂停时长无效' ;;
    esac
    FAILS=0 LAST_SAMPLE=0
    log "pause=$2" ;;
  launch)
    owner_ready || die '请在主用户解锁后再启动'
    APP_UID=$(package_uid)
    number "$APP_UID" 10000 99999 || die '找不到 DSH Go'
    launch || die '未能启动 DSH Go'
    if [ "$PID" != "$LAST_PID" ]; then reset_track "$PID"; fi
    log "manual launch pid=$PID" ;;
  force)
    [ "$2" = confirm ] || die '须明确确认重启'
    probe
    [ "$PID" -gt 0 ] && [ "$HEALTH" != unknown ] || die '无法确认当前进程，请先检查'
    if ! recover force; then echo "重启未执行或未完成 ($REASON)" >&2; rc=1; fi ;;
  apply|boot) scope=all ;;
  restore|uninstall)
    PHANTOM=0 DOZE=0 BATTERY=0 SWIPE=0 AUTOCHECK=0
    APP_RELAUNCH=0 ENGINE_RESTART=0 PRESET=off PAUSE=0
    reset_track 0
    scope=all ;;
  *) die '用法: status | check | set KEY VALUE | preset | pause 0/900/3600/boot | apply | launch | force confirm | log | restore' ;;
esac
save_config && save_state || die '无法保存配置或状态'
if [ "$scope" != none ]; then policy "$scope" || rc=1; fi
if [ "$1" = uninstall ]; then
  if watcher; then kill -TERM "$WP" 2>/dev/null; fi
  rm -f "$D/watch.pid"
else
  if ! wake; then rc=1; fi
  release
  if [ "$AUTOCHECK" = 1 ]; then
    for try in 1 2 3 4; do watcher && break; sleep 1; done
    if ! watcher; then
      echo '巡检启动未确认，请查看日志' >&2
      rc=1
    fi
  fi
fi
if [ "$rc" = 0 ]; then echo ok; fi
exit "$rc"
