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

    def test_update_policy_order_gate_is_required(self) -> None:
        self.assertRejected(
            REAL.replace("policy_floor", "policy_removed"),
            "update-policy order gate",
        )
        self.assertRejected(
            REAL.replace("minSupportedVersionCodeByAbi", "abiBlockRemoved"),
            "update-policy order gate",
        )
        self.assertRejected(
            REAL.replace("abi_floor", "abiFloorRemoved"),
            "update-policy order gate",
        )

    def test_policy_publish_step_is_required(self) -> None:
        self.assertRejected(
            REAL.replace(
                "      - name: Publish update policy to R2 root (best effort)\n",
                "      - name: Publish update policy\n",
            ),
            "lost the step: Publish update policy to R2 root",
        )

    def test_policy_publish_must_wait_for_r2_upload(self) -> None:
        self.assertRejected(
            REAL.replace(
                "        if: env.DRY_RUN != 'true' && env.R2_STATUS == 'uploaded'\n"
                "        continue-on-error: true\n"
                "        shell: bash\n"
                "        env:\n"
                "          TAG: ${{ env.RELEASE_TAG }}",
                "        if: env.DRY_RUN != 'true'\n"
                "        continue-on-error: true\n"
                "        shell: bash\n"
                "        env:\n"
                "          TAG: ${{ env.RELEASE_TAG }}",
            ),
            "verified R2 upload",
        )

    def test_policy_publish_must_call_the_script(self) -> None:
        self.assertRejected(
            REAL.replace('bash "_pipeline/tools/sync_update_policy.sh"', "true"),
            "sync_update_policy.sh",
        )

    def test_repair_workflow_defaults_to_dry_run(self) -> None:
        policy_workflow = guard.POLICY_WORKFLOW.read_text(encoding="utf-8")
        mutated = policy_workflow.replace("        default: true\n", "        default: false\n", 1)
        self.assertNotEqual(mutated, policy_workflow)
        errors = guard.check_policy_workflow_text(mutated)
        self.assertTrue(
            any("default to a dry run" in message for message in errors),
            errors,
        )

    def test_repair_workflow_must_not_build(self) -> None:
        policy_workflow = guard.POLICY_WORKFLOW.read_text(encoding="utf-8")
        errors = guard.check_policy_workflow_text(policy_workflow + "\n# flutter build apk --release\n")
        self.assertTrue(
            any("must not build anything" in message for message in errors),
            errors,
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

    # --- Delta pipeline guards ---

    def test_hdiffpatch_sha256_pin_is_required(self) -> None:
        self.assertRejected(
            _mutate("      HDIFFPATCH_SHA256: 628963bf2ee9108a97260fa5eef44acd9ec94369b76090a957c9182b3abbb558\n", ""),
            "HDiffPatch download SHA-256",
        )

    def test_hdiffpatch_zip_must_be_verified(self) -> None:
        self.assertRejected(
            _mutate('echo "${HDIFFPATCH_SHA256}  ${hdiff_zip}" | sha256sum -c -', 'unzip -o -q'),
            "sha256sum -c",
        )

    def test_delta_generation_must_not_block_release(self) -> None:
        anchor = "      - name: Generate and verify APK delta patches\n        continue-on-error: true\n"
        self.assertRejected(
            _mutate(anchor, anchor.replace("        continue-on-error: true\n", "")),
            "Delta generation step must be continue-on-error",
        )

    def test_delta_publish_step_must_exist_and_upload(self) -> None:
        self.assertRejected(
            _mutate("      - name: Publish delta assets to GitHub release\n", "      - name: Publish delta artifacts\n"),
            "lost the step: Publish delta assets to GitHub release",
        )
        self.assertRejected(
            _mutate("            ${DELTA_ASSETS} \\\n            --repo", "            --repo"),
            "must upload ${DELTA_ASSETS}",
        )

    def test_delta_steps_must_run_after_release_publish(self) -> None:
        # Move the delta publish step BEFORE the GitHub release publish step.
        header = "      - name: Publish delta assets to GitHub release\n"
        start = REAL.index(header)
        next_step = REAL.index("\n      - name: Verify published delta assets", start)
        publish_block = REAL[start:next_step + 1]
        removed = REAL[:start] + REAL[next_step + 1:]
        insert_at = removed.index("      - name: Ensure tag exists in public repository\n")
        reordered = removed[:insert_at] + publish_block + removed[insert_at:]
        self.assertRejected(reordered, "must run after the GitHub release publish step")

    def test_base_tag_selection_must_sort_versions(self) -> None:
        self.assertRejected(
            _mutate("              | sort -V -r \\\n", ""),
            "sort -V -r",
        )

    def test_silent_base_download_is_rejected(self) -> None:
        self.assertRejected(
            _mutate("if ! gh release download", "gh release download"),
            "if ! gh release download",
        )
        self.assertRejected(
            _mutate('echo "::warning::missing base APK ${base_name} for ${base_tag}"',
                    'echo "::warning::missing base APK ${base_name} for ${base_tag}"\n                gh release download "${base_tag}" || true # silent'),
            "must not silently discard errors",
        )

    def test_max_bases_must_be_passed(self) -> None:
        self.assertRejected(
            _mutate("            --max-bases 3\n", ""),
            "--max-bases",
        )


if __name__ == "__main__":
    unittest.main()
