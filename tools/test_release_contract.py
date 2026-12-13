import copy
import os
import subprocess
import tempfile
import re
import unittest
from contextlib import contextmanager
from datetime import datetime, timezone
from pathlib import Path
from unittest.mock import Mock, patch

from tools import release_contract as contract
from tools.ci.verification_evidence import REQUIRED, COUNTED, STATUSES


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

    def test_ci_requires_latest_dispatch_gate_and_complete_exact_evidence(self):
        run = {'head_sha': self.sha, 'head_branch': 'main', 'event': 'workflow_dispatch',
               'path': '.github/workflows/ci.yml', 'head_repository': {'full_name': contract.PUBLIC},
               'status': 'completed', 'conclusion': 'success', 'id': 12, 'run_attempt': 2}
        jobs = [{'name': 'Verify Gate', 'head_sha': self.sha, 'conclusion': 'success'}]
        suites = {name: {'status': 'PASS'} for name in REQUIRED}
        for name in COUNTED:
            suites[name]['counts'] = dict.fromkeys(STATUSES, 0) | {'PASS': 1}
        evidence = {'schema': 1, 'sha': self.sha, 'profile': 'full', 'runId': '12',
                    'attempt': '2', 'gate': 'PASS', 'suites': suites}
        with patch.object(contract, 'gh_api', side_effect=[{'workflow_runs': [run]}, {'jobs': jobs}]) as api, \
                patch.object(contract.subprocess, 'run') as download, \
                patch.object(contract, 'read_json', return_value=evidence):
            contract.verify_ci(self.sha)
        self.assertIn('/runs/12/attempts/2/jobs?', api.call_args_list[1].args[0])
        self.assertIn('verification-evidence-2', download.call_args.args[0])
        with patch.object(contract, 'gh_api', side_effect=[{'workflow_runs': [dict(run, event='push')]}, {'jobs': jobs}]), \
                patch.object(contract.subprocess, 'run'), patch.object(contract, 'read_json', return_value=evidence):
            contract.verify_ci(self.sha)
        for event in ('pull_request',):
            with self.subTest(event=event), patch.object(contract, 'gh_api', return_value={
                'workflow_runs': [dict(run, event=event)],
            }), self.assertRaisesRegex(ValueError, 'No .* exact commit'):
                contract.verify_ci(self.sha)
        newer = dict(run, id=13, status='in_progress', conclusion=None)
        with patch.object(contract, 'gh_api', return_value={'workflow_runs': [run, newer]}):
            with self.assertRaisesRegex(ValueError, 'Latest exact-commit CI did not succeed'):
                contract.verify_ci(self.sha)
        for invalid in ([], jobs * 2, [dict(jobs[0], head_sha='b' * 40)],
                        [dict(jobs[0], conclusion='skipped')]):
            with patch.object(contract, 'gh_api', side_effect=[{'workflow_runs': [run]}, {'jobs': invalid}]), \
                    self.assertRaisesRegex(ValueError, 'Missing successful exact-commit Verify Gate'):
                contract.verify_ci(self.sha)
        for status in ('FAIL', 'SKIP', 'NOT_RUN'):
            invalid = copy.deepcopy(evidence)
            invalid['suites']['flutter-1']['counts'][status] = 1
            with patch.object(contract, 'gh_api', side_effect=[{'workflow_runs': [run]}, {'jobs': jobs}]), \
                    patch.object(contract.subprocess, 'run'), patch.object(contract, 'read_json', return_value=invalid), \
                    self.assertRaisesRegex(ValueError, 'verification evidence rejected'):
                contract.verify_ci(self.sha)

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

    GPL_LICENSE = ('                    GNU GENERAL PUBLIC LICENSE\n'
                   '                       Version 3, 29 June 2007\n\n'
                   'Copyright (C) 2007 Free Software Foundation, Inc. <https://fsf.org/>\n')
    PRIVATE_LICENSE_FRAGMENT = (
        'All Rights Reserved\n\nCopyright (c) 2026 FHfanshu\n\n'
        'This software and associated documentation files (the "Software") are the\n'
        'proprietary and confidential information of FHfanshu.\n')

    def test_public_license_marker_contract(self):
        contract.check_public_license(self.GPL_LICENSE)
        with self.assertRaisesRegex(ValueError, 'GPL-3.0 header marker'):
            contract.check_public_license('GNU GENERAL PUBLIC LICENSE\n\nVersion 2 text only\n')
        with self.assertRaisesRegex(ValueError, 'proprietary claim'):
            contract.check_public_license(self.GPL_LICENSE + '\nAll Rights Reserved\n')
        with self.assertRaisesRegex(ValueError, 'GPL-3.0 header marker'):
            contract.check_public_license(self.PRIVATE_LICENSE_FRAGMENT)

    def test_verify_public_license_walks_tree(self):
        tree = ('LICENSE\0NOTICE.txt\0README.md\0'
                'packages/campus_captcha_ocr/THIRD_PARTY_NOTICES.md\0')
        allowlisted = (b'HEAD:NOTICE.txt\0'
                       b'HEAD:packages/campus_captcha_ocr/THIRD_PARTY_NOTICES.md\0')
        with patch.object(contract.subprocess, 'check_output', side_effect=[tree, self.GPL_LICENSE]), \
                patch.object(contract.subprocess, 'run',
                             return_value=Mock(returncode=0, stdout=allowlisted)):
            contract.verify_public_license()
        dirty = (b'HEAD:docs/audit-log.md\0'
                 b'HEAD:docs/recovery/retro.md\0HEAD:tools/release_contract.py\0'
                 b'HEAD:tools/test_release_contract.py\0'
                 b'HEAD:LICENSE\0' + allowlisted)
        with patch.object(contract.subprocess, 'check_output', side_effect=[tree, self.GPL_LICENSE]), \
                patch.object(contract.subprocess, 'run', return_value=Mock(returncode=0, stdout=dirty)):
            contract.verify_public_license()
        with patch.object(contract.subprocess, 'check_output', return_value='NOTICE.txt\0README.md\0'), \
                patch.object(contract.subprocess, 'run') as scan, \
                self.assertRaisesRegex(ValueError, 'has no LICENSE'):
            contract.verify_public_license()
        scan.assert_not_called()
        with patch.object(contract.subprocess, 'check_output', side_effect=[tree, self.PRIVATE_LICENSE_FRAGMENT]), \
                patch.object(contract.subprocess, 'run') as scan, \
                self.assertRaisesRegex(ValueError, 'GPL-3.0 header marker'):
            contract.verify_public_license()
        scan.assert_not_called()
        with patch.object(contract.subprocess, 'check_output', side_effect=[tree, self.GPL_LICENSE]), \
                patch.object(contract.subprocess, 'run', return_value=Mock(returncode=128)), \
                self.assertRaisesRegex(ValueError, 'scan failed'):
            contract.verify_public_license()

    def test_repository_tree_scan_has_no_false_positives(self):
        # 真实仓库 HEAD、真实 git grep：门禁自身 / 测试 / 历史审计与复盘文档 /
        # 第三方署名文件被精确豁免，其余文件零误报。
        contract.scan_proprietary_markers()

    def test_temp_tree_blocks_claims_outside_the_exemptions(self):
        with tempfile.TemporaryDirectory() as directory:
            _write(directory, 'LICENSE', self.GPL_LICENSE)
            _write(directory, 'README.md', '# CampusHub\n')
            _write(directory, 'lib/app.dart', 'void main() {}\n')
            _write(directory, 'tools/release_contract.py', self.PRIVATE_LICENSE_FRAGMENT)
            _write(directory, 'tools/test_release_contract.py', self.PRIVATE_LICENSE_FRAGMENT)
            _write(directory, 'docs/audit-log.md', self.PRIVATE_LICENSE_FRAGMENT)
            _write(directory, 'docs/recovery/retro.md', self.PRIVATE_LICENSE_FRAGMENT)
            _write(directory, 'NOTICE.txt', self.PRIVATE_LICENSE_FRAGMENT)
            _git(directory, 'init', '-q')
            _git(directory, 'add', '-A')
            _git(directory, 'commit', '-q', '-m', 'seed')
            with _chdir(directory):
                contract.verify_public_license()

            _write(directory, 'README.md', 'private\n\n' + self.PRIVATE_LICENSE_FRAGMENT)
            _git(directory, 'add', '-A')
            _git(directory, 'commit', '-q', '-m', 'pollute readme')
            with _chdir(directory), self.assertRaisesRegex(ValueError, 'README.md'):
                contract.verify_public_license()

            _write(directory, 'README.md', '# CampusHub\n')
            _write(directory, 'lib/app.dart', '// ' + self.PRIVATE_LICENSE_FRAGMENT)
            _git(directory, 'add', '-A')
            _git(directory, 'commit', '-q', '-m', 'pollute source')
            with _chdir(directory), self.assertRaisesRegex(ValueError, 'lib/app.dart'):
                contract.verify_public_license()


def _write(root, relative, text):
    path = Path(root) / relative
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding='utf-8')


def _git(root, *args):
    environment = os.environ | {
        'GIT_AUTHOR_NAME': 'License Gate Test',
        'GIT_AUTHOR_EMAIL': 'license-gate@example.com',
        'GIT_COMMITTER_NAME': 'License Gate Test',
        'GIT_COMMITTER_EMAIL': 'license-gate@example.com',
    }
    subprocess.run(['git', *args], cwd=root, check=True, capture_output=True, env=environment)


@contextmanager
def _chdir(path):
    previous = os.getcwd()
    os.chdir(path)
    try:
        yield
    finally:
        os.chdir(previous)
