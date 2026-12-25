#!/bin/sh
# KT2-specific clock, following the KUAL + FBInk approach of mattzzw/kindle-clock.
# Hardware verified on a KT2 (C6), firmware 5.12.2.2, 600x800 portrait display.
BASE=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd) || exit 1
MODE=${1:-preview}
case "$MODE" in preview|start|suspendtest) ;; *) exit 1 ;; esac
export TZ=CST-8 LC_ALL=C
FBINK="$BASE/bin/fbink"
FONT=/usr/java/lib/fonts/Palatino-Regular.ttf
STATE="$BASE/runtime"
LOCK=/tmp/xiamen-clock.lock
STOP=/tmp/xiamen-clock.stop
BATTERY=/sys/class/power_supply/max77696-battery/capacity
POWER_STATE=/sys/power/state
RTC_WAKEALARM_GLOB='/sys/class/rtc/rtc*/wakealarm'
CPU_GOVERNOR=/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor
SUSPEND_OK="$STATE/suspend-ok"
SUSPEND_RESULT="$STATE/suspend-test.txt"
SUSPEND_ACTIVE=0
SUSPEND_FAILS=0
MAX_SUSPEND_FAILS=3
SUSPEND_TEST_SECS=20
SUSPEND_TEST_ROUNDS=3
MIN_SUSPEND_SECS=10
WAKEALARMS=''
mkdir -p "$STATE"
if ! mkdir "$LOCK" 2>/dev/null; then
    echo 'Clock is already running; leaving it alone.'
    exit 0
fi
echo "$$" > "$LOCK/pid"
rm -f "$STOP"
GUI_STOPPED=0
OLD_SS=$(lipc-get-prop com.lab126.powerd preventScreenSaver 2>/dev/null)
case "$OLD_SS" in 0|1) ;; *) OLD_SS=0 ;; esac
OLD_WIFI=$(lipc-get-prop com.lab126.cmd wirelessEnable 2>/dev/null)
case "$OLD_WIFI" in 0|1) ;; *) OLD_WIFI=unknown ;; esac
OLD_GOV=''
if [ -r "$CPU_GOVERNOR" ]; then OLD_GOV=$(cat "$CPU_GOVERNOR" 2>/dev/null); fi

find_wakealarms() {
    WAKEALARMS=''
    for p in $RTC_WAKEALARM_GLOB; do
        [ -w "$p" ] && WAKEALARMS="$WAKEALARMS $p"
    done
    [ -n "$WAKEALARMS" ]
}

disarm_wakealarms() {
    [ -n "$WAKEALARMS" ] || return 0
    for p in $WAKEALARMS; do echo 0 > "$p" 2>/dev/null; done
}

cleanup() {
    trap '' HUP INT TERM
    disarm_wakealarms
    lipc-set-prop com.lab126.powerd preventScreenSaver "$OLD_SS" >/dev/null 2>&1
    if [ "$OLD_WIFI" != unknown ]; then
        lipc-set-prop com.lab126.cmd wirelessEnable "$OLD_WIFI" >/dev/null 2>&1
    fi
    if [ -n "$OLD_GOV" ]; then
        printf '%s\n' "$OLD_GOV" > "$CPU_GOVERNOR" 2>/dev/null
    fi
    if [ "$GUI_STOPPED" = 1 ]; then start lab126_gui; fi
    rm -f "$LOCK/pid" "$STOP"
    rmdir "$LOCK" 2>/dev/null
    echo "$(date '+%Y-%m-%d %H:%M:%S %Z'): returned to Kindle UI"
}
trap cleanup EXIT
trap 'exit 0' HUP INT TERM

echo "$(date '+%Y-%m-%d %H:%M:%S %Z'): starting $MODE"
# Compute-only checks do not paint anything; fail before stopping the GUI.
if [ ! -x "$FBINK" ] || [ ! -r "$FONT" ] ||
   ! "$FBINK" -q -t "regular=$FONT,px=144,top=180,bottom=350,left=20,right=20,notrunc,compute" -- '23:59' ||
   ! "$FBINK" -q -t "regular=$FONT,px=64,top=535,bottom=170,left=24,right=24,notrunc,compute" -- '-- C' ||
   ! "$FBINK" -q -t "regular=$FONT,px=64,top=535,bottom=170,left=24,right=24,notrunc,compute" -- '-12C'; then
    echo 'FBInk / font preflight failed.'
    exit 1
fi
if ! stop lab126_gui; then echo 'Unable to stop stock UI; aborting.'; exit 1; fi
GUI_STOPPED=1
sleep 3
if ! lipc-set-prop com.lab126.powerd preventScreenSaver 1; then exit 1; fi

