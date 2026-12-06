#!/usr/bin/env python3
"""Benchmark exact-byte APK deltas locally; never publishes or modifies APKs.

Requires hdiffz/hpatchz from the same trusted HDiffPatch build on PATH.
Use original signed APKs of the same ABI; this tool does not verify signing
certificates, version ordering or ABI. See README.md before using results.
"""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
import time


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def run(command, timeout):
    start = time.monotonic()
    subprocess.run(command, check=True, timeout=timeout,
                   stdout=subprocess.DEVNULL)
    return round(time.monotonic() - start, 3)


def benchmark(old, new, target_hash, args):
    with tempfile.TemporaryDirectory(prefix="campushub-delta-") as directory:
        patch = Path(directory) / "update.hdiff"
        restored = Path(directory) / "restored.apk"
        old_hash = sha256(old)
        diff_seconds = run([args.hdiffz, "-c-zstd", str(old), str(new),
                            str(patch)], args.timeout)
        patch_seconds = run([args.hpatchz, str(old), str(patch),
                             str(restored)], args.timeout)
        new_size = new.stat().st_size
        patch_size = patch.stat().st_size
        if (restored.stat().st_size != new_size
                or sha256(restored) != target_hash
                or sha256(new) != target_hash
                or sha256(old) != old_hash):
            raise ValueError("APK changed or reconstructed APK hash mismatch")
        ratio = patch_size / new_size
        return {
            "base": old.name,
            "baseSha256": old_hash,
            "baseBytes": old.stat().st_size,
            "target": new.name,
            "targetSha256": target_hash,
            "targetBytes": new_size,
            "patchSha256": sha256(patch),
            "patchBytes": patch_size,
            "patchRatio": round(ratio, 6),
            "diffSeconds": diff_seconds,
            "patchSeconds": patch_seconds,
            "eligibleBySize": ratio < args.max_ratio,
            "verified": True,
        }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target", required=True, type=Path)
    parser.add_argument("--base", required=True, type=Path, nargs="+")
    parser.add_argument("--hdiffz", default="hdiffz")
    parser.add_argument("--hpatchz", default="hpatchz")
    parser.add_argument("--max-ratio", type=float, default=0.7)
    parser.add_argument("--timeout", type=int, default=300,
                        help="Timeout in seconds for each native command")
    args = parser.parse_args()
    if not 0 < args.max_ratio <= 1 or args.timeout <= 0:
        parser.error("invalid max-ratio or timeout")
    args.target = args.target.resolve()
    args.base = [path.resolve() for path in args.base]
    for path in [args.target, *args.base]:
        if (path.suffix.lower() != ".apk" or not path.is_file()
                or path.stat().st_size == 0):
            parser.error(f"expected a non-empty APK: {path}")
    if args.target in args.base or len(set(args.base)) != len(args.base):
        parser.error("target and bases must be distinct")
    target_hash = sha256(args.target)
    rows = []
    failed = False
    for base in args.base:
        try:
            rows.append(benchmark(base, args.target, target_hash, args))
        except (OSError, subprocess.SubprocessError, ValueError) as error:
            failed = True
            rows.append({"base": base.name, "target": args.target.name,
                         "verified": False, "error": str(error)})
    print(json.dumps({"algorithm": "hdiffpatch-zstd",
                      "maxRatio": args.max_ratio, "results": rows},
                     ensure_ascii=False, indent=2))
    return int(failed)


if __name__ == "__main__":
    raise SystemExit(main())
