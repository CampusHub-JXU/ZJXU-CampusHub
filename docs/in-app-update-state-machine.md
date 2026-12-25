# 应用内更新：原生显式状态机（设计契约）

> 2026-10-16 起取代「原生记录 + Dart 判定过期 + 弹窗持有换线计划」的旧设计（Codex 设计审查，见 `docs/in-app-update-state-machine-plan.md`）。
> 本文是 Dart / Kotlin / 测试三方的**唯一契约**；实现与本文不一致时以本文为准修实现，确需改契约先改本文。
> `K/` = `android/app/src/main/kotlin/edu/zjxu/jxucampushub/platform/update/`。

## 1. 职责划分

| 层 | 负责 | 不再负责 |
|---|---|---|
| 原生（唯一权威） | 更新任务的全部生命周期：入队、归属对账、换源（明确失败自动换；Dart 建议换）、校验、自动 / 手动安装、版本是否已被安装、清理 | — |
| Dart 控制器 | 查 Release、按设置页偏好生成有序候选源、发命令、解码状态 | 判定记录是否过期（删除 `_isSuperseded`）、持有换线计划 |
| Dart 停滞观察器 | 弹窗打开时按轮询进度判断「连接超时 / 停滞 / 低速 / 长暂停」，**只**调用 `switchSource(reason)` | 选下一条源、记住已试过的源 |
| 弹窗 | 投影状态、按钮 | 过滤「别的版本的失败」以外的任何业务判断（见 §6.3） |

保留不动：`AppUpdateOwnership`（精确归属判定）、`AppUpdateVerifier`、`AppUpdateContract` 的 URL 白名单（只新增 debug 测试源，见 §8）、FileProvider 路径、完成广播权限保护、`AppUpdateInstallActivity` 中转、通知。

## 2. 持久化模型（Store v2）

SharedPreferences 新档 `app_update_managed_v2`，每次写入用一个 `commit()` 写全部键（原子），保留独立的 `attempt_sequence`（只增不减，清空任务也保留）。

```kotlin
internal enum class Stage {
    ENQUEUING,          // 已落盘，DM 入队结果未知（进程可能死在 enqueue 与回写之间）
    DOWNLOADING,        // 持有 downloadId
    AWAITING_VERIFY,    // DM 已成功 / 行已消失，待校验（进程死了下次查询会重做）
    READY,              // 校验通过
    INSTALLER_LAUNCHED, // 已拉起系统安装器
    FAILED,             // 任务确认已停（failureReason 必有值）
    RECONCILE_REQUIRED, // 归属不明：保留身份，后续每次查询 / 取消前都重新对账
    CLEANUP_PENDING,    // 已决定退役当前尝试，但 DM 移除尚未确认（cleanupIntent 必有值）
}

internal enum class CleanupIntent { CANCEL, SUPERSEDED, SWITCH }

internal data class Task(
    val requestKey: String,          // 任务身份 = 目标 APK 身份，不含线路（见 §5.1）
    val version: String,             // versionName（展示 + 未校验前的版本比较）
    val releaseTag: String,
    val fileName: String,            // 资产文件名
    val sizeBytes: Long,
    val sha256: String?,
    val abi: String?,
    val mode: String,                // "auto" | "manual"
    val sources: List<SourceUrl>,    // 有序候选，SourceUrl(source, url)；每个 url 原生已校验
    val tried: List<String>,         // 已尝试过的 source 名（含当前）
    val generation: Int,             // 当前尝试序号（= attempt id）
    val source: String,              // 当前尝试的线路
    val url: String,                 // 当前尝试的 URL
    val managedFileName: String,     // "update_<generation>_<fileName>"
    val downloadId: Long,            // 0 = 未知
    val stage: Stage,
    val failureReason: String?,      // 仅 FAILED
    val cleanupIntent: CleanupIntent?, // 仅 CLEANUP_PENDING
    val switchReason: String?,       // 最近一次换源原因（§5.4 白名单）
    val fellBackFrom: String?,       // 最近一次换源离开的线路，或首选线路不可用时的首选
    val wantsInstall: Boolean,       // 用户已点「更新」→ 校验通过后前台自动拉起安装器
    val verifiedVersionCode: Long?,  // 校验通过时 APK 的 versionCode
)
```

