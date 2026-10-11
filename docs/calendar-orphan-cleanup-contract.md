# 日历遗留清理契约（Issue #48，第一阶段：原生只读发现 + Dart 契约）

> 状态：**只冻结契约**（原生只读方法 + Dart DTO + 通道门面）。控制层 / 清理执行 /
> UI / 协调器改动**不在本阶段**。原生编译与设备端验收**未完成**，不得据此宣称已上线。

## 1. 背景与范围

v0.10.2 用户反馈：关闭「课表同步到系统日历」并清理后，仍残留重复课程事件。根因尚未
证明（可能涉及账本缺失 / 换日历 / 部分失败 / `.dev` 与 release 包名差异 / 旧版本归属
失落）。本阶段只提供**只读发现**能力：跨全部日历找出「当前包名 + 合法 marker」证实的
本 App 遗留事件日历，供后续（core 阶段）预览 / 确认 / 清理。

**本阶段不做**：任何 create / insert / update / delete；不创建本地日历；不改绑定 /
账本 / 控制态；不实现清理执行 / UI / 协调器；不删除任何东西。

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
- 与写入门面 `CalendarSyncChannel` **分离**：本阶段不扩大既有 provider 接口，从而不
  强迫既有 FakeProvider 更新（core 阶段再决定是否并入）。
- DTO：`CalendarOwnedCalendarInfo {calendarId, displayName?, writable?}`、
  `CalendarOwnedCalendarDiscovery {calendars, complete, reason?}`、
  `CalendarOwnedDiscoveryReason`。
- 默认实例：`defaultCalendarOwnedEventDiscovery`。

## 9. 行级解析宽松规则

- `complete` 必须是真实 `bool`（非 `bool` → 整体降级 unavailable）。
- 非法 / 重复 `calendarId` 行被**丢弃**并强制 `complete=false`（绝不静默当空即干净）。
- 未知多余字段忽略。
- `reason` 非 null 时必须是固定枚举值；未知 code → 整体降级 unavailable。

## 10. 明确未做 / 未验证

- 原生编译 / Android 构建**未**在本阶段执行（并行构建占用）；`CalendarProviderStore` /
  handler 改动**未**经编译器验证。
- 未做设备 / 真实 provider 端到端验收；未读取任何真实日历 / 账号数据。
- 清理执行、预览 UI、协调器串行化 / 在途 drain、pending 恢复**均未实现**（后续 core / UI
  阶段）。
- 绝不 `clearAll`、绝不按标题 / 时间模糊删除、绝不删除日历行或他 App 事件。
