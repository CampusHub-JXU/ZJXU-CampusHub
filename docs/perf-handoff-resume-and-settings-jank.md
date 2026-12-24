# 性能交接：回前台前几秒 + 进入设置页卡顿

> 2026-10-15 接手补充：用户明确主要卡点为「冷启动首页前三秒」和「我的→设置」。后续采集命令见 [emulator-performance-workflow.md](emulator-performance-workflow.md)；下文保留为最初静态交接，不代表后续实测结论。

> 交接对象：Codex（或任何接手的 agent）。状态：**只做了静态代码阅读与环境准备，没有任何已测量的结论**。
> 下文每条「推断」都需要用 Timeline / 帧时数据验证后才能当结论，**不得**据此宣称瓶颈已确认或已修复。

## 1. 要解决的两个问题

1. **回前台前几秒的 view 性能密集**：用户把 App 退到后台再回来，前几秒集中做了一批网络 / 磁盘 / 重建工作。
2. **手动点击进入设置页必卡**（用户原话「手动点击进设置必卡，不知道为啥」）。**尚未复现、尚未测量。**

不在本交接范围：磨砂闪粉开关（已在工作区完成，见 §7）。

## 2. 环境现状（本会话留下的）

| 项 | 值 |
|---|---|
| Flutter / Dart / DevTools | 3.47.2 / 3.13.2 / 2.60.0 |
| 模拟器 | AVD `jxu_test`（x86_64，1080×2400，**60 Hz**），已启动：`emulator-5554` |
| 另一个 AVD | `codex_update_review_20261014`（未启动） |
| adb | `D:\Android\Sdk\platform-tools\adb.exe`（bash 里不在 PATH） |
| 已装包 | `edu.zjxu.jxucampushub.dev`（debug/profile 包名，**已被本次 profile APK 覆盖安装，应用私有数据保留**，含缓存的课表 / 校园卡 / 电费，首页可见）、`edu.zjxu.jxucampushub`（release）、`edu.zjxu.captcha_probe` |
| profile APK | `build/app/outputs/flutter-apk/app-profile.apk`（x86_64，`--dart-define=JXU_PERF_DIAGNOSTICS=true`，已安装） |
| 启动 / 冷启动实测 | `am start -W` COLD `TotalTime` ≈ 1.7 s（单次，仅供参考） |

重建命令：

```bash
flutter build apk --profile --target-platform android-x64 --dart-define=JXU_PERF_DIAGNOSTICS=true --target lib/main.dart
"D:/Android/Sdk/platform-tools/adb.exe" install -r -t build/app/outputs/flutter-apk/app-profile.apk
```

启动模拟器：`pwsh -File .\tools\emulator_zh.ps1 -EmulatorName jxu_test`（会校准时区与时钟）。

## 3. 已踩过的坑（别重复）

- **`adb shell dumpsys gfxinfo` 对 Flutter 无效**：它只统计 Android 原生视图帧，Flutter 渲染在自己的 Surface 上。回前台 8 秒只数到 2 帧，是原生 Activity 的帧，**不是 Flutter 帧**，那份数据已作废，不要引用。
- **仓库自带帧时采集器退后台即停**（`lib/core/perf/frame_timing_collector.dart`，见 `docs/performance-diagnostics.md` §5），所以**无法跨「退后台 → 回前台」采集**。要么用 VM Service Timeline，要么给采集器加一个「回前台」场景（需要先改它的停止语义，并同步文档）。
- **不要在 `jxu_test` 上跑 `flutter test integration_test/...` / `flutter drive`**：默认结束时卸载被测应用并清空私有数据，会丢掉上面那份已登录缓存（AGENTS.md「设备集成测试纪律」）。装包只用 `adb install -r -t`，不要 `flutter run`。
- **模拟器只能代表 UI 线程 / 重建 / 请求时序**。x86 软件渲染的 raster 与 `BackdropFilter` 数据**不能代表真机 GPU**，磨砂 / 流体壁纸的开销要真机才能下结论（项目没有 120 Hz 真机数据，勿宣称 120 FPS）。

## 4. 回前台路径：已读代码得到的清单（均为**静态推断**）

入口 `lib/main.dart:67` `_onAppResumed`，生命周期监听在 `lib/main.dart:209`。