**不持久化**（每次查询实时读）：下载字节数、「正在校验中」的在途标志、安装权限是否已授予。

列表编码：`sources` 存为多行文本，每行 `source\turl`；`tried` 存为逗号分隔。source 只能是 `github|edgeone|r2|test`（`test` 见 §8），URL 已经过白名单校验（无控制字符 / 换行 / 制表符）。读到不合法的编码 → 视为记录损坏：若能取到 `downloadId`/`url`/`managedFileName` 则进 `RECONCILE_REQUIRED`，否则清空（无可退役的东西）。

### 2.1 v1 → v2 迁移（首次 `read()` 时执行一次）

读旧档 `app_update_managed_v1` 的 `Record`：

| v1 状态 | v2 stage |
|---|---|
| `pendingEnqueue && downloadId == 0` | `ENQUEUING` |
| `downloadId == 0 && failureReason == nativeError`（旧入队失败 / 对账失败） | `FAILED`（不在升级后自动重新下载；重试 / 取消时 `retireOwned` 对 downloadId==0 仍会扫描退役） |
| `installerOpened` | `INSTALLER_LAUNCHED` |
| `verified` | `READY` |
| `failureReason != null` | `FAILED` |
| `downloadId != 0` | `DOWNLOADING` |
| 其它 | `RECONCILE_REQUIRED` |

迁移后 `mode = manual`、`sources = [(source(url), url)]`、`tried = [source]`、`releaseTag` 由 URL 解析（解析失败 → `RECONCILE_REQUIRED` 且 releaseTag 置空串）、`wantsInstall = userWantsInstall`、`verifiedVersionCode = null`。`attempt_sequence` 取新旧最大值。v2 写入成功后才清空 v1 档；任一 commit 失败沿用现有「本实例禁用存储」语义。

## 3. 状态机

转移逻辑全部放在纯 Kotlin 的 `K/AppUpdateMachine.kt`：

```kotlin
internal object AppUpdateMachine {
    fun reduce(task: Task?, event: Event): Transition   // 纯函数，无 Android 依赖
}
internal data class Transition(val task: Task?, val effects: List<Effect>, val view: View)
```

`AppUpdateManager` 只做三件事：读 Store → 把外部观测包装成 Event 交给 `reduce` → 持久化 `task`（与旧值不同才写）并按顺序执行 `effects`，effect 的结果再作为 Event 回灌（同一把 `mutationLock` 内循环，直到没有同步 effect）。所有 Event 都带 `generation` 的地方，generation 不匹配一律丢弃（迟到结果作废，延续现有 `isStale` 语义）。

### 3.1 Event

| Event | 来源 |
|---|---|
| `Start(params, newGeneration)` | 通道 `startDownload` |
| `Observe(dm: DmObs)` | 查询 / 广播 / 校验前；`DmObs = Pending(b,t) \| Running(b,t) \| Paused(b,t) \| Successful \| Failed(reason) \| Absent \| Unavailable` |
| `ReconcileScan(scan, fileExists)` | ENQUEUING / RECONCILE_REQUIRED 时的有界扫描（`AppUpdateOwnership.Scan`） |
| `Enqueued(gen, id)` / `EnqueueFailed(gen)` | Enqueue effect 结果 |
| `VerifyResult(gen, Verified(versionCode) \| Failed(reason))` | 后台校验结果 |
| `InstallRequested(manual: Boolean)` | 通道 `requestInstall` / 中转页 / 自动安装 |
| `InstallLaunch(gen, launched: Boolean, permissionMissing: Boolean, foreground: Boolean)` | LaunchInstaller effect 结果 |
| `Resumed` | 主 Activity onResume |
| `Installed(code: Long?, name: String?)` | 每个入口先注入一次（见 §4） |
| `Cancel` | 通道 `cancelActiveUpdate` |
| `SwitchRequested(reason, attempt)` | 通道 `switchSource`（Dart 停滞观察器；`attempt` ≠ 当前 generation 即作废） |
| `RetireResult(gen, confirmed: Boolean)` | Retire effect 结果 |

### 3.2 Effect

`Enqueue(gen, url, managedFileName)`、`Retire(gen)`（确认归属 → remove → 确认已移除 → 删自有文件；对 ENQUEUING / RECONCILE_REQUIRED 先扫描）、`Scan`、`Verify(gen)`（异步，结果回灌 `VerifyResult`）、`LaunchInstaller(gen)`（主线程，结果回灌 `InstallLaunch`）、`Notify(gen)`（后台时发完成通知）。

