"""Check completeness and stability of the Full test shard planner."""

from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from tools.ci.plan_flutter_shards import discover, partition


class PlannerTest(unittest.TestCase):
    def test_files_appear_once_and_input_order_does_not_matter(self):
        files = [(f"test/{i}_test.dart", 4096 + i % 4) for i in range(36)]
        assigned = partition(files, 5)
        self.assertEqual(assigned, partition(list(reversed(files)), 5))
        self.assertCountEqual(
            [path for shard in assigned for path in shard],
            [path for path, _ in files],
        )
        self.assertTrue(all(assigned))

    def test_balances_clustered_heavy_suites(self):
        files = [(f"test/{i}_test.dart", w) for i, w in enumerate([8, 7, 6, 5, 4])]
        sizes = dict(files)
        self.assertEqual(
            sorted(sum(sizes[path] for path in shard) for shard in partition(files, 2)),
            [13, 17],
        )

    def test_missing_tests_cannot_pass_as_empty_shards(self):
        for rows, count in (([], 1), ([("test/a_test.dart", 1)], 2),
                            ([("test/a_test.dart", 1)] * 2, 2)):
            with self.subTest(rows=rows, count=count), self.assertRaises(ValueError):
                partition(rows, count)

    def test_discovers_default_suffix_recursively(self):
        with TemporaryDirectory() as work:
            root = Path(work, "test")
            nested = root / "a space"
            nested.mkdir(parents=True)
            (nested / "x_test.dart").touch()
            (nested / "manual_preview.dart").touch()
            self.assertEqual(discover(root), [((nested / "x_test.dart").as_posix(), 4096)])
