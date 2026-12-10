import copy
import tempfile
import re
import unittest
from datetime import datetime, timezone
from pathlib import Path
from unittest.mock import patch

from tools import release_contract as contract


class ReleaseContractTest(unittest.TestCase):
    def setUp(self):
        self.sha = 'a' * 40
        self.tag = 'v1.3.2'
        self.manifest = {
            'schema': 1, 'candidateRunId': '45', 'publicCommitSha': self.sha, 'tag': self.tag,
            'updateType': 'regular', 'minFloor': 2075,
            'minFloorByAbi': {'arm64-v8a': 4075, 'armeabi-v7a': 3075}, 'policySha256': 'c' * 64,
            'apks': {'arm64-v8a': {'sha256': 'b' * 64, 'packageName': contract.PACKAGE,
                                   'versionName': '1.3.2', 'versionCode': 4076}},
        }
        self.receipt = copy.deepcopy(self.manifest)
        self.receipt['testedAt'] = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
        self.receipt['checks'] = {name: {'status': 'pass', 'count': 1} for name in contract.CHECKS}
        self.started = '2025-01-01T00:00:00Z'

    def test_regular_receipt_requires_smoke_results_and_exact_artifact(self):
        self.receipt['checks'] = {
            name: self.receipt['checks'][name] for name in contract.REGULAR_CHECKS
        }
        contract.verify_receipt(self.receipt, self.manifest, self.started)
        for key in contract.REGULAR_CHECKS:
            with self.subTest(key=key):
                receipt = copy.deepcopy(self.receipt)
                del receipt['checks'][key]
                with self.assertRaisesRegex(ValueError, 'Missing L3 checks'):
                    contract.verify_receipt(receipt, self.manifest, self.started)
        for status, count in [('blocked', 1), ('pass', 0), ('pass', True)]:
            self.receipt['checks']['first_manual_login'] = {'status': status, 'count': count}
            with self.assertRaisesRegex(ValueError, 'Invalid or failed'):
                contract.verify_receipt(self.receipt, self.manifest, self.started)
        self.receipt['checks']['first_manual_login'] = {'status': 'pass', 'count': 1}
        self.receipt['updateType'] = 'mandatory'
        with self.assertRaisesRegex(ValueError, 'does not match updateType'):
            contract.verify_receipt(self.receipt, self.manifest, self.started)
        self.receipt['updateType'] = 'regular'
        self.receipt['apks']['arm64-v8a']['sha256'] = 'c' * 64
        with self.assertRaisesRegex(ValueError, 'does not match candidate'):
            contract.verify_receipt(self.receipt, self.manifest, self.started)

    def test_mandatory_receipt_still_requires_the_full_device_matrix(self):
        self.manifest['updateType'] = self.receipt['updateType'] = 'mandatory'
        contract.verify_receipt(self.receipt, self.manifest, self.started)
        for key in contract.CHECKS - contract.REGULAR_CHECKS:
            with self.subTest(key=key):
                receipt = copy.deepcopy(self.receipt)
                del receipt['checks'][key]
                with self.assertRaisesRegex(ValueError, 'Missing L3 checks'):
                    contract.verify_receipt(receipt, self.manifest, self.started)

    def test_apk_records_hash_actual_bytes(self):
        with tempfile.TemporaryDirectory() as directory:
            for abi in contract.ABIS:
                (Path(directory) / f'app-{abi}-release.apk').write_bytes(b'first')
            badging = [f"package: name='{contract.PACKAGE}' versionCode='{2076 + offset}' "
                       f"versionName='1.3.2'\nnative-code: '{abi}'\n"
                       for abi, offset in contract.ABIS.items()]
            with patch.object(contract.subprocess, 'check_output', side_effect=badging * 2):
                first = contract.apk_records(directory, self.tag, 2076, 'aapt')
                (Path(directory) / 'app-arm64-v8a-release.apk').write_bytes(b'changed')
                second = contract.apk_records(directory, self.tag, 2076, 'aapt')
        self.assertNotEqual(first['arm64-v8a']['sha256'], second['arm64-v8a']['sha256'])
        self.assertEqual(first['armeabi-v7a'], second['armeabi-v7a'])

    def test_ci_requires_every_latest_exact_commit_job(self):
        run = {'head_sha': self.sha, 'head_branch': 'main', 'event': 'push',
               'path': '.github/workflows/ci.yml', 'head_repository': {'full_name': contract.PUBLIC},
               'status': 'completed', 'conclusion': 'success', 'id': 12, 'run_attempt': 2}
        jobs = [{'name': name, 'head_sha': self.sha, 'conclusion': 'success'} for name in contract.PUBLIC_CI_JOBS]
        with patch.object(contract, 'gh_api', side_effect=[{'workflow_runs': [run]}, {'jobs': jobs}]):
            contract.verify_ci(self.sha)
        jobs[0]['head_sha'] = 'b' * 40
        with patch.object(contract, 'gh_api', side_effect=[{'workflow_runs': [run]}, {'jobs': jobs}]):
            with self.assertRaisesRegex(ValueError, 'Missing successful exact-commit CI job'):
                contract.verify_ci(self.sha)
        newer = dict(run, id=13, status='in_progress', conclusion=None)
        with patch.object(contract, 'gh_api', return_value={'workflow_runs': [run, newer]}):
            with self.assertRaisesRegex(ValueError, 'Latest exact-commit CI did not succeed'):
                contract.verify_ci(self.sha)
        private_run = dict(run, head_branch='master', head_repository={'full_name': contract.PRIVATE})
        self.assertEqual({
            name for name in contract.PUBLIC_CI_JOBS if name.startswith('Flutter Test (shard ')
        }, {'Flutter Test (shard 1/2)', 'Flutter Test (shard 2/2)'})
        private_jobs = [
            {'name': name, 'head_sha': self.sha, 'conclusion': 'success'}
            for name in contract.PRIVATE_CI_JOBS
        ]
        with patch.object(contract, 'gh_api',
                          side_effect=[{'workflow_runs': [private_run]}, {'jobs': private_jobs}]) as api:
            contract.verify_ci(self.sha, contract.PRIVATE, 'master')
        self.assertIn(f'repos/{contract.PRIVATE}/actions/workflows/ci.yml/runs?branch=master&head_sha={self.sha}',
                      api.call_args_list[0].args[0])
        self.assertEqual({
            name for name in contract.PRIVATE_CI_JOBS if name.startswith('Flutter Test (shard ')
        }, {f'Flutter Test (shard {index}/5)' for index in range(1, 6)})
        for missing in ('Flutter Test (shard 5/5)', 'Android Debug APK And Native Tests'):
            job = next(job for job in private_jobs if job['name'] == missing)
            for invalid in (
                [entry for entry in private_jobs if entry != job],
                private_jobs + [job],
                [dict(entry, conclusion='failure') if entry == job else entry
                 for entry in private_jobs],
            ):
                with self.subTest(required=missing), patch.object(
                    contract, 'gh_api', side_effect=[{'workflow_runs': [private_run]}, {'jobs': invalid}]
                ), self.assertRaisesRegex(ValueError, re.escape(missing)):
                    contract.verify_ci(self.sha, contract.PRIVATE, 'master')

    def test_mandatory_intent_binds_target_and_floors(self):
        baseline = {'schemaVersion': 1, 'releaseTag': 'v1.3.1', 'updatedAt': self.started,
                    'minSupportedVersionCode': 2075,
                    'minSupportedVersionCodeByAbi': {'arm64-v8a': 4075, 'armeabi-v7a': 3075}}
        target = dict(baseline, releaseTag=self.tag, updatedAt='2025-01-02T00:00:00Z',
                      minSupportedVersionCode=2076)
        with patch.object(contract, 'read_json', side_effect=[baseline, target]):
            intent = contract.update_intent(self.tag, 2076, 'mandatory', 'proposal.json')
        self.assertEqual(intent['updateType'], 'mandatory')
        self.assertEqual(intent['minFloor'], 2076)
        with patch.object(contract, 'read_json', side_effect=[baseline, dict(target, minSupportedVersionCode=2075)]):
            with self.assertRaisesRegex(ValueError, 'must raise a floor'):
                contract.update_intent(self.tag, 2076, 'mandatory', 'proposal.json')

    def test_live_policy_rejects_mismatch_and_future_floor(self):
        baseline = {'schemaVersion': 1, 'releaseTag': 'v1.3.1', 'updatedAt': self.started,
                    'minSupportedVersionCode': 2075,
                    'minSupportedVersionCodeByAbi': {'arm64-v8a': 4075, 'armeabi-v7a': 3075}}
        with patch.object(contract, 'read_json', return_value=baseline), patch.object(
                contract, 'public_json', side_effect=[baseline, dict(baseline, minSupportedVersionCode=2076)]):
            with self.assertRaisesRegex(ValueError, 'does not match the release baseline'):
                contract.verify_live_policy(self.tag, 2076)
        with self.assertRaisesRegex(ValueError, 'Global policy floor exceeds'):
            contract.check_policy(dict(baseline, minSupportedVersionCode=2077), self.tag, 2076)
