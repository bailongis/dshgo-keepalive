package_uid() {
  cmd package list packages --user 0 -U "$PKG" 2>/dev/null |
    awk -v p="package:$PKG" '$1==p && $2 ~ /^uid:[0-9]+$/ {sub(/^uid:/,"",$2);print $2;exit}'
}
pid_uid() { awk '/^Uid:/ {print $2;exit}' "/proc/$1/status" 2>/dev/null; }
app_pid() {
  ids=$(pidof "$PKG" 2>/dev/null)
  prc=$?
  for id in $ids; do
    number "$id" 2 2147483647 || continue
    [ "$(pid_uid "$id")" = "$APP_UID" ] && { echo "$id"; return 0; }
  done
  # pidof 偶尔会被裁剪或受桌面环境限制；按 UID 再匹配一次进程名。
  psout=$(ps -A -o UID,PID,NAME 2>/dev/null)
  prs=$?
  id=$(printf '%s\n' "$psout" | awk -v u="$APP_UID" -v p="$PKG" '
    $1==u && $2 ~ /^[0-9]+$/ && $3==p {print $2; exit}')
  [ -n "$id" ] && { echo "$id"; return 0; }
  # 1: the lookup worked and found no process (absent); 0: a match exists;
  # other: lookup unavailable/restricted, so leave health unknown.
  if [ "$prc" = 1 ] && [ -z "$ids" ]; then return 2; fi
  if [ "$prc" != 0 ] && [ "$prs" = 0 ] && [ -n "$psout" ]; then return 2; fi
  return 1
}
# Restrict process hints to the owner UID. Never write process arguments to logs.
runtime_hint() {
  ps -A -o UID,PID,NAME 2>/dev/null | awk -v u="$APP_UID" '
    $1==u && $2 ~ /^[0-9]+$/ {
      if ($3 ~ /tawcroot/) taw=1
      else if ($3 ~ /proot/) pro=1
      if ($3 ~ /(dsh|node)/) print $2
    }
    END {print taw?"tawcroot":(pro?"proot":"unknown")}'
}
discover_port() {
  DETECTED_PORT= PORT_UNCERTAIN=0
  [ "$HINTS" != unknown ] || PORT_UNCERTAIN=1
  ports=
  for proc in $HINTS; do
    case "$proc" in *[!0-9]*|'') continue;; esac
    if [ ! -r "/proc/$proc/cmdline" ]; then PORT_UNCERTAIN=1; continue; fi
    found=$(tr '\000' '\n' < "/proc/$proc/cmdline" 2>/dev/null | awk '
      /(^|\/)dsh([.]m?js)?$/ { d=1 }
      /(^|\/)@deepseek-ai\/dsh\/.*bin[.]m?js$/ { d=1 }
      $0=="web" { w=1 }
      prev=="--port" && /^[0-9]+$/ { p=$0 }
      /^--port=[0-9]+$/ { p=substr($0,8) }
      { prev=$0 }
      END { if (d && w && p) print p }')
    if number "$found" 1 65535; then
      case " $ports " in *" $found "*) ;; *) ports="$ports $found" ;; esac
    fi
  done
  [ -n "$ports" ] || return 1
  for p in $ports; do
    if [ "$p" = "$PORT" ]; then DETECTED_PORT=$p; return 0; fi
  done
  set -- $ports
  [ "$#" -eq 1 ] || return 2
  DETECTED_PORT=$1
  return 0
}
socket_state() {
  # Parse local_address, TCP state and socket UID, never the remote column.
  [ -r /proc/net/tcp ] || { echo unknown; return; }
  hex=$(printf '%04X' "$1")
  set -- /proc/net/tcp
  if [ -e /proc/net/tcp6 ]; then
    [ -r /proc/net/tcp6 ] || { echo unknown; return; }
    set -- "$@" /proc/net/tcp6
  fi
  result=$(awk -v port="$hex" -v uid="$APP_UID" '
    FNR==1 && $2=="local_address" { headers++ }
    FNR>1 && (NF<8 || $2 !~ /^[[:xdigit:]]+:[[:xdigit:]]+$/ || $4 !~ /^[[:xdigit:]][[:xdigit:]]$/) { bad=1; next }
    $4=="0A" {
      split($2,a,":")
      if (a[2]!=port) next
      if ($8 !~ /^[0-9]+$/) bad=1
      else if ($8!=uid) other=1
      else if (a[1]=="0100007F" || a[1]=="00000000" || a[1]=="0000000000000000FFFF00000100007F") own4=1
      else if (a[1]=="00000000000000000000000001000000") own6=1
      else if (a[1]=="00000000000000000000000000000000") { own4=1; own6=1 }
      else bad=1
    }
    END {
      if (headers!=ARGC-1 || bad) print "unknown"
      else if (other) print "conflict"
      else if (own4 && own6) print "owned46"
      else if (own6) print "owned6"
      else if (own4) print "owned4"
      else print "missing"
    }' "$@" 2>/dev/null) || result=unknown
  echo "${result:-unknown}"
}
http_probe() {
  # Unauthenticated loopback request only. A 401/403 still proves HTTP liveness.
  port=$1
  case "$2" in
    owned6) set -- "http://[::1]:$port/" ;;
    owned4) set -- "http://127.0.0.1:$port/" ;;
    *) set -- "http://127.0.0.1:$port/" "http://[::1]:$port/" ;;
  esac
  for url in "$@"; do
    host=127.0.0.1
    [ "$url" = "http://[::1]:$port/" ] && host=::1
    if command -v curl >/dev/null 2>&1; then
      code=$(curl -q --noproxy '*' -s -I --max-time 3 -o /dev/null -w '%{http_code}' "$url")
      rc=$?
      case "$rc" in 126|127|2|3|4) return 2;; 0) ;; *) continue;; esac
    elif command -v nc >/dev/null 2>&1 && command -v timeout >/dev/null 2>&1; then
      header_host=$host
      [ "$host" = ::1 ] && header_host='[::1]'
      out=$(printf 'HEAD / HTTP/1.0\r\nHost: %s\r\nConnection: close\r\n\r\n' "$header_host" |
        timeout 4 nc "$host" "$port" 2>/dev/null)
      rc=$?
      case "$rc" in 125|126|127) return 2;; esac
      code=$(printf '%s\n' "$out" | awk '/^HTTP\// {print $2;exit}')
    elif [ -n "$BUSYBOX" ] && "$BUSYBOX" --list | grep -qx nc && "$BUSYBOX" --list | grep -qx timeout; then
      header_host=$host
      [ "$host" = ::1 ] && header_host='[::1]'
      out=$(printf 'HEAD / HTTP/1.0\r\nHost: %s\r\nConnection: close\r\n\r\n' "$header_host" |
        "$BUSYBOX" timeout 4 "$BUSYBOX" nc "$host" "$port" 2>/dev/null)
      rc=$?
      case "$rc" in 125|126|127) return 2;; esac
      code=$(printf '%s\n' "$out" | awk '/^HTTP\// {print $2;exit}')
    else
      return 2
    fi
    case "$code" in [1-4][0-9][0-9]) return 0;; esac
  done
  return 1
}
probe() {
  HEALTH=unknown PID=0 BACKEND=unknown ACTUAL=$PORT MATCH=1
  APP_UID=$(package_uid)
  number "$APP_UID" 10000 99999 || return 0
  PID=$(app_pid) || {
    rc=$?
    PID=0
    if [ "$rc" = 2 ]; then HEALTH=absent; fi
    return 0
  }
  HINTS=$(runtime_hint)
  BACKEND=$(printf '%s\n' "$HINTS" | tail -n 1)
  case "$BACKEND" in proot|tawcroot|direct|unknown) ;; *) BACKEND=unknown ;; esac
  PORT_UNCERTAIN=0
  discover_port
  drc=$?
  if [ "$drc" = 0 ]; then ACTUAL=$DETECTED_PORT
  elif [ "$drc" = 2 ]; then
    # Multiple same-UID engines and none uses the configured port: do not guess.
    HEALTH=unknown
    return 0
  fi
  HEALTH=$(socket_state "$ACTUAL")
  if [ "$PORT_UNCERTAIN" = 1 ] && [ "$HEALTH" = missing ]; then
    # Port discovery itself was incomplete; do not turn a missing fallback port
    # into an automatic force-stop decision.
    HEALTH=unknown
  fi
  case "$HEALTH" in
    owned4|owned6|owned46)
      [ "$BACKEND" != unknown ] || BACKEND=direct
      sock=$HEALTH
      HEALTH=listening
      if [ "$HTTP_CHECK" = 1 ]; then
        http_probe "$ACTUAL" "$sock"
        case "$?" in 0) HEALTH=online;; 1) HEALTH=unresponsive;; *) HEALTH=unverified;; esac
      fi ;;
  esac
  if [ "$STRATEGY" != auto ] && [ "$STRATEGY" != "$BACKEND" ]; then
    # A missing listener cannot itself identify a direct engine.
    if [ "$STRATEGY" != direct ] || [ "$BACKEND" != unknown ]; then MATCH=0; fi
  fi
  return 0
}
