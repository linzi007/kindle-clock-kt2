from pathlib import Path
import json
import os
import shutil
import subprocess

ROOT = Path('work/clock-smoke').resolve()
ROOT.mkdir(parents=True, exist_ok=True)
SOURCE = Path('clock/clock.sh').read_text()

SHIM = r'''#!/usr/bin/env python3
import datetime
import json
import os
import sys
from pathlib import Path

name = Path(sys.argv[0]).name
args = sys.argv[1:]
epoch = Path(os.environ['CLOCK_TEST_EPOCH'])

with open(os.environ['CLOCK_TEST_LOG'], 'a') as f:
    f.write(json.dumps([name] + args) + '\n')


def maybe_stop():
    stop_at = os.environ.get('CLOCK_TEST_STOP_EPOCH')
    if stop_at and int(epoch.read_text()) >= int(stop_at):
        Path(os.environ['CLOCK_TEST_STOP']).write_text('')


def maybe_resume():
    p = os.environ.get('CLOCK_TEST_POWER_STATE')
    if not p or not Path(p).exists():
        return
    if Path(p).read_text().strip() != 'mem':
        return
    if os.environ.get('CLOCK_TEST_WAKE_MODE') == 'short':
        epoch.write_text(str(int(epoch.read_text()) + 1))
    else:
        epoch.write_text(Path(os.environ['CLOCK_TEST_WAKEALARM']).read_text().strip())
    Path(p).write_text('resumed')


def wifi_cm_state():
    mode = os.environ.get('CLOCK_TEST_WIFI_MODE', '')
    if mode == 'delayed':
        counter = Path(os.environ['CLOCK_TEST_WIFI_COUNTER'])
        n = int(counter.read_text()) if counter.exists() else 0
        counter.write_text(str(n + 1))
        return 'CONNECTED' if n >= int(os.environ['CLOCK_TEST_WIFI_DELAY']) else 'PENDING'
    if mode == 'reset-recovers':
        return 'CONNECTED' if Path(os.environ['CLOCK_TEST_WIFI_RESET']).exists() else 'PENDING'
    if mode == 'never':
        return 'PENDING'
    return 'DISCONNECTED' if os.environ['CLOCK_TEST_CASE'] == 'wifi-disconnected' else 'CONNECTED'


if name == 'date':
    maybe_resume()
    maybe_stop()
    n = int(epoch.read_text())
    fmt = args[0][1:] if args else '%c'
    if fmt == '%s':
        print(n)
    else:
        print(datetime.datetime.fromtimestamp(n, datetime.timezone.utc).strftime(fmt))
elif name == 'sleep':
    epoch.write_text(str(int(epoch.read_text()) + int(float(args[0]))))
    maybe_stop()
elif name == 'rtcwake':
    raise AssertionError('rtcwake must never run')
elif name == 'lipc-get-prop':
    prop = args[-1]
    if prop == 'cmState':
        print(wifi_cm_state())
    elif prop == 'wirelessEnable':
        print(os.environ.get('CLOCK_TEST_WIFI', '1'))
    elif prop == 'preventScreenSaver':
        print('0')
    else:
        print('1')
elif name == 'lipc-set-prop' and os.environ.get('CLOCK_TEST_WIFI_MODE') == 'reset-recovers' \
        and args[:3] == ['com.lab126.cmd', 'wirelessEnable', '0']:
    Path(os.environ['CLOCK_TEST_WIFI_RESET']).write_text('1')
elif name == 'curl':
    if os.environ['CLOCK_TEST_CASE'] == 'malformed':
        print('<html>error|oops</html>')
    elif os.environ['CLOCK_TEST_CASE'] == 'offline':
        sys.exit(7)
    elif os.environ['CLOCK_TEST_CASE'] == 'negative':
        print('Clear|-12°C')
    else:
        print('Sunny|+28°C')
elif name == 'fbink':
    if os.environ['CLOCK_TEST_CASE'] == 'preflight-fail' and any('compute' in a for a in args):
        sys.exit(1)
    if '-t' in args:
        textargs = args[args.index('-t') + 2:]
        if textargs and textargs[0] != '--' and textargs[0].startswith('-'):
            sys.exit(2)
'''


