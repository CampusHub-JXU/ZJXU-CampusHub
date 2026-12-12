#!/usr/bin/env python3
"""Run CampusHub verification locally or execute one required CI lane."""

import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time
import zipfile
from collections import Counter
from xml.etree import ElementTree
from datetime import datetime, timezone

from ci.plan_flutter_shards import discover, partition

TOOLS = Path(__file__).resolve().parent
ROOT = TOOLS.parent
from test_affected import affected_tests, changed_files

PYTHON = sys.executable
FLUTTER_SHARDS = 5
LANES = ('checks', 'flutter', 'android', 'native', 'feedback', 'telemetry', 'network-fault', 'fast', 'apk-smoke')


def run(*command, cwd=ROOT, check=True):
    print(f'> {subprocess.list2cmdline(command)}', flush=True)
    executable = shutil.which(command[0]) or command[0]
    return subprocess.run([executable, *command[1:]], cwd=cwd, check=check).returncode


def git(*args):
    return subprocess.check_output(['git', *args], cwd=ROOT, encoding='utf-8').strip()


def validate_workflows():
    import yaml

    for path in sorted((ROOT / '.github/workflows').glob('*.y*ml')):
        yaml.safe_load(path.read_text(encoding='utf-8'))
        print(f'Parsed {path.relative_to(ROOT)}', flush=True)


def flutter_setup():
    run('flutter', '--version')
    run('flutter', 'pub', 'get')


def checks():
    validate_workflows()
    run(PYTHON, 'tools/release_contract.py', 'public-tree')
    run(PYTHON, '-m', 'unittest', 'tools/test_release_contract.py',
        'tools/ci/test_verify.py', 'tools/ci/test_plan_flutter_shards.py',
        'tools/apk_delta/test_generate_deltas.py')
    if os.environ.get('GITHUB_REPOSITORY') == 'CampusHub-JXU/ZJXU-CampusHub':
        run(PYTHON, 'tools/release_contract.py', 'public-license')
        run(PYTHON, 'tools/release_contract.py', 'public-policy-sync')
    if (ROOT / '.github/workflows/release-promote.yml').is_file():
        run(PYTHON, 'tools/check_release_workflow.py')
        run(PYTHON, '-m', 'unittest', 'tools/test_check_release_workflow.py')
    else:
        print('SKIP private release workflow guard (public checkout)', flush=True)
    run(PYTHON, 'tools/test_diagnostics.py', '--self-test')
    run(PYTHON, 'tools/test_diagnostics.py', '--output', 'build/test_diagnostics', '--fail-on', 'error')
    flutter_setup()
    run('dart', 'format', '--output=none', '--set-exit-if-changed', 'lib', 'test', 'integration_test', 'tools/previews')
    run('flutter', 'analyze', '--no-pub')
    plugin = ROOT / 'packages/campus_captcha_ocr'
    run('flutter', 'pub', 'get', cwd=plugin)
    run('dart', 'analyze', cwd=plugin)


def flutter_counts(lines):
    tests, results, done = {}, {}, []
    for line in lines:
        if not line.strip() or line.startswith('[{"event":"test.startedProcess"'):
            continue
        if not line.startswith('{'):
            print(line.rstrip(), flush=True)
            continue
        event = json.loads(line)
        kind = event['type']
        if kind == 'testStart':
            tests[event['test']['id']] = event['test']['name']
        elif kind == 'testDone':
            if event['hidden']:
                tests.pop(event['testID'], None)
                if event['result'] == 'success' and not event['skipped']:
                    continue
            result = ('FAIL' if event['result'] != 'success' else
                      'SKIP' if event['skipped'] else 'PASS')
            results[event['testID']] = result
        elif kind == 'done':
            done.append(event['success'])
        elif kind == 'error':
            print(event.get('error', ''), event.get('stackTrace', ''), sep='\n', flush=True)
    counts = Counter(results.values())
    counts['NOT_RUN'] += len(tests.keys() - results.keys())
    counts['complete'] = done == [True]
    return dict(counts)


def flutter_tests(paths, coverage):
    flutter_setup()
    flags = ['--coverage'] if coverage else []
    env = {key: value for key, value in os.environ.items()
           if key.lower() not in ('http_proxy', 'https_proxy', 'all_proxy')}
    cmd = [shutil.which('flutter') or 'flutter', 'test', '--no-pub', '--machine', *flags, *paths]
    with subprocess.Popen(cmd, cwd=ROOT, env=env, stdout=subprocess.PIPE,
                          encoding='utf-8', errors='replace') as proc:
        counts = flutter_counts(proc.stdout)
        counts['complete'] = counts['complete'] and proc.wait() == 0
    return counts


