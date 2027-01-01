#!/bin/sh
# Fixture invoked through per-command symlinks. No Android privileges needed.
cd "$FAKE" || exit 2
tool=${0##*/}
pkg=io.github.ccch1mneyyy.dsh_app
get() { if [ -f "$1" ]; then cat "$1"; else echo "$2"; fi; }
put() {
  echo "$tool $*" >> writes
  [ ! -f fail ] || exit 1
  echo "$2" > "$1"
}
case "$tool:$1" in
  cmd:package)
    case "$2" in
      list) [ -e no_uid ] || echo "package:$pkg uid:10123" ;;
      resolve-activity) echo "$pkg/.MainActivity";;
    esac ;;
  cmd:appops)
    if [ "$2" = get ]; then echo "$6: $(get "$6" default); time=123"
    else put "$6" "$7"; fi ;;
  cmd:user) echo true ;;
  cmd:device_config) shift; device_config "$@" ;;
  pidof:*) if [ -e pid_error ]; then exit 127; fi
    if [ -e absent ] || [ -e no_pidof ]; then exit 1; fi; echo 12345 ;;
  ps:*) [ -e no_ps ] && exit 1
    echo 'UID PID NAME'; [ -e absent ] || echo "10123 12345 $pkg"; echo '10299 999 libproot.so'; cat extra 2>/dev/null ;;
  curl:*)
    [ ! -e curl_126 ] || exit 126
    [ ! -e curl_127 ] || exit 127
    if [ -e curl_ipv6_only ]; then
      case "$*" in *'[::1]'*) ;; *) exit 7 ;; esac
    fi
    get code 401 ;;
  settings:get) get monitor null ;;
  settings:put) put monitor "$4" ;;
  settings:delete) put monitor null ;;
  device_config:get) [ -e no_sys ] && exit 1; get limit 32 ;;
  device_config:put) put limit "$4" ;;
  device_config:delete) put limit null ;;
  dumpsys:deviceidle) case "$3" in
    +*) put doze 1;; -*) put doze 0;;
    *) if [ ! -e doze_empty ]; then
         echo 'system,android,1000'; if [ "$(get doze 0)" = 1 ]; then echo "user,$pkg,10123"; fi
       fi ;;
    esac ;;
  am:get-current-user) echo 0 ;;
  am:get-started-user-state) echo RUNNING_UNLOCKED ;;
  am:get-standby-bucket) [ -e no_sys ] && exit 1; get bucket 30 ;;
  am:set-standby-bucket) put bucket "$5" ;;
  am:force-stop) echo stop >> actions; touch absent ;;
  am:start) echo start >> actions; rm -f absent ;;
  getprop:sys.boot_completed) echo 1 ;;
  getprop:*) echo true ;;
  *) exit 1 ;;
esac
