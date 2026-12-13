#!/usr/bin/env python3
"""Validate the inputs shared by candidate, promotion and policy workflows."""

import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile

from datetime import datetime, timezone
from pathlib import Path

if __package__:
    from .ci.verification_evidence import verify as verify_evidence
else:
    from ci.verification_evidence import verify as verify_evidence

PUBLIC = 'CampusHub-JXU/ZJXU-CampusHub'
PRIVATE = 'FHfanshu/JXU-CampusHub'
ABIS = {'arm64-v8a': 2000, 'armeabi-v7a': 1000}
PACKAGE = 'edu.zjxu.jxucampushub'
POLICY_URLS = (
    'https://download.fhfanshu.xyz/update-policy.json',
    f'https://raw.githubusercontent.com/{PUBLIC}/main/update-policy.json',
    f'https://edgeone.gh-proxy.org/https://raw.githubusercontent.com/{PUBLIC}/main/update-policy.json',
)
# The public repository is licensed GPL-3.0; the private repository keeps its
# own "All Rights Reserved" LICENSE. Nothing may ever copy the private license
# into the public tree (root cause: 5273c864 clobbered the GPL-3.0 LICENSE).
PUBLIC_LICENSE = 'LICENSE'
GPL_MARKERS = ('GNU GENERAL PUBLIC LICENSE', 'Version 3, 29 June 2007')
PROPRIETARY_MARKERS = ('All Rights Reserved', 'proprietary and confidential')
# Third-party attribution texts legitimately quote upstream "All Rights
# Reserved" notices; they are not project license grants and stay exempt.
LICENSE_ATTRIBUTION_ALLOWLIST = frozenset({
    'NOTICE.txt',
    'packages/campus_captcha_ocr/THIRD_PARTY_NOTICES.md',
    'packages/campus_captcha_ocr/android/src/main/assets/captcha_ocr/THIRD_PARTY_NOTICES-onnxruntime.txt',
    'packages/campus_captcha_ocr/ios/campus_captcha_ocr/Sources/campus_captcha_ocr/Resources/THIRD_PARTY_NOTICES-onnxruntime.txt',
})
# The gate itself, its tests and the historical audit / recovery records quote
# the proprietary phrases describing the rule or the past incident; they are
# not license grants. The root LICENSE is exempt from the tree scan because
# `check_public_license` already enforces GPL-3.0 on it strictly.
LICENSE_SCAN_EXEMPT = frozenset({
    PUBLIC_LICENSE,
    'tools/release_contract.py',
    'tools/test_release_contract.py',
    'docs/audit-log.md',
})
LICENSE_SCAN_EXEMPT_PREFIXES = ('docs/recovery/',)
REGULAR_CHECKS = {'first_manual_login', 'academic_sso', 'schedule', 'grades'}
CHECKS = REGULAR_CHECKS | {
    'browser_comparison', 'exams', 'progress', 'campus_card', 'service_hall', 'second_classroom',
    'cold_start', 'warm_start', 'campus_network',
    'off_campus_network', 'cellular', 'vpn', 'release_install_migration',
}



def require(condition, message):
    if not condition:
        raise ValueError(message)


def read_json(path):
    return json.loads(Path(path).read_text(encoding='utf-8-sig'))


def utc(value):
    require(isinstance(value, str) and bool(re.fullmatch(
        r'\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ', value)), 'Expected UTC timestamp')
    return datetime.fromisoformat(value.replace('Z', '+00:00'))


def version(tag, pubspec='pubspec.yaml'):
    require(bool(re.fullmatch(r'v(0|[1-9]\d*)(\.(0|[1-9]\d*)){2}', tag)), 'Invalid release tag')
    matches = re.findall(r'^version:[ \t]*([\d.]+)\+([1-9]\d*)[ \t]*$',
                         Path(pubspec).read_text(encoding='utf-8'), re.MULTILINE)
    require(len(matches) == 1 and matches[0][0] == tag[1:], 'Tag does not match pubspec version')
    return int(matches[0][1])


