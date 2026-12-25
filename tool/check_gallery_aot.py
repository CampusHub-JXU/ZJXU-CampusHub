"""Compile the real app without signing or installing it and check tree shaking."""
import shutil
import subprocess
import sys
from pathlib import Path


def verify(output: Path) -> None:
    for path in (output / "arm64-v8a/app.so", output / "snapshot.arm64-v8a.json"):
        data = path.read_bytes()
        if b"appearance-theme" not in data or b"ThemeMaterialPage" not in data:
            raise SystemExit(f"{path}: missing production route and page control")
        for marker in ("ui-gallery", "CampusUiGalleryPage", "campus_ui_gallery_page.dart",
                       "组件库样板页", "campus_gallery.dart"):
            if any(marker.encode(enc) in data for enc in ("utf-8", "utf-16le")):
                raise SystemExit(f"{path}: Dev-only CampusUI gallery retained ({marker})")
        print(f"{path}: production settings present, gallery absent")


if __name__ == "__main__":
    mode = sys.argv[1]
    if mode not in ("profile", "release"):
        raise SystemExit("expected profile or release")
    output = Path("build/gallery-check", mode).resolve()
    output.mkdir(parents=True, exist_ok=True)
    subprocess.run([
        shutil.which("flutter") or "flutter", "assemble", "--no-version-check",
        f"--output={output}", f"-dBuildMode={mode}", "-dTargetPlatform=android-arm64",
        "-dTargetFile=lib/main.dart", f"-dCodeSizeDirectory={output}",
        f"android_aot_bundle_{mode}_android-arm64",
    ], check=True)
    verify(output)
