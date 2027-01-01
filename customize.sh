#!/system/bin/sh
# Sourced by the manager. Do not stop a running module while staging an update.
(
  umask 077
  D=/data/adb/dsh_keepalive
  OLD=/data/adb/modules/dsh_keepalive
  mkdir -p "$D/original" && chmod 700 "$D" "$D/original" || exit 1
  if [ ! -e "$D/config.conf" ] && [ -f "$OLD/config.conf" ]; then
    cp "$OLD/config.conf" "$D/config.new" && chmod 600 "$D/config.new" &&
      mv "$D/config.new" "$D/config.conf" && touch "$D/migrated" || exit 1
  fi
) || abort "保存旧版配置失败"
set_perm_recursive "$MODPATH" 0 0 0755 0644
for script in service control uninstall; do set_perm "$MODPATH/$script.sh" 0 0 0755; done
ui_print "- DSH Go Keep Alive 1.6.3 · 请重启后使用"
ui_print "- 升级保留旧配置，历史系统值无法追溯"
