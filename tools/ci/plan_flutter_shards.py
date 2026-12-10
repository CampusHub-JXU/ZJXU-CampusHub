"""Deterministic, complete partition of Flutter test files."""

import argparse
import os
from pathlib import Path
import sys


def discover(directory: Path) -> list[tuple[str, int]]:
    if not directory.is_dir():
        raise ValueError(f"test directory missing: {directory}")

    def fail(error: OSError) -> None:
        raise error

    discovered = []
    for root, dirs, files in os.walk(directory, onerror=fail):
        for name in dirs + files:
            if not name.endswith("_test.dart"):
                continue
            path = Path(root, name)
            if not path.is_file():
                raise ValueError(f"discovered test is not a file: {path}")
            # Retain the ordinary test root and do not traverse symlink dirs,
            # matching the previous find invocation.
            discovered.append((path.as_posix(), max(path.stat().st_size, 4096)))
    return discovered


def partition(files: list[tuple[str, int]], count: int) -> list[list[str]]:
    if not 1 <= count <= len(files):
        raise ValueError("too few test files for the requested shard count")
    if len({path for path, _ in files}) != len(files):
        raise ValueError("duplicate input paths")
    if any(weight <= 0 for _, weight in files):
        raise ValueError("test weights must be positive")
    shards: list[list[str]] = [[] for _ in range(count)]
    totals = [0] * count
    for path, weight in sorted(files, key=lambda p: (-p[1], p[0])):
        index = min(range(count), key=lambda i: (totals[i], len(shards[i]), i))
        shards[index].append(path)
        totals[index] += weight
    return [sorted(shard) for shard in shards]


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--count", type=int, required=True)
    parser.add_argument("--index", type=int, required=True)
    args = parser.parse_args()
    if not 1 <= args.index <= args.count:
        parser.error("--index must be between 1 and --count")
    try:
        shards = partition(discover(Path("test")), args.count)
    except (OSError, ValueError) as error:
        parser.error(str(error))
    for path in shards[args.index - 1]:
        sys.stdout.buffer.write(os.fsencode(path) + b"\0")


if __name__ == "__main__":
    main()