if [ -n "$OLD_GOV" ]; then
    if { echo powersave > "$CPU_GOVERNOR"; } 2>/dev/null; then
        echo "CPU governor: $OLD_GOV -> powersave"
    else
        echo 'CPU governor: could not set powersave; continuing'
    fi
fi

text() {
    # getopt parses leading '-' in placeholder/negative temperatures as options
    # unless the end-of-options marker is supplied explicitly.
    "$FBINK" -q -b -m -t "regular=$FONT,px=$1,top=$2,bottom=$3,left=24,right=24" -- "$4"
}

CONDITION='Weather unavailable'
TEMPERATURE='-- C'
WEATHER_AT='--:--'
if [ -s "$STATE/weather.txt" ]; then
    CONDITION=$(sed -n '1p' "$STATE/weather.txt")
    TEMPERATURE=$(sed -n '2p' "$STATE/weather.txt")
    WEATHER_AT=$(sed -n '3p' "$STATE/weather.txt")
fi
draw() {
    FLASH=$1
    "$FBINK" -q -b -k || return 1
    text 24 65 690 'XIAMEN  /  CHINA' || return 1
    text 144 180 350 "$(date '+%H:%M')" || return 1
    text 28 355 385 "$(date '+%A, %d %B %Y')" || return 1
    text 32 465 280 "$CONDITION" || return 1
    text 64 535 170 "$TEMPERATURE" || return 1
    BAT=$(cat "$BATTERY" 2>/dev/null)
    case "$BAT" in ''|*[!0-9]*) BAT='--' ;; esac
    text 18 665 100 "Weather $WEATHER_AT  |  Battery $BAT%" || return 1
    if [ "$MODE" = preview ]; then
        text 17 732 35 'TEST: returns to Home after 2 minutes' || return 1
    else
        text 17 732 35 'Hold power to restart and leave clock' || return 1
    fi
    if [ "$FLASH" = 1 ]; then "$FBINK" -q -f -w -s; else "$FBINK" -q -w -s; fi
}
wait_for_connected() { # $1 = max seconds to wait for wifid to report CONNECTED
    WIFI_TRIES=0
    WIFI_STATE=$(lipc-get-prop com.lab126.wifid cmState 2>/dev/null)
    while [ "$WIFI_STATE" != CONNECTED ] && [ "$WIFI_TRIES" -lt "$1" ]; do
        sleep 1
        WIFI_TRIES=$((WIFI_TRIES + 1))
        WIFI_STATE=$(lipc-get-prop com.lab126.wifid cmState 2>/dev/null)
    done
    [ "$WIFI_STATE" = CONNECTED ]
}
ensure_wifi() {
    WIFI_STATE=$(lipc-get-prop com.lab126.wifid cmState 2>/dev/null)
    echo "Wi-Fi before weather request: ${WIFI_STATE:-unknown}"
    # The main loop switches the radio off after every weather attempt; turn
    # it back on only for this request. Credentials must already have been
    # configured in Kindle Settings.
    if ! lipc-set-prop com.lab126.cmd wirelessEnable 1 >>"$STATE/weather-error.txt" 2>&1; then
        echo 'Wi-Fi is not connected. Could not enable the radio.' >> "$STATE/weather-error.txt"
        echo 'Weather skipped: Wi-Fi enable failed'
        return 1
    fi
    # After a suspend the reassociation can take 15-30s or longer. When wifid
    # has given up (CONN_TIMEOUT), setting wirelessEnable 1 again alone does
    # not start a new attempt. Wait 30s, then bounce the radio once and wait
    # up to 60s more before declaring the network unavailable.
    if ! wait_for_connected 30; then
        echo "Wi-Fi ${WIFI_STATE:-unknown} after 30s; bouncing the radio"
        lipc-set-prop com.lab126.cmd wirelessEnable 0 >>"$STATE/weather-error.txt" 2>&1
        sleep 5
        if ! lipc-set-prop com.lab126.cmd wirelessEnable 1 >>"$STATE/weather-error.txt" 2>&1; then
            echo 'Wi-Fi reset failed: could not enable the radio again.' >> "$STATE/weather-error.txt"
        fi
        wait_for_connected 60
    fi
    WIFI_ENABLE=$(lipc-get-prop com.lab126.cmd wirelessEnable 2>/dev/null)
    printf 'Wi-Fi state: %s (wirelessEnable %s)\n' "${WIFI_STATE:-unknown}" "${WIFI_ENABLE:-unknown}" >> "$STATE/weather-error.txt"
    if [ "$WIFI_STATE" != CONNECTED ]; then
        echo 'Wi-Fi is not connected. Connect a saved network in Kindle Settings.' >> "$STATE/weather-error.txt"
        echo "Weather skipped: Wi-Fi state ${WIFI_STATE:-unknown}"
        return 1
    fi
    # Record resolver configuration only, without Wi-Fi names or credentials.
    sed -n '/^[[:space:]]*nameserver[[:space:]]/p' /etc/resolv.conf >> "$STATE/weather-error.txt" 2>/dev/null
    return 0
}
wifi_off() {
    # Keep the radio off during the long wait between weather attempts. The
    # next ensure_wifi turns it back on; cleanup restores OLD_WIFI on exit.
    lipc-set-prop com.lab126.cmd wirelessEnable 0 >/dev/null 2>&1
}
weather() {
    : > "$STATE/weather-error.txt"
    ensure_wifi || return 1
    # Fixed location, metric units, ASCII English conditions; no API key required.
    VALUE=$(curl -fLsS --connect-timeout 5 --max-time 12 \
        'https://wttr.in/Xiamen?m&format=%C%7C%t' 2>>"$STATE/weather-error.txt") || return 1
    # Reject HTML, multi-line or malformed replies; never execute weather data.
    case "$VALUE" in *'|'*) ;; *) return 1 ;; esac
    C=${VALUE%%|*}; T=${VALUE#*|}
    case "$C" in ''|*[!a-zA-Z\ \-]*) return 1 ;; esac
    [ "${#C}" -le 32 ] || return 1
    T=$(printf '%s' "$T" | sed 's/°C/C/;s/^+//')
    case "$T" in *C) N=${T%C} ;; *) return 1 ;; esac
    case "$N" in -*) N=${N#-} ;; esac
    case "$N" in ''|*[!0-9]*) return 1 ;; esac
    CONDITION=$C; TEMPERATURE=$T; WEATHER_AT=$(date '+%H:%M')
    printf '%s\n%s\n%s\n' "$CONDITION" "$TEMPERATURE" "$WEATHER_AT" > "$STATE/weather.txt.tmp"
    mv "$STATE/weather.txt.tmp" "$STATE/weather.txt"
    echo "Weather updated: $CONDITION / $TEMPERATURE"
}