def parse_policy(policy):
    require(isinstance(policy, dict) and type(policy.get('schemaVersion')) is int
            and policy['schemaVersion'] == 1, 'Invalid policy schema')
    require(isinstance(policy.get('releaseTag'), str) and bool(re.fullmatch(
        r'v(0|[1-9]\d*)(\.(0|[1-9]\d*)){2}', policy['releaseTag'])), 'Invalid policy releaseTag')
    floors = policy.get('minSupportedVersionCodeByAbi')
    require(isinstance(floors, dict) and set(floors) == set(ABIS), 'Policy must name both ABI floors')
    for value in [policy.get('minSupportedVersionCode'), *floors.values()]:
        require(type(value) is int and 0 <= value <= 2_100_000_000, 'Invalid policy floor')
    utc(policy.get('updatedAt'))
    return policy


def check_policy(policy, tag, code):
    parse_policy(policy)
    require(policy['minSupportedVersionCode'] <= code, 'Global policy floor exceeds release build')
    for abi, offset in ABIS.items():
        require(policy['minSupportedVersionCodeByAbi'][abi] <= code + offset,
                f'{abi} policy floor exceeds release build')
    require(tuple(map(int, policy['releaseTag'][1:].split('.'))) <= tuple(map(int, tag[1:].split('.'))),
            'Policy points to a future release')


def apk_records(directory, tag, code, aapt):
    records = {}
    for abi, offset in ABIS.items():
        apk = Path(directory) / f'app-{abi}-release.apk'
        with apk.open('rb') as stream:
            digest = hashlib.file_digest(stream, 'sha256').hexdigest()
        badging = subprocess.check_output([aapt, 'dump', 'badging', str(apk)], text=True, encoding='utf-8')
        identity = re.search(r"^package: name='([^']+)' versionCode='(\d+)' versionName='([^']+)'", badging, re.M)
        native = re.search(r'^native-code: (.+)$', badging, re.M)
        require(identity and identity.groups() == (PACKAGE, str(code + offset), tag[1:])
                and native and native[1].strip() == f"'{abi}'", f'Unexpected APK identity for {abi}')
        records[abi] = {'sha256': digest, 'packageName': PACKAGE, 'versionName': tag[1:], 'versionCode': code + offset}
    return records


def policy_digest(policy):
    return hashlib.sha256(json.dumps(policy, sort_keys=True).encode()).hexdigest()


def update_intent(tag, code, update_type, proposal_path):
    require(update_type in ('regular', 'mandatory'), 'Invalid updateType')
    baseline = read_json('update-policy.json')
    check_policy(baseline, tag, code)
    policy = baseline if update_type == 'regular' else read_json(proposal_path)
    check_policy(policy, tag, code)
    if update_type == 'mandatory':
        require(policy['releaseTag'] == tag and baseline['releaseTag'] != tag,
                'Mandatory update must target the candidate release')
        require(utc(policy['updatedAt']) > utc(baseline['updatedAt']), 'Mandatory policy timestamp must advance')
        require(policy['minSupportedVersionCode'] >= baseline['minSupportedVersionCode']
                and all(policy['minSupportedVersionCodeByAbi'][abi] >= baseline['minSupportedVersionCodeByAbi'][abi]
                        for abi in ABIS), 'Mandatory update cannot lower floors')
        require(policy['minSupportedVersionCode'] > baseline['minSupportedVersionCode']
                or policy['minSupportedVersionCodeByAbi'] != baseline['minSupportedVersionCodeByAbi'],
                'Mandatory update must raise a floor')
    return {'updateType': update_type, 'minFloor': policy['minSupportedVersionCode'],
            'minFloorByAbi': policy['minSupportedVersionCodeByAbi'],
            'policySha256': policy_digest(policy)}


def candidate(run_id, sha, tag, directory, aapt, update_type, proposal_path, build_run_id):
    require(bool(re.fullmatch(r'[1-9]\d*', run_id)), 'Invalid candidate run ID')
    require(bool(re.fullmatch(r'[0-9a-f]{40}', sha)), 'Invalid public commit SHA')
    require(bool(re.fullmatch(r'[1-9]\d*', build_run_id)), 'Invalid build run ID')
    code = version(tag)
    return {'schema': 2, 'candidateRunId': run_id, 'buildRunId': build_run_id, 'publicCommitSha': sha, 'tag': tag,
            **update_intent(tag, code, update_type, proposal_path),
            'apks': apk_records(directory, tag, code, aapt)}


