# 冷启动首页与我的 → 设置性能排查（2026-10-15）

本次按实际卡点优先处理冷启动首页前三秒和我的 → 设置。工作基于交接文档所在提交 `15b6286`，保留此前磨砂颗粒开关等改动。测试使用已有 `jxu_test` / `emulator-5554`、x86_64 profile 包；安装只用 `adb install -r -t`，未卸载、清数据或运行设备集成测试。

## 设置页：确认并消除重复日历写入

设备原有课表日历同步处于开启状态。设置页加载 `CalendarReminderSettings` 时，即使提醒值仍为 20，也会 `notifyListeners()`，触发协调器再次 upsert 已有课程事件。原生 MethodChannel 默认在 Android 主线程同步执行 Provider 操作，阻塞 vsync；Dart Build / Paint 时间短不能排除这种卡顿。

临时 TimelineTask 只记录固定方法名、不记录参数；同时记录路由 animation tick。三次基线均出现两批 `upsertEventBatch`，单次进入设置累计分别约 **902、873、935ms**。例如第一轮写入在点击后 140–779ms、779–1042ms，动画 tick 在 125ms 后直到 779ms 才再次执行。TickerMode 一直开启，系统未开启移除动画。

修复：

- `CalendarReminderSettings.load()` 保持读取 / 消毒偏好，仅首次加载或有效值变化才通知。真实修改提醒仍触发同步。
- 原生日历通道使用串行后台 TaskQueue 执行 Provider I/O；权限 UI 与 pending result 状态保持 Android 主线程，每个方法仅回复一次。
- 设置页学期、日历显示状态与我的页最终测活状态在转场结束后应用；身份撤销仍立即处理。

相同脚本、相同 APK 构建参数，各三轮对照：

| 指标 | 修复前 | 修复后 |
| --- | --- | --- |
| 进入设置触发的日历 upsert 批次 | 2 / 2 / 2 | 0 / 0 / 0 |
| push 动画 tick 数 | 3 / 4 / 4 | 29 / 29 / 29 |
| push 最大 tick 间隔 | 654 / 623 / 700ms | 23.2 / 19.3 / 19.8ms |
| 点击标记至动画完成 | 1059 / 978 / 1047ms | 541 / 554 / 540ms |
| 点击后 1 秒内 Flutter 帧起点数 | 6 / 8 / 7 | 34 / 35 / 34 |

点击标记是 adb 操作前后的粗粒度 VM 标记，不是触屏输入延迟测量。帧起点数不是 FPS 达标证明；窗口边界可能各有一个未闭合 span，目标 named-end 配对无错。动画 tick 和方法调用使用独立事件交叉验证。临时路由 / 日历探针已从最终代码移除，未保留路由 snapshot 策略实验。

本地原始记录：`output/perf/calendar-probe-settings-{baseline,candidate}*.json`，含运行数据，保持 ignored，不提交。过程与脚本见 [模拟器性能流程](emulator-performance-workflow.md)。

## 冷启动：避免立即启动额外后台引擎

冷启动初始未知身份会取消电费周期任务，身份恢复后重新注册。原先首次延迟为 0，WorkManager 立即执行电费任务并启动第二个 Flutter 引擎，和首页前三秒争用资源。通过 WorkManager 日志与只读数据库副本的 WorkName / WorkSpec 映射确认该任务为电费检查。

电费周期任务新增首次延迟 15 分钟，后续频率仍为 8 小时；每日 8 点提醒保持原行为。冷启动身份和 owner 缓存就绪、生命周期为 resumed 后，主引擎非阻塞执行一次前台提醒检查，复用 30 分钟新鲜缓存，不自动登录。设备 WorkSpec 已验证 `initial_delay=900000`、`interval_duration=28800000`，冷启动不再立即启动该后台引擎。

同时收敛恢复前台的重复工作：电费自动检查使用新鲜缓存；第二课堂自动检查在同 isolate 内 single-flight，成功后 5 分钟内不重复查询，订阅变化使节流失效，手动检查不节流。不声称跨 isolate 一致性已解决。

早期与候选冷启动前三秒采样存在明显波动：基线帧起点数 61 / 153，候选 158 / 159 / 141。最终去探针包三轮为 155 / 157 / 141，最大帧起点间隔仍有约 209 / 166 / 332ms，说明冷启动还有残余停顿。不能据此给出可靠的总体提升百分比；已确认的收益是移除了立即启动第二引擎的负担。首帧之前的原生启动时间与从首个 Flutter 帧开始的三秒是不同指标，不能混用。真机冷启动、GPU、功耗仍需独立测试。

## 流程与回归

新增有界 Timeline 捕获 / 分析工具，固定 serial、冷启动窗口、tap / back 标记；分批读取重叠 ring 并去重，避免清 ring 截断 span。冷启动采集结束关闭启动 trace，防止持续记录导致内存增长。CPU profiling 可选，应与普通计时分开。原始记录保持本地 ignored。

验证：Flutter 全量测试 **2977 通过、104 跳过**；`flutter analyze --no-pub` 无问题；原生 handler 主机 harness 通过；perf Python 9 项通过；仓库诊断 0 errors、19 条大文件警告。profile APK 编译与保数据覆盖安装通过。原生 harness 使用生产 handler 与主机桩，不能替代日历 Provider 权限 / 清理 / OEM 行为的完整设备安全验收。
