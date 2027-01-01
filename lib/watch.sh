# Decisions use elapsed time since boot. Only an explicitly confirmed restart
# may skip the grace period, prior health and consecutive sample requirements.
owner_ready() {
  [ "$(am get-current-user 2>/dev/null)" = 0 ] &&
    user_unlocked
}
launch() {
  act=$(cmd package resolve-activity --brief --user 0 -a android.intent.action.MAIN \
    -c android.intent.category.LAUNCHER -p "$PKG" 2>/dev/null | tail -n 1)
  case "$act" in "$PKG"/*) ;; *) return 1;; esac
  am start --user 0 -n "$act" >/dev/null 2>&1 || return 1
  for retry in 1 2 3 4 5; do
    PID=$(app_pid) && return 0
    sleep 1
  done
  PID=0
  return 1
}
budget() {
  COUNT=0 LEFT=0 kept=
  for t in $HISTORY; do
    number "$t" 0 2147483647 || continue
    if [ "$((NOW-t))" -lt "$RESTART_WINDOW" ]; then
      kept="$kept $t"
      COUNT=$((COUNT+1))
      if [ "$COUNT" = 1 ]; then oldest=$t; fi
    fi
  done
  HISTORY=$kept
  if [ "$LAST_TRY" -gt 0 ] && [ "$((NOW-LAST_TRY))" -lt "$RESTART_COOLDOWN" ]; then
    LEFT=$((RESTART_COOLDOWN-NOW+LAST_TRY))
  fi
  if [ "$COUNT" -ge "$MAX_RESTARTS" ]; then
    # If the limit was lowered, several attempts may need to expire.
    skip=$((COUNT-MAX_RESTARTS))
    for oldest in $HISTORY; do
      [ "$skip" -gt 0 ] || break
      skip=$((skip-1))
    done
    expiry=$((oldest+RESTART_WINDOW-NOW))
    [ "$expiry" -le "$LEFT" ] || LEFT=$expiry
  fi
}
pause_active() {
  [ "$PAUSE" = 2147483647 ] || [ "$PAUSE" -gt "$NOW" ]
}
retry_delay() {
  DELAY=$INTERVAL
  [ "$1" -ge "$INTERVAL" ] || DELAY=$1
}
reset_track() {
  START=$NOW LAST_PID=$1 SEEN=0 FAILS=0 GOOD=0 LAST_SAMPLE=0
}
recover() {
  budget
  if [ "$LEFT" -gt 0 ]; then
    REASON=limited; retry_delay "$LEFT"
    return 1
  fi
  owner_ready || { REASON=user_locked; return 1; }
  old=$PID
  before=$HEALTH
  old_uid=$APP_UID old_port=$ACTUAL old_backend=$BACKEND
  probe
  if [ "$old" != "$PID" ] || [ "$APP_UID" != "$old_uid" ] || [ "$HEALTH" = unknown ]; then
    REASON=changed
    return 1
  fi
  if [ "$1" != force ] && { [ "$old_port" != "$ACTUAL" ] ||
      [ "$old_backend" != "$BACKEND" ] || [ "$before" != "$HEALTH" ] || [ "$MATCH" != 1 ]; }; then
    FAILS=0 REASON=changed
    return 1
  fi
  if [ "$PID" = 0 ] && [ "$HEALTH" != absent ]; then REASON=unknown; return 1; fi
  # Charge the attempt before a disruptive action, including failed launches.
  LAST_TRY=$NOW HISTORY="$HISTORY $NOW" TOTAL=$((TOTAL+1))
  REASON=recovering
  save_state || { REASON=storage_error; return 1; }
  log "action=$1 pid=$PID cause=$HEALTH port=$ACTUAL failures=$FAILS attempt=$TOTAL"
  if [ "$PID" != 0 ]; then
    if ! am force-stop --user 0 "$PKG" >/dev/null 2>&1; then REASON=stop_failed; return 1; fi
    sleep 1
  fi
  if launch; then
    clock
    reset_track "$PID"
    REASON=launched DELAY=30
    return 0
  fi
  reset_track 0
  REASON=launch_failed; retry_delay "$RESTART_COOLDOWN"
  return 1
}
decide() {
  DELAY=$INTERVAL
  budget
  if pause_active; then
    if [ "$PAUSE" = 2147483647 ]; then
      DELAY=3600
    else
      DELAY=$((PAUSE-NOW))
      [ "$DELAY" -le 3600 ] || DELAY=3600
    fi
    REASON=paused
    return 0
  fi
  PAUSE=0
  if [ "$HEALTH" = unknown ] || [ "$HEALTH" = conflict ] || [ "$HEALTH" = unverified ]; then
    FAILS=0 GOOD=0 REASON=$HEALTH
    return 0
  fi
  if [ "$HEALTH" = absent ]; then
    reset_track 0
    REASON=absent
    if [ "$1" = auto ] && [ "$APP_RELAUNCH" = 1 ]; then recover relaunch; fi
    return 0
  fi
  if [ "$LAST_PID" != "$PID" ]; then reset_track "$PID"; fi
  if [ "$MATCH" != 1 ]; then FAILS=0 GOOD=0 REASON=mismatch; return 0; fi
  case "$HEALTH" in
    online|listening)
      FAILS=0 SEEN=1 REASON=healthy
      [ "$GOOD" -gt 0 ] || GOOD=$NOW
      if [ "$((NOW-GOOD))" -ge "$RESTART_WINDOW" ]; then HISTORY=; fi
      return 0 ;;
  esac
  GOOD=0
  if [ "$((NOW-START))" -lt "$GRACE" ]; then
    FAILS=0 REASON=grace DELAY=30
    return 0
  fi
  if [ "$ENGINE_RESTART" != 1 ]; then FAILS=0 REASON=observe; return 0; fi
  if [ "$SEEN" != 1 ]; then FAILS=0 REASON=never_seen; return 0; fi
  DELAY=30
  # A preview or a UI refresh must not advance the failure counter.
  if [ "$1" = auto ] && { [ "$LAST_SAMPLE" = 0 ] || [ "$((NOW-LAST_SAMPLE))" -ge 30 ]; }; then
    LAST_SAMPLE=$NOW
    if [ "$FAILS" -lt "$FAIL_THRESHOLD" ]; then FAILS=$((FAILS+1)); fi
  fi
  REASON=waiting
  if [ "$FAILS" -ge "$FAIL_THRESHOLD" ]; then
    if [ "$LEFT" -gt 0 ]; then REASON=limited; retry_delay "$LEFT"
    elif [ "$1" = auto ]; then recover restart
    else REASON=eligible; fi
  fi
  return 0
}
birth() { awk '{print $22}' "/proc/$1/stat" 2>/dev/null; }
watcher() {
  [ -f "$D/watch.pid" ] || return 1
  read -r WP STAMP ID < "$D/watch.pid" || return 1
  number "$WP" 2 2147483647 && [ "$BOOT" = "$ID" ] &&
    [ -n "$STAMP" ] && [ "$STAMP" = "$(birth "$WP")" ] || return 1
  tr '\000' '\n' < "/proc/$WP/cmdline" 2>/dev/null |
    awk -v path="$MOD/control.sh" 'NR==2 && $0==path {s=1} NR==3 && $0=="watch" {w=1} END {exit !(s && w && NR==3)}'
}
wake() {
  if watcher; then
    kill -USR1 "$WP" 2>/dev/null && return 0
  fi
  [ "$AUTOCHECK" = 1 ] || return 0
  if command -v setsid >/dev/null 2>&1; then
    setsid /system/bin/sh "$MOD/control.sh" watch 9>&- </dev/null >/dev/null 2>&1 &
  else
    nohup /system/bin/sh "$MOD/control.sh" watch 9>&- </dev/null >/dev/null 2>&1 &
  fi
}
watch_loop() {
  trap 'WAKE=1' USR1
  trap 'STOP=1; WAKE=1' INT TERM
  WAKE=0 STOP=0 first=1
  while :; do
    mutex || { sleep 5; continue; }
    load_config
    load_state && clock || exit 1
    if [ "$first" = 1 ]; then
      if watcher; then exit 0; fi
      stamp=$(birth "$$")
      [ -n "$stamp" ] || exit 1
      printf '%s %s %s\n' "$$" "$stamp" "$BOOT" > "$D/watch.pid" || exit 1
      log "watch started pid=$$"
      first=0
    elif ! watcher || [ "$WP" != "$$" ]; then
      exit 0
    fi
    WAKE=0
    if [ "$STOP" = 1 ] || [ "$AUTOCHECK" != 1 ] || [ -f "$MOD/disable" ] || [ -f "$MOD/remove" ]; then
      rm -f "$D/watch.pid"
      log "watch stopped pid=$$"
      exit 0
    fi
    prior=$REASON
    if ! pause_active; then
      probe
      if [ "$SEEN" = 1 ] && [ "$FAILS" = 0 ] && [ "$LAST_PID" = "$PID" ] &&
         [ "$prior" != observe ] && { [ "$HEALTH" = missing ] || [ "$HEALTH" = unresponsive ]; }; then
        log "engine health=$HEALTH pid=$PID port=$ACTUAL backend=$BACKEND"
      fi
    fi
    decide auto
    clock
    HEART=$NOW NEXT=$((NOW+DELAY))
    [ "$prior" = "$REASON" ] || log "watch reason=$REASON failures=$FAILS next=${DELAY}s"
    save_state || log "state write failed"
    release
    sleep "$DELAY" &
    nap=$!
    if [ "$WAKE" = 0 ]; then wait "$nap" 2>/dev/null; fi
    if [ "$WAKE" = 1 ]; then
      kill "$nap" 2>/dev/null
      wait "$nap" 2>/dev/null
    fi
  done
}
