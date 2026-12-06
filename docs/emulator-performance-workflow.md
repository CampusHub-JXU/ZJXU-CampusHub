# Emulator performance workflow

This workflow captures Flutter VM Timeline data for two repeatable scenarios: the first three seconds of a cold app launch and a My → Settings push/pop. It is for UI sequencing and VM-span diagnosis on the existing emulator. It does not establish physical-device GPU cost or prove a user-visible issue has been fixed.

Measured investigation and fixes: [cold startup and Settings results](perf-cold-start-settings-results.md).

## Pixel_9 AVD 资源基线与 Quick Boot 抖动（2026-12-06 实测）

`Pixel_9`（android-36 google_apis x86_64）的卡顿来源与宿主 GPU 无关：GPU 始终是
`NVIDIA GeForce RTX 5060 Laptop GPU`（GLES 3.1 / OpenGL 4.5，`nvidia-smi` 可见 qemu
进程），WHPX 10.0.26300 可用。真正有差异的是 Quick Boot 快照与 vCPU 数量。

| 场景 | 客户机 MemTotal | 客户机 vCPU | Settings 滑动 jank | p90 / p99 | CampusHub 冷启动 |
|---|---|---|---|---|---|
| Quick Boot，2GB / 4 vCPU（A00） | 2018816 kB | 4 | 11.11%（单轮） | 40 / 65 ms | 9.81 s |
| Quick Boot，2GB / 4 vCPU（复测首轮） | 2018816 kB | 4 | 18.07% | 29 / 1050 ms | 6.23 s |
| 冷启动，2GB / 4 vCPU（A10） | 2018816 kB | 4 | 0.43% | 18 / 19 ms | 8.33 s |
| 冷启动，2GB / 6 vCPU（B10） | 2018816 kB | 6 | 0.43% | 18 / 18 ms | 6.37 s |
| 冷启动，6GB / 6 vCPU（C10） | 6071588 kB | 6 | 0.43% | 18 / 19 ms | 6.79 s |

结论：

- **首屏卡顿主要来自 Quick Boot 快照**。恢复快照后的第一轮滑动会出现 11–18% 掉帧，
  p99 可达 1 秒；同一 AVD 冷启动后稳定在 0.43% / p99 19 ms。改过内存或 vCPU 后必须
  冷启动一次，`-Mode Performance` 已强制 `-no-snapshot-load`（不清应用数据）。
- **vCPU 4 → 6 明显缩短冷启动**：CampusHub `am start -W` 从 8.3 s 降到 6.4–6.8 s。
  6GB 内存提供多应用驻留余量，但在单应用滑动测试里并不改变帧率。
- **两个 AVD 配置陷阱**：`hw.ramSize` 只接受整数 MB，写 `6G` 会被 emulator 静默忽略并
  回落到 2048 MB；`hw.cpu.ncore` 请求 8 会被 emulator 36.x 裁剪到 6。脚本的
  `-Mode Performance -ApplyAvdTuning` 会写入 `6144 / 6 / 512M`，并在客户机侧校验实际值。
- **`dumpsys gfxinfo` 对 Flutter 无效**：CampusHub 渲染在自有 SurfaceView 上，HWUI 帧数
  为 0；Flutter 帧率请用 Timeline 采集或 `dumpsys SurfaceFlinger --latency`。

推荐 AVD：`hw.ramSize=6144`、`hw.cpu.ncore=6`、`vm.heapSize=512M`、`hw.gpu.mode=host`。

## Protect the installed app data

Use the already booted `jxu_test` emulator (`emulator-5554`) and always pass its serial. The `.dev` installation contains useful cached/private data. Do not run `flutter test integration_test/...`, `flutter drive`, `flutter run`, uninstall, `pm clear`, or emulator wipe on this device. If a candidate APK must be installed, first finish and save baseline captures, then use only `adb -s emulator-5554 install -r -t <apk>`; a signature/install failure must stop the run rather than trigger an uninstall fallback. The capture tool only uses `am force-stop` for cold startup, which preserves the app's data.

Keep the emulator at the same resolution, refresh rate, orientation, power state, and screen position across runs. Close unrelated foreground apps. Capture at least three baseline and three candidate runs; compare medians and tails, not a single maximum. Do not change emulator or build mode between the paired groups.

## Capture cold startup

From the repository root, run:

```powershell
dart run tools/perf/capture_timeline.dart `
  --serial emulator-5554 `
  --cold-start `
  --scenario cold-start-baseline-1 `
  --duration-seconds 8 `
  --build-mode profile `
  --cpu-profile `
  --output output/perf/cold-start-baseline-1.json