def android_gradle():
    flutter_setup()
    flutter = Path(shutil.which('flutter') or shutil.which('flutter.bat') or '').resolve()
    local_config = ROOT / 'android/local.properties'
    sdk = os.environ.get('ANDROID_HOME') or os.environ.get('ANDROID_SDK_ROOT')
    if not local_config.exists():
        if not sdk:
            raise ValueError('Set ANDROID_HOME to the Android SDK or configure android/local.properties')
        local_config.write_text(f'flutter.sdk={flutter.parents[1].as_posix()}\nsdk.dir={Path(sdk).as_posix()}\n',
                                encoding='utf-8')
    gradle = shutil.which('gradle')
    if not gradle:
        raise ValueError('Install Gradle 9.5.0 and add it to PATH for Android verification')
    return gradle


def android_tests(network_only=False):
    gradle = android_gradle()
    args = []
    if network_only:
        args = ['--tests', 'edu.zjxu.jxucampushub.platform.network.*']
    results = ROOT / 'build/app/test-results/testDebugUnitTest'
    for stale in results.glob('TEST-*.xml'):
        stale.unlink()
    code = run(gradle, ':app:testDebugUnitTest', *args, cwd=ROOT / 'android', check=False)
    counts = Counter()
    for path in results.glob('TEST-*.xml'):
        suite = ElementTree.parse(path).getroot()
        failed = int(suite.get('failures', '0')) + int(suite.get('errors', '0'))
        skipped = int(suite.get('skipped', '0'))
        counts.update(PASS=int(suite.attrib['tests']) - failed - skipped, FAIL=failed, SKIP=skipped)
    return dict(counts, complete=code == 0 and bool(sum(counts.values())))


def apk_smoke():
    gradle = android_gradle()
    run(gradle, ':app:assembleDebug', '-Ptarget-platform=android-arm,android-arm64,android-x64', cwd=ROOT / 'android')
    with zipfile.ZipFile(ROOT / 'build/app/outputs/flutter-apk/app-debug.apk') as apk:
        required = {f'lib/{abi}/{lib}.so' for abi in ('arm64-v8a', 'armeabi-v7a', 'x86_64')
                    for lib in ('libonnxruntime', 'libonnxruntime4j_jni')}
        required.add('assets/captcha_ocr/common_old_alnum.ort')
        missing = required - set(apk.namelist())
        if missing:
            raise ValueError(f'Debug APK missing {", ".join(sorted(missing))}')


def kotlin_compiler_cached():
    import re

    settings = (ROOT / 'android/settings.gradle.kts').read_text(encoding='utf-8')
    version = re.search(r'id\("org.jetbrains.kotlin.android"\) version "([^"]+)"', settings)[1]
    home = Path(os.environ.get('GRADLE_USER_HOME', Path.home() / '.gradle'))
    return any((home / 'caches/modules-2/files-2.1/org.jetbrains.kotlin' /
                'kotlin-compiler-embeddable' / version).glob('*/*.jar'))


def native():
    gradle = shutil.which('gradle') or str(ROOT / 'android' / (
        'gradlew.bat' if os.name == 'nt' else 'gradlew'))
    if os.environ.get('CI') == 'true' or not kotlin_compiler_cached():
        run(gradle, '-p', 'tools/update_native_tests/ci', '--no-daemon', '--console=plain',
            '-q', 'resolveUpdateNativeTestDeps')
    for suite in ('update', 'calendar', 'widget'):
        run(PYTHON, f'tools/{suite}_native_tests/run.py')


def feedback():
    cwd = ROOT / 'workers/feedback'
    run('npm', 'ci', cwd=cwd)
    run('npm', 'test', cwd=cwd)
    run('npx', '--no-install', 'cf', 'build', cwd=cwd)


def telemetry():
    cwd = ROOT / 'workers/telemetry'
    run('npm', 'run', 'check', cwd=cwd)
    run('npm', 'test', cwd=cwd)


def fast(base):
    paths = sorted(path for path in changed_files(base)
                   if path.endswith('.dart') and (ROOT / path).is_file())
    if paths:
        run('dart', 'format', '--output=none', '--set-exit-if-changed', *paths)
        flutter_setup()
        run('dart', 'analyze', *paths)
    run(PYTHON, 'tools/test_diagnostics.py', '--fail-on', 'error')


def network_fault():
    # Keep directory discovery aligned with Phase 1 without enumerating its new files.
    return flutter_tests(['test/core/network', 'test/core/auth', 'test/features/grades',
                          'test/features/exam', 'test/features/schedule'], False)


