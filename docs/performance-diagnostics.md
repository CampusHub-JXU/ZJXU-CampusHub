# 性能诊断（离线帧时采集）— Issue #49 仪器化说明

电脑端模拟器的冷启动首三秒、设置页 push/pop 与后台恢复采集见 [emulator-performance-workflow.md](emulator-performance-workflow.md)。它使用外部 VM Timeline，不改变本页采集器「退后台停止」的规则。已安装 profile 包并完成模拟器采样的证据见后续实测报告；本页历史「尚未安装」只描述 Issue #49 当时的验收状态。

> 状态：**仅仪器化（instrumentation）**。本页只采集与导出 Flutter 帧时数据，
> **不代表** 120 FPS 已达标，也**没有**证明任何瓶颈已被修复。
> 真机（骁龙 8 Elite / 120 Hz）端到端测量**尚未进行**，见「诚实边界」。

## 1. 这是什么

一个默认隐藏的内部页 `性能诊断`，用于在真机上按固定场景采集 Flutter
`FrameTiming`，并把结果导出为 JSON / CSV，供人自行分析。

- 入口：`关于` 页 → `诊断` 分组 → `性能诊断`（仅在启用构建里出现）。
- 路由：`/performance-diagnostics`（`name: 'performance-diagnostics'`）。
- 页面：`lib/features/settings/performance_diagnostics_page.dart`。
- 核心：`lib/core/perf/`（采集器 / 统计 / 报告）。

## 2. 开关（默认关闭）

只有编译期传入：

```bash
flutter build apk --profile --dart-define=JXU_PERF_DIAGNOSTICS=true
```

- `kPerfDiagnosticsEnabled` 来自 `bool.fromEnvironment('JXU_PERF_DIAGNOSTICS')`，
  **默认 false**。
- 未启用时：`关于` 页**不出现**入口；直接访问路由会 fail closed，只显示
  「性能诊断未启用」，**不提供任何开启采样的开关**。
- **不**靠 `kDebugMode` 自动打开：debug 包不会自动开始采样，采集必须显式开始。

## 3. 怎么用（4 步）

1. 选场景 → 点「开始采样」。
2. 离开本页：返回首页，按场景提示操作（滚动 / 切换 tab 等）。
   **离开页面不会停止采集**——采集器是 App 级单例，页面销毁只是注销界面监听。
3. 回到本页点「停止采样」。也可以不等：到 60 秒 / 5000 帧，或应用退到后台，
   会自动停止。
4. **先停止采集**，再复制 JSON / CSV，或导出到文件。采集中导出 / 复制按钮全部
   禁用（结果区标注「最近一次已完成」），避免把上一次的快照当成本次场景。

场景（固定 4 个，不接受自由文本备注）：

| 场景 | 说明 |
|---|---|
| 首页闲置 | 停在首页不动，观察默认流体背景出帧 |
| 首页滚动 | 在首页功能区磁贴列表上下滚动 |
| 切换返回 | 在「首页 / 我的」之间切换并返回 |
| 设置弹窗 | 在设置页滑动并打开一个弹窗 |

## 4. 采了什么

对每个帧回调批次，按到达顺序保存：

| 字段 | 含义 |
|---|---|
| `ui_build_ms` | UI 线程 build 耗时（`FrameTiming.buildDuration`） |
| `raster_ms` | 光栅线程耗时（`FrameTiming.rasterDuration`），含滤镜 / 模糊重采样 |
| `total_span_ms` | vsync → 光栅结束的**流水线跨度**（`FrameTiming.totalSpan`） |
| `vsync_overhead_ms` | 收到 vsync 到开始 build 的等待（`FrameTiming.vsyncOverhead`） |
| `vsync_offset_ms` | 本帧 vsync 起点相对采样开始时刻的毫秒偏移；开始时刻用 `Timeline.now` 在与 `FrameTiming` 相同的原始单调时钟域采样，不是墙钟。采样起点之前的迟到帧会丢弃并计数。 |

`total_span` **不是** `ui_build + raster`，也**不是** GPU 真实耗时。

