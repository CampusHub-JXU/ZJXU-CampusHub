# 日历遗留清理契约（Issue #48）

> 状态：契约**已冻结并落地**——原生只读方法（`listOwnedEventCalendars` /
> `scanOwnedEvents`）+ Dart DTO / 通道门面 + 控制层扫描 / 清理 / 预览 + 协调器守卫
> 均已在 core 实现（`lib/core/calendar/calendar_legacy_cleanup.dart`、
> `calendar_sync_control.dart`、`lib/app/calendar_sync_coordinator.dart`），设置页
> 关闭流程见 `docs/calendar-legacy-cleanup-ui.md`。
> **未完成**：设备 provider 端到端验收（真机删除 / 权限拒绝 / 只读日历 / OEM 日历可见性），
> 不得据此宣称已上线。

## 1. 背景与范围

v0.10.2 用户反馈：关闭「课表同步到系统日历」并清理后，仍残留重复课程事件。根因尚未
证明（可能涉及账本缺失 / 换日历 / 部分失败 / `.dev` 与 release 包名差异 / 旧版本归属
失落）。本阶段（core）已提供**只读发现**能力：跨全部日历找出「当前包名 + 合法 marker」证实的
本 App 遗留事件日历；预览 / 确认 / 清理执行与协调器守卫由 core 实现（见 §12–§14），
设置页 UI 见 `docs/calendar-legacy-cleanup-ui.md`。

**只读发现阶段不做**：任何 create / insert / update / delete；不创建本地日历；不改绑定 /
账本 / 控制态。删除**只**在用户于预览中确认后由 `cleanupLegacyOwnedEvents` 执行。
（原生只读发现方法本身绝不删除任何东西。）

> 历史（第一阶段）：本文最初只冻结**只读发现**契约（§2–§9）。当时「控制层 / 清理执行 /
>  UI / 协调器串行化 / 在途 drain / pending 恢复均未实现」——该表述描述的是当时的范围，
>  **现已全部落地**，见 §10 状态表。

## 2. 通道方法

- 通道：`edu.zjxu.jxucampushub/calendar_sync`（**既有**通道，不新增通道）。
- 方法：`listOwnedEventCalendars`
- 入参：**空 map**（绝不接受 opaqueIds / 路径 / owner 包名等任何输入）。
- 权限：复用既有 handler 的 `READ_CALENDAR` + `WRITE_CALENDAR` 门；未授权走既有
  `permission_denied` 错误（Dart 侧映射为 `CalendarOwnedDiscoveryReason.permissionDenied`），
  发现本身**不**主动申请权限、不弹权限 UI。

## 3. 归属铁律（只读）

- 候选日历 id **只**由 events 查询派生：`CUSTOM_APP_PACKAGE = 当前真实 packageName`
  且 `CUSTOM_APP_URI` 以 `jxucampushub://calendar-event/` 开头，并逐行经
  `CalendarSyncContract.opaqueIdFromUri` **严格**复核（前缀匹配 alone 不算归属）。
- 绝不按标题 / 时间 / 课程名相似度匹配；其他 App / 无标记 / 仅内容相似的事件**永不**
  被查询、计数或认领。
- 跨**全部**日历扫描（不限原绑定 calendarId），因此绑定被清空也能找回自身遗留。
- debug `.dev` 与 release 包名**各自成一套**，绝不互相认领。

## 4. 只读元数据

- 只对**命中**的自有日历 id 查询 `CALENDAR_DISPLAY_NAME` + `CALENDAR_ACCESS_LEVEL`。
- 绝不读取 / 返回账号、邮箱、owner 名等身份信息。
- 展示名去敏（控制字符 / 换行、trim、≤ 256 字符）；**只**用于 UI 预览，绝不写日志。
- 只读日历（access < CONTRIBUTOR）仍是候选，`writable=false`（报告「不可删除」）。
- 日历缺失 / 元数据查询失败 → 该候选 `writable=null`（**未知**），并令 `complete=false`。
- **后端冻结（可删性）**：原生只在 `CALENDAR_ACCESS_LEVEL >= CONTRIBUTOR` 时**显式**返回
  `writable = true`；`false` 与 `null` 一律**不可删除**（`isDeletable == (writable == true)`）。
  清理只删冻结预览中**显式** `true` 的候选，`null` / 缺失**绝不**因「看起来可删」被当作可删。

