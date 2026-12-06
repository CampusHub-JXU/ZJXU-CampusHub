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


if __name__ == "__main__":
    unittest.main()