```

Cold mode force-stops the app without clearing data, starts the explicit Activity with Flutter's startup trace and Dart profiling flags, then discovers the fresh VM Service URI from the current app process's logcat. It does not change VM Timeline flags or clear the startup ring before its first drain. At capture cleanup it disables Timeline recording on this cold-launched process so startup tracing cannot continue consuming memory; manual/resume attaches restore their prior flags. The host-side launch-to-first-drain elapsed time is recorded separately because it cannot be aligned precisely with the VM's trace clock. The capture continues for eight seconds after connection; startup analysis selects the first 3000ms beginning at the first Flutter `Animator::BeginFrame`.

```powershell
python tools/perf/analyze_timeline.py `
  output/perf/cold-start-baseline-1.json `
  --startup-3s
```

The optional CPU profiler records VM samples only when Dart profiling is available; the summary reports the top sampled VM stacks for the selected time window. It omits source URLs/paths and caps each stack at eight frames. Profiling can add overhead and is a diagnostic run, so also capture otherwise identical runs without `--cpu-profile` when comparing timings.

## Capture My → Settings push/pop

The standard 1080×2400 layout places the Settings row near `(540,950)`. Check the current screen before using that coordinate; adjust it if layout or resolution differs.

```powershell
dart run tools/perf/capture_timeline.dart `
  --serial emulator-5554 `
  --scenario settings-push-pop-baseline-1 `
  --duration-seconds 8 `
  --tap 540,950 `
  --tap-after-seconds 1 `
  --keyevent KEYCODE_BACK `
  --keyevent-after-seconds 5 `
  --build-mode profile `
  --output output/perf/settings-baseline-1.json
```

Analyze one-second windows relative to the action markers. The action duration is an adb/host-triggered interval; the VM marker brackets the adb command, so use it as a coarse transition window rather than an input-latency measurement.

```powershell
python tools/perf/analyze_timeline.py output/perf/settings-baseline-1.json --action-window-ms tap:0:1000
python tools/perf/analyze_timeline.py output/perf/settings-baseline-1.json --action-window-ms keyevent-KEYCODE_BACK:0:1000
```

To measure resume after five or 45 seconds in the background, use `--background-seconds 5` or `45` (maximum 60). The tool sends HOME, waits before clearing the timeline, then starts the explicit Activity and captures the requested duration. Cold-start and background-resume options cannot be combined.

```powershell
dart run tools/perf/capture_timeline.dart `
  --serial emulator-5554 `
  --scenario resume-45s-baseline-1 `
  --background-seconds 45 `
  --duration-seconds 8 `
  --build-mode profile `
  --output output/perf/resume-45s-baseline-1.json
python tools/perf/analyze_timeline.py output/perf/resume-45s-baseline-1.json --action resume
```

## Compare a candidate

Use identical scenario arguments and output names for baseline/candidate runs. For example, compare the first startup three seconds:

```powershell
python tools/perf/analyze_timeline.py `
  --baseline output/perf/cold-start-baseline-1.json `
  --candidate output/perf/cold-start-candidate-1.json `
  --startup-3s
```

Settings windows use the same selector on both traces, for example `--action-window-ms tap:0:1000`. Ensure both captures contain the requested marker. Repeat captures and compare the same metric/window across runs. Summary values include separate Build, Layout, Paint, `Animator::BeginFrame`, and `GPURasterizer::Draw` spans, plus intervals between frame starts. These are overlapping engine spans, not additive CPU budgets. Frame-start intervals over 16.67ms are a threshold count, not a dropped-frame count.

The capture reads the retained VM timeline repeatedly without clearing between polls and deduplicates overlapping reads. Named `B/E` spans pair by process/thread/name/category (allowing different spans to overlap on one thread); nameless `E` uses the nested stack fallback. The analyzer reports overall pairing diagnostics and separate diagnostics for the target frame/build/layout/paint/raster spans. Check target diagnostics when validating these reported groups; unmatched unrelated trace events can be normal in other VM subsystems.

## Privacy and interpretation limits

Raw VM Timeline JSON can contain detailed runtime trace data and optional CPU sample stacks. Keep it local under ignored `output/perf/` (or the tool's private system-temp default); do not commit or attach raw captures. The analyzer emits a small summary and drops event arguments, names outside fixed span categories, and CPU sample stacks. Do not enable app/network logging for this workflow.

The x86_64 emulator is useful for UI-thread scheduling, rebuild/layout/paint spans, event order, and request timing. Its software/emulated raster timings do not measure a physical GPU or predict `BackdropFilter` cost on a phone. The `build_mode` field is the operator's supplied label, not an independently verified VM property. Flutter VM startup timestamps and host process-launch timing are separate clocks. CPU sampling is VM-level evidence, not a full Android system CPU profile. Confirm visual jank, thermal behavior, and GPU cost on representative physical hardware before making device-performance claims.