## 5. 返回 DTO（wire，冻结）

```
{
  "calendars": [ { "calendarId": Long, "displayName": String?, "writable": Boolean? } ],
  "complete": Boolean,
  "reason": String?
}
```

- `writable = null` 表示**未知**（不是 false）：在重新核验前**不得**删除。
- `complete` 是**权威**布尔：只有真实 `true` 且无降级才是完整扫描。
- `reason` 固定枚举（见 §6）；`complete == true` 时必为 null。

## 6. `reason` 固定枚举

| wire code | 语义 | 既有对应 |
|---|---|---|
| `unavailable` | provider 不可用 / 扫描整体失败 | `provider_unavailable` |
| `permissionDenied` | 权限被拒 / 扫描中途撤销 | `permission_denied` |
| `scanLimit` | 达到行数 / 日历数上限，结论不完整 | （无） |
| `calendarUnavailable` | 命中日历元数据缺失 / 查询失败 | `calendar_unavailable` |

> 采用既有 Dart 失败枚举语义命名；`scanLimit` 为本功能新增。新增值须同步原生 /
> Dart / 文档 / 测试。

## 7. 边界（上限）

- 扫描 marker 行数上限 `10_000`（**非法行同样消耗预算**，避免垃圾行绕过）。
- 自有日历数上限 `300`。
- 超任一上限 → `complete=false`、`reason=scanLimit`，**绝不**把部分结果当「全清」。
- 结果日历数 Dart 侧亦按 300 收敛；超出即判不完整。

## 8. Dart 门面（冻结）

- `CalendarOwnedEventDiscovery.listOwnedEventCalendars()`
  → `Future<CalendarOwnedCalendarDiscovery>`。
- **绝不抛异常**：平台缺失 / 平台异常 / 结构非法一律降级为 `complete=false` 的保守
  结果（`unavailable` / `permissionDenied`），调用方**不得**把空列表当「已清干净」。
- 与写入门面 `CalendarSyncChannel` **分离**：第一阶段不扩大既有 provider 接口，从而不
  强迫既有 FakeProvider 更新（「core 阶段再决定是否并入」是**第一阶段口径**；core 阶段已
  明确**不合并**，见下方「落地结果」，当前无待决项）。
- DTO：`CalendarOwnedCalendarInfo {calendarId, displayName?, writable?}`、
  `CalendarOwnedCalendarDiscovery {calendars, complete, reason?}`、
  `CalendarOwnedDiscoveryReason`。
- 默认实例：`defaultCalendarOwnedEventDiscovery`。
- **落地结果**：与 `CalendarSyncChannel` **未合并**（保持能力更窄的独立接口）；
  `MethodChannelCalendarSyncChannel` 同时 `implements` 两者，但两者是**分开的**默认实例
  （`defaultCalendarSyncChannel` / `defaultCalendarOwnedEventDiscovery`），既有 provider
  接口未扩大。

## 9. 行级解析宽松规则

- `complete` 必须是真实 `bool`（非 `bool` → 整体降级 unavailable）。
- 非法 / 重复 `calendarId` 行被**丢弃**并强制 `complete=false`（绝不静默当空即干净）。
- 未知多余字段忽略。
- `reason` 非 null 时必须是固定枚举值；未知 code → 整体降级 unavailable。

## 10. 实现现状（已实现 vs 未验证）

- 历史（第一阶段）：本节原为「明确未做 / 未验证」，其中「清理执行、预览 UI、协调器
  串行化 / 在途 drain、pending 恢复**均未实现**」描述的是**当时范围**，现已全部落地。