def run_plan(tasks, report, save):
    for name, task in tasks.items():
        started = time.monotonic()
        try:
            if task is None:
                report[name] = {'status': 'SKIP', 'reason': 'No affected Flutter tests'}
            else:
                counts = task()
                report[name] = {'status': 'PASS'}
                if counts is not None:
                    report[name]['counts'] = {status: counts.get(status, 0)
                                              for status in ('PASS', 'FAIL', 'SKIP', 'NOT_RUN')}
                    if (not counts.get('complete') or not counts.get('PASS')
                            or any(counts.get(status, 0) for status in ('FAIL', 'SKIP', 'NOT_RUN'))):
                        report[name]['status'] = 'FAIL'
        except (OSError, ValueError, ImportError, subprocess.CalledProcessError,
                zipfile.BadZipFile, ElementTree.ParseError) as error:
            report[name] = {'status': 'FAIL', 'reason': str(error)}
        report[name]['seconds'] = round(time.monotonic() - started, 2)
        print(f'{name}: {report[name]}', flush=True)
        save()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--profile', required=True, choices=('affected', 'full', 'network-fault', 'fast', 'apk-smoke'))
    parser.add_argument('--suite', choices=(*LANES[:7], 'apk-smoke'), help='Run one required lane of full')
    parser.add_argument('--base', default='HEAD', help='Git baseline for affected and fast')
    parser.add_argument('--expected-sha', help='Require a clean tree at this exact commit')
    parser.add_argument('--shard', type=int, choices=range(1, FLUTTER_SHARDS + 1))
    parser.add_argument('--coverage', action='store_true')
    parser.add_argument('--report', type=Path)
    args = parser.parse_args()
    if args.suite and args.profile != 'full':
        parser.error('--suite requires full')
    if args.shard is not None and args.suite != 'flutter':
        parser.error('--shard requires the flutter lane')
    if args.coverage and args.profile != 'full':
        parser.error('--coverage requires full')

    sha = git('rev-parse', 'HEAD')
    clean = not git('status', '--porcelain', '--untracked-files=normal')
    lanes = {name: {'status': 'NOT_RUN'} for name in LANES}
    evidence = {'schema': 1, 'profile': args.profile, 'sha': sha, 'clean': clean,
                'shard': args.shard, 'runId': os.environ.get('GITHUB_RUN_ID'),
                'attempt': os.environ.get('GITHUB_RUN_ATTEMPT'),
                'generatedAt': datetime.now(timezone.utc).isoformat(), 'lanes': lanes}
    report_path = (args.report or ROOT / f'build/verification/{args.suite or args.profile}.json').resolve()

    def save():
        report_path.parent.mkdir(parents=True, exist_ok=True)
        temp = report_path.with_suffix('.tmp')
        temp.write_text(json.dumps(evidence, indent=2) + '\n', encoding='utf-8')
        temp.replace(report_path)

    save()
    if args.expected_sha is not None and (args.expected_sha != sha or not clean):
        parser.error(f'Expected clean checkout at {args.expected_sha}; got {sha}, clean={clean}')
    os.chdir(ROOT)
    tasks = {'checks': checks, 'flutter': lambda: flutter_tests(paths, args.coverage),
             'android': android_tests, 'native': native, 'feedback': feedback, 'telemetry': telemetry,
             'network-fault': network_fault, 'apk-smoke': apk_smoke}
    paths = []
    if args.shard is not None:
        paths = partition(discover(Path('test')), FLUTTER_SHARDS)[args.shard - 1]
    if args.profile in ('affected', 'fast'):
        tasks = {'fast': lambda: fast(args.base)}
    if args.profile == 'affected':
        try:
            changed = changed_files(args.base)
            paths = affected_tests(changed)
            if any(path.startswith(('android/', 'packages/', 'assets/')) for path in changed):
                paths = None
            if any(path.startswith('android/') for path in changed):
                tasks['android'] = android_tests
        except (OSError, ValueError, subprocess.CalledProcessError) as error:
            print(f'Cannot resolve affected tests, running the complete Flutter suite: {error}', flush=True)
            paths = None
        tasks['flutter'] = None if paths == [] else lambda: flutter_tests(paths or [], False)
    elif args.profile == 'network-fault':
        tasks = {'network-fault': network_fault, 'android': lambda: android_tests(network_only=True)}
    elif args.profile == 'apk-smoke':
        tasks = {'apk-smoke': apk_smoke}
    elif args.suite:
        tasks = {args.suite: tasks[args.suite]}
    run_plan(tasks, lanes, save)
    return int(any(lanes[name]['status'] != 'PASS' for name, task in tasks.items() if task is not None))


if __name__ == '__main__':
    sys.exit(main())
