#!/system/bin/sh
# SukiSU/KernelSU module: DSH Go Keep Alive (late_start service)
export PATH=/system/bin:/system/xbin:$PATH

PKG=io.github.ccch1mneyyy.dsh_app
MODDIR=/data/adb/modules/dsh_keepalive
CONF="$MODDIR/config.conf"
LOGDIR=/sdcard/Download/DSH-Go
LOG=$LOGDIR/keepalive.log

mkdir -p "$LOGDIR" 2>/dev/null
chmod 755 "$LOGDIR" 2>/dev/null
touch "$LOG" 2>/dev/null
chmod 644 "$LOG" 2>/dev/null

log() { echo "$(date '+%F %T') $*" >> "$LOG" 2>/dev/null; }

log "service.sh start"

# Default config for fresh installs; the WebUI rewrites this file.
if [ ! -f "$CONF" ]; then
  cat > "$CONF" <<'CONF_EOF'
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
CONF_EOF
  chmod 644 "$CONF" 2>/dev/null
fi

# Apply current toggles once at boot.
sh "$MODDIR/control.sh" apply >> "$LOG" 2>&1

# Kill every previous watchdog whose cmdline points at this module; the pid
# file can be stale after a crash or a manual service run.
OLD=$(cat "$MODDIR/watchdog.pid" 2>/dev/null)
if [ -n "$OLD" ] && [ -r "/proc/$OLD/cmdline" ] && tr '\0' ' ' < "/proc/$OLD/cmdline" | grep -q "dsh_keepalive"; then
  kill "$OLD" 2>/dev/null
fi
ps -A -o PID,ARGS 2>/dev/null | while read -r pid args; do
  case "$args" in
    *dsh_keepalive*)
      case "$args" in
        *service.sh*) ;;
        *) [ "$pid" != "$$" ] && kill "$pid" 2>/dev/null ;;
      esac ;;
  esac
done

# Detached watchdog (implemented in control.sh watch); reads config.conf every
# loop so WebUI changes take effect.
setsid /system/bin/sh "$MODDIR/control.sh" watch >/dev/null 2>&1 < /dev/null &

sleep 1
log "watchdog spawned pid=$(cat "$MODDIR/watchdog.pid" 2>/dev/null)"