| # | 工作 | 位置 | 备注 / 待验证点 |
|---|---|---|---|
| 1 | 交接门 `enterForeground`：文件锁内写心跳，再**最多等 5 秒**让后台申领释放 | `lib/core/auth/background_session_gate.dart:184` | 其后的刷新都排在它后面；只有后台正持有申领时才真会等 |
| 2 | 后台若真重登过：重载两个 `PersistCookieJar`（clear + `forceInit` 读盘）+ `restoreSession` | `lib/core/network/dio_client.dart:119`、`lib/main.dart:76` | 仅 `committed` 变更时 |
| 3 | `CampusRefreshCoordinator.setForeground(true)` → `requestRefresh`：未登录域先自动登录（OCR + 网络），再并行刷新成绩 / 考试 / 课表 / 校园卡 / 电费 | `lib/app/campus_refresh_coordinator.dart:106` | 成绩 / 考试 / 课表 / 校园卡有 15 分钟新鲜度门控；电费非强制，有缓存即返回 |
| 4 | `runForegroundBackgroundChecks`：重载通知磁盘状态后并行三项 | `lib/app/background_task_dispatcher.dart:106` | 见下两行 |
| 4a | 第二课堂招募监控：有订阅就**每次**请求，且 `fetchAllActivities` **逐页串行**翻页 | `lib/features/second_classroom/second_classroom_background.dart:21`、`second_classroom_service.dart:48` | **无节流**（推断） |
| 4b | 电费 `foregroundCheck`：开了低电量提醒后**每次** `fetchElectricity(forceRefresh: true)`，会拉起 epay100 隐藏 WebView | `lib/features/dorm_electricity/dorm_electricity_background.dart:701` | **无节流**（推断） |
| 4c | 教务处通知补查 | `lib/core/notice/notice_sync_store.dart:261` | 有节流：成功后 2 小时、失败后 30 分钟 |
| 5 | 日历同步 `onAppResumed`（默认关）、桌面组件 `requestSync`（800 ms 防抖，只读缓存） | `lib/app/calendar_sync_coordinator.dart:253`、`lib/features/home/widget/campus_widget_sync.dart:49` | 次要 |
| 6 | 流体壁纸在 `resumed` 时 `_stopDriver` 再重启，重试加载 | `lib/core/theme/widgets/home_fluid_background.dart:204` | 与上面任务完成后的整页重建叠加 |

另一个值得验证的点：`onStateChange` 对 `inactive` 也会 `setForeground(false)`（取消在途自动登录 / 日历同步），随后 `resumed` 会**整套 `_onAppResumed` 重来**，包括 4a / 4b 这两个无节流项。Android 上下拉通知栏 / 弹系统对话框是否真的下发 `inactive → resumed` **没有实测**。

冷启动同理：`runApp` 之后紧接约 10 个 `unawaited` 任务（`lib/main.dart:157-205`）再加暖启动两段并行恢复（`lib/app/app_bootstrap_controller.dart:119`）。

## 5. 设置页卡顿：目前只有线索，没有证据

入口：我的页 `lib/features/my/my_page.dart:533` `context.pushNamed('settings')`；页面 `lib/features/settings/settings_page.dart`（926 行）。静态阅读时看到、**未验证**是否相关的点：

1. 设置页是一个一次性构建全部行的 `ListView(...)`（非懒加载构造），行内有多个 `ValueListenableBuilder` / `FutureBuilder<PackageInfo>`（首次构建就走平台通道）。
2. `_resolveTerm()`（`settings_page.dart:397`）在 `initState` 里 `CurrentTermResolver.instance.resolve()`，完成后 `setState`——可能恰好落在 push 转场期间。
3. 「课表日历」卡片 `initState` 里 `_control.load()` / `_reminder.load()` 读盘后 `setState`（`settings_page.dart:469` 起）。
4. 进入时底层是带 `BackdropGroup` + 多块磨砂磁贴 + 流体 Shader 的「我的」页；`docs/agents/features.md` §1 已记录「转场中 setState 会让被快照的整页重新栅格化亚克力 + Shader」的类似问题，用 `PageTransitionActivity` 让路。设置页 push 进入时是否同样需要让路、是否已经让路，**没验证**。
5. 个性化页（含流体 Shader 参数滑条、预览）是另一个入口，**不要和设置页主页面混为一谈**；先确认用户说的「设置」是哪一页（设置页主页 vs 个性化页）。

