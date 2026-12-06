#!/usr/bin/env python3
"""Generate and byte-verify APK delta patches (.hdiff) and delta-manifest.json.

Used by the release pipeline after final APK signing. Only patches that
reconstruct the exact target APK (verified by byte length + SHA-256) and stay
strictly below `--max-ratio` (default 0.70) are emitted.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import tempfile

SUPPORTED_ABIS = ("arm64-v8a", "armeabi-v7a")
TAG_PATTERN = re.compile(r"^v([0-9]+\.[0-9]+\.[0-9]+)$")


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def parse_apk_name(name: str):
    match = re.match(
        r"^JXU-CampusHub-(v[0-9]+\.[0-9]+\.[0-9]+)-(arm64-v8a|armeabi-v7a)\.apk$",
        name,
    )
    if not match:
        return None
    return match.group(1), match.group(2)


def version_key(tag: str) -> tuple:
    """Numeric sort key for a vX.Y.Z tag."""
    match = TAG_PATTERN.match(tag)
    if not match:
        raise ValueError(f"Invalid tag: {tag}")
    return tuple(int(part) for part in match.group(1).split("."))


def generate_deltas(
    *,
    target_tag: str,
    target_dir: Path,
    bases_dir: Path,
    output_dir: Path,
    hdiffz: str = "hdiffz",
    hpatchz: str = "hpatchz",
    max_ratio: float = 0.7,
    max_bases: int = 3,
    timeout: int = 300,
) -> dict:
    tag_match = TAG_PATTERN.match(target_tag)
    if not tag_match:
        raise ValueError(f"Invalid target tag: {target_tag}")
    if not 0 < max_ratio <= 1:
        raise ValueError(f"Invalid max_ratio: {max_ratio}")
    if max_bases < 1:
        raise ValueError(f"Invalid max_bases: {max_bases}")
    target_major = version_key(target_tag)[0]

    output_dir.mkdir(parents=True, exist_ok=True)
    targets = {}
    for abi in SUPPORTED_ABIS:
        candidate = target_dir / f"JXU-CampusHub-{target_tag}-{abi}.apk"
        if candidate.is_file() and candidate.stat().st_size > 0:
            targets[abi] = {
                "path": candidate,
                "fileName": candidate.name,
                "size": candidate.stat().st_size,
                "sha256": sha256(candidate),
            }
    if not targets:
        raise FileNotFoundError(f"No target APKs found in {target_dir} for {target_tag}")

    base_apks = []
    if bases_dir.is_dir():
        for apk in sorted(bases_dir.rglob("*.apk")):
            parsed = parse_apk_name(apk.name)
            if not parsed:
                continue
            base_tag, abi = parsed
            if base_tag == target_tag or abi not in targets:
                continue
            if apk.stat().st_size <= 0:
                continue
            base_apks.append((base_tag, abi, apk))

    # Keep only base tags whose major version matches the target (e.g. never
    # patch v1.x -> v2.x) and cap the selection at the newest `max_bases`
    # distinct base tags.
    distinct_tags = sorted({tag for tag, _, _ in base_apks}, key=version_key, reverse=True)
    selected_tags = [
        tag for tag in distinct_tags if version_key(tag)[0] == target_major
    ][:max_bases]
    selected_set = set(selected_tags)
    base_apks = [entry for entry in base_apks if entry[0] in selected_set]
    # Deterministic order: newest base tag first, then ABI.
    base_apks.sort(key=lambda entry: entry[1])
    base_apks.sort(key=lambda entry: version_key(entry[0]), reverse=True)

    patches = []
    seen_pairs = set()
    for base_tag, abi, base_apk in base_apks:
        pair = (base_tag, abi)
        if pair in seen_pairs:
            continue
        seen_pairs.add(pair)

        target_info = targets[abi]
        target_apk = target_info["path"]
        base_sha = sha256(base_apk)
        base_size = base_apk.stat().st_size
        if base_sha == target_info["sha256"]:
            continue

        patch_name = f"JXU-CampusHub-{base_tag}-to-{target_tag}-{abi}.hdiff"
        patch_path = output_dir / patch_name
        with tempfile.TemporaryDirectory(prefix="jxuc-delta-verify-") as tmpdir:
            restored = Path(tmpdir) / "restored.apk"
            subprocess.run(
                [hdiffz, "-c-zstd", str(base_apk), str(target_apk), str(patch_path)],
                check=True,
                timeout=timeout,
                stdout=subprocess.DEVNULL,
            )
            subprocess.run(
                [hpatchz, str(base_apk), str(patch_path), str(restored)],
                check=True,
                timeout=timeout,
                stdout=subprocess.DEVNULL,
            )
            if (
                not restored.is_file()
                or restored.stat().st_size != target_info["size"]
                or sha256(restored) != target_info["sha256"]
            ):
                patch_path.unlink(missing_ok=True)
                raise ValueError(f"Verified reconstruction mismatch for {patch_name}")

        patch_size = patch_path.stat().st_size
        ratio = patch_size / target_info["size"]
        if ratio >= max_ratio:
            patch_path.unlink(missing_ok=True)
            continue

        patches.append(
            {
                "abi": abi,
                "baseTag": base_tag,
                "baseVersion": base_tag.lstrip("v"),
                "baseSha256": base_sha,
                "baseSize": base_size,
                "targetSha256": target_info["sha256"],
                "targetSize": target_info["size"],
                "fileName": patch_name,
                "size": patch_size,
                "sha256": sha256(patch_path),
            }
        )

    manifest = {
        "schema": 1,
        "algorithm": "hdiffpatch-zstd",
        "targetTag": target_tag,
        "targetVersion": tag_match.group(1),
        "targets": {
            abi: {
                "fileName": info["fileName"],
                "size": info["size"],
                "sha256": info["sha256"],
            }
            for abi, info in targets.items()
        },
        "baseTags": selected_tags,
        "patches": patches,
    }
    manifest_path = output_dir / "delta-manifest.json"
    manifest_path.write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    return manifest


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target-tag", required=True)
    parser.add_argument("--target-dir", required=True, type=Path)
    parser.add_argument("--bases-dir", required=True, type=Path)
    parser.add_argument("--output-dir", required=True, type=Path)
    parser.add_argument("--hdiffz", default="hdiffz")
    parser.add_argument("--hpatchz", default="hpatchz")
    parser.add_argument("--max-ratio", type=float, default=0.7)
    parser.add_argument("--max-bases", type=int, default=3)
    parser.add_argument("--timeout", type=int, default=300)
    args = parser.parse_args()

    manifest = generate_deltas(
        target_tag=args.target_tag,
        target_dir=args.target_dir,
        bases_dir=args.bases_dir,
        output_dir=args.output_dir,
        hdiffz=args.hdiffz,
        hpatchz=args.hpatchz,
        max_ratio=args.max_ratio,
        max_bases=args.max_bases,
        timeout=args.timeout,
    )
    print(
        json.dumps(
            {
                "targetTag": manifest["targetTag"],
                "patchCount": len(manifest["patches"]),
                "patches": [
                    {
                        "abi": p["abi"],
                        "baseTag": p["baseTag"],
                        "fileName": p["fileName"],
                        "size": p["size"],
                    }
                    for p in manifest["patches"]
                ],
            },
            ensure_ascii=False,
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