### 3.3 转移表（未列出的 stage × event 组合 = 不改任务、无 effect，只重算 view）

**Start**
- 无任务 → 新任务 `ENQUEUING`，`source = sources[0]`，`tried = [sources[0]]`，`wantsInstall = true` + `Enqueue`。
- 有任务且 `requestKey` 相同：
  - `FAILED` → 重试：新 generation，`tried` 重置为 `[sources[0]]`，`sources`/`mode` 用本次参数，清 `failureReason`/`switchReason`，`wantsInstall = true` + `Retire(old)` 后 `Enqueue`（Retire 未确认 → `CLEANUP_PENDING(CANCEL)`，不入队）。
  - 其它 stage → 幂等，不改（`wantsInstall` 置 true，因为用户又点了一次「更新」）。
- 有任务且 `requestKey` 不同 → 当前任务 `CLEANUP_PENDING(CANCEL)`、`wantsInstall = false` + `Retire`；`RetireResult(confirmed)` → 清空任务后按「无任务」处理本次 Start；未确认 → 停在 `CLEANUP_PENDING`，返回该状态（UI 显示「正在清理旧下载」）。

**Observe（只在 DOWNLOADING 生效；AWAITING_VERIFY 收到任何 Observe 只补发 `Verify`）**
- `Pending/Running/Paused` → 不改，view 带进度。
- `Successful` → `AWAITING_VERIFY` + `Verify`。
- `Absent` → `AWAITING_VERIFY` + `Verify`（文件不在 → 校验失败 → FAILED；**不**直接判失败）。
- `Unavailable` → 不改（**修 P1：一次查询失败不再写成永久失败**）。
- `Failed(reason)` → `onSourceFailure(reason, switchReason = "failed")`。

**ReconcileScan（ENQUEUING / RECONCILE_REQUIRED）**
- `Unique(id)` → `DOWNLOADING(id)`。
- `NotFound && !fileExists` → ENQUEUING 时 `Enqueue`（同 generation、同 managedFileName）；RECONCILE_REQUIRED 时同样 `Enqueue`。
- `NotFound && fileExists`、`Ambiguous`、`Incomplete`、`Unavailable` → `RECONCILE_REQUIRED`（身份完整保留，**修 P1：不再丢 pending 身份**）。

**Enqueued / EnqueueFailed**：ENQUEUING → `DOWNLOADING(id)`；失败 → `FAILED(nativeError)`（DM 不可用不是线路问题，不换源）。

**VerifyResult（AWAITING_VERIFY 或安装前复核）**
- `Verified(code)` → `READY`，`verifiedVersionCode = code`；若 `wantsInstall` → `LaunchInstaller`。
- `Failed(reason)`：`reason ∈ {verificationFailed, network}` 且仍在 AWAITING_VERIFY → `onSourceFailure(reason, switchReason = "failed")`；其它 → `FAILED(reason)`。安装前复核失败（READY 里）→ `FAILED(reason)`。

**InstallRequested**：`READY`/`INSTALLER_LAUNCHED` → 先 `Verify`（复核文件），通过后 `LaunchInstaller`；`manual = true` 时置 `wantsInstall = true`。其它 stage → 返回 false，不改。

**InstallLaunch**
- `launched` → `INSTALLER_LAUNCHED`，`wantsInstall = false`。
- `permissionMissing` → 停在 `READY`，`wantsInstall` 保持 true（回前台拿到权限后自动拉起，§3.3 Resumed）。
- `!foreground`（校验期间退后台 / Activity 被替换）→ 停在 `READY`，`wantsInstall = false`，`Notify`。
- 其它失败（FileProvider 抛异常等）→ 停在 `READY`，`wantsInstall = false`，日志带异常 message（保留现有诊断）。

**Resumed**：`INSTALLER_LAUNCHED` → `READY`、`wantsInstall = false`（用户从安装器取消返回，不再自动弹）；`AWAITING_VERIFY` → 补发 `Verify`（广播不等校验，进程被杀后回前台重做）；`READY && wantsInstall && 有权限 && 前台` → `LaunchInstaller`。