# --- suspend between one-minute refreshes -------------------------------
# Directly writing wakealarm and then echoing mem to /sys/power/state is the
# path that works on a KT2.  Do NOT let powerd drive the sleep here: it would
# rewrite the alarm from its own rtcWakeup value.  Every alarm is read back
# and must be a numeric future epoch before we risk a suspend.
arm_wakealarm() { # $1 = seconds from now
    WAKE_TARGET=$(( $(date +%s) + $1 ))
    WAKE_ARMED=0
    for p in $WAKEALARMS; do
        echo 0 > "$p" 2>/dev/null
        echo "$WAKE_TARGET" > "$p" 2>/dev/null
        WAKE_READBACK=$(cat "$p" 2>/dev/null)
        echo "RTC wakealarm $p -> ${WAKE_READBACK:-unreadable} (target $WAKE_TARGET)"
        case "$WAKE_READBACK" in
            ''|*[!0-9]*) ;;
            *) if [ "$WAKE_READBACK" -gt "$(date +%s)" ] 2>/dev/null; then
                   WAKE_ARMED=$((WAKE_ARMED + 1))
               fi ;;
        esac
    done
    [ "$WAKE_ARMED" -gt 0 ]
}
do_suspend() {
    SUSPEND_S0=$(date +%s)
    sync
    if ! echo mem > "$POWER_STATE"; then
        SLEPT=0
        return 1
    fi
    SLEPT=$(( $(date +%s) - SUSPEND_S0 ))
    return 0
}
note_suspend_failure() {
    SUSPEND_FAILS=$((SUSPEND_FAILS + 1))
    if [ "$SUSPEND_ACTIVE" = 1 ] && [ "$SUSPEND_FAILS" -ge "$MAX_SUSPEND_FAILS" ]; then
        SUSPEND_ACTIVE=0
        echo "Suspend disabled for this run after $SUSPEND_FAILS failed attempts; staying awake."
    fi
}
suspend_cycle() { # $1 = seconds to sleep; rc 0 only for a complete sleep
    if ! arm_wakealarm "$1"; then
        echo 'Suspend: no usable RTC wakealarm (readback not in the future); staying awake.'
        note_suspend_failure
        return 1
    fi
    if ! do_suspend; then
        echo 'Suspend: kernel refused the suspend write; staying awake.'
        disarm_wakealarms
        note_suspend_failure
        return 1
    fi
    disarm_wakealarms
    if [ "$SLEPT" -lt $(( $1 * 7 / 8 )) ]; then
        echo "Suspend: woke after ${SLEPT}s, wanted ${1}s (too short); staying awake."
        note_suspend_failure
        return 1
    fi
    if [ "$SLEPT" -gt $(( $1 + 30 )) ]; then
        echo "Suspend: woke after ${SLEPT}s, wanted ${1}s (late wake)."
        note_suspend_failure
        return 1
    fi
    SUSPEND_FAILS=0
    echo "Suspend: woke after ${SLEPT}s (wanted ${1}s)"
    return 0
}

