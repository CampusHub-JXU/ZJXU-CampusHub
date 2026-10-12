# 遗留日程清理 UI（Issue #48）

> 本文记录设置页「同步到系统日历」卡片关闭时的**遗留清理交互契约**。
> core 侧的扫描 / 清理 / 预览 DTO 与协调器守卫见
> `docs/calendar-orphan-cleanup-contract.md`（§12–§14）。

## 1. 目标

用户反馈：关闭「课表同步到系统日历」并清理后仍残留重复课程事件（根因见契约文档）。
本 UI 把「关闭同步」从**一步到位的隐含删除**改为**只读扫描 → 预览 → 用户确认**，
让用户看见到底会删什么、删不掉什么，并**绝不**在扫描或进入界面时自动删除。

## 2. 范围与文件

| 文件 | 职责 |
|---|---|
| `lib/features/settings/settings_page.dart` | `_CalendarSyncCard`：开关行 / 扫描入口 / 进度行 / 结果行 + 全部处理器 |
| `lib/features/settings/calendar_legacy_cleanup_dialog.dart` | 预览弹层 `CalendarLegacyCleanupPreviewSheet` + 决策枚举 + 文案与 gating helper |
| `test/features/settings/calendar_legacy_cleanup_ui_test.dart` | 新流程 UI 测试 |
| `test/features/settings/calendar_sync_settings_test.dart` | Android-only 开关 / 目标日历 / 扫描确认回归 |
| `test/helpers/fake_calendar_sync_native.dart` | 共享假 `MethodChannel`（只读发现 + 写入方法） |
| `test/preview/calendar_legacy_cleanup_preview_test.dart` | 预览渲染（默认 skip，`JXU_PREVIEW_RENDER=1` 才渲染） |

UI 只调 core 门面，不读取课表、不生成事件、不碰原生通道细节（测试经
`MethodChannel('edu.zjxu.jxucampushub/calendar_sync')` 注入假实现）。

## 3. 使用的冻结 core API

- `CalendarSyncControl.instance`（`lib/core/calendar/calendar_sync_control.dart`）
  - 状态 `CalendarSyncControlState { off, enabled, paused, cleanupPending }`
  - `scanLegacyOwnedEvents() → Future<CalendarLegacyCleanupScan>`
  - `cleanupLegacyOwnedEvents(CalendarLegacyCleanupScan preview) → Future<CalendarLegacyCleanupResult>`
  - `dismissLegacyCleanupPreview(CalendarLegacyCleanupScan preview) → Future<void>`
  - `enable()` / `load()` / `isWaitingForIdentity` 等既有 API
- `CalendarSyncChannel`（`checkPermissions()` / `requestPermissions()`）
- DTO / 枚举 `CalendarLegacyCleanupScan` / `CalendarLegacyCleanupResult` /
  `CalendarLegacyCleanupFailure`（`lib/core/calendar/calendar_legacy_cleanup.dart`，由
  `calendar_sync_control.dart` re-export）

`cleanupLegacyOwnedEvents` **只接受与最近一次扫描同一个对象实例**的预览；传别的实例
（伪造 / 过期）返回 `invalidPreview` 且不删除。因此 UI 必须把**同一个** `scan` 对象
一路带到确认或 `dismiss`，不得重新构造。

## 4. 交互流程

```
[开关关闭 或 点击「扫描遗留日程」]
        │  (enabled 时先弹确认：扫描会先关闭同步，不会删除任何日程)
        ▼
    只读扫描 scanLegacyOwnedEvents()   →  state = cleanupPending（不删任何日程）
        │
        ├─ 完整扫描 & 无残留 & 账本已空（dismissible）→ 提示「未发现…」并 dismiss，回到 off
        ▼
    CalendarLegacyCleanupPreviewSheet(scan)   → 用户选择
        ├─ cleanup          → cleanupLegacyOwnedEvents(scan) → 结果行 + 提示
        ├─ requestPermission → 走显式 requestPermissions() 后重新扫描
        ├─ rescan            → dismissLegacyCleanupPreview(scan) → 重新扫描
        └─ dismiss（取消 / 点外部关闭）→ dismissLegacyCleanupPreview(scan)，不删任何东西
```

- **扫描入口**：`state != enabled` 时显示「扫描遗留日程」行（`off` / `paused` /
  `cleanupPending` 都可见，`cleanupPending` 下重扫直接以新预览替换旧预览）。
- **关闭开关即扫描**：`enabled` 时关闭开关先弹确认，再走同一只读扫描；扫描把控制态
  落到 `cleanupPending`，**只有用户在预览里确认才删除**。
- **无删除按钮 = 无写入**：`canCleanupLegacyPreview(scan)` 为 false 时预览不提供删除
  按钮，任何分支都不会写 provider。
- **非确认退出一律 dismiss 同一预览对象**（取消 / 重新扫描 / 授予权限 / 关闭弹层，
  含系统返回键）。