统计输出：`p50 / p95 / p99 / max`（nearest-rank 分位数，定义见
`frame_timing_stats.dart`），以及「超过 120 Hz 理论间隔的比例」——
固定预算 `1000 / 120 ≈ 8.333 ms`，标签写死为
**「超过120Hz理论间隔比例，非系统掉帧总数」**，避免被读成系统掉帧总数。

预算与显示刷新率是两件事：预算固定 8.333 ms；显示刷新率单独作为**开始瞬间
快照**记录。

## 5. 边界与硬约束

- 只在**显式** `start()` 后注册 `SchedulerBinding.addTimingsCallback`；
  停止 / 到上限 / 到时长 / 退后台都会注销。**没有任何默认回调**。
- 上限：`5000` 帧或 `60` 秒（一次性 `Timer`，不是持续 ticker）。到上限即停止
  并记录原因，不静默丢弃。
- 采集器**不主动请求任何新帧**，不创建持续 ticker，不逐帧 `setState`。
- 时间戳双保险：运行起点之前的迟到批次被丢弃并计数；每次运行有唯一 epoch，
  重启后旧回调的迟到批次按 epoch + 时间戳丢弃，不会把上一个场景的帧算进新场景。
- 应用退到后台（paused / hidden / detached）**诚实停止**；站内导航不停止。
  回到前台**不会**自动重启。
- 显示刷新率是开始瞬间快照：LTPO / 省电 / 温控会让它随场景变化，**不代表
  真实面板帧率**。真实面板 FPS、温度、电池、GPU 型号、Impeller 后端在无 API
  的情况下记为 `unknown`，不猜测。
- 构建模式按 `kDebugMode / kProfileMode / kReleaseMode` 如实记录。
- Flutter 版本写的是**配置基线**（`3.47.2` + 出处），不是运行时探测；
  不写 `Platform.version`（可能含主机名 / 用户名）。

## 6. 隐私

采集与导出**只包含**：固定场景 id、时长数字、样本偏移、构建模式、刷新率快照、
可选的流体背景帧率档位，以及固定为 `unknown` 的设备字段。

**不包含**：账号 / 学号 / 凭据、URL / 来源、课表 / 日历 / 通知内容、日志内容、
设备标识（serial / Android ID / fingerprint / locale）、用户名或主机名。

- 不联网、不上传、不读 `AppLogger` 的任何内容。
- 剪贴板只在用户点按钮时写入，**不会自动复制**。
- 内置**不做**后台磁盘写入；只有用户主动导出才写文件。

## 7. 导出

- **复制 JSON 报告**：结构化报告（schema 版本、场景、起止 ISO 时间、统计、
  元数据）。可直接粘贴发送，不需要电脑或数据线。
- **复制 CSV 原始帧**：逐帧表（最多 5000 行）。单元格只有固定枚举串与数字，
  仍做转义与公式注入防护。
- **导出到文件**：写入应用私有支持目录下的固定子目录 `perf_diagnostics`，
  固定文件名 `perf_diagnostics_1..3.{json,csv}`，**只保留最近 3 次**（槽位轮转），
  不会无限增长。写入用「临时文件 + rename」原子替换。

采集中所有导出 / 复制动作都被禁用（处理器还会再查一次采集器真实状态），导出成功
提示会写明**导出的是哪一次**（场景 + 开始时间）。结果区标题为「结果（最近一次已完成）」。

文件在应用私有目录里，其它应用与电脑**无法直接读取**，只作本机留档；
跨设备分享请用「复制」。导出失败只提示「导出失败，请稍后重试」，
不打印绝对路径或异常细节。

## 8. 诚实边界（未验证项）

- **真机 120 Hz / 骁龙 8 Elite 端到端未测**：本页只提供仪器化，是否真有掉帧、
  瓶颈在哪，需要真机跑出数据后另行分析。本仓库**没有**骁龙 8 Elite 数据，
  也不声称 120 FPS 达标。
- Widget 测试**不能**证明 120 Hz 流畅度；`flutter test` 不产生真实帧时。
- **本地 profile APK 已构建**（`flutter build apk --profile
  --dart-define=JXU_PERF_DIAGNOSTICS=true`，产物 `app-profile.apk`，`.dev` 身份），
  但**没有安装到任何设备、没有运行**：构建成功只证明能编译，**不证明**任何帧率，
  也不代表已发布 / 可升级。真机 120 Hz 数据仍未采集。