def build_case(name, scenario):
    case = ROOT / name
    if case.exists():
        shutil.rmtree(case)
    (case / 'bin').mkdir(parents=True)
    (case / 'app/bin').mkdir(parents=True)
    for tool in ['date', 'sleep', 'rtcwake', 'start', 'stop',
                 'lipc-get-prop', 'lipc-set-prop', 'curl']:
        p = case / 'bin' / tool
        p.write_text(SHIM)
        p.chmod(0o755)
    fb = case / 'app/bin/fbink'
    fb.write_text(SHIM)
    fb.chmod(0o755)
    (case / 'font.ttf').write_text('mock font')
    (case / 'battery').write_text('92')
    (case / 'governor').write_text('ondemand')
    (case / 'power-state').write_text('')
    (case / 'wakealarm').write_text('0')
    script = (SOURCE
              .replace('/usr/java/lib/fonts/Palatino-Regular.ttf', str(case / 'font.ttf'))
              .replace('/tmp/xiamen-clock', str(case / 'clock'))
              .replace('/sys/class/power_supply/max77696-battery/capacity', str(case / 'battery'))
              .replace('/sys/power/state', str(case / 'power-state'))
              .replace('/sys/class/rtc/rtc*/wakealarm', str(case / 'wakealarm'))
              .replace('/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor', str(case / 'governor')))
    (case / 'app/clock.sh').write_text(script)
    (case / 'epoch').write_text('1800000000')
    env = {**os.environ,
           'PATH': str(case / 'bin') + ':' + os.environ['PATH'],
           'CLOCK_TEST_EPOCH': str(case / 'epoch'),
           'CLOCK_TEST_LOG': str(case / 'calls.jsonl'),
           'CLOCK_TEST_CASE': scenario,
           'CLOCK_TEST_STOP': str(case / 'clock.stop'),
           'CLOCK_TEST_POWER_STATE': str(case / 'power-state'),
           'CLOCK_TEST_WAKEALARM': str(case / 'wakealarm'),
           'CLOCK_TEST_WIFI': '1',
           'CLOCK_TEST_WIFI_MODE': '',
           'CLOCK_TEST_WIFI_COUNTER': str(case / 'wifi-counter'),
           'CLOCK_TEST_WIFI_RESET': str(case / 'wifi-reset'),
           'CLOCK_TEST_WIFI_DELAY': '5'}
    return case, env


def calls_of(case):
    return [json.loads(x) for x in (case / 'calls.jsonl').read_text().splitlines()]


def called(calls, name, *args):
    return [name, *args] in calls


def run(case, env, mode):
    return subprocess.run(['sh', str(case / 'app/clock.sh'), mode], env=env,
                          text=True, capture_output=True, timeout=10)


# --- existing preview flows plus the wifi / governor power changes ----------
for scenario in ['success', 'malformed', 'offline', 'negative',
                 'wifi-disconnected', 'preflight-fail', 'stale-rtc-marker']:
    case, env = build_case(scenario, scenario)
    if scenario == 'stale-rtc-marker':
        (case / 'app/runtime').mkdir(exist_ok=True)
        (case / 'app/runtime/rtc-tested').write_text('old marker')
    result = run(case, env, 'preview')
    calls = calls_of(case)
    if scenario == 'preflight-fail':
        assert result.returncode != 0 and not called(calls, 'stop', 'lab126_gui'), (result.stdout, result.stderr)
    else:
        assert result.returncode == 0, (result.stdout, result.stderr)
        assert called(calls, 'stop', 'lab126_gui') and called(calls, 'start', 'lab126_gui')
        assert called(calls, 'lipc-set-prop', 'com.lab126.powerd', 'preventScreenSaver', '1')
        assert called(calls, 'lipc-set-prop', 'com.lab126.powerd', 'preventScreenSaver', '0')
        assert not (case / 'clock.lock').exists()
        assert int((case / 'epoch').read_text()) == 1800000123, 'Preview should end after 120 seconds of display time'
        cache = case / 'app/runtime/weather.txt'
        if scenario in ['success', 'stale-rtc-marker']:
            assert cache.read_text().splitlines()[:2] == ['Sunny', '28C']
        elif scenario == 'negative':
            assert cache.read_text().splitlines()[:2] == ['Clear', '-12C']
        else:
            assert not cache.exists(), 'Malformed weather must not be cached'
        if scenario == 'wifi-disconnected':
            assert not any(c[0] == 'curl' for c in calls), 'Do not request weather when Wi-Fi is disconnected'
            assert 'Wi-Fi is not connected' in (case / 'app/runtime/weather-error.txt').read_text()
        # Every weather attempt must end with the radio switched off again.
        assert called(calls, 'lipc-set-prop', 'com.lab126.cmd', 'wirelessEnable', '0'), scenario
        # CPU powersave is applied and the old governor is restored on exit.
        assert 'CPU governor: ondemand -> powersave' in result.stdout, scenario
        assert (case / 'governor').read_text().strip() == 'ondemand'
        # Preview never suspends.
        assert (case / 'power-state').read_text().strip() == ''
        rendered = [c for c in calls if c[0] == 'fbink' and '-t' in c and not any('compute' in a for a in c)]
        assert any(c[-1] == '-- C' for c in rendered), 'Initial placeholder must render safely'
        if scenario == 'negative':
            assert any(c[-1] == '-12C' for c in rendered)
    print(scenario + ': passed')

# --- suspend test: 3 x 20s simulated RTC sleeps -> marker + PASS ------------
case, env = build_case('suspendtest-pass', 'success')
result = run(case, env, 'suspendtest')
assert result.returncode == 0, (result.stdout, result.stderr)
assert (case / 'epoch').read_text().strip() == '1800000063'
assert (case / 'app/runtime/suspend-ok').exists()
assert (case / 'app/runtime/suspend-test.txt').read_text().startswith('PASS')
assert result.stdout.count('Suspend: woke after 20s (wanted 20s)') == 3
assert (case / 'wakealarm').read_text().strip() == '0'
assert (case / 'governor').read_text().strip() == 'ondemand'
print('suspendtest-pass: passed')

