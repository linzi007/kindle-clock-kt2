#!/bin/sh
# KT2-specific clock, following the KUAL + FBInk approach of mattzzw/kindle-clock.
# Hardware verified on a KT2 (C6), firmware 5.12.2.2, 600x800 portrait display.
BASE=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd) || exit 1
MODE=${1:-preview}
UI_LANG=${2:-en}
case "$MODE" in preview|start|suspendtest) ;; *) exit 1 ;; esac
case "$UI_LANG" in zh|en) ;; *) UI_LANG=en ;; esac
export TZ=CST-8 LC_ALL=C
FBINK="$BASE/bin/fbink"
FONT=/usr/java/lib/fonts/Palatino-Regular.ttf
if [ "$UI_LANG" = zh ]; then
    # The KT2 firmware ships these Chinese fonts in its system font folder.
    FONT=''
    if [ -r /usr/java/lib/fonts/STHeitiMedium.ttf ]; then
        FONT=/usr/java/lib/fonts/STHeitiMedium.ttf
    elif [ -r /usr/java/lib/fonts/STSongMedium.ttf ]; then
        FONT=/usr/java/lib/fonts/STSongMedium.ttf
    fi
    if [ -z "$FONT" ]; then
        echo 'Chinese font not found: need STHeitiMedium.ttf or STSongMedium.ttf in /usr/java/lib/fonts.'
        exit 1
    fi
fi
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
echo "UI language: $UI_LANG; font: $FONT"
if [ ! -x "$FBINK" ] || [ ! -r "$FONT" ] ||
   ! "$FBINK" -q -t "regular=$FONT,px=144,top=180,bottom=350,left=20,right=20,notrunc,compute" -- '23:59' ||
   ! "$FBINK" -q -t "regular=$FONT,px=64,top=535,bottom=170,left=24,right=24,notrunc,compute" -- '-- C' ||
   ! "$FBINK" -q -t "regular=$FONT,px=64,top=535,bottom=170,left=24,right=24,notrunc,compute" -- '-12C'; then
    echo 'FBInk / font preflight failed.'
    exit 1
fi
if [ "$UI_LANG" = zh ] &&
   ! "$FBINK" -q -t "regular=$FONT,px=28,top=355,bottom=385,left=24,right=24,notrunc,compute" -- '星期五 天气 电量'; then
    echo 'FBInk / Chinese font preflight failed.'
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

date_line() {
    if [ "$UI_LANG" = zh ]; then
        _d=$(date '+%Y-%m-%d')
        _y=${_d%%-*}
        _md=${_d#*-}
        _m=${_md%%-*}
        _day=${_md#*-}
        _m=${_m#0}
        _day=${_day#0}
        case "$(date '+%w')" in
            0) _wd='日' ;;
            1) _wd='一' ;;
            2) _wd='二' ;;
            3) _wd='三' ;;
            4) _wd='四' ;;
            5) _wd='五' ;;
            *) _wd='六' ;;
        esac
        echo "${_y}年${_m}月${_day}日 星期${_wd}"
    else
        date '+%A, %d %B %Y'
    fi
}

lunar_line() {
    [ "$UI_LANG" = zh ] || return 0
    _key=$(date '+%Y%m%d')
    _line=$(grep "^${_key}|" "$BASE/lunar.txt" 2>/dev/null | head -1)
    [ -n "$_line" ] || return 0
    printf '%s' "${_line#*|}"
}

if [ "$UI_LANG" = zh ]; then
    STR_CITY='厦门 · 中国'
    STR_NO_WEATHER='天气不可用'
    STR_PREVIEW_HINT='测试：2 分钟后返回主界面'
    STR_RUN_HINT='长按电源键重启，退出时钟'
    STR_WEATHER_URL='https://wttr.in/Xiamen?m&format=%C%7C%t&lang=zh-cn'
    TEMPERATURE='--°C'
else
    STR_CITY='XIAMEN  /  CHINA'
    STR_NO_WEATHER='Weather unavailable'
    STR_PREVIEW_HINT='TEST: returns to Home after 2 minutes'
    STR_RUN_HINT='Hold power to restart and leave clock'
    STR_WEATHER_URL='https://wttr.in/Xiamen?m&format=%C%7C%t'
    TEMPERATURE='-- C'
fi
CONDITION=$STR_NO_WEATHER
WEATHER_AT='--:--'
TEMP_LOW=''
TEMP_HIGH=''
if [ -s "$STATE/weather.txt" ]; then
    CONDITION=$(sed -n '1p' "$STATE/weather.txt")
    TEMPERATURE=$(sed -n '2p' "$STATE/weather.txt")
    WEATHER_AT=$(sed -n '3p' "$STATE/weather.txt")
    TEMP_LOW=$(sed -n '4p' "$STATE/weather.txt")
    TEMP_HIGH=$(sed -n '5p' "$STATE/weather.txt")
