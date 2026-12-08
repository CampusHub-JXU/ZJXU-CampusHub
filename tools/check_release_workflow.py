#!/usr/bin/env python3
"""Static guards for the release workflow (single source of truth).

Called from both `.github/workflows/ci.yml` (job `workflow-smoke`) and
`tools/ci_test.ps1` so the two entry points can no longer drift apart.
Run from anywhere; paths resolve relative to the repository root.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WORKFLOW = ROOT / ".github" / "workflows" / "release-to-public-github.yml"
POLICY_WORKFLOW = ROOT / ".github" / "workflows" / "publish-update-policy.yml"
APP_GRADLE = ROOT / "android" / "app" / "build.gradle.kts"

# (pattern, failure message) - every pattern must match the workflow.
REQUIRED = [
    (r"PUBLIC_GH_REPO:\s*ZJXU-CampusHub", "Release workflow does not target CampusHub-JXU/ZJXU-CampusHub"),
    (r"PUBLIC_TARGET_BRANCH:\s*main", "Release workflow does not target the public main branch"),
    (r"gh release upload", "Release workflow does not upload an APK to a GitHub release"),
    (r"Release tag must match vX\.Y\.Z", "Release workflow does not validate the release tag format"),
    (r"EXPECTED_RELEASE_CERT_SHA256:", "Release workflow does not pin the expected release certificate"),
    (r"apksigner.*verify --print-certs", "Release workflow does not verify the APK signing certificate"),
    (r"Missing required release secrets", "Release workflow does not guard required release secrets"),
    (r"R8 removed ai\.onnxruntime\.TensorInfo", "Release workflow lost the ORT R8 dex gate"),
    (r"jni_classes=\"TensorInfo OnnxTensor OnnxValue OrtException SequenceInfo MapInfo OnnxMap OnnxSequence "
     r"OnnxSparseTensor OnnxModelMetadata NodeInfo\"",
     "Release workflow lost the full ORT JNI class list in the dex gate"),
    (r"lib/\$\{abi\}/libonnxruntime4j_jni\.so", "Release workflow no longer checks the ORT JNI library is packaged"),
    (r"assets/captcha_ocr/common_old_alnum\.ort", "Release workflow no longer checks the .ort captcha model is packaged"),
    (r"ORT_MINIMAL_LIB_MAX_KIB:\s*\"\d+\"", "Release workflow lost the minimal ORT native size ceiling"),
    (r"public_commit_sha", "Release workflow does not accept audited public_commit_sha"),
    (r"repository:\s*CampusHub-JXU/ZJXU-CampusHub", "Release workflow does not checkout CampusHub-JXU/ZJXU-CampusHub"),
    (r"ref:\s*\$\{\{\s*env\.PUBLIC_COMMIT_SHA\s*\}\}", "Release workflow does not pin checkout to env.PUBLIC_COMMIT_SHA"),
    (r"generate_deltas\.py", "Release workflow does not generate verified APK delta patches"),
    (r"HDIFFPATCH_SHA256:", "Release workflow does not pin the HDiffPatch download SHA-256"),
    (r"sha256sum -c -", "Release workflow does not verify the HDiffPatch zip with sha256sum -c"),
    (
        r"Policy floor \$\{policy_floor\} is not ahead of build",
        "Release workflow does not gate the mandatory-update policy against the build it publishes",
    ),
]

# (pattern, failure message) - none of these may match the workflow.
FORBIDDEN = [
    (r"using debug signing|请先卸载旧版本", "Release workflow still allows a destructive or incompatible upgrade path"),
    (r"GITEE_TOKEN|GITEE_REPO|gitee\.com", "Release workflow still contains Gitee publishing references"),
    (r"FHfanshu/shuatipwa|sync_shuati_pwa\.ps1", "Release workflow still depends on external shuatipwa checkout/sync (#114)"),
]


PUBLISH_STEP = "Publish GitHub release to public repository"
DELTA_GENERATE_STEP = "Generate and verify APK delta patches"
DELTA_PUBLISH_STEP = "Publish delta assets to GitHub release"
DELTA_VERIFY_STEP = "Verify published delta assets"
R2_UPLOAD_STEP = "Upload APKs to Cloudflare R2 (best effort)"
R2_MARKER_STEP = "Reconcile R2 mirror marker on public release"
R2_PRUNE_STEP = "Prune old R2 versions (best effort)"
SUMMARY_STEP = "Summarize release distribution"
R2_MARKER_ASSET = "r2-mirror.json"
APK_CONTENT_TYPE = "application/vnd.android.package-archive"

# R2 step env keys that must be wired to `${{ secrets.<name> }}` and never to a
# literal value: (env key, secret name).
R2_SECRET_ENV = [
    ("R2_ACCOUNT_ID", "R2_ACCOUNT_ID"),
    ("R2_BUCKET", "R2_BUCKET"),
    ("AWS_ACCESS_KEY_ID", "R2_ACCESS_KEY_ID"),
    ("AWS_SECRET_ACCESS_KEY", "R2_SECRET_ACCESS_KEY"),
]

STEP_HEADER = re.compile(r"^      - name: (.+?)\s*$", re.MULTILINE)
XTRACE = re.compile(r"^\s*set\s+-[a-zA-Z]*x", re.MULTILINE)


def split_steps(content: str) -> list[tuple[str, str]]:
    """Return [(step name, step text)] for every `      - name:` step."""
    matches = list(STEP_HEADER.finditer(content))
    steps: list[tuple[str, str]] = []
    for index, match in enumerate(matches):
        end = matches[index + 1].start() if index + 1 < len(matches) else len(content)
        steps.append((match.group(1), content[match.start():end]))
    return steps


def check_r2_mirror(content: str) -> list[str]:
    """Guards for the best-effort Cloudflare R2 mirror (issue #102)."""
    errors: list[str] = []
    steps = split_steps(content)
    names = [name for name, _ in steps]
    bodies = dict(steps)

    for required in (PUBLISH_STEP, R2_UPLOAD_STEP, R2_MARKER_STEP, SUMMARY_STEP):
        if required not in bodies:
            errors.append(f"Release workflow lost the step: {required}")
    if errors:
        return errors

    publish_at = names.index(PUBLISH_STEP)
    upload_at = names.index(R2_UPLOAD_STEP)
    marker_at = names.index(R2_MARKER_STEP)
    summary_at = names.index(SUMMARY_STEP)
    if not publish_at < upload_at < marker_at < summary_at:
        errors.append("R2 mirror steps must run after the GitHub release publish step and before the summary")

    upload = bodies[R2_UPLOAD_STEP]
    marker = bodies[R2_MARKER_STEP]

    # Dry runs must have zero R2 / marker side effects, and neither step may
    # be able to block the GitHub release.
    for label, body in (("R2 upload", upload), ("R2 marker", marker)):
        if not re.search(r"^        if: env\.DRY_RUN != 'true'\s*$", body, re.MULTILINE):
            errors.append(f"{label} step is not skipped for dry runs (if: env.DRY_RUN != 'true')")
        if not re.search(r"^        continue-on-error: true\s*$", body, re.MULTILINE):
            errors.append(f"{label} step must be continue-on-error so it can never block the GitHub release")

    # Credentials only via secrets, never literals; never echoed.
    for env_key, secret in R2_SECRET_ENV:
        expected = "${{ secrets." + secret + " }}"
        match = re.search(rf"^          {env_key}:[ \t]*(.*?)\s*$", upload, re.MULTILINE)
        if not match or match.group(1) != expected:
            errors.append(f"R2 step must set {env_key} from {expected} (no literals)")
    if XTRACE.search(content):
        errors.append("Release workflow must not enable xtrace (secrets would leak)")
    if not re.search(r"^\s*set \+x\s*$", upload, re.MULTILINE):
        errors.append("R2 step must run with `set +x`")
    if re.search(
        r"(echo|printf)[^\n]*\$\{?(AWS_ACCESS_KEY_ID|AWS_SECRET_ACCESS_KEY|R2_ACCOUNT_ID|R2_BUCKET)\b",
        upload,
    ):
        errors.append("R2 step must not echo credentials, account id or bucket")

    # Target / content type / cache policy.
    if APK_CONTENT_TYPE not in upload:
        errors.append(f"R2 upload must use content type {APK_CONTENT_TYPE}")
    if "public, max-age=31536000, immutable" not in upload:
        errors.append("R2 upload lost the immutable cache-control header")
    if 's3://${R2_BUCKET}/${object_key}' not in upload or 'object_key="${RELEASE_TAG}/${apk_name}"' not in upload:
        errors.append("R2 object key must be <tag>/<asset file name>")
    if ".r2.cloudflarestorage.com" not in upload:
        errors.append("R2 step must target the account's r2.cloudflarestorage.com endpoint")

    # Only the already-built APK / delta files may be uploaded; never rebuild.
    s3_commands = re.findall(r"^\s*(?:if ! )?aws\s+s3(?:api)?\s+(\S+)", upload, re.MULTILINE)
    s3_commands += re.findall(r'=\s*"\$\(aws\s+s3(?:api)?\s+(\S+)', upload)
    if s3_commands.count("cp") != 1 or any(cmd not in ("cp", "head-object") for cmd in s3_commands):
        errors.append("R2 step may only use a single `aws s3 cp` (plus head-object); no sync/mv/rm/recursive")
    if not re.search(r'aws s3 cp "\$\{apk_path\}" "s3://', upload):
        errors.append("R2 upload source must be the prepared APK path (apk_path from APK_ASSETS)")
    if "for entry in ${APK_ASSETS}" not in upload:
        errors.append("R2 step must iterate exactly APK_ASSETS")
    if re.search(r"--recursive|--include|--exclude|aws\s+s3\s+(sync|mv|rm)\b", upload):
        errors.append("R2 step must not use recursive/glob uploads")
    if re.search(r"RELEASE_BODY|release\.jks|KEYSTORE|shuatipwa|flutter\s+build|gradlew|apksigner", upload):
        errors.append("R2 step must not touch anything other than the already-built APK files")
    if len(re.findall(r"flutter build apk", content)) != 1:
        errors.append("Release workflow must build the APKs exactly once (R2 mirror must reuse them)")
    for name, body in steps:
        if name not in (R2_UPLOAD_STEP, R2_PRUNE_STEP) and re.search(
            r"(?m)^\s*(?:if ! )?aws\s", body
        ):
            errors.append(f"Only the R2 steps may call the aws CLI (found in: {name})")

    # Retention: keeps the free-tier bucket bounded without ever risking the
    # release or the current version.
    if R2_PRUNE_STEP not in bodies:
        errors.append(f"Release workflow lost the step: {R2_PRUNE_STEP}")
    else:
        prune = bodies[R2_PRUNE_STEP]
        if names.index(R2_PRUNE_STEP) < marker_at or names.index(R2_PRUNE_STEP) > summary_at:
            errors.append("R2 prune step must run after the marker step and before the summary")
        if "env.DRY_RUN != 'true'" not in prune or "env.R2_STATUS == 'uploaded'" not in prune:
            errors.append("R2 prune must be skipped for dry runs and only run when R2_STATUS is uploaded")
        if not re.search(r"^        continue-on-error: true\s*$", prune, re.MULTILINE):
            errors.append("R2 prune must be continue-on-error so it can never block the release")
        for env_key, secret in R2_SECRET_ENV:
            expected = "${{ secrets." + secret + " }}"
            match = re.search(rf"^          {env_key}:[ \t]*(.*?)\s*$", prune, re.MULTILINE)
            if not match or match.group(1) != expected:
                errors.append(f"R2 prune must set {env_key} from {expected} (no literals)")
        if "set +x" not in prune:
            errors.append("R2 prune must run with `set +x`")
        for forbidden in ("aws s3 rm", "aws s3 sync", "aws s3 mv", "--recursive", "delete-objects", "delete-bucket"):
            if forbidden in prune:
                errors.append(f"R2 prune must not use {forbidden}")
        if "aws s3api delete-object " not in prune:
            errors.append("R2 prune must delete objects one by one with delete-object")
        if '[ "${version}" != "${RELEASE_TAG}" ] || continue' not in prune:
            errors.append("R2 prune must never delete the version being released")
        if "JXU-CampusHub-${version}-" not in prune or r"\.apk" not in prune:
            errors.append("R2 prune must only delete the release APK/delta key pattern")
        if "R2_KEEP_VERSIONS" not in prune or '-lt 2' not in prune:
            errors.append("R2 prune must enforce a minimum of 2 kept versions")

    # Verification before the marker is allowed.
    if "head-object" not in upload or "ContentLength" not in upload:
        errors.append("R2 step must verify stored object size via head-object")
    if "sha256sum" not in upload or "${base_url}/${object_key}" not in upload:
        errors.append("R2 step must verify the PUBLIC URL download SHA-256")
    if "--proto '=https'" not in upload:
        errors.append("R2 public verification must force HTTPS")

    # Marker asset: exact name, only after verified upload, stale one withdrawn.
    if R2_MARKER_ASSET not in marker or R2_MARKER_ASSET not in upload:
        errors.append(f"Release workflow lost the {R2_MARKER_ASSET} marker asset")
    if '"${R2_STATUS:-failed}"' not in marker or '= "uploaded"' not in marker:
        errors.append("R2 marker must only be published when R2_STATUS is uploaded")
    if "gh release delete-asset" not in marker or "--yes" not in marker:
        errors.append("R2 marker step must delete a stale r2-mirror.json when R2 is skipped/failed")
    if "gh release upload" in upload:
        errors.append("R2 upload step must not publish release assets (marker belongs to the reconcile step)")
    if not re.search(r"^          GH_TOKEN: \$\{\{ secrets\.PUBLIC_REPO_TOKEN \}\}\s*$", marker, re.MULTILINE):
        errors.append("R2 marker step must use the PUBLIC_REPO_TOKEN secret")

    # Summary must report R2 status.
    summary = bodies[SUMMARY_STEP]
    if "R2_STATUS" not in summary or "R2_MARKER" not in summary:
        errors.append("Release summary must report the R2 mirror and marker status")
    return errors


def check_delta_pipeline(content: str) -> list[str]:
    """Guards keeping the delta pipeline independent of the full APK release.

    The full APKs must be published before any delta work starts, and every
    delta step must be unable to block the rest of the release.
    """
    errors: list[str] = []
    steps = split_steps(content)
    names = [name for name, _ in steps]
    bodies = dict(steps)

    for required in (PUBLISH_STEP, DELTA_GENERATE_STEP, DELTA_PUBLISH_STEP, DELTA_VERIFY_STEP):
        if required not in bodies:
            errors.append(f"Release workflow lost the step: {required}")
    if errors:
        return errors

    publish_at = names.index(PUBLISH_STEP)
    # Delta publish/verify must run strictly after the GitHub release publish
    # step so APK publication never waits for (or can be broken by) deltas.
    if not publish_at < names.index(DELTA_PUBLISH_STEP):
        errors.append("Delta publish step must run after the GitHub release publish step")
    if not publish_at < names.index(DELTA_VERIFY_STEP):
        errors.append("Delta verify step must run after the GitHub release publish step")

    generate = bodies[DELTA_GENERATE_STEP]
    publish_delta = bodies[DELTA_PUBLISH_STEP]
    verify = bodies[DELTA_VERIFY_STEP]

    if not re.search(r"^        continue-on-error: true\s*$", generate, re.MULTILINE):
        errors.append("Delta generation step must be continue-on-error so it can never block the release")
    if not re.search(r"^        continue-on-error: true\s*$", publish_delta, re.MULTILINE):
        errors.append("Delta publish step must be continue-on-error so it can never block the release")
    if not re.search(r"^        continue-on-error: true\s*$", verify, re.MULTILINE):
        errors.append("Delta verify step must be continue-on-error so it can never block the release")

    # Delta publish is a separate step that uploads exactly DELTA_ASSETS and
    # never runs in dry runs.
    if not re.search(r"^        if: env\.DRY_RUN != 'true'\s*$", publish_delta, re.MULTILINE):
        errors.append("Delta publish step must be skipped for dry runs (if: env.DRY_RUN != 'true')")
    if "gh release upload" not in publish_delta or "${DELTA_ASSETS}" not in publish_delta:
        errors.append("Delta publish step must upload ${DELTA_ASSETS} with gh release upload")
    if "--clobber" not in publish_delta:
        errors.append("Delta publish step must upload with --clobber")

    # Delta generation still runs in dry runs (it validates the pipeline) but
    # must never publish anything there.
    if "if: env.DRY_RUN" in generate:
        errors.append("Delta generation step must run in dry runs to validate the pipeline")

    # Base tag selection must prefer the newest semver tags.
    if "sort -V -r" not in generate:
        errors.append("Delta base tag selection must sort releases with sort -V -r")

    # Base APK downloads must warn instead of silently swallowing errors.
    if "if ! gh release download" not in generate:
        errors.append("Delta base APK downloads must use `if ! gh release download` with an explicit warning")
    if "::warning::missing base APK" not in generate:
        errors.append("Delta base APK downloads must print ::warning::missing base APK on failure")
    if re.search(r"gh release download[^\n]*\|\| true", generate):
        errors.append("Delta base APK downloads must not silently discard errors with `|| true`")

    # The generator invocation must cap the number of base versions.
    if "--max-bases" not in generate:
        errors.append("generate_deltas invocation must pass --max-bases")

    # Delta status tracking for downstream steps and the summary.
    if "DELTA_STATUS" not in generate or "DELTA_ASSETS" not in generate:
        errors.append("Delta generation must report DELTA_ASSETS and DELTA_STATUS")
    return errors


POLICY_ORDER_MARKERS = (
    "minSupportedVersionCode",
    "minSupportedVersionCodeByAbi",
    "policy_floor",
    "abi_floor",
)
POLICY_PUBLISH_STEP = "Publish update policy to R2 root (best effort)"
POLICY_PUBLISH_SCRIPT = "tools/sync_update_policy.sh"


def check_policy_publish(content: str) -> list[str]:
    """Guards the step that actually makes the policy take effect.

    The client resolves ``update-policy.json`` from the R2 bucket root first, so
    a policy that only ships in the repository (or under ``<tag>/``) is silently
    ignored and a forced update never happens. The workflow must push it, and
    only once the mirrored APKs are verified downloadable.
    """

    errors: list[str] = []
    steps = split_steps(content)
    names = [name for name, _ in steps]
    bodies = dict(steps)

    if POLICY_PUBLISH_STEP not in bodies:
        return [f"Release workflow lost the step: {POLICY_PUBLISH_STEP}"]

    if names.index(POLICY_PUBLISH_STEP) < names.index(R2_UPLOAD_STEP):
        errors.append("The update policy must be published only after the R2 APK upload is verified")
    if names.index(POLICY_PUBLISH_STEP) > names.index(SUMMARY_STEP):
        errors.append("The update policy step must run before the release summary")

    publish = bodies[POLICY_PUBLISH_STEP]
    if not re.search(
        r"^        if: env\.DRY_RUN != 'true' && env\.R2_STATUS == 'uploaded'\s*$",
        publish,
        re.MULTILINE,
    ):
        errors.append("The update policy step may only run after a verified R2 upload and never in a dry run")
    if not re.search(r"^        continue-on-error: true\s*$", publish, re.MULTILINE):
        errors.append("The update policy step must be continue-on-error so it can never block the release")
    if POLICY_PUBLISH_SCRIPT not in publish:
        errors.append(f"The update policy step must invoke {POLICY_PUBLISH_SCRIPT}")
    if "set +x" not in publish:
        errors.append("The update policy step must run with `set +x`")
    for env_key, secret in R2_SECRET_ENV:
        expected = "${{ secrets." + secret + " }}"
        match = re.search(rf"^          {env_key}:[ \t]*(.*?)\s*$", publish, re.MULTILINE)
        if not match or match.group(1) != expected:
            errors.append(f"The update policy step must set {env_key} from {expected} (no literals)")
    script = ROOT / POLICY_PUBLISH_SCRIPT
    if not script.is_file():
        errors.append(f"Missing policy publisher script: {POLICY_PUBLISH_SCRIPT}")
        return errors

    publisher = script.read_text(encoding="utf-8")
    if "s3://${R2_BUCKET}/update-policy.json" not in publisher:
        errors.append("The policy must be uploaded to the bucket root as update-policy.json")
    if "--cache-control" not in publisher:
        errors.append("The published policy must not be cached immutably (clients would miss the new floor)")
    if "JXU-CampusHub-${tag}-${abi}.apk" not in publisher:
        errors.append("The policy must not go live before the APKs it points at are downloadable")
    if "-gt \"${expected}\"" not in publisher:
        errors.append("The policy publisher must refuse a floor above the build it names")
    return errors


def check_release_order(content: str) -> list[str]:
    """Guards the mandatory-update policy against pointing at a future build.

    ``update-policy.json`` ships in the repository, so it goes live before the
    APKs finish uploading. If its floor is higher than the build being
    published, older clients are locked out while the APK they must install
    does not exist yet. The workflow must compare the two numbers and refuse to
    build.
    """

    missing = [marker for marker in POLICY_ORDER_MARKERS if marker not in content]
    if not missing:
        return []
    return [
        "Release workflow lost the update-policy order gate "
        f"(missing {marker!r}): a policy floor above the published build would "
        "lock clients out before the APK exists"
        for marker in missing
    ]


def check(content: str) -> list[str]:
    """Return every guard failure for the given workflow text."""
    errors: list[str] = []
    for pattern, message in REQUIRED:
        if not re.search(pattern, content):
            errors.append(message)
    for pattern, message in FORBIDDEN:
        if re.search(pattern, content):
            errors.append(message)
    errors.extend(check_r2_mirror(content))
    errors.extend(check_delta_pipeline(content))
    errors.extend(check_policy_publish(content))
    errors.extend(check_release_order(content))
    return errors


def check_policy_workflow(path: Path | None = None) -> list[str]:
    """The standalone repair workflow must stay a thin, safe wrapper.

    It exists so a release that finished without moving the floor can be fixed
    without rebuilding the APKs. It must default to a dry run, read the released
    tag by name, and reuse the same publisher instead of re-implementing it.
    """

    target = path or POLICY_WORKFLOW
    if not target.is_file():
        return [f"Missing workflow: {target.name}"]
    text = target.read_text(encoding="utf-8")
    return check_policy_workflow_text(text)


def check_policy_workflow_text(text: str) -> list[str]:
    """Same checks as :func:`check_policy_workflow`, on already-read text."""

    errors: list[str] = []
    if "workflow_dispatch" not in text:
        errors.append("The policy workflow must be manually dispatched only")
    for trigger in ("\n  push:", "\n  pull_request:", "\n  schedule:"):
        if trigger in text:
            errors.append("The policy workflow must not run on push, pull_request or a schedule")
    if not re.search(r"default:\s*true", text):
        errors.append("The policy workflow must default to a dry run")
    if 'ref: ${{ env.INPUT_TAG }}' not in text:
        errors.append("The policy workflow must check out the released tag it is asked to publish")
    if "sync_update_policy.sh" not in text:
        errors.append("The policy workflow must reuse tools/sync_update_policy.sh")
    if re.search(r"flutter\s+build|gradlew|apksigner", text):
        errors.append("The policy workflow must not build anything")
    if "vars.POLICY_PUBLISH_ENABLED == 'true'" not in text:
        errors.append("The policy workflow must stay gated so a repo without R2 secrets never half-runs it")
    return errors


def main() -> int:
    if not WORKFLOW.is_file():
        print(f"Missing release workflow: {WORKFLOW}", file=sys.stderr)
        return 1
    content = WORKFLOW.read_text(encoding="utf-8")
    errors: list[str] = check(content)
    errors.extend(check_policy_workflow())
    if not APP_GRADLE.is_file() or "Release signing is required" not in APP_GRADLE.read_text(encoding="utf-8"):
        errors.append("android/app/build.gradle.kts lost the release signing guard")
    if errors:
        for message in errors:
            print(message, file=sys.stderr)
        return 1
    print("release workflow checks ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
