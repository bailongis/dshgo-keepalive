#!/system/bin/sh
# Some managers uninstall before Android system services become available.
MOD=${0%/*}
[ -f "$MOD/control.sh" ] || MOD=/data/adb/modules/dsh_keepalive
D=/data/adb/dsh_keepalive
[ -d "$D" ] || exit 0
if /system/bin/sh "$MOD/control.sh" uninstall; then
  rm -f "$D/config.conf" "$D/watch.state" "$D/migrated" "$D/keepalive.log" \
        "$D/keepalive.log.1" "$D/policy.error" "$D/mutex"
  rmdir "$D/original" "$D" 2>/dev/null || :
else
  echo "部分值未能恢复。保留 $D/original 供重新安装后手动还原" >&2
fi