## 6. 建议的做法（给接手者）

1. **先复现再动手**：在 `jxu_test` 上用 profile 包，手动「我的 → 设置」多次，确认卡顿在模拟器上能否复现、卡在转场期间还是进入后。若模拟器复现不了，需要真机，别硬猜。
2. **录 Timeline，不要靠体感**：
   - `flutter attach -d emulator-5554`（profile 包）取得 VM Service URI；
   - 项目的 `.dart_tool/package_config.json` 已含 `vm_service`（pub cache 里是 `vm_service-15.3.0`），可写一个脚本 `setVMTimelineFlags(['Dart','Embedder','GC'])` → `clearVMTimeline` → 操作 → `getVMTimeline`，按 `Build` / `Layout` / `Paint` / `Rasterizer` 事件统计耗时与重建次数；或直接用 DevTools 的 Performance / CPU Profiler / Track widget rebuilds。
   - 回前台场景：adb `input keyevent KEYCODE_HOME` → 等 N 秒 → `am start -n edu.zjxu.jxucampushub.dev/edu.zjxu.jxucampushub.MainActivity`，同时录 Timeline。对比后台 5 秒与 45 秒两档。
3. **验证 §4 的推断**：4a / 4b 是否真的每次回前台都发请求（看网络日志 / `AppLogger` 文件日志；日志在应用私有目录 `app_flutter/logs/app_YYYYMMDD.log`，`adb shell run-as edu.zjxu.jxucampushub.dev` 可读）。
4. **改动要小、可对比**：候选改法（均未实施）——给 4a / 4b 加「距上次成功 ≥ N 分钟」的前台节流；把回前台批量工作整体延后到首帧 / 过渡动画结束后；后台时间很短时跳过整套刷新，只做交接门对账。每个改动用同一套录制方式做前后对比再报数。
5. 若要给采集器加「回前台」场景，先改 `frame_timing_collector.dart` 的退后台停止语义，并同步 `docs/performance-diagnostics.md` 与 AGENTS.md 里的「性能诊断仪器化」条目。

## 7. 本会话已完成、与性能无关的改动（工作区未提交）

**磨砂闪粉可选开关**（用户要求）：个性化 → 效果 →「磨砂闪粉」，**默认关闭**，只控制贴图层，模糊 / 雾 / 描边不变。

- `lib/core/theme/glass_style_controller.dart`：新增 `frostGrainEnabled`、`surfaceChanged`、`setFrostGrainEnabled`，键 `frost_grain_enabled_v1`。
- 三处调用点改监听 `surfaceChanged`：`app_tile_surface.dart` / `glass_top_bar.dart` / `glass_container.dart`。
- 首帧前恢复：`lib/app/app_bootstrap_controller.dart`。
- 设置行：`lib/features/settings/widgets/personalization_effects_section.dart`。
- 测试：`glass_style_controller_test.dart`、`frost_grain_test.dart`（「用户开关」组）、`personalization_page_test.dart`（含滑条用例补了 `ensureVisible`，因新行把滑条挤出首屏）。
- 文档：`AGENTS.md`、`docs/design-guidelines.md`、`docs/agents/features.md`、`docs/sparse-acrylic-grain.md`。
- 验证：`flutter analyze` 无问题；`test/shared/widgets`、`test/core/theme`、`test/features/settings`、`test/structure`、`test/preview/sparse_acrylic_preview_test.dart` 全部通过（590 通过，24 跳过）。**未跑全量测试，未做真机视觉验收。**
- **不声称性能收益**：默认关闭只少画一层平铺贴图，没有任何帧时数据证明改善。

## 8. 边界

- 不要把本文 §4 / §5 的推断写进 AGENTS.md 或发布说明当事实。
- 任何「已优化」的说法必须带前后对比数据与测量环境（模拟器 60 Hz x86 / 真机型号）。
- 改动涉及 `lib/core/perf/`、生命周期或后台任务时，同步 AGENTS.md「性能诊断」与「Auth automation」条目及对应 `docs/agents/*.md`。
