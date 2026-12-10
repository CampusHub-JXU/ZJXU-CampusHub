# Full CI workflow refactor

The required `Flutter Analyze And Test` job still covers source checks, release-policy and delta guards, both Workers, the update lifecycle Kotlin host checks, the Flutter matrix and the Android lane. The Android lane still checks the same input classes and runs the same APK, Android unit, and per-ABI ONNX checks when required. It is independent of Flutter analysis, so Android builds no longer wait for format, analyzer or diagnostics; the final gate still waits for both. Manual Android and coverage options remain.

The Flutter jobs partition only the original default `test/**/*_test.dart` set. Every file goes to exactly one of five bins; largest approximate suite (source bytes) first goes to the least loaded bin, ties deterministic. It requires no cache or timing service. A cold or large native APK may still exceed the ordinary five-minute target. Sharding can increase runner setup minutes; report wall time and summed job durations separately.

Run `python3 -m unittest tools/ci/test_plan_flutter_shards.py` to check completeness, deterministic planning and discovery. No source or existing test bodies are changed.

The private exact-commit release contract explicitly requires the five new private shard jobs and the Android lane; the public repository still requires its original two shards. The existing commit, source repository, branch, event, latest attempt, uniqueness and successful conclusion checks are unchanged. A future topology change should update the private contract in the same PR.