# --- suspend test where the wake arrives almost immediately -> FAIL --------
case, env = build_case('suspendtest-short', 'success')
env['CLOCK_TEST_WAKE_MODE'] = 'short'
result = run(case, env, 'suspendtest')
assert result.returncode != 0, (result.stdout, result.stderr)
assert not (case / 'app/runtime/suspend-ok').exists()
assert (case / 'app/runtime/suspend-test.txt').read_text().startswith('FAIL')
assert result.stdout.count('too short') == 3
print('suspendtest-short: passed')

# --- start with suspend enabled: sleeps until boundary, stop at minute 2 ---
case, env = build_case('start-suspend', 'success')
(case / 'app/runtime').mkdir(exist_ok=True)
(case / 'app/runtime/suspend-ok').write_text('test pass')
env['CLOCK_TEST_STOP_EPOCH'] = '1800000120'
result = run(case, env, 'start')
assert result.returncode == 0, (result.stdout, result.stderr)
calls = calls_of(case)
assert (case / 'epoch').read_text().strip() == '1800000120'
assert result.stdout.count('Suspend: woke after 57s (wanted 57s)') == 1
assert result.stdout.count('Suspend: woke after 60s (wanted 60s)') == 1
assert 'Suspend enabled:' in result.stdout
assert [c for c in calls if c[0] == 'sleep'] == [['sleep', '3']], calls
assert (case / 'wakealarm').read_text().strip() == '0'
assert (case / 'governor').read_text().strip() == 'ondemand'
print('start-suspend: passed')

# --- start without suspend-ok stays awake and uses plain sleep --------------
case, env = build_case('start-awake', 'success')
env['CLOCK_TEST_STOP_EPOCH'] = '1800000120'
result = run(case, env, 'start')
assert result.returncode == 0, (result.stdout, result.stderr)
calls = calls_of(case)
assert (case / 'epoch').read_text().strip() == '1800000120'
assert 'Suspend disabled' in result.stdout
assert (case / 'power-state').read_text().strip() == ''
assert [c for c in calls if c[0] == 'sleep'] == [['sleep', '3'], ['sleep', '57'], ['sleep', '60']], calls
assert (case / 'governor').read_text().strip() == 'ondemand'
print('start-awake: passed')

# --- retired sleep-test mode must still be rejected ------------------------
assert 'rtcwake' not in SOURCE
assert 'rtc-tested' not in SOURCE
result = subprocess.run(['sh', str(case / 'app/clock.sh'), 'sleep-test'], env=env,
                        capture_output=True, text=True, timeout=5)
assert result.returncode != 0
print('retired sleep mode rejected: passed')

# --- Wi-Fi reconnect handling ----------------------------------------------
# cmState stays PENDING for a few polls, then CONNECTED: no radio bounce.
case, env = build_case('wifi-delayed', 'success')
env['CLOCK_TEST_WIFI_MODE'] = 'delayed'
result = run(case, env, 'preview')
assert result.returncode == 0, (result.stdout, result.stderr)
calls = calls_of(case)
assert (case / 'app/runtime/weather.txt').exists()
first_curl = next(i for i, c in enumerate(calls) if c[0] == 'curl')
bounce0 = ['lipc-set-prop', 'com.lab126.cmd', 'wirelessEnable', '0']
assert not any(c == bounce0 for c in calls[:first_curl]), 'delayed connect must not bounce the radio'
print('wifi-delayed: passed')

# cmState stays PENDING until the 30s wait times out, then the bounce recovers.
case, env = build_case('wifi-reset-recovers', 'success')
env['CLOCK_TEST_WIFI_MODE'] = 'reset-recovers'
result = run(case, env, 'preview')
assert result.returncode == 0, (result.stdout, result.stderr)
calls = calls_of(case)
assert (case / 'app/runtime/weather.txt').exists()
assert 'bouncing the radio' in result.stdout
assert any(c[0] == 'curl' for c in calls)
assert called(calls, 'lipc-set-prop', 'com.lab126.cmd', 'wirelessEnable', '0')
print('wifi-reset-recovers: passed')

# cmState never becomes CONNECTED: two waits, one bounce, no curl.
case, env = build_case('wifi-never', 'success')
env['CLOCK_TEST_WIFI_MODE'] = 'never'
result = run(case, env, 'preview')
assert result.returncode == 0, (result.stdout, result.stderr)
calls = calls_of(case)
assert not (case / 'app/runtime/weather.txt').exists()
assert result.stdout.count('bouncing the radio') == 1
assert 'Weather skipped: Wi-Fi state PENDING' in result.stdout
assert not any(c[0] == 'curl' for c in calls)
print('wifi-never: passed')
