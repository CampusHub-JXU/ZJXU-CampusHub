#!/usr/bin/env python3
"""Deterministic Android ADB smoke test for JXU-CampusHub (D1/D6/Crash/Widget)."""

import argparse
import json
import re
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

PACKAGES = {
    'release': 'edu.zjxu.jxucampushub',
    'dev': 'edu.zjxu.jxucampushub.dev',
}

# 三种固定尺寸的桌面组件共用渲染；任一 provider 注册即视为组件可用。
WIDGET_PROVIDERS = (
    '.widget.CampusWidgetSmallProvider',
    '.widget.CampusWidgetProvider',
    '.widget.CampusWidgetLargeProvider',
)


def fatal_patterns(pkg):
    return [
        ('FATAL_EXCEPTION', re.compile(r'FATAL EXCEPTION:')),
        ('MISSING_PLUGIN', re.compile(r'MissingPluginException')),
        ('UNHANDLED_FLUTTER', re.compile(r'Unhandled Exception:')),
        ('ANR', re.compile(rf'ANR in {re.escape(pkg)}')),
    ]


def adb(serial, *args, check=True, timeout=30):
    cmd = ['adb']
    if serial:
        cmd += ['-s', serial]
    cmd += list(args)
    proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                          text=True, encoding='utf-8', errors='replace', timeout=timeout)
    if check and proc.returncode != 0:
        raise RuntimeError(f"adb {' '.join(args)} failed: {proc.stderr.strip()}")
    return proc


def check_device(serial):
    out = adb(None, 'devices').stdout.splitlines()[1:]
    devices = [line.split()[0] for line in out if '\tdevice' in line]
    if not devices:
        raise RuntimeError('No authorized ADB device connected')
    if serial and serial not in devices:
        raise RuntimeError(f'Device {serial} not found; available: {devices}')
    return serial or devices[0]


def find_workmanager_jobs(serial, pkg):
    dump = adb(serial, 'shell', 'dumpsys', 'jobscheduler').stdout
    pattern = re.compile(
        rf'JOB #[a-z0-9]+/(\d+):[^\n]*{re.escape(pkg)}/androidx\.work\.impl\.background\.systemjob\.SystemJobService'
    )
    return sorted(set(pattern.findall(dump)))


def scan_logcat(serial, pkg):
    raw = adb(serial, 'logcat', '-d', '-v', 'time', check=False).stdout
    hits = []
    patterns = fatal_patterns(pkg)
    for line in raw.splitlines():
        if pkg not in line and 'flutter' not in line.lower() and 'MissingPluginException' not in line:
            continue
        for tag, regex in patterns:
            if regex.search(line):
                hits.append({'kind': tag, 'line': line[:300]})
    return hits


def run_smoke(serial, pkg, toggle_wifi, trigger_workmanager):
    results = []

    def record(name, status, detail=''):
        results.append({'check': name, 'status': status, 'detail': detail})
        print(f'[{status}] {name}: {detail}')

    # 1. Package installed
    pm = adb(serial, 'shell', 'pm', 'path', pkg, check=False)
    if pm.returncode != 0 or not pm.stdout.strip():
        record('package_installed', 'FAIL', f'{pkg} not installed')
        return results
    record('package_installed', 'PASS', pkg)

    # 2. Clear logcat & cold launch
    adb(serial, 'logcat', '-c', check=False)
    adb(serial, 'shell', 'am', 'force-stop', pkg)
    time.sleep(1)
    adb(serial, 'shell', 'monkey', '-p', pkg, '-c', 'android.intent.category.LAUNCHER', '1')
    time.sleep(5)
    pid = adb(serial, 'shell', 'pidof', pkg, check=False).stdout.strip()
    record('cold_launch', 'PASS' if pid else 'FAIL', f'pid={pid or "none"}')

    # 3. Widget provider registration (any of the three fixed-size providers)
    widgets = adb(serial, 'shell', 'dumpsys', 'appwidget', check=False).stdout
    registered = [name for name in WIDGET_PROVIDERS if f'{pkg}/{name}' in widgets]
    record('widget_provider', 'PASS' if registered else 'FAIL',
           f'registered: {registered}' if registered else 'no provider registered')

    # 4. D1: Wi-Fi off -> on toggle while foreground
    if toggle_wifi:
        adb(serial, 'shell', 'svc', 'wifi', 'disable', check=False)
        time.sleep(3)
        adb(serial, 'shell', 'svc', 'wifi', 'enable', check=False)
        time.sleep(5)
        pid_after = adb(serial, 'shell', 'pidof', pkg, check=False).stdout.strip()
        record('d1_wifi_toggle', 'PASS' if pid_after else 'FAIL', f'pid_after={pid_after or "dead"}')
    else:
        record('d1_wifi_toggle', 'SKIPPED', 'disabled by flag')

    # 5. D6: Background am kill + force-run WorkManager SystemJobService
    if trigger_workmanager:
        adb(serial, 'shell', 'input', 'keyevent', 'KEYCODE_HOME')
        time.sleep(2)
        adb(serial, 'shell', 'am', 'kill', pkg, check=False)
        time.sleep(1)
        jobs = find_workmanager_jobs(serial, pkg)
        if not jobs:
            record('d6_workmanager_job', 'WARN', 'no SystemJobService job scheduled yet')
        else:
            job_id = jobs[0]
            res = adb(serial, 'shell', 'cmd', 'jobscheduler', 'run', '-f', pkg, job_id, check=False)
            time.sleep(6)
            record('d6_workmanager_job', 'PASS' if res.returncode == 0 else 'FAIL',
                   f'job={job_id} out={res.stdout.strip() or res.stderr.strip()}')
    else:
        record('d6_workmanager_job', 'SKIPPED', 'disabled by flag')

    # 6. Logcat fatal / MissingPluginException gate
    hits = scan_logcat(serial, pkg)
    record('logcat_clean', 'PASS' if not hits else 'FAIL',
           '0 fatal/plugin errors' if not hits else json.dumps(hits[:5], ensure_ascii=False))
    return results


def main():
    parser = argparse.ArgumentParser(
        description='Deterministic Android ADB smoke test for JXU-CampusHub.')
    parser.add_argument('--serial', default=None)
    parser.add_argument('--variant', choices=PACKAGES.keys(), default='dev')
    parser.add_argument('--no-wifi-toggle', action='store_true')
    parser.add_argument('--no-workmanager', action='store_true')
    parser.add_argument('--report', default='build/verification/device-smoke.json')
    args = parser.parse_args()

    serial = check_device(args.serial)
    pkg = PACKAGES[args.variant]
    results = run_smoke(serial, pkg, not args.no_wifi_toggle, not args.no_workmanager)

    report = {
        'timestamp': datetime.now(timezone.utc).isoformat(),
        'serial': serial,
        'package': pkg,
        'passed': all(r['status'] in ('PASS', 'SKIPPED', 'WARN') for r in results),
        'results': results,
    }
    out_path = Path(args.report)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding='utf-8')
    print(f'Report written to {out_path}')
    sys.exit(0 if report['passed'] else 1)


if __name__ == '__main__':
    main()