| 项目 | 状态 |
|---|---|
| 原生只读发现 `listOwnedEventCalendars` / `scanOwnedEvents` | **已实现** |
| 控制层 `scanLegacyOwnedEvents` / `cleanupLegacyOwnedEvents` / `dismissLegacyCleanupPreview` | **已实现** |
| 清理前 drain 钩子 `setBeforeCleanupDrain` + 协调器 `stopAndDrainForCleanup` | **已实现** |
| 遗留清理预览 UI（`CalendarLegacyCleanupPreviewSheet`，设置页关闭流程） | **已实现** |
| pending 恢复 / `reconcilePending` | **已实现**（既有能力） |
| 原生编译 / Android debug 构建（`e8ddf06` 阶段） | **已通过** |
| 最终组合（core `461f324` + UI `d0da96c`）独立复核 debug 编译 | **已通过**（reviewer staging `c46278e5ae97dbb6bde577aa8cdd57d315b26bb6` / tree `a90c34e8c8c91fb652e5a12033acb4f44a4a0c77`；debug APK `BUILD_EXIT=0`，JIT 非 AOT，日志 `output/issue48-final-ui-review/raw/11-apk-build.log`；**未**安装、无设备运行） |
| 设备 / 真实 provider 端到端验收 | **未完成** |
| 真实日历 / 账号数据读取 | 未做（全部离线 / 合成 fixture） |

- 未验证范围：真机 provider 删除 / 权限拒绝 / 只读日历 / OEM 日历可见性；不得据此宣称
  已上线。
- 绝不 `clearAll`、绝不按标题 / 时间模糊删除、绝不删除日历行或他 App 事件。

## 11. 单日历事件扫描（`scanOwnedEvents`，冻结）

- 通道：同一 `edu.zjxu.jxucampushub/calendar_sync`；方法 `scanOwnedEvents`。
- 入参：`{calendarId: positive Long}`（只此一项，无任何身份 / 业务键）。
- 返回：`{events:[{opaqueId:strict, eventId:positive}], complete:Boolean, reason:String?}`。
- **允许**同一 `opaqueId` 对应多个 `eventId`（历史重复）；拒绝重复的
  `(opaqueId,eventId)` 精确对与非法行（令 `complete=false`）。
- 只读列 `_ID + CUSTOM_APP_URI`，selection 精确限定 `calendar_id = ? AND
  custom_app_package = 当前包名 AND custom_app_uri LIKE 前缀% AND deleted=0`。
- 行数上限 `10_000`；provider / 权限异常整体降级 `complete=false`。
- Dart 门面 `CalendarOwnedEventDiscovery.scanOwnedEvents` **绝不抛异常**，
  降级为 `CalendarOwnedEventScan.unavailable()`。

## 12. 遗留清理只读预览 + 用户确认（P0，冻结）

控制层（`CalendarSyncControl`）新增三个 API（core-only，不依赖 UI）：

- `Future<CalendarLegacyCleanupScan> scanLegacyOwnedEvents()`
- `Future<CalendarLegacyCleanupResult> cleanupLegacyOwnedEvents(CalendarLegacyCleanupScan preview)`
- `Future<void> dismissLegacyCleanupPreview(CalendarLegacyCleanupScan preview)`

DTO：
- `CalendarLegacyCleanupCalendarPreview { calendarId, displayName?, writable?,
  recordedCount, orphanCount, ownedCount }`
- `CalendarLegacyCleanupScan { token, calendars, complete, reason?,
  totalKnownOwnedCount, recordedOrphanCount, dismissible, candidates }`
- `CalendarLegacyCleanupResult { deletedCount, residualCount, complete, failures, aborted }`
- `enum CalendarLegacyCleanupFailure { providerUnavailable, permissionDenied,
  scanLimit, calendarUnavailable, ledgerUnavailable, ledgerCorrupted,
  pendingUnreconciled, invalidPreview, aborted }`

DTO 定义在 `lib/core/calendar/calendar_legacy_cleanup.dart`，由
`calendar_sync_control.dart` `export`（`import calendar_sync_control.dart` 的公开
API 不变；拆分以满足仓库 `large_dart_files` ≤ 1600 行规则）。`candidates` 为控制层
持有的候选三元组；`cleanupLegacyOwnedEvents` 只接受与 `_latestScan` **同一对象**的
预览，伪造预览返回 `invalidPreview` 且不删除。`CalendarLegacyCleanupCalendarPreview.isDeletable`
**等于 `writable == true`**（后端冻结：`false` / `null` 一律不可删）。