def unsigned_manifest(tag, sha, directory):
    version(tag)
    require(bool(re.fullmatch(r'[0-9a-f]{40}', sha)), 'Invalid public commit SHA')
    apks = {}
    for abi in ABIS:
        with (Path(directory) / f'app-{abi}-release.apk').open('rb') as stream:
            apks[abi] = hashlib.file_digest(stream, 'sha256').hexdigest()
    return {'schema': 1, 'tag': tag, 'publicCommitSha': sha, 'apks': apks}


def stage_source(tag, public_sha, private_sha):
    verify_public_tree()
    verify_public_license()
    actual = subprocess.check_output(['git', 'rev-parse', 'HEAD'], encoding='utf-8').strip()
    require(actual == public_sha, 'Public checkout differs from requested SHA')
    require(bool(re.fullmatch(r'[0-9a-f]{40}', public_sha)), 'Invalid public commit SHA')
    tip = gh_api(f'repos/{PUBLIC}/git/ref/heads/main')['object']['sha']
    comparison = gh_api(f'repos/{PUBLIC}/compare/{public_sha}...{tip}')['status']
    require(comparison in ('ahead', 'identical'), 'Public source is outside main history')
    verify_ci(public_sha)
    verify_ci(private_sha, PRIVATE, 'master')
    check_policy(read_json('update-policy.json'), tag, version(tag))


def verify_policy_authorization(run_id, tag, sha, proposal, release):
    require(bool(re.fullmatch(r'[1-9]\d*', run_id)), 'A verified mandatory promotion run ID is required')
    run = gh_api(f'repos/{PRIVATE}/actions/runs/{run_id}')
    require(run['head_repository']['full_name'] == PRIVATE and run['head_branch'] == 'master'
            and run['event'] == 'workflow_dispatch' and run['path'] == '.github/workflows/release-promote.yml'
            and run['status'] == 'completed' and run['conclusion'] == 'success', 'Untrusted policy authorization run')
    verify_ci(run['head_sha'], PRIVATE, 'master')
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run(['gh', 'run', 'download', run_id, '--repo', PRIVATE,
                        '--name', f'policy-authorization-{run["run_attempt"]}', '--dir', tmp], check=True)
        manifest = read_json(Path(tmp) / 'release-manifest.json')
    require(manifest['schema'] == 2 and manifest['tag'] == tag and manifest['publicCommitSha'] == sha
            and manifest['updateType'] == 'mandatory' and manifest['policySha256'] == policy_digest(proposal),
            'Policy differs from the promoted mandatory candidate')
    for abi in ABIS:
        require(manifest['apks'][abi]['sha256'] == release[f'JXU-CampusHub-{tag}-{abi}.apk'],
                'Published APK differs from mandatory policy authorization')


def download_stage(stage, run_id, sha, directory):
    require(stage in ('unsigned', 'signed'), 'Unknown candidate stage')
    require(bool(re.fullmatch(r'[1-9]\d*', run_id)), 'Invalid candidate stage run ID')
    path = 'candidate-build.yml' if stage == 'unsigned' else 'sign-candidate.yml'
    run = gh_api(f'repos/{PRIVATE}/actions/runs/{run_id}')
    require(run['head_repository']['full_name'] == PRIVATE and run['head_branch'] == 'master'
            and run['head_sha'] == sha and run['event'] == 'workflow_dispatch'
            and run['path'] == f'.github/workflows/{path}' and run['status'] == 'completed'
            and run['conclusion'] == 'success', f'Untrusted {stage} candidate run')
    destination = Path(directory)
    destination.mkdir(parents=True, exist_ok=True)
    require(not any(destination.iterdir()), 'Candidate destination must be empty')
    subprocess.run(['gh', 'run', 'download', run_id, '--repo', PRIVATE,
                    '--name', f'{stage}-candidate-{run["run_attempt"]}', '--dir', str(destination)], check=True)
    expected = {f'app-{abi}-release.apk' for abi in ABIS} | {
        'unsigned-manifest.json' if stage == 'unsigned' else 'release-manifest.json'}
    require({entry.name for entry in destination.iterdir()} == expected, f'Unexpected {stage} candidate contents')
    if stage == 'signed':
        utc(run['run_started_at'])
        with open(os.environ['GITHUB_ENV'], 'a', encoding='utf-8') as env_file:
            print(f'CANDIDATE_STARTED_AT={run["run_started_at"]}', file=env_file)


