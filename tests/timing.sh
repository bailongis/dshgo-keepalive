#!/bin/sh
. "$1/lib/storage.sh"
. "$1/lib/watch.sh"
defaults
ENGINE_RESTART=1 GRACE=180
NOW=100 PID=40 LAST_PID=0 MATCH=1 PAUSE=0 HISTORY= LAST_TRY=0
recover() { REASON=mock_recovery; }
step() {
  NOW=$1 HEALTH=$2
  decide auto
  if [ "$REASON" != "$3" ]; then echo "$1: $REASON expected $3" >&2; exit 1; fi
}
step 100 missing grace
step 280 missing never_seen
step 300 online healthy
step 600 missing waiting
step 601 missing waiting
step 630 missing mock_recovery
step 650 conflict conflict
step 680 unknown unknown
step 710 missing waiting
PAUSE=950
step 800 missing paused
PID=41
step 960 missing grace
step 1150 missing never_seen
step 1180 online healthy
HISTORY=" 150 800 1150"
step 1200 unresponsive waiting
step 1230 unresponsive limited
[ "$LEFT" -eq 720 ] || exit 1
[ "$DELAY" = 300 ] || exit 1
MAX_RESTARTS=1
step 1260 unresponsive limited
[ "$LEFT" = 1690 ] || exit 1
. "$1/lib/watch.sh"
HISTORY= LAST_TRY=0 APP_UID=10123 ACTUAL=4500 BACKEND=direct
owner_ready() { return 0; }
probe() { ACTUAL=3080; }
save_state() { exit 1; }
recover restart && exit 1
[ "$REASON" = changed ] && [ "$FAILS" = 0 ] || exit 1
NOW=3000000000 PAUSE=2147483647 HEALTH=missing PID=40 LAST_PID=40
decide auto
[ "$REASON" = paused ] || exit 1
