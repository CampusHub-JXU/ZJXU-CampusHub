from pathlib import Path
import sys
import unittest
import json
import tempfile

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import verify


class VerifyTest(unittest.TestCase):
    def test_failure_does_not_turn_following_lanes_into_passes(self):
        def fail():
            raise ValueError('failed command')

        results = {'unselected': {'status': 'NOT_RUN'}}
        writes = []
        verify.run_plan({'broken': fail, 'empty': None, 'ran': lambda: None}, results,
                        lambda: writes.append(len(results)))
        self.assertEqual({name: value['status'] for name, value in results.items()},
                         {'unselected': 'NOT_RUN', 'broken': 'FAIL', 'empty': 'SKIP', 'ran': 'PASS'})
        self.assertEqual(writes, [2, 3, 4])

    def test_machine_skip_and_unfinished_cases_block_a_lane(self):
        events = [
            {'type': 'testStart', 'test': {'id': 1, 'name': 'pass'}},
            {'type': 'testDone', 'testID': 1, 'hidden': False, 'result': 'success', 'skipped': False},
            {'type': 'testStart', 'test': {'id': 2, 'name': 'skip'}},
            {'type': 'testDone', 'testID': 2, 'hidden': False, 'result': 'success', 'skipped': True},
            {'type': 'testStart', 'test': {'id': 3, 'name': 'interrupted'}},
            {'type': 'done', 'success': True},
        ]
        counts = verify.flutter_counts(map(json.dumps, events))
        results = {}
        verify.run_plan({'flutter': lambda: counts}, results, lambda: None)
        self.assertEqual(results['flutter']['status'], 'FAIL')
        self.assertEqual(results['flutter']['counts'], {'PASS': 1, 'FAIL': 0, 'SKIP': 1, 'NOT_RUN': 1})

    def test_gate_rejects_missing_duplicate_and_cross_attempt_evidence(self):
        from tools.ci import verification_evidence as gate

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            sha = 'a' * 40
            upstream = {name: {'result': 'success'} for name in gate.NEEDS}
            for name in gate.REQUIRED:
                lane = 'flutter' if name.startswith('flutter-') else name
                index = int(name[-1]) if lane == 'flutter' else None
                report = root / f'verification-{name}' / f'{lane}.json'
                report.parent.mkdir()
                report.write_text(json.dumps({
                    'sha': sha, 'clean': True, 'profile': 'full', 'schema': 1,
                    'shard': index, 'runId': '1', 'attempt': '1',
                    'lanes': {lane: {'status': 'PASS', 'counts': dict.fromkeys(gate.STATUSES, 0) | {'PASS': 1}}},
                }))
            evidence = gate.aggregate(root, sha, 1, 1, upstream)
            self.assertTrue(gate.verify(evidence, sha, 1, 1))
            self.assertEqual(gate.aggregate(root, sha, 1, 2, upstream)['gate'], 'FAIL')
            (root / 'verification-apk-smoke/apk-smoke.json').unlink()
            evidence = gate.aggregate(root, sha, 1, 1, upstream)
            self.assertEqual(evidence['gate'], 'FAIL')
            self.assertEqual(evidence['suites']['apk-smoke']['status'], 'NOT_RUN')


if __name__ == '__main__':
    unittest.main()
