# 应用内更新：原生显式状态机重构计划（草案）

> 来源：2026-10-16 Codex（gpt-6.1-sol）设计审查第 4 节，基于 `HEAD eaaf067`。本文是计划，尚未实施。
> 代码路径缩写：`K/` = `android/app/src/main/kotlin/edu/zjxu/jxucampushub/platform/update/`。

## 0. 目标与不变的部分

**目标**：「这次更新是否仍有效、下载是否仍归我管、下一步允许做什么」只由原生一个地方回答。Dart 负责查 Release、展示状态、发命令，不再自行判定记录是否过期，也不再持有换线计划。

**保留不动**（都已经过验证，重构只改它们的调用位置）：

- 精确归属对账：`AppUpdateOwnership`
- 单活动请求和 generation 守卫
- APK 校验：`AppUpdateVerifier`（包名 / 签名 / versionCode / ABI / 摘要）
- 窄 FileProvider 和 URL 白名单：`AppUpdateContract`
- 完成广播权限保护、通知中转页
- SharedPreferences 存储和 `commit()` 同步写；不引入数据库或状态框架

## 1. 目标模型

```text
UpdateTask（schema = 2，单条）
  target:   versionName, releaseTag, assetFileName, sha256, sizeBytes, abi
  plan:     mode(auto | manual), sources[有序], tried[]
  attempt:  attemptId(=generation), source, url, managedFileName, downloadId
  stage:    见下表（唯一的持久化阶段）
  failure:  reason?            —— 仅当 stage = FAILED
  verifiedVersionCode: Long?   —— 校验通过后写入
  wantsInstall: Boolean        —— 见待决问题 A
```

**持久化阶段**（取代现在的 `pendingEnqueue / verified / installerOpened / permissionRequired / failureReason` 布尔组合）：

| stage | 含义 | 允许的下一步 |
|---|---|---|
| `ENQUEUING` | 已落盘，DM 入队结果未知 | → DOWNLOADING / RECONCILE_REQUIRED / FAILED |
| `DOWNLOADING` | 持有 downloadId | → AWAITING_VERIFY / FAILED / （换源）ENQUEUING |
| `AWAITING_VERIFY` | DM 已成功，未校验（进程被杀后可重做） | → READY / FAILED / （摘要失败换源）ENQUEUING |
| `READY` | 校验通过，可安装 | → INSTALLER_LAUNCHED / SUPERSEDED |
| `INSTALLER_LAUNCHED` | 已拉起系统安装器 | → READY（取消返回）/ SUPERSEDED |
| `FAILED(reason)` | 任务确认已停 | → ENQUEUING（重试）/ CLEANUP_PENDING |
| `RECONCILE_REQUIRED` | 归属不明，**保留身份** | → 重新对账 → DOWNLOADING / ENQUEUING / FAILED |
| `CLEANUP_PENDING` | 已决定退役但 DM 移除没确认 | → 退役确认后清空记录 |

**只观察、不持久化**的状态：下载进度、"正在校验"、安装权限是否已授予。这些每次查询时实时读取，不再写成持久化布尔。

**纯函数转移**：新增 `AppUpdateMachine.reduce(task, event) -> (task', effects)`。

- 事件：`Start / Enqueued / EnqueueFailed / DmObserved(Found | Absent | Unavailable) / VerifyResult / InstallRequested / InstallerLaunched / Resumed(installedCode, installedName) / Cancel / RetireResult(Retired | Retained | Unavailable) / SwitchSource`
- Effects：`Enqueue / Remove / Verify / LaunchInstaller / Notify / DeleteFile`

Manager 只负责执行 effects，不再做判断。这样可以在宿主机上对转移表做穷举测试，不依赖任何 Android 桩。

## 2. 分步计划

每步单独一个 PR，合入后主干可以发版。每步的完成标准都是：`flutter analyze`、受影响的 Dart 测试、`python tools/update_native_tests/run.py` 全部通过；第 3 步起另外要求 `jxu_test` 模拟器验收。

### 第 0 步：先补安全网（约 1–2 天，低风险）

- 把 `tools/update_native_tests/run.py` 接进 `ci.yml`；现在 CI 不跑它。
- 写特征化测试，固定当前行为，包括 Codex 列出的 P1 场景：
  - 入队后、id 回写前进程被杀，随后扫描失败；
  - DM 查询抛一次异常；
  - 取消失败；
  - 外部安装 N 或 N+1。

  已知错误的行为先标 `skip` 并写明原因，等第 3 步修好再打开。
- 模拟器端到端脚本：`tools/update_e2e/`，覆盖真实 DownloadManager → 真实 FileProvider → 系统安装器 → 覆盖安装 → 重开后不再提示旧包。测试 APK 从哪来见**待决问题 B**。

### 第 1 步：状态机和模型（约 2–3 天，零行为变化）

- 新增 `K/AppUpdateTask.kt`（模型）和 `K/AppUpdateMachine.kt`（`reduce` 加转移表），先不接线。
- 宿主测试穷举「每个 stage × 每个事件」：非法转移必须显式拒绝，不能静默放过。
- 用 Kotlin 写版本比较（versionName 语义版本 + versionCode），与 Dart 的 `AppRelease.isVersionNewer` 共用同一份测试用例表。

### 第 2 步：Store v2 和迁移（约 1 天，中风险）

