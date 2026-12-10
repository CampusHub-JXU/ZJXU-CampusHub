from pathlib import Path
import sys
import unittest

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import verify


class VerifyTest(unittest.TestCase):
    def test_failure_does_not_turn_following_lanes_into_passes(self):
        def fail():
            raise ValueError('failed command')

        results = {'unselected': {'status': 'NOT_RUN'}}
        writes = []
        verify.run_plan({'broken': fail, 'empty': None, 'ran': lambda: None}, results,
                        lambda: writes.append(len(results)))
        self.assertEqual({name: value['status'] for name, value in results.items()},
                         {'unselected': 'NOT_RUN', 'broken': 'FAIL', 'empty': 'SKIP', 'ran': 'PASS'})
        self.assertEqual(writes, [2, 3, 4])


if __name__ == '__main__':
    unittest.main()
