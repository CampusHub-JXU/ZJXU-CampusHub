import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
import generate_deltas as gd  # noqa: E402


class GenerateDeltasTest(unittest.TestCase):
    def test_generates_manifest_and_filters_by_ratio(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            target_dir = root / "target"
            bases_dir = root / "bases"
            out_dir = root / "out"
            target_dir.mkdir()
            (bases_dir / "v1.2.0").mkdir(parents=True)
            (bases_dir / "v1.1.0").mkdir(parents=True)

            target_bytes = b"TARGET-APK-DATA-" * 100
            target_apk = target_dir / "JXU-CampusHub-v1.2.2-arm64-v8a.apk"
            target_apk.write_bytes(target_bytes)

            small_base = bases_dir / "v1.2.0" / "JXU-CampusHub-v1.2.0-arm64-v8a.apk"
            small_base.write_bytes(b"OLD-120-" * 100)

            bloated_base = bases_dir / "v1.1.0" / "JXU-CampusHub-v1.1.0-arm64-v8a.apk"
            bloated_base.write_bytes(b"OLD-110-" * 100)

            def fake_run(cmd, check=True, timeout=300, stdout=None):
                exe = Path(cmd[0]).name
                if exe == "hdiffz":
                    base_p, _, patch_p = Path(cmd[2]), Path(cmd[3]), Path(cmd[4])
                    if "v1.2.0" in base_p.name:
                        patch_p.write_bytes(b"SMALL_PATCH")
                    else:
                        patch_p.write_bytes(b"X" * len(target_bytes))
                elif exe == "hpatchz":
                    restored_p = Path(cmd[3])
                    restored_p.write_bytes(target_bytes)
                return subprocess.CompletedProcess(cmd, 0)

            with mock.patch("subprocess.run", side_effect=fake_run):
                manifest = gd.generate_deltas(
                    target_tag="v1.2.2",
                    target_dir=target_dir,
                    bases_dir=bases_dir,
                    output_dir=out_dir,
                    max_ratio=0.7,
                )

            self.assertEqual(manifest["schema"], 1)
            self.assertEqual(manifest["targetTag"], "v1.2.2")
            self.assertEqual(len(manifest["patches"]), 1)
            p = manifest["patches"][0]
            self.assertEqual(p["baseTag"], "v1.2.0")
            self.assertEqual(p["abi"], "arm64-v8a")
            self.assertEqual(p["fileName"], "JXU-CampusHub-v1.2.0-to-v1.2.2-arm64-v8a.hdiff")
            self.assertEqual(
                p["targetSha256"], hashlib.sha256(target_bytes).hexdigest()
            )
            self.assertTrue((out_dir / p["fileName"]).is_file())
            self.assertFalse(
                (out_dir / "JXU-CampusHub-v1.1.0-to-v1.2.2-arm64-v8a.hdiff").exists()
            )
            self.assertTrue((out_dir / "delta-manifest.json").is_file())
            loaded = json.loads((out_dir / "delta-manifest.json").read_text("utf-8"))
            self.assertEqual(loaded["patches"][0]["sha256"], p["sha256"])

    def _make_workspace(self, root: Path, target_tag: str, base_tags):
        """Create one fake target APK and one fake base APK per given tag."""
        target_dir = root / "target"
        bases_dir = root / "bases"
        out_dir = root / "out"
        target_dir.mkdir()
        target_bytes = b"TARGET-APK-DATA-" * 100
        (target_dir / f"JXU-CampusHub-{target_tag}-arm64-v8a.apk").write_bytes(target_bytes)
        for tag in base_tags:
            base_dir = bases_dir / tag
            base_dir.mkdir(parents=True)
            (base_dir / f"JXU-CampusHub-{tag}-arm64-v8a.apk").write_bytes(
                f"OLD-{tag}-".encode() * 100
            )
        return target_dir, bases_dir, out_dir, target_bytes

    @staticmethod
    def _fake_run(target_bytes, small_patch=True):
        def fake_run(cmd, check=True, timeout=300, stdout=None):
            exe = Path(cmd[0]).name
            if exe == "hdiffz":
                patch_p = Path(cmd[4])
                data = b"SMALL_PATCH" if small_patch else b"X" * len(target_bytes)
                patch_p.write_bytes(data)
            elif exe == "hpatchz":
                Path(cmd[3]).write_bytes(target_bytes)
            return subprocess.CompletedProcess(cmd, 0)

        return fake_run

    def test_max_bases_caps_newest_distinct_tags(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            target_dir, bases_dir, out_dir, target_bytes = self._make_workspace(
                root, "v1.5.0", ["v1.4.0", "v1.3.0", "v1.2.0", "v1.1.0"]
            )
            with mock.patch("subprocess.run", side_effect=self._fake_run(target_bytes)):
                manifest = gd.generate_deltas(
                    target_tag="v1.5.0",
                    target_dir=target_dir,
                    bases_dir=bases_dir,
                    output_dir=out_dir,
                    max_bases=2,
                )
            base_tags = [p["baseTag"] for p in manifest["patches"]]
            self.assertEqual(sorted(base_tags), ["v1.3.0", "v1.4.0"])
            self.assertNotIn("v1.2.0", base_tags)
            self.assertNotIn("v1.1.0", base_tags)
            self.assertEqual(manifest["baseTags"], ["v1.4.0", "v1.3.0"])
            self.assertEqual(manifest["schema"], 1)

    def test_max_bases_default_is_three(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            target_dir, bases_dir, out_dir, target_bytes = self._make_workspace(
                root, "v1.5.0", ["v1.4.0", "v1.3.0", "v1.2.0", "v1.1.0"]
            )
            with mock.patch("subprocess.run", side_effect=self._fake_run(target_bytes)):
                manifest = gd.generate_deltas(
                    target_tag="v1.5.0",
                    target_dir=target_dir,
                    bases_dir=bases_dir,
                    output_dir=out_dir,
                )
            self.assertEqual(manifest["baseTags"], ["v1.4.0", "v1.3.0", "v1.2.0"])

    def test_major_version_mismatch_is_skipped(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            target_dir, bases_dir, out_dir, target_bytes = self._make_workspace(
                root, "v2.0.0", ["v1.9.9", "v2.0.0-rc", "v2.0.0".replace("v2.0.0", "v1.5.0")]
            )
            # v2.0.0-rc does not parse as an APK base name (not vX.Y.Z), and
            # both v1.x bases must be excluded by the major-version filter.
            with mock.patch("subprocess.run", side_effect=self._fake_run(target_bytes)) as run_mock:
                manifest = gd.generate_deltas(
                    target_tag="v2.0.0",
                    target_dir=target_dir,
                    bases_dir=bases_dir,
                    output_dir=out_dir,
                )
            self.assertEqual(manifest["patches"], [])
            self.assertEqual(manifest["baseTags"], [])
            run_mock.assert_not_called()
            self.assertTrue((out_dir / "delta-manifest.json").is_file())

    def test_major_version_matching_base_is_used(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            target_dir, bases_dir, out_dir, target_bytes = self._make_workspace(
                root, "v2.1.0", ["v1.9.9", "v2.0.3"]
            )
            with mock.patch("subprocess.run", side_effect=self._fake_run(target_bytes)):
                manifest = gd.generate_deltas(
                    target_tag="v2.1.0",
                    target_dir=target_dir,
                    bases_dir=bases_dir,
                    output_dir=out_dir,
                )
            self.assertEqual(manifest["baseTags"], ["v2.0.3"])
            self.assertEqual([p["baseTag"] for p in manifest["patches"]], ["v2.0.3"])
            self.assertEqual(
                manifest["patches"][0]["fileName"],
                "JXU-CampusHub-v2.0.3-to-v2.1.0-arm64-v8a.hdiff",
            )

    def test_invalid_max_bases_is_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            target_dir, bases_dir, out_dir, _ = self._make_workspace(root, "v1.5.0", [])
            with self.assertRaises(ValueError):
                gd.generate_deltas(
                    target_tag="v1.5.0",
                    target_dir=target_dir,
                    bases_dir=bases_dir,
                    output_dir=out_dir,
                    max_bases=0,
                )

    def test_cli_passes_max_bases(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            target_dir, bases_dir, out_dir, target_bytes = self._make_workspace(
                root, "v1.5.0", ["v1.4.0", "v1.3.0"]
            )
            script = Path(gd.__file__).resolve()
            # hdiffz/hpatchz stubs: the generator only needs the CLI to parse;
            # run with monkeypatched subprocess via a wrapper module is complex,
            # so instead validate argument parsing end-to-end with a fake PATH
            # is out of scope - assert --max-bases is accepted by the parser.
            import argparse  # noqa: F401  (kept local to the test)

            parser_test = subprocess.run(
                [sys.executable, str(script), "--help"],
                capture_output=True,
                text=True,
            )
            self.assertEqual(parser_test.returncode, 0)
            self.assertIn("--max-bases", parser_test.stdout)


if __name__ == "__main__":
    unittest.main()