语义：
- 扫描先原子置 `cleanupPending` + 推进 generation（使在途写失效）→ drain →
  只读扫描候选日历（discovery ∪ 账本批次日历 ∪ 当前绑定日历）。
- **只读扫描绝不写 provider**，也不创建本地日历；`off` 且账本为空同样可扫描。
- 预览按完整 `(calendarId, opaqueId, eventId)` 与已提交账本匹配统计 `recordedCount`；
  扫描到的同 opaqueId 未记账副本、尚无确认 eventId 的 pending 项均计入未确认（`orphanCount`），
  只读扫描不补记 pending，亦不把已不在 provider 中的账本项计入已扫描事件数。
- `cleanup` 只接受**当前**预览（token + 同一对象）；删除前对每个候选日历**重新
  扫描**，只删除「重新证实仍在 provider 中」**且**冻结预览已显式认证 `writable == true`
  的精确 `(calendarId, opaqueId, eventId)`。`writable == false` / `null` / 缺失一律**不删**
  （残留下界保留并报 `calendarUnavailable`）。
- 同一 `opaqueId` 多 `eventId` 时按轮次拆分调用（批次内 opaqueId 唯一），保留全部。
- 删除后复扫全部候选日历：`residualCount` 为**已知下界**。仅当**冻结预览本身完整**
  （`preview.complete == true && preview.reason == null`）、复扫完整、残留 0、账本已解决且
  已 drain，**且同代原子提交与 `store.clear()` 都成功**时才 `complete=true` 并回到 `off`；
  否则保持 `cleanupPending`。
- **不完整预览不得收敛**：预览不完整（`permissionDenied` / `scanLimit` /
  `calendarUnavailable`）时**即使已知残留为 0 也不得**回到 `off`，并须把预览 reason 作为
  typed `failures` 条目上报。提交前代际变化 → `aborted=true`；`store.clear()` 失败 →
  `failures` 含 `ledgerUnavailable`；两者都保留预览供重试，**绝不**返回假 `complete`。
- 陈旧账本项（完整复扫证实缺失）才移除；扫描不完整时保留。绝不 `clearAll`。
- `dismiss` 仅当预览可 dismiss（完整扫描 0 残留且账本为空）才回 `off`，否则保持
  `cleanupPending`。

## 13. 清理 drain 钩子（冻结）

- `CalendarSyncControl.setBeforeCleanupDrain(Future<void> Function()? hook)`：
  由协调器在 `start()` 安装，core 不 import app。
- 钩子在**临界区之外**调用（避免与内部串行队列死锁），用于让协调器在途 upsert
  先落地；未安装钩子表示无在途写入者（未启动的协调器 / 测试），跳过。
- 协调器 `Future<void> stopAndDrainForCleanup()`：`_runToken++`、抑制补跑、等待
  当前 `_activeRun` 结束。`scanLegacyOwnedEvents` / `cleanupLegacyOwnedEvents` /
  `disableAndCleanup` 均先 drain。

## 14. P1 根因守卫（冻结）

- **C1（重复生成根因）**：协调器在**插入新键之前**只读扫描当前日历；若存在
  「账本未记录的自有事件」或扫描不完整，则 `blocked`，**绝不新建 opaque**。
- **C2（跨日历副本）**：`CalendarSyncControl.enable` 在目标日历与既有账本归属
  日历不同（或账本不可读）时 `blockedByCleanup`，保留旧绑定与批次直到用户清理。
- **C3（业务键变化）**：采用「保留顺序 + 可恢复」方案（**不**在写入前删除陈旧项，
  以维持既有「写入失败时不执行删除」不变量）：陈旧项删除失败时保留账本项（非
  孤儿化），由后续清理 / 复扫处理。破坏性重排被显式拒绝。