if [ "$MODE" = suspendtest ]; then
    echo "=== Suspend test: $SUSPEND_TEST_ROUNDS x $SUSPEND_TEST_SECS seconds ==="
    if ! find_wakealarms; then
        echo 'SUSPENDTEST FAIL: no writable RTC wakealarm'
        printf 'FAIL %s: no writable RTC wakealarm\n' "$(date '+%Y-%m-%d %H:%M:%S')" > "$SUSPEND_RESULT"
        rm -f "$SUSPEND_OK"
        exit 1
    fi
    echo "RTC wakealarm candidates:$WAKEALARMS"
    SUSPEND_PASSES=0
    ROUND=1
    while [ "$ROUND" -le "$SUSPEND_TEST_ROUNDS" ]; do
        echo "SUSPENDTEST round $ROUND/$SUSPEND_TEST_ROUNDS: sleep $SUSPEND_TEST_SECS seconds"
        if suspend_cycle "$SUSPEND_TEST_SECS"; then SUSPEND_PASSES=$((SUSPEND_PASSES + 1)); fi
        ROUND=$((ROUND + 1))
    done
    if [ "$SUSPEND_PASSES" -eq "$SUSPEND_TEST_ROUNDS" ]; then
        echo "SUSPENDTEST PASS: $SUSPEND_PASSES/$SUSPEND_TEST_ROUNDS rounds"
        printf 'PASS %s: %s/%s rounds slept %ss each\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$SUSPEND_PASSES" "$SUSPEND_TEST_ROUNDS" "$SUSPEND_TEST_SECS" > "$SUSPEND_RESULT"
        date '+%Y-%m-%d %H:%M:%S' > "$SUSPEND_OK"
        exit 0
    fi
    echo "SUSPENDTEST FAIL: $SUSPEND_PASSES/$SUSPEND_TEST_ROUNDS rounds"
    printf 'FAIL %s: %s/%s rounds slept %ss each\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$SUSPEND_PASSES" "$SUSPEND_TEST_ROUNDS" "$SUSPEND_TEST_SECS" > "$SUSPEND_RESULT"
    rm -f "$SUSPEND_OK"
    exit 1
fi

BEGAN=$(date +%s)
ENDS=$((BEGAN + 120))
LAST_WEATHER=0
LAST_ATTEMPT=0
LAST_MINUTE=''
if [ "$MODE" = start ]; then
    if [ -f "$SUSPEND_OK" ]; then
        if find_wakealarms; then
            SUSPEND_ACTIVE=1
            echo "Suspend enabled:$WAKEALARMS"
        else
            echo 'Suspend unavailable: no writable RTC wakealarm'
        fi
    else
        echo 'Suspend disabled: run Clock: Suspend Test first (runtime/suspend-ok)'
    fi
fi
while [ ! -f "$STOP" ]; do
    NOW=$(date +%s)
    if [ "$MODE" = preview ] && [ "$NOW" -ge "$ENDS" ]; then break; fi
    MINUTE=$(date '+%Y%m%d%H%M')
    if [ "$MINUTE" != "$LAST_MINUTE" ]; then
        FLASH=0
        case "$(date '+%M')" in *0|*5) FLASH=1 ;; esac
        [ -z "$LAST_MINUTE" ] && FLASH=1
        draw "$FLASH" || exit 1
        LAST_MINUTE=$MINUTE
    fi
    # Retry failed requests at most every 5 minutes; successful data every hour.
    if [ $((NOW - LAST_WEATHER)) -ge 3600 ] && [ $((NOW - LAST_ATTEMPT)) -ge 300 ]; then
        LAST_ATTEMPT=$NOW
        # Clock can run offline; unavailable weather is explicitly shown.
        if weather; then LAST_WEATHER=$(date +%s); draw 0 || exit 1; fi
        wifi_off
    fi
    NOW=$(date +%s)
    WAIT=$((60 - NOW % 60))
    if [ "$MODE" = preview ] && [ $((NOW + WAIT)) -gt "$ENDS" ]; then WAIT=$((ENDS - NOW)); fi
    [ "$WAIT" -gt 0 ] || continue
    if [ "$SUSPEND_ACTIVE" = 1 ] && [ "$WAIT" -ge "$MIN_SUSPEND_SECS" ]; then
        if suspend_cycle "$WAIT"; then
            continue
        fi
        NOW=$(date +%s)
        WAIT=$((60 - NOW % 60))
        [ "$WAIT" -gt 0 ] || continue
    fi
    sleep "$WAIT"
done
exit 0