fi
draw() {
    FLASH=$1
    "$FBINK" -q -b -k || return 1
    text 24 65 690 "$STR_CITY" || return 1
    text 144 180 350 "$(date '+%H:%M')" || return 1
    text 28 355 385 "$(date_line)" || return 1
    _SUBLINE=$(lunar_line)
    if [ -n "$_SUBLINE" ]; then text 24 398 360 "$_SUBLINE" || return 1; fi
    text 32 465 280 "$CONDITION" || return 1
    if [ -n "$TEMP_LOW" ] && [ -n "$TEMP_HIGH" ]; then
        if [ "$UI_LANG" = zh ]; then
            text 64 535 170 "今日 ${TEMP_LOW}~${TEMP_HIGH}°C" || return 1
            text 22 603 155 "现在 $TEMPERATURE" || return 1
        else
            text 64 535 170 "Today ${TEMP_LOW}~${TEMP_HIGH}°C" || return 1
            text 22 603 155 "Now $TEMPERATURE" || return 1
        fi
    else
        text 64 535 170 "$TEMPERATURE" || return 1
    fi
    BAT=$(cat "$BATTERY" 2>/dev/null)
    case "$BAT" in ''|*[!0-9]*) BAT='--' ;; esac
    if [ "$UI_LANG" = zh ]; then
        text 18 665 100 "天气更新 $WEATHER_AT  |  电量 $BAT%" || return 1
    else
        text 18 665 100 "Weather $WEATHER_AT  |  Battery $BAT%" || return 1
    fi
    if [ "$MODE" = preview ]; then
        text 17 732 35 "$STR_PREVIEW_HINT" || return 1
    else
        text 17 732 35 "$STR_RUN_HINT" || return 1
    fi
    if [ "$FLASH" = 1 ]; then "$FBINK" -q -f -w -s; else "$FBINK" -q -w -s; fi
}

# Only HH:MM changes most minutes. Clear just the time rectangle in the
# framebuffer, redraw it and send a DU (partial, no flash) update for that
# region instead of flashing the whole screen every minute.
TIME_REGION='top=180,left=24,width=552,height=270'
draw_time() {
    "$FBINK" -q -b -k "$TIME_REGION" || return 1
    text 144 180 350 "$(date '+%H:%M')" || return 1
    "$FBINK" -q -w -W DU -s "$TIME_REGION" || return 1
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
    WIFI_TRIES=0
    while [ "$WIFI_STATE" != CONNECTED ] && [ "$WIFI_TRIES" -lt 20 ]; do
        sleep 1
        WIFI_TRIES=$((WIFI_TRIES + 1))
        WIFI_STATE=$(lipc-get-prop com.lab126.wifid cmState 2>/dev/null)
    done
    printf 'Wi-Fi state: %s\n' "${WIFI_STATE:-unknown}" >> "$STATE/weather-error.txt"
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
    # Fixed location, metric units; zh UI asks wttr.in for a Chinese condition.
    VALUE=$(curl -fLsS --connect-timeout 5 --max-time 12 \
        "$STR_WEATHER_URL" 2>>"$STATE/weather-error.txt") || return 1
    # Reject HTML, multi-line or malformed replies; never execute weather data.
    case "$VALUE" in *'|'*) ;; *) return 1 ;; esac
    C=${VALUE%%|*}; T=${VALUE#*|}
    C=$(printf '%s' "$C" | tr -d '\r\n' | sed 's/^ *//;s/ *$//')
    if [ "$UI_LANG" = zh ]; then
        case "$C" in ''|*'<'*|*'>'*|*'|'*) return 1 ;; esac
        [ "${#C}" -le 64 ] || return 1
    else
        case "$C" in ''|*[!a-zA-Z\ \-]*) return 1 ;; esac
        [ "${#C}" -le 32 ] || return 1
    fi
    T=$(printf '%s' "$T" | sed 's/°C/C/;s/^+//')
    case "$T" in *C) N=${T%C} ;; *) return 1 ;; esac
    case "$N" in -*) N=${N#-} ;; esac
    case "$N" in ''|*[!0-9]*) return 1 ;; esac
    CONDITION=$C
    if [ "$UI_LANG" = zh ]; then TEMPERATURE="${T%C}°C"; else TEMPERATURE=$T; fi
    WEATHER_AT=$(date '+%H:%M')
    TEMP_LOW=''
    TEMP_HIGH=''
    # wttr.in's text format has no working %H/%L, so ask its j1 JSON for today's
    # forecast range. A failed range lookup leaves the current temperature only.
    RANGE_JSON=$(curl -fLsS --connect-timeout 5 --max-time 12 \
        'https://wttr.in/Xiamen?format=j1&lang=zh-cn' 2>>"$STATE/weather-error.txt") || RANGE_JSON=''
    if [ -n "$RANGE_JSON" ]; then
        TEMP_HIGH=$(printf '%s' "$RANGE_JSON" | tr ',' '\n' | sed -n 's/.*"maxtempC":"\([-0-9][0-9]*\)".*/\1/p' | head -1)
        TEMP_LOW=$(printf '%s' "$RANGE_JSON" | tr ',' '\n' | sed -n 's/.*"mintempC":"\([-0-9][0-9]*\)".*/\1/p' | head -1)
        case "$TEMP_LOW" in ''|*[!0-9-]*) TEMP_LOW='' ;; esac
        case "$TEMP_HIGH" in ''|*[!0-9-]*) TEMP_HIGH='' ;; esac
    fi
    printf '%s\n%s\n%s\n%s\n%s\n' "$CONDITION" "$TEMPERATURE" "$WEATHER_AT" "$TEMP_LOW" "$TEMP_HIGH" > "$STATE/weather.txt.tmp"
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
        _MM=$(date '+%M')
        FULL=0
        case "$_MM" in 00|30) FULL=1 ;; esac
        [ -z "$LAST_MINUTE" ] && FULL=1
        if [ "$FULL" = 1 ]; then
            draw 1 || exit 1
        else
            draw_time || exit 1
        fi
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