def verify_receipt(receipt, manifest, run_started):
    require(isinstance(receipt, dict) and set(receipt) == manifest.keys() | {'testedAt', 'checks'},
            'Invalid L3 receipt fields')
    for key in manifest.keys() - {'apks'}:
        require(receipt.get(key) == manifest[key], f'L3 receipt does not match {key}')
    require(type(receipt['schema']) is int, 'Invalid L3 receipt schema')
    require(utc(run_started) <= utc(receipt.get('testedAt')) <= datetime.now(timezone.utc),
            'L3 timestamp must be between candidate start and promotion')
    checks = receipt['checks']
    require(isinstance(checks, dict), 'Invalid L3 checks')
    required_checks = REGULAR_CHECKS if manifest['updateType'] == 'regular' else CHECKS
    missing = required_checks - checks.keys()
    require(not missing, f'Missing L3 checks: {", ".join(sorted(missing))}')
    require(checks.keys() <= CHECKS, 'Unexpected L3 checks')
    for name, result in checks.items():
        require(isinstance(result, dict) and set(result) == {'status', 'count'}
                and result['status'] == 'pass' and type(result['count']) is int and result['count'] > 0,
                f'Invalid or failed L3 check: {name}')
    apks = receipt.get('apks')
    require(isinstance(apks, dict) and 'arm64-v8a' in apks and apks.keys() <= ABIS.keys(),
            'L3 receipt requires the tested arm64-v8a APK')
    for abi, record in apks.items():
        require(record == manifest['apks'][abi], f'L3 APK does not match candidate for {abi}')


def gh_api(path):
    return json.loads(subprocess.check_output(['gh', 'api', path], encoding='utf-8'))


def verify_ci(sha, repo=PUBLIC, branch='main'):
    require(bool(re.fullmatch(r'[0-9a-f]{40}', sha)), 'Invalid CI commit SHA')
    path = f'repos/{repo}/actions'
    runs = gh_api(f'{path}/workflows/ci.yml/runs?branch={branch}&head_sha={sha}&per_page=100')['workflow_runs']
    runs = [run for run in runs if run['head_sha'] == sha and run['head_branch'] == branch
            and run['event'] == 'workflow_dispatch' and run['path'] == '.github/workflows/ci.yml'
            and run['head_repository']['full_name'] == repo]
    require(bool(runs), f'No {repo}@{branch} CI run for the exact commit')
    run = max(runs, key=lambda result: result['id'])
    require(run['status'] == 'completed' and run['conclusion'] == 'success', 'Latest exact-commit CI did not succeed')
    jobs = gh_api(f"{path}/runs/{run['id']}/attempts/{run['run_attempt']}/jobs?per_page=100")['jobs']
    require(repo in (PUBLIC, PRIVATE), f'Unknown CI job topology for {repo}')
    gates = [job for job in jobs if job['name'] == 'Verify Gate']
    require(len(gates) == 1 and gates[0]['head_sha'] == sha and gates[0]['conclusion'] == 'success',
            'Missing successful exact-commit Verify Gate')
    with tempfile.TemporaryDirectory() as tmp:
        artifact = f'verification-evidence-{run["run_attempt"]}'
        subprocess.run(['gh', 'run', 'download', str(run['id']), '--repo', repo,
                        '--name', artifact, '--dir', tmp], check=True)
        evidence = read_json(Path(tmp) / 'verification-evidence.json')
    require(verify_evidence(evidence, sha, run['id'], run['run_attempt']),
            'Exact-commit verification evidence rejected')
    print(f'Verified {repo}@{branch} exact-commit CI run {run["id"]} attempt {run["run_attempt"]}')


def verify_public_tree():
    names = subprocess.check_output(['git', 'ls-tree', '-r', '-z', '--name-only', 'HEAD'],
                                    encoding='utf-8').split('\0')
    blocked = re.compile(
        r'(^|/)(?:\.env[^/]*|\.cloudflare|\.ocr_work|\.release-private|handoff\.md|'
        r'(?:key|keystore)\.properties|google-services\.json|[^/]+\.(?:jks|keystore|p12|pem|key)|'
        r'(?:l3[-_]receipt|release[-_]manifest)\.json)(?:/|$)', re.I)
    require(not any(blocked.search(path) for path in names),
            'Public tree contains a local credential or acceptance artifact path')
    hits = subprocess.run(['git', 'grep', '-I', '-l', '-E',
                           '^-----BEGIN ([A-Z0-9]+ )*PRIVATE KEY-----|gh[pousr]_[A-Za-z0-9]{36,}|'
                           'github_pat_[A-Za-z0-9_]{60,}|(AKIA|ASIA)[A-Z0-9]{16}', 'HEAD', '--'],
                          stdout=subprocess.DEVNULL, check=False)
    require(hits.returncode == 1, 'Public tree secret scan flagged content or failed')


