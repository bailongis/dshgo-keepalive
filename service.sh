#!/system/bin/sh
# Don't let the public storage mount gate initialization.
MOD=/data/adb/modules/dsh_keepalive
D=/data/adb/dsh_keepalive
umask 077
export PATH=/system/bin:/system/xbin:/data/adb/ksu/bin:$PATH
mkdir -p "$D" || exit 1
. "$MOD/lib/storage.sh" || exit 1
while [ "$(getprop sys.boot_completed)" != 1 ] ||
      ! user_unlocked; do
  [ -d "$MOD" ] && [ ! -f "$MOD/remove" ] && [ ! -f "$MOD/disable" ] || exit 0
  sleep 15
done
[ ! -f "$MOD/remove" ] && [ ! -f "$MOD/disable" ] || exit 0
/system/bin/sh "$MOD/control.sh" boot