- **不可删除的遗留**：存在只读（`writable == false`）或归属未知（`writable == null`）
  日历上的自有事件时，预览显示手动处理指引、**不提供删除按钮**；只读来源本应用无法
  代其删除，指引到系统日历 / 恢复可写权限 / 联系日历提供方，并说明同步会保持关闭直到
  重新扫描确认遗留已解决。

## 5. 关键规则

| 规则 | 实现 |
|---|---|
| 只在用户确认后删除 | 扫描 / 进入界面 / 关闭弹层都不删；`cleanup` 分支才调 `cleanupLegacyOwnedEvents` |
| 只对**已确认可写**候选给删除 | `canCleanupLegacyPreview` 要求 `writable == true && ownedCount > 0`；`writable == false/null` 只显示「只读日历，不能清理」/「归属日历状态未确认，不能清理」 |
| 拒绝权限 → 显式申请 | 预览因 `permissionDenied` 不完整且无删除按钮时提供「授予日历权限」，走 `requestPermissions()`，不接受隐式申请 |
| 过期预览 | `invalidPreview` → 「扫描已过期，请重新扫描」 |
| 不谎称清干净 | 结果 `complete == false` 或 `residualCount > 0` → 「清理未完成；仍有未能确认的范围」；**禁止**写「0 残留 / 全部清理」 |
| 过期本地记录出口 | provider 已无自有事件但本地仍有记录（`hasOnlyStaleLocalRecords`）→ 提供「清除过期记录」（core 只清本地、不写 provider），避免卡在 `cleanupPending` |
| 不完整扫描文案 | 标题「扫描结果（不完整）」+ 原因标签 + 「下列结果仅为已确认部分」 |
| 只读 / 未知 → 手动处理 | 存在 `writable != true && ownedCount > 0` 时显示手动指引（只读：系统日历 / 恢复可写权限 / 联系日历提供方；未知：「重新授权或确认日历可访问后，再扫描」，**不承诺**一定可写），并说明同步保持关闭；**不提供**删除按钮、**不承诺** App 内一定能删 |
| 核心 typed failures | 不完整预览**不得**收敛回 `off`（即使已知残留 0），预览 reason 以 typed `failures` 上报；代际变化 → `aborted`；`store.clear()` 失败 → `ledgerUnavailable`；UI 逐项译为文案 |
| 无 PII | 不显示 `calendarId` / `eventId` / `opaqueId` / 学号 / 课名；只显示 core 去敏后的展示名 |
| 有界懒列表 | 正文（标题 / 原因 / 日历行 / 脚注 / 指引）同处一个有界 `ListView.builder`，日历行按需构建、上限由 core 收敛（≤ 300） |
| 溢出安全 | 窄屏 + 2 倍字号 + 深色下正文整体滚动、动作行固定底部，不出现 `RenderFlex` 溢出 |
| 触达 | 预览动作按钮统一 48 高点击区；日历名不截断 |
| 静态脚注保留 | 「未带当前应用标记的事件…不能被扫描或计数」脚注始终展示，不被手动指引替换，也不计入手动指引 |

## 6. 设计系统约束

- 无新路由 / 新主题 / 新材料；沿用 `PlainSwitchRow` / `PlainListRow` 与
  `context.appText`（不写裸 `TextStyle(fontSize:)`）、`AppFeedback`（不裸
  `showSnackBar` / `showDialog` / `showModalBottomSheet`）。
- 过 `test/structure/design_ratchet_test.dart`（禁写模式只减不增）与
  `test/structure/import_layering_test.dart`（feature → core/shared 单向）。

## 7. 证据与未验证边界

- Dart：`test/features/settings/calendar_legacy_cleanup_ui_test.dart`（15 项）与
  `calendar_sync_settings_test.dart`（13 项）全绿；`flutter analyze` 干净；
  预览测试默认 skip（不写 golden）。
- core：原生 debug 构建成功、全量单测通过（`.slim/worktrees/issue-48-calendar-orphan-core/output/issue48/core-cleanup/raw/`）；
  core 后续修复（F1 不完整预览保持 pending + typed reason、F2 `isDeletable == (writable == true)`、
  同代原子提交 + `store.clear()` 才 `complete`）见 core 跟随提交 `461f324`，**API 未变**。
- **未验证**：真机 provider 删除 / 权限拒绝 / 只读日历 / OEM 日历可见性 / 端到端安全
  gate 均**未**做设备验收，**不得**声称本功能已上线。

## 8. 有意保留的限制（residual risk）

- 只读 / 归属未知日历上的遗留**本应用无法删除**；本页只能如实说明并引导用户在系统日历
  或日历提供方处处理。这是**有意的保守限制**（fail closed），不是「只读逃逸」实现：
  同步会一直保持关闭，直到重新扫描确认遗留已解决。
- 重新授权 / 恢复可写权限**不保证**一定成功（取决于日历提供方与系统账户权限，与应用内
   Android 运行时权限不是同一件事），因此文案**不承诺**一定能删。
- 若后续需要「在只读场景下也能彻底脱困」，需要单独的显式设计（本页不实现、不宣称已解决）。
