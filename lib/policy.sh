# Only manage readable values. One journal entry per Android setting.
dc() {
  device_config "$@" 2>/dev/null || cmd device_config "$@" 2>/dev/null
}
get_value() {
  case "$1" in
    monitor) v=$(settings get global settings_enable_monitor_phantom_procs) || return 1
      case "$v" in true|false|0|1|null) ;; *) return 1;; esac ;;
    limit) v=$(dc get activity_manager max_phantom_processes) || return 1
      [ "$v" = null ] || number "$v" 0 2147483647 || return 1 ;;
    doze)
      lines=$(dumpsys deviceidle whitelist) || return 1
      v=$(printf '%s\n' "$lines" | awk -F, -v p="$PKG" '
        NF { seen=1 }
        $1=="system" || $1=="system-excidle" || $1=="user" { ok=1 }
        $1=="user" && $2==p { found=1 }
        END { if (seen && !ok) exit 1; print found+0 }') || return 1 ;;
    bucket) v=$(am get-standby-bucket --user 0 "$PKG") || return 1
      case "$v" in 5|10|20|30|40|45|50) ;; *) return 1;; esac ;;
    RUN_IN_BACKGROUND|RUN_ANY_IN_BACKGROUND|START_FOREGROUND)
      lines=$(cmd appops get --user 0 "$PKG" "$1") || return 1
      v=$(printf '%s\n' "$lines" | awk -v op="$1:" '
        $1==op { sub(/;.*/, "", $2); print $2; got=1; exit }
        /^No operations/ { empty=1 }
        END { if (!got && empty) print "default" }')
      case "$v" in allow|ignore|deny|foreground|default) ;; *) return 1;; esac ;;
    *) return 1 ;;
  esac
  printf '%s\n' "$v"
}
put_value() {
  case "$1" in
    monitor)
      if [ "$2" = null ]; then settings delete global settings_enable_monitor_phantom_procs
      else settings put global settings_enable_monitor_phantom_procs "$2"; fi ;;
    limit)
      if [ "$2" = null ]; then dc delete activity_manager max_phantom_processes
      else dc put activity_manager max_phantom_processes "$2"; fi ;;
    doze)
      if [ "$2" = 1 ]; then dumpsys deviceidle whitelist "+$PKG"
      else dumpsys deviceidle whitelist "-$PKG"; fi ;;
    bucket) am set-standby-bucket --user 0 "$PKG" "$2" ;;
    RUN_IN_BACKGROUND|RUN_ANY_IN_BACKGROUND|START_FOREGROUND)
      cmd appops set --user 0 "$PKG" "$1" "$2" ;;
    *) return 1 ;;
  esac
}
issue() {
  ERRORS="$ERRORS $1($2)"
  log "policy $1 $2"
}
manage() {
  record="$D/original/$1"
  [ "$2" = 1 ] || [ -f "$record" ] || return 0
  current=$(get_value "$1" 2>/dev/null) || { issue "$1" read; return; }
  if [ -f "$record" ]; then
    read -r original applied < "$record" || { issue "$1" backup; return; }
    [ "$applied" = "$3" ] || { issue "$1" backup; return; }
    if [ "$current" != "$applied" ]; then
      # A later user/system change always wins over our recorded value.
      if [ "$2" = 0 ]; then
        log "restore $1 skipped: current=$current, expected=$applied"
        rm -f "$record" || issue "$1" cleanup
      else
        issue "$1" changed
      fi
      return
    fi
    [ "$2" = 0 ] || return 0
    target=$original
  else
    [ "$current" != "$3" ] || return 0
    target=$3
    printf '%s %s\n' "$current" "$3" > "$record.tmp" && mv -f "$record.tmp" "$record" ||
      { issue "$1" backup; return; }
  fi
  put_value "$1" "$target" >/dev/null 2>&1
  write_rc=$?
  after=$(get_value "$1" 2>/dev/null) || { issue "$1" verify; return; }
  if [ "$after" != "$target" ]; then
    if [ "$2" = 1 ] && [ "$after" = "$current" ]; then rm -f "$record"; fi
    issue "$1" "verify_rc_$write_rc"
    return
  fi
  log "policy $1 $current -> $target"
  if [ "$2" = 0 ]; then rm -f "$record" || issue "$1" cleanup; fi
}
policy() {
  ERRORS=
  case "$1" in
    all|PHANTOM)
      manage monitor "$PHANTOM" false
      manage limit "$PHANTOM" 2147483647 ;;
  esac
  case "$1" in all|preset|DOZE) manage doze "$DOZE" 1;; esac
  case "$1" in all|preset|BATTERY)
    manage RUN_ANY_IN_BACKGROUND "$BATTERY" allow
    manage RUN_IN_BACKGROUND "$BATTERY" allow
    manage bucket "$BATTERY" 10 ;;
  esac
  case "$1" in all|preset|SWIPE) manage START_FOREGROUND "$SWIPE" allow;; esac
  if [ -n "$ERRORS" ]; then
    printf '%s\n' "$ERRORS" > "$D/policy.error"
    echo "部分设置未生效或已被外部更改$ERRORS" >&2
    return 1
  fi
  if [ "$1" = all ]; then rm -f "$D/policy.error"; fi
  return 0
}