def check_public_license(text):
    for marker in GPL_MARKERS:
        require(marker in text, 'Public LICENSE lost its GPL-3.0 header marker')
    for marker in PROPRIETARY_MARKERS:
        require(marker not in text,
                'Public LICENSE carries a proprietary claim; the public repo is GPL-3.0')


def verify_public_license():
    """Pin the public checkout to the GPL-3.0 LICENSE (anti-privatization gate)."""
    names = subprocess.check_output(['git', 'ls-tree', '-r', '-z', '--name-only', 'HEAD'],
                                    encoding='utf-8').split('\0')
    require(PUBLIC_LICENSE in names, 'Public tree has no LICENSE; the public repo must stay GPL-3.0')
    check_public_license(read_public_license())
    scan_proprietary_markers()


def read_public_license():
    return subprocess.check_output(['git', 'show', f'HEAD:{PUBLIC_LICENSE}'], encoding='utf-8')


def scan_proprietary_markers():
    """Reject proprietary claims in every tracked file outside the exemptions.

    Only the gate itself, its tests, historical audit / recovery records and
    third-party attribution texts may quote the phrases; README, sources,
    configs and every other path stay strictly blocked.
    """
    pattern = '|'.join(re.escape(marker) for marker in PROPRIETARY_MARKERS)
    hits = subprocess.run(['git', 'grep', '-z', '-I', '-l', '-E', pattern, 'HEAD', '--'],
                          stdout=subprocess.PIPE, check=False)
    require(hits.returncode in (0, 1), 'Public license scan failed')
    flagged = {entry.removeprefix('HEAD:') for entry in hits.stdout.decode('utf-8').split('\0') if entry}
    unexpected = {
        path for path in flagged
        if path not in LICENSE_ATTRIBUTION_ALLOWLIST
        and path not in LICENSE_SCAN_EXEMPT
        and not path.startswith(LICENSE_SCAN_EXEMPT_PREFIXES)
    }
    require(not unexpected,
            'Proprietary license language outside the attribution allowlist: '
            + ', '.join(sorted(unexpected)))


def public_json(url):
    return json.loads(subprocess.check_output([
        'curl', '-fsSL', '--proto', '=https', '--proto-redir', '=https',
        '--retry', '2', '--connect-timeout', '15', '--max-time', '30', url,
    ]))


def verify_live_policy(tag, code, target=None):
    baseline = read_json('update-policy.json')
    check_policy(baseline, tag, code)
    for url in POLICY_URLS:
        remote = public_json(url)
        check_policy(remote, tag, code)
        require(remote == baseline or remote == target, 'Public policy does not match the release baseline')
    release = gh_api(f'repos/{PUBLIC}/releases/tags/{baseline["releaseTag"]}')
    digests = released_apks(release, baseline['releaseTag'])
    for name in digests:
        subprocess.run(['curl', '-fsSLI', '--proto', '=https', '--proto-redir', '=https',
                        '--connect-timeout', '15', '--max-time', '30', '-o', os.devnull,
                        f'https://github.com/{PUBLIC}/releases/download/{baseline["releaseTag"]}/{name}'],
                       check=True)
    return baseline['releaseTag']


def released_apks(release, tag):
    require(release['tag_name'] == tag and not release['draft'] and not release['prerelease'],
            'Policy requires a published stable release')
    digests = {}
    for abi in ABIS:
        name = f'JXU-CampusHub-{tag}-{abi}.apk'
        matches = [asset for asset in release['assets'] if asset['name'] == name]
        require(len(matches) == 1 and matches[0]['state'] == 'uploaded' and matches[0]['size'] > 0,
                f'Missing published APK {name}')
        digest = matches[0].get('digest')
        require(isinstance(digest, str) and bool(re.fullmatch(r'sha256:[0-9a-f]{64}', digest)),
                f'Missing GitHub digest for {name}')
        digests[name] = digest.removeprefix('sha256:')
    return digests