- 新档案 `app_update_managed_v2`：单个 JSON 字段加 `schema`，整条原子写；保留 `attempt_sequence`。
- v1 → v2 迁移按布尔组合映射到 stage。映射不了的一律进 `RECONCILE_REQUIRED`，**绝不直接删除**，保证归属不丢。迁移成功后删除 v1 键。
- 测试：用 v1 所有可能出现的布尔组合做表驱动迁移测试。

### 第 3 步：Manager 改成执行器（约 2–3 天，最高风险）

- `computePhase`、`markFailed`、`markReconcileUnresolved`、`retireOwned` 的判断逻辑都搬进 `reduce`，Manager 只读写 Store 并执行 effects。这一步顺带修复三条 P1：
  - **孤儿下载**：对账不完整时保持 `RECONCILE_REQUIRED` 并保留身份；取消或重试前必须先重新对账。
  - **一次查询失败被写成永久失败**：`dmStatus` 区分 `Absent` 和 `Unavailable`；`Unavailable` 不改变 stage。
  - **取消失败被显示成空闲**：取消返回 `Retired / Retained / Unavailable`，只有 `Retired` 才清空记录；其余进 `CLEANUP_PENDING`。
- 版本有效性统一在原生判断：resume、query、通知点击、手动安装这四个入口都先执行 `Resumed(installedCode, installedName)`。已安装版本不低于目标时进入 SUPERSEDED，清理后返回 idle。
- 完成广播瘦身：只写 `AWAITING_VERIFY` 并安排校验，然后立刻 `finish()`。进程被杀也没关系，下次查询会看到 `AWAITING_VERIFY` 并重做校验。这样消除了 `goAsync` 超时风险。
- 通道改到后台 `TaskQueue`（做法同 `calendar_sync`）。权限界面和安装器调用仍回主线程。
- 通道协议：phase 字符串保持兼容，新增 `cleanupPending`、`reconcileRequired`，以及取消结果字段 `retired: bool`。
- 模拟器验收：A/B 走正常下载 → 安装 → 重开；另外人为制造取消失败、对账不明两种场景，确认 UI 不会显示成空闲。

### 第 4 步：换线计划移到原生（约 1–2 天，中风险）

- `startDownload` 改为接收 `mode` 和有序的 `sources`（Dart 按设置页的线路偏好和 R2 标记生成），计划持久化在任务里。
- 明确失败（DM 失败、摘要不符）由原生在 `reduce` 中自动换到下一个源，不依赖弹窗是否开着。
- 低速 / 停滞检测（见**待决问题 C**）留在 Dart，但不再持有状态：判定后只调用 `switchSource(reason)`，由原生决定下一个源。弹窗关闭再打开时，从原生读取 `tried / source` 恢复显示，停滞计时从头开始（文档里写明这一点）。

### 第 5 步：Dart 收敛和删除（约 1–2 天，低到中风险）

- 删除以下逻辑：
  - `ApkUpdateController._isSuperseded` 及其中的语义版本删除逻辑；
  - 弹窗里「其他版本的失败投影为 idle」的过滤（`update_dialog.dart:102` 一带）；
  - `ApkDownloadRouter` 的 `_remaining / _activeRequestKey / _autoActive`。
- 状态解码（`ApkUpdateStateCodec`）支持新 phase，UI 给 `cleanupPending` / `reconcileRequired` 显示「正在确认旧下载…」和重试按钮。
- 预期净删除的 Dart 代码多于新增。

### 第 6 步：收尾（约 1 天）

- 统一安装入口：自动安装、手动安装、通知中转三条路径合并成同一个 `InstallRequested` 事件（第 3 步之后这里基本只是删代码）。
- R2 标记：发布 workflow 如果发现基址不是固定域名就直接失败，不再生成客户端不读取的配置。
- 更新文档：`docs/in-app-update.md`（状态表改为本文第 1 节内容）、`AGENTS.md` 平台通道段落、`docs/agents/platform-channels.md`，并修正 `docs/r2-apk-distribution.md:175` 与实测记录矛盾的地方。

**合计约 9–14 个开发日，另加每步的模拟器验收。** 比 Codex 估算的 4–7 天多，是因为把安全网、迁移和文档也算进来了。

## 3. 待决问题（需要维护者拍板）

- **A. 下载完成后是否保留自动拉起安装器？**
  - 保留：第 3 步继续带着 `wantsInstall` 和 resume 续装逻辑。
  - 改为下载完成后由用户点「安装」（发通知提醒）：可以删掉 `userWantsInstall`、`maybeAutoOpenOrNotify` 以及大部分续装分支，状态机少一条路径。
  - 建议：**改为用户点击**。
- **B. 端到端测试用的 APK 从哪来？**
  - 方案一：只在 debug 构建里允许一个本地可信源（比如 `http://10.0.2.2`）。release 白名单不变，并用结构测试锁住。
  - 方案二：本机持有 release 签名，构建两个不同 versionCode 的 release 包，走真实白名单。

  方案一简单，但白名单多了一条 debug 分支；方案二更真实，但依赖签名密钥。
- **C. 是否保留低速 / 停滞自动换线？**
  - 保留：第 4 步按上面的做。
  - 暂时去掉，只按明确失败换线：第 4 步可以减半，Router 也可以基本删除。
  - Codex 建议先去掉，等有真实下载数据再加回来。
- **D. 发版节奏**：第 0–2 步可以随任意版本发；第 3–5 步建议在同一个小版本里发，让 Store 迁移只发生一次。