**Installed(code, name)**（每个入口第一件事，§4）——**修：版本有效性只在原生判断**
- 已知 `verifiedVersionCode` 且 `code != null`：只看 `code >= verifiedVersionCode`。
- 否则 `name != null && !isVersionNewer(task.version, name)` → superseded。
- 入口先判定 `Installed` 再做对账，已过期的待对账任务不会先被重新入队。
- superseded：任何 stage（含 FAILED / RECONCILE_REQUIRED）→ `CLEANUP_PENDING(SUPERSEDED)`、`wantsInstall = false` + `Retire`；`RetireResult(confirmed)` → 清空任务（view = 无任务 → Dart idle）。
- `isVersionNewer` 用 Kotlin 移植 Dart `AppRelease.isVersionNewer`（逐段数字比较，任一侧解析失败退回字符串比较），两边共用同一张用例表（§7）。

**Cancel**：无任务 → view `canceled` + `retired = true`。有任务 → `CLEANUP_PENDING(CANCEL)`、`wantsInstall = false` + `Retire`；确认 → 清空，view `canceled` + `retired = true`；未确认 → 停在 `CLEANUP_PENDING`，view `cleanupPending` + `retired = false`（**修 P1：取消失败不再被 Dart 显示成 idle**）。

**SwitchRequested(reason, attempt)**：`attempt` 必须等于当前 generation；Manager 先 `Observe` 一次 DM（已完成 / 已失败的下载不被当成停滞）；仅当 `DOWNLOADING`、`mode == auto`、还有未试的源 → `onSourceFailure(_, switchReason = reason)`；否则不改（view 照常返回，Dart 据 `canSwitch` 不再请求）。

**RetireResult(gen, confirmed)**（只对 `CLEANUP_PENDING` 生效）
- `SWITCH` + confirmed → 新 generation 的 `ENQUEUING`（下一条源，加入 `tried`）+ `Enqueue`。
- `CANCEL`/`SUPERSEDED` + confirmed → 清空任务。
- 未确认 → 停在 `CLEANUP_PENDING`；之后每次 `queryActiveUpdate` 都再发一次 `Retire`（弹窗轮询会自然驱动重试）。

**onSourceFailure(reason, switchReason)**
- `mode == auto` 且 `sources` 中还有不在 `tried` 里的 → `CLEANUP_PENDING(SWITCH)`，记 `switchReason`、`fellBackFrom = 当前 source` + `Retire`（确认后见上）。
- 否则 → `FAILED(reason)`（view 带 `exhausted = (mode == auto && tried.size > 1)`）。

## 4. 入口统一

以下每个入口都在 `mutationLock` 内依次执行：读任务 →（ENQUEUING / RECONCILE_REQUIRED 时）`ReconcileScan` → `Installed(读 PackageManager 的 versionCode / versionName)` → 入口本身的事件：

- 通道：`queryActiveUpdate`（再加 `Observe`）、`startDownload`、`cancelActiveUpdate`、`switchSource`、`requestInstall`
- `onActivityResumed`（再加 `Resumed`）：主线程只 `attachActivity` 并投递，`enter()` + `Resumed` 在 `lifecycleExecutor`（单线程，与大文件校验用的 `executor` 分开）持 `mutationLock` 执行，权限 / 前台状态在持锁后取最新值；排队期间 Activity 已暂停 / 被替换则丢弃，下次 `onResume` 重新投递。中转页 `verifyAndInstall` 同走 `lifecycleExecutor`；通道 `requestInstall` 已在串行 TaskQueue 上直接执行。拉起安装器仍只在主线程并再次确认前台（`scheduleInstaller`）。
- 完成广播 `onDownloadComplete(id)`（只认 `downloadId` 匹配且 `trackedRowOwnership == OWNED` 的行，再加 `Observe`）
- 中转页 `verifyAndInstall`

## 5. 通道协议（与 Dart lockstep）

### 5.1 requestKey

`v2:<assetId 或 version>:<abi 或 unknown>:<fileName>:<sha256 或 nosha>`，**不含线路**；换源不换 key。

### 5.2 方法

