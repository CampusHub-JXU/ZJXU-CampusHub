#!/usr/bin/env python3
"""Unit tests for tools/check_release_workflow.py (R2 mirror guards).

Run: python -m unittest tools/test_check_release_workflow.py
Each test mutates a copy of the real workflow text and asserts that the static
guard rejects the regression, so the guard itself cannot silently go lenient.
"""

from __future__ import annotations

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import check_release_workflow as guard  # noqa: E402

REAL = guard.WORKFLOW.read_text(encoding="utf-8")


def _mutate(old: str, new: str, *, count: int = 1) -> str:
    assert old in REAL, f"mutation anchor missing from workflow: {old!r}"
    return REAL.replace(old, new, count)


class ReleaseWorkflowGuardTest(unittest.TestCase):
    def assertRejected(self, content: str, fragment: str) -> None:
        errors = guard.check(content)
        self.assertTrue(
            any(fragment in message for message in errors),
            f"expected an error containing {fragment!r}, got {errors}",
        )

    def test_current_workflow_passes(self) -> None:
        self.assertEqual(guard.check(REAL), [])

    def test_r2_step_must_skip_dry_runs(self) -> None:
        anchor = "      - name: Upload APKs to Cloudflare R2 (best effort)\n        if: env.DRY_RUN != 'true'\n"
        self.assertRejected(
            _mutate(anchor, "      - name: Upload APKs to Cloudflare R2 (best effort)\n"),
            "not skipped for dry runs",
        )

    def test_r2_step_must_not_block_release(self) -> None:
        anchor = "        if: env.DRY_RUN != 'true'\n        continue-on-error: true\n        shell: bash\n        env:\n          R2_ACCOUNT_ID"
        self.assertRejected(
            _mutate(anchor, anchor.replace("        continue-on-error: true\n", "")),
            "continue-on-error",
        )

    def test_audit_commit_and_delta_guards(self) -> None:
        self.assertRejected(
            _mutate("          repository: CampusHub-JXU/ZJXU-CampusHub", "          repository: someone/fork"),
            "CampusHub-JXU/ZJXU-CampusHub",
        )
        self.assertRejected(
            _mutate("          ref: ${{ env.PUBLIC_COMMIT_SHA }}", "          ref: main"),
            "env.PUBLIC_COMMIT_SHA",
        )
        self.assertRejected(
            _mutate("_pipeline/tools/apk_delta/generate_deltas.py", "echo skip-delta"),
            "delta patches",
        )
        self.assertRejected(
            _mutate("          key: nothing", "          ref: main # sync_shuati_pwa.ps1")
            if "          key: nothing" in REAL
            else REAL + "\n# FHfanshu/shuatipwa\n",
            "shuatipwa",
        )

    def test_literal_secret_is_rejected(self) -> None:
        self.assertRejected(
            _mutate("AWS_SECRET_ACCESS_KEY: ${{ secrets.R2_SECRET_ACCESS_KEY }}", "AWS_SECRET_ACCESS_KEY: hunter2"),
            "AWS_SECRET_ACCESS_KEY",
        )

    def test_content_type_is_required(self) -> None:
        self.assertRejected(
            _mutate('apk_content_type="application/vnd.android.package-archive"', 'apk_content_type="binary/octet-stream"'),
            "application/vnd.android.package-archive",
        )

    def test_sync_upload_is_rejected(self) -> None:
        self.assertRejected(
            _mutate('if ! aws s3 cp "${apk_path}"', 'if ! aws s3 sync "${apk_path}"'),
            "single `aws s3 cp`",
        )

    def test_uploading_other_files_is_rejected(self) -> None:
        self.assertRejected(
            _mutate('if ! aws s3 cp "${apk_path}"', 'if ! aws s3 cp "RELEASE_BODY.md"'),
            "prepared APK path",
        )

    def test_rebuilding_in_r2_step_is_rejected(self) -> None:
        self.assertRejected(
            _mutate("          emit failed \"unexpected error before completion\"\n",
                    "          emit failed \"unexpected error before completion\"\n          flutter build apk --release\n"),
            "already-built APK files",
        )

    def test_marker_name_is_required(self) -> None:
        self.assertRejected(REAL.replace("r2-mirror.json", "mirror.json"), "r2-mirror.json")

    def test_stale_marker_removal_is_required(self) -> None:
        self.assertRejected(REAL.replace("gh release delete-asset", "gh release view"), "stale r2-mirror.json")

    def test_marker_must_depend_on_uploaded_status(self) -> None:
        self.assertRejected(
            _mutate('if [ "${r2_status}" = "uploaded" ] &&', 'if true &&'),
            "R2_STATUS is uploaded",
        )

    def test_xtrace_is_rejected(self) -> None:
        self.assertRejected(_mutate("          set +x\n", "          set -x\n"), "xtrace")

    def test_echoing_secret_is_rejected(self) -> None:
        self.assertRejected(
            _mutate("          emit failed \"unexpected error before completion\"\n",
                    "          emit failed \"unexpected error before completion\"\n          echo \"key=${AWS_SECRET_ACCESS_KEY}\"\n"),
            "must not echo",
        )

    def test_aws_cli_outside_r2_step_is_rejected(self) -> None:
        self.assertRejected(
            _mutate("          set -euo pipefail\n          set +x\n          missing=()\n          [ -n \"${PUBLIC_REPO_TOKEN}\" ]",
                    "          set -euo pipefail\n          set +x\n          aws s3 ls\n          missing=()\n          [ -n \"${PUBLIC_REPO_TOKEN}\" ]"),
            "Only the R2 steps may call the aws CLI",
        )

    def test_step_order_is_enforced(self) -> None:
        publish = "      - name: Publish GitHub release to public repository\n"
        r2 = "      - name: Upload APKs to Cloudflare R2 (best effort)\n"
        # Make the R2 step appear before the publish step by renaming the
        # publish step so it sorts after (name lookup stays valid).
        swapped = REAL.replace(publish, "      - name: Resolve placeholder\n", 1)
        swapped = swapped.replace(
            "      - name: Summarize release distribution\n",
            publish + "        if: env.DRY_RUN != 'true'\n        run: echo noop\n\n      - name: Summarize release distribution\n",
            1,
        )
        self.assertIn(r2, swapped)
        self.assertRejected(swapped, "must run after the GitHub release publish step")


    def test_prune_must_not_delete_current_version(self) -> None:
        self.assertRejected(
            _mutate('[ "${version}" != "${RELEASE_TAG}" ] || continue', ':'),
            "never delete the version being released",
        )

    def test_prune_must_not_be_recursive(self) -> None:
        self.assertRejected(
            _mutate('aws s3api delete-object --bucket', 'aws s3 rm --recursive s3://x # aws s3api delete-object --bucket'),
            "R2 prune must not use",
        )

    def test_prune_requires_uploaded_status(self) -> None:
        self.assertRejected(
            _mutate("if: env.DRY_RUN != 'true' && env.R2_STATUS == 'uploaded'", "if: env.DRY_RUN != 'true'"),
            "only run when R2_STATUS is uploaded",
        )

    def test_prune_keeps_at_least_two(self) -> None:
        self.assertRejected(
            _mutate('[ "${keep}" -lt 2 ]', '[ "${keep}" -lt 0 ]'),
            "minimum of 2",
        )


if __name__ == "__main__":
    unittest.main()
