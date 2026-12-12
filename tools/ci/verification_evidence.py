"""Aggregate the required CI reports and verify their closed evidence contract."""

import json
import os
from pathlib import Path
import sys

REQUIRED = ('checks', 'android', 'apk-smoke', 'native', 'feedback', 'telemetry', 'network-fault',
            *(f'flutter-{index}' for index in range(1, 6)))
NEEDS = {'target', 'checks', 'android', 'test', 'update-native-tests',
         'feedback-worker', 'telemetry-worker', 'network-fault'}
COUNTED = ('android', 'network-fault', *(f'flutter-{index}' for index in range(1, 6)))
STATUSES = ('PASS', 'FAIL', 'SKIP', 'NOT_RUN')


def successful(suite, result):
    if result.get('status') != 'PASS':
        return False
    if suite not in COUNTED:
        return True
    counts = result.get('counts', {})
    return (isinstance(counts, dict) and set(counts) == set(STATUSES) and all(type(value) is int for value in counts.values())
            and counts['PASS'] > 0 and all(counts[status] == 0 for status in STATUSES[1:]))


def verify(evidence, sha, run_id, attempt):
    expected = {'schema': 1, 'profile': 'full', 'sha': sha,
                'runId': str(run_id), 'attempt': str(attempt)}
    suites = evidence.get('suites', {})
    return (all(evidence.get(key) == value for key, value in expected.items())
            and evidence.get('gate') == 'PASS' and set(suites) == set(REQUIRED)
            and all(successful(suite, suites[suite]) for suite in REQUIRED))


def aggregate(root, sha, run_id, attempt, needs):
    evidence = {'schema': 1, 'sha': sha, 'profile': 'full', 'runId': str(run_id),
                'attempt': str(attempt), 'gate': 'FAIL', 'suites': {}}
    for name in REQUIRED:
        lane, _, index = name.partition('-') if name.startswith('flutter-') else (name, '', '')
        paths = list((root / f'verification-{name}').rglob(f'{lane}.json'))
        outcome = {'status': 'NOT_RUN', 'reason': 'No verification report'}
        if len(paths) == 1:
            try:
                data = json.loads(paths[0].read_text(encoding='utf-8'))
                same_run = (data['sha'], data['runId'], data['attempt']) == (sha, str(run_id), str(attempt))
                if not (same_run and data['clean'] is True and data['profile'] == 'full'
                        and data['schema'] == 1 and data['shard'] == (int(index) if index else None)):
                    raise ValueError('Report identity mismatch')
                outcome = data['lanes'][lane]
                if outcome['status'] not in STATUSES:
                    raise ValueError('Unknown verification status')
            except (OSError, ValueError, KeyError, TypeError) as error:
                outcome = {'status': 'FAIL', 'reason': str(error)}
        elif paths:
            outcome = {'status': 'FAIL', 'reason': 'Duplicate verification reports'}
        evidence['suites'][name] = outcome
    if (set(needs) == NEEDS and all(job.get('result') == 'success' for job in needs.values())
            and all(successful(name, result) for name, result in evidence['suites'].items())):
        evidence['gate'] = 'PASS'
    return evidence


def main():
    evidence = aggregate(Path(sys.argv[1]), os.environ['GITHUB_SHA'], os.environ['GITHUB_RUN_ID'],
                         os.environ['GITHUB_RUN_ATTEMPT'], json.loads(os.environ['RESULTS']))
    path = Path('build/verification-evidence.json')
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(evidence, indent=2) + '\n', encoding='utf-8')
    with open(os.environ['GITHUB_STEP_SUMMARY'], 'a', encoding='utf-8') as summary:
        print(f"## Verify Gate {evidence['gate']}\n\n`{evidence['sha']}`\n", file=summary)
        print('| Suite | Status | PASS | FAIL | SKIP | NOT_RUN |\n| --- | --- | --- | --- | --- | --- |', file=summary)
        for name, result in evidence['suites'].items():
            counts = ' | '.join(str(result.get('counts', {}).get(status, '')) for status in STATUSES)
            print(f"| {name} | {result['status']} | {counts} |", file=summary)
    return int(evidence['gate'] != 'PASS')


if __name__ == '__main__':
    sys.exit(main())