| 方法 | 参数 | 返回 |
|---|---|---|
| `isSupported` | — | bool |
| `startDownload` | `version, releaseTag, fileName, requestKey, sizeBytes?, sha256?, abi?, mode("auto"\|"manual"), sources: List<Map{source, url}>（1–3 个、source 不重复）, unavailablePreferred?（"r2"，首选不可用时 Dart 告知，写入 fellBackFrom）` | state map |
| `queryActiveUpdate` | — | state map 或 null（无任务） |
| `cancelActiveUpdate` | — | state map（含 `retired`） |
| `switchSource` | `reason ∈ {connectTimeout, stalled, slow, paused}`、`attempt`（int，判定时看到的 generation） | state map 或 null |
| `requestInstall` | `expectedReleaseTag?` | bool（是否已拉起安装器） |
| `openInstallPermissionSettings` | — | bool |

原生对 `startDownload` 每个 url 都用 `parseCanonicalAssetUrl` 重新校验，且要求每个 url 解析出的 `tag == releaseTag`、`fileName == fileName`、source 名与解析结果一致；任一不符 → `untrusted_asset` 错误、不改任务。

### 5.3 state map 字段

| 字段 | 类型 | 说明 |
|---|---|---|
| `phase` | String | 见 §5.5 |
| `bytesDownloaded` / `totalBytes` | int? | 仅 DOWNLOADING |
| `reason` | String? | 仅 `failed` |
| `version` / `releaseTag` / `requestKey` / `assetFileName` | String | |
| `source` | String | 当前线路 |
| `mode` | String | `auto` / `manual` |
| `attempt` | int | generation；Dart 停滞观察器据此重置 |
| `triedSources` | List<String> | |
| `canSwitch` | bool | DOWNLOADING、auto、还有未试的源 |
| `switchReason` | String? | `connectTimeout/stalled/slow/paused/failed` |
| `fellBackFrom` | String? | |
| `switching` | bool | `CLEANUP_PENDING(SWITCH)` |
| `switchingTo` | String? | 仅 `CLEANUP_PENDING(SWITCH)`，下一条候选线路的 source 名 |
| `exhausted` | bool | |
| `retired` | bool? | 仅 cancel 返回 |

### 5.4 白名单

source：`github|edgeone|r2|test`；switchReason：`connectTimeout|stalled|slow|paused|failed`。其余值原生拒绝（参数）或不写入（状态）。

### 5.5 stage → wire phase

| stage | phase |
|---|---|
| ENQUEUING | `enqueued` |
| DOWNLOADING | `enqueued` / `downloading` / `paused`（按 DM 观测；`Unavailable` 时 `downloading` 且不带字节数） |
| AWAITING_VERIFY | `verifying` |
| READY | 无安装权限 → `permissionRequired`，否则 `readyToInstall` |
| INSTALLER_LAUNCHED | `installerOpened` |
| FAILED | `failed` |
| RECONCILE_REQUIRED | `reconcileRequired`（新） |
| CLEANUP_PENDING | `cleanupPending`（新；`switching = intent == SWITCH`） |
| 无任务 | `queryActiveUpdate` 返回 null；`cancel` 返回 `canceled` |

Dart：`reconcileRequired` / `cleanupPending` 属于 `isActive`（阻止新开、保持轮询以驱动重试）。

## 6. Dart 侧

### 6.1 控制器 `ApkUpdateController`

- `startDownload(release, {required ApkDownloadRoute route})`：由 `route.candidates(r2Available:)` 生成有序候选；手动选 R2 但不可用 → 候选 `[edgeone]`、`unavailablePreferred = r2`、`mode = manual`；`auto` 且候选只剩 1 个时 `mode` 仍为 `auto`（原生 `canSwitch` 自然为 false）。候选为空 → `unavailable(untrustedAsset)`，不调通道。
- `refreshActiveUpdate()`：只查询并应用；**删除** `_isSuperseded` / `installedVersionProvider`。
- `cancelActiveUpdate()`：应用原生返回值；`canceled` 显示为 canceled，`cleanupPending` 照常显示。
- `switchSource(reason)`：调通道并应用。
- `requestInstall` / `openInstallPermissionSettings`：不变。

### 6.2 停滞观察器（`apk_download_route.dart`）

`ApkDownloadRouter` 改为无计划状态的 `ApkDownloadStallWatcher`：每次轮询后若 `state.canSwitch && phase ∈ {enqueued, downloading, paused}` → `DownloadStallDetector.observe`；判定成立 → `controller.switchSource(reason)`。`state.attempt` 变化时 `detector.reset()`。不再有 `_remaining / _activeRequestKey / _autoActive / start / restartWith`。`DownloadStallDetector` 与阈值保持不变。弹窗重开后从原生状态继续，停滞计时从头开始。