def main():
    if sys.argv[1:] == ['public-tree']:
        verify_public_tree()
        return
    if sys.argv[1:] == ['public-license']:
        verify_public_license()
        return
    if sys.argv[1:] == ['public-policy-sync']:
        baseline = parse_policy(read_json('update-policy.json'))
        require(baseline == parse_policy(public_json(POLICY_URLS[0])),
                'Public policy may be synced only after the same policy is live on R2')
        return
    mode, tag, *args = sys.argv[1:]
    if mode == 'ci':
        verify_ci(tag)
    elif mode == 'private-ci':
        verify_ci(tag, PRIVATE, 'master')
    elif mode == 'stage-source':
        stage_source(tag, *args)
    elif mode == 'download-stage':
        download_stage(tag, *args)
    elif mode in ('unsigned-manifest', 'verify-unsigned'):
        sha, directory = args
        manifest = unsigned_manifest(tag, sha, directory)
        path = Path(directory) / 'unsigned-manifest.json'
        if mode == 'unsigned-manifest':
            path.write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
        else:
            require(read_json(path) == manifest, 'Unsigned candidate bytes differ from manifest')
    elif mode == 'baseline':
        check_policy(read_json('update-policy.json'), tag, version(tag))
    elif mode == 'live':
        code = version(tag)
        update_type, proposal_path = args if args else ('regular', '')
        update_intent(tag, code, update_type, proposal_path)
        target = read_json(proposal_path) if update_type == 'mandatory' else None
        active = verify_live_policy(tag, code, target)
        with open(os.environ['GITHUB_ENV'], 'a', encoding='utf-8') as env_file:
            print(f'ACTIVE_POLICY_TAG={active}', file=env_file)
    elif mode == 'policy':
        proposal = read_json(args[0])
        check_policy(proposal, tag, version(tag))
        require(proposal['releaseTag'] == tag, 'Policy releaseTag must match published tag')
        for url in POLICY_URLS:
            live = parse_policy(public_json(url))
            require(proposal == live or utc(proposal['updatedAt']) > utc(live['updatedAt']),
                    'Policy updatedAt must advance for a changed policy')
            if url == POLICY_URLS[0]:
                raising = proposal['minSupportedVersionCode'] > live['minSupportedVersionCode'] or any(
                    proposal['minSupportedVersionCodeByAbi'][abi] > live['minSupportedVersionCodeByAbi'][abi]
                    for abi in ABIS)
                if raising:
                    require(os.environ.get('MANDATORY_APPROVED') == tag,
                            'Raising floors requires the protected approval for this tag')
        release = gh_api(f'repos/{PUBLIC}/releases/tags/{tag}')
        digests = released_apks(release, tag)
        if raising or os.environ.get('PROMOTION_RUN_ID'):
            require(os.environ.get('MANDATORY_APPROVED') == tag, 'Missing protected approval for the tag')
            sha = subprocess.check_output(['git', 'rev-parse', 'HEAD'], encoding='utf-8').strip()
            verify_policy_authorization(os.environ.get('PROMOTION_RUN_ID', ''), tag, sha, proposal, digests)
        for name, digest in digests.items():
            print(f'{digest}  {name}')
    else:
        run_id, sha, directory, aapt, update_type, proposal_path = args[:6]
        path = Path(directory) / 'release-manifest.json'
        build_run_id = args[6] if mode == 'candidate' else read_json(path)['buildRunId']
        manifest = candidate(run_id, sha, tag, directory, aapt, update_type, proposal_path, build_run_id)
        if mode == 'candidate':
            path.write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
        else:
            require(mode == 'promote' and read_json(path) == manifest, 'Candidate APKs differ from manifest')
            verify_receipt(json.loads(os.environ['L3_RELEASE_RECEIPT']), manifest, args[6])
            print('Verified trusted L3 receipt and candidate APK identities and SHA-256')


if __name__ == '__main__':
    try:
        main()
    except (ValueError, OSError, KeyError, TypeError, subprocess.CalledProcessError) as exc:
        # JSON errors can contain receipt data, so never print their input.
        sys.exit(f'Release contract rejected input: {exc}' if not isinstance(exc, json.JSONDecodeError)
                 else 'Release contract rejected malformed JSON')