- Android 设备型号与 SDK 版本记为 `unknown`（**未引入 `device_info_plus`**，
  不猜测）；Impeller 后端、GPU、温度、电池同样 `unknown`。
- **帧时域自检（未来真机时再做，非本次声明）**：真机上建议对 4 个场景分别人工
  核对 `vsync_offset_ms` 是否小范围（如 0..运行时长）单调递增——这只说明采集
  用的是官方 `FrameTiming` 的同一原始单调时钟，**不是**合成数据证明。
- `total_span_ms` 是 vsync→光栅结束的流水线跨度，**不等于**「系统掉帧总数」；
  「超过120Hz理论间隔比例」只是固定 8.333 ms 预算下的超预算比例，两者都不应被
  读成设备掉帧计数。

## 9. 文档状态

- 本页（`docs/performance-diagnostics.md`）随 Issue #49 一起提交。
- 全局文档（`AGENTS.md` 快照 + 拆分索引、`docs/agents/features.md` §8b、
  `docs/agents/testing.md`、`docs/design-guidelines.md`）原先因并发 #42 车道
  而排队，现已在同一分支应用；**不合并**任何其它 PR。

## 10. 测试

- `test/core/perf/frame_timing_stats_test.dart` — 分位数定义、极值、空集、预算回退、格式化。
- `test/core/perf/frame_timing_collector_test.dart` — 显式开始、上限、时长、后台停止、
  迟到批次 / epoch、不请求帧、开关守卫。
- `test/core/perf/frame_timing_report_test.dart` — JSON / CSV 白名单、隐私、转义、
  有界轮转、无网络。
- `test/features/settings/performance_diagnostics_page_test.dart` — 页面交互、离开页面继续采集、
  节流、复制 / 导出、采集中禁用导出且停止后导出的是当前运行、失败提示、360dp + 2× 字号。
- `test/features/settings/about_diagnostic_entry_test.dart` — 入口开关一致性。
- `test/app/performance_diagnostics_route_test.dart` — 路由注册 + 默认 fail closed。
- `tools/previews/performance_diagnostics_preview_test.dart` — 预览渲染（显式运行预览）。

## 11. 2026-11 滚动与高刷优化

针对用户反馈「滑动卡顿 / 疑似锁 60Hz」，落地以下静态/原生优化（真机帧时对比待安装 `.dev` 包后实测）：

- **高刷新率请求**：`MainActivity.kt` 新增 `requestHighRefreshRate()`（`onCreate` / `onResume` 调用，API ≥ 23），按当前分辨率选取最高 `refreshRate` 的 `Display.Mode` 写入 `window.attributes.preferredDisplayModeId`，解决部分 LTPO / HyperOS 设备默认锁定 60Hz 的问题。
- **去除无效/高开销滚动模糊（保留 Dock 液态玻璃）**：
  - `AppTileSurface` 新增 `blurred` 参数（默认 `true`）；首页功能区位于纯色纸面之上，`FunctionZoneSection` 全部磁贴（含搜索条）传入 `blurred: false`，跳过 `BackdropFilter.grouped`。
  - `my_page.dart` 移除外层整页 `IntrinsicHeight`（改 `CustomScrollView` + `SliverFillRemaining(hasScrollBody: false)` 消除每帧内在尺寸测量），并关闭 `_MyAccountTile` / `_MyTile` 的 `liquid: true`（避免滚动时逐帧重建 fragment shader 与 `markNeedsPaint`）。
- **长列表惰性化与无谓重建消除**：
  - 通知中心校园公告 tab（`notification_center_page.dart`）由 `ListView(children:)` + 整组 `NoticeGroupSection` 改为 `CustomScrollView` + `SliverList.builder`。
  - 第二课堂活动列表（`second_classroom_page.dart`）由 `ListView(children:)` 改为 `ListView.builder`。
  - 设置页（`settings_page.dart`）将 `PackageInfo.fromPlatform()` 提取为 `static final` 缓存，避免每次 `build` 重复触发平台通道。