### 6.3 弹窗

- 线路说明全部取自 `ApkUpdateState`（`source / switching / switchReason / fellBackFrom / exhausted / mode`），文案保持现有。
- 保留**唯一**的投影：非活动状态（`failed` / `canceled`）且 `releaseTag` ≠ 弹窗 Release 的 tag → 按 idle 显示（这是「这个弹窗展示的是哪个版本」的 UI 问题，不是记录有效性判定；有效性已由原生 §3.3 Installed 负责）。
- 新 phase 文案：`cleanupPending` → `switching ? '正在切换到 <下一线路>…' : '正在清理上一次下载…'`，按钮「取消下载」+「关闭」；`reconcileRequired` → `'正在确认上一次下载的状态…'`，按钮同上。

## 7. 测试

- **原生宿主（`tools/update_native_tests/`，`run.py` 编进新文件）**：
  - `AppUpdateMachine` 穷举「每个 stage × 每个 event」，断言下一 stage + effects，非法组合不改任务；
  - Store v1→v2 迁移表驱动（§2.1 每一行 + 损坏编码）；
  - Manager 场景：入队后回写前崩溃 + 扫描 Unavailable → `RECONCILE_REQUIRED` 且之后取消 / 重试不丢身份、不出现第二个活动下载；DM 查询异常一次后恢复 → 不写 FAILED；取消时 remove 失败 → `cleanupPending` + `retired=false`；auto 模式 R2 失败广播 → 自动换 EdgeOne（无 Dart 参与）；摘要失败 → 换源；已安装版本 ≥ 目标（code / name 两条路）→ 清理为无任务；
  - `isVersionNewer` 用例表与 Dart 共用：`tools/update_native_tests/version_cases.tsv`（`candidate\tcurrent\texpected`），Dart 测试也读这张表。
- **Dart**：控制器（候选生成、无 `_isSuperseded`）、停滞观察器（只调 switchSource、attempt 变化重置）、Codec 新字段与新 phase、弹窗新文案与「别的版本的失败按 idle」。
- **CI**：`ci.yml` 新增作业跑 `run.py`。
- **端到端（模拟器，`tools/update_e2e/`）**：见 §8。

## 8. Debug 专用本地测试源（只为端到端）

- Dart：`--dart-define=JXU_UPDATE_TEST_ORIGIN=http://10.0.2.2:<port>`，仅 `kDebugMode` 且该值非空时生效：
  - 更新检查改为请求 `<origin>/latest.json`（GitHub Release API 同形 JSON，`browser_download_url` 仍写规范 GitHub URL 字符串，只用于身份）；
  - 候选源只有 `test`：`<origin>/<tag>/<fileName>`。
- 原生（本工程未启用 BuildConfig）：`parseCanonicalAssetUrl(raw, allowTestOrigin: Boolean = false)`；`allowTestOrigin` 为 true 时额外接受且仅接受 `http://10.0.2.2:<1024–65535>/<tag>/<apk>`（两段路径，同样的段校验），source = `test`。Manager 只用 `(applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0` 计算该值；release / profile 不可调试，分支不可达。`test/structure/app_update_security_test.dart` 加断言：`allowTestOrigin = true` 只能来自 `FLAG_DEBUGGABLE`，且 `AppUpdateContract` 中 `10.0.2.2` 只出现在该分支。
- DownloadManager 按请求方 App 的网络安全配置判断明文：新增 `android/app/src/debug/res/xml/network_security_config.xml`（复制 main 版内容 + 允许 `10.0.2.2` 明文）。profile / release 不受影响。
- 脚本 `tools/update_e2e/run_e2e.ps1`：构建 A（`--build-number` 当前 −1… 实际用当前 build number）与 B（`--build-number 9999`）两个 debug APK，生成 `latest.json`（含 B 的 sha256 / size / tag），起本地 HTTP 服务，`adb install -r -t` A，打开 App；手工 / adb 操作「我的 → 关于 → 检查更新 → 更新」后，脚本轮询 `dumpsys package` 断言 versionCode 变为 9999，并收集 logcat `AppUpdate` 行。脚本只针对显式 serial（默认 `emulator-5554`），不卸载、不清数据。
