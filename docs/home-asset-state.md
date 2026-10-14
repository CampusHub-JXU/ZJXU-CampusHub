# 首页资产行状态契约（Home asset row state）

> 关联实现：`lib/features/home/models/home_asset_state.dart`、`home_presentation_resolver.dart`、`home_page.dart`、`campus_snapshot_coordinator.dart`、`widgets/home_asset_strip.dart`。
> 关联 Issue：FHfanshu/JXU-CampusHub#44。设计基线见 `docs/design-guidelines.md` §5.1「资产行」。
> 本文只描述**首页第一屏资产行**（校园卡余额 + 宿舍电费）的加载 / 错误 / 未配置状态，不改变详情页与后端协议。

## 1. 背景：`--` 为什么不够用

旧实现用「字符串能否解析出数字」反推资产行状态：解析不出就显示 `--`。于是 `--` 同时表示**未登录 / 未配置 / 正在获取 / 获取失败**四种完全不同的情况——用户无法判断该等、该登录、该去设置、还是该重试，也无法知道某一项是不是真的失败了。

本契约把这些语义拆成**显式、可观察、逐项独立**的状态，不再从占位符反推。

## 2. 单项状态模型

`HomeAssetState`（`models/home_asset_state.dart`）持有 `phase` + 可选 `value`，校园卡与电费**各自一个实例**，互不影响。`HomeAssetPhase`：

| phase | 含义 | 是否显示值 | 是否在途（转圈） |
|---|---|---|---|
| `recovering` | 冷启动 / 身份恢复中，尚未确定统一认证身份，**且没有可展示的值**（有 owner 校验过的值时缓存优先，见下） | 否 | 否 |
| `waiting` | 未登录，等待用户完成统一认证，登录后自动更新 | 否 | 否 |
| `preparing` | 已登录但**尚未发起**真实请求（登录后的等待窗口 / 身份变化复位后）：静态中性占位 `--`（次要色），不声称「获取中」 | 否 | 否 |
| `loading` | 正在真正获取（在途），且当前没有可展示的缓存值 | 否 | **是** |
| `refreshing` | 有可展示的缓存值，后台正在刷新（保留旧值，绝不闪回占位符） | 是 | **是** |
| `ready` | 有可展示的值，当前无进行中的请求 | 是 | 否 |
| `error` | 无可展示值且请求失败：可重试，禁止无限加载 | 否 | 否 |
| `notConfigured` | 明确的配置缺失（如未选择寝室房间），绝不伪装成加载中 | 否 | 否 |

**转圈（小指示器）只看 `HomeAssetState.isBusy`（= `loading` ‖ `refreshing`）**：只有真实在途请求才出现；`preparing` / `waiting` / `recovering` 等静态态一律不转圈。系统「移除动画」时转圈降级为静态小圆点。

派生入口是纯函数 `resolveHomeAssetState({bootstrapReady, loggedIn, value, inFlight, attempted, authRequired, notConfigured})`（`home_presentation_resolver.dart`）。判定顺序（校园卡 / 电费各调用一次）：

1. `!bootstrapReady` → **有值**（已通过 owner 校验的缓存）时缓存优先：`inFlight > 0` → `refreshing(value)`，否则 `ready(value)`；**无值**才 `recovering`
2. `!loggedIn` → `waiting`
3. `inFlight > 0`（真实在途）→ 有值 `refreshing(value)`，无值 `loading`
4. `value != null` → `ready(value)`（**有值永远优先**：配置 / 认证提示不得覆盖真实值）
5. `notConfigured` → `notConfigured`
6. `!attempted` → `preparing`（已登录但还没发起请求：静态 `--`，**不转圈**）
7. `authRequired` → `waiting`
8. 其余（已尝试且仍无值）→ `error`

> 关键：`preparing` 与 `loading` 分开，正是为了让转圈**只属于 `inFlight > 0` 的真实请求**。若把 `!attempted` 也画成转圈，身份变化复位后（尚无任何请求在飞）会变成「永久的假转圈」。

这些输入全部来自**真实可观察信号**（身份是否就绪 / 是否有值 / 是否有在途请求 / 是否已尝试 / 是否认证缺失 / 是否配置缺失），不读可变单例、不触网。

## 3. 数据流

`HomeAssetState` 由 `home_page.dart` 依当前真实任务生命周期派生，经 `HomeSnapshot.campusCardAsset` / `electricityAsset`（可选字段）→ `resolveHomePresentation` 的 `_resolveStatus` → `HomeStatusPresentation.campusCardState` / `electricityState` 传到 `HomeAssetStrip`。

- 兼容：`HomeSnapshot.campusCardBalance` / `dormElectricity`（字符串）与 `HomeStatusPresentation` 旧字段保留，`campusCardState` / `electricityState` 在无 typed 字段时回退成「有值→ready / 无值→loading」，保证 `campus_widget_projection.dart`、`example_campus_snapshot.dart` 等未改动调用点仍可编译。
- 跨 feature 访问（校园卡 / 电费服务、统一认证身份）**只允许**经 `campus_snapshot_coordinator.dart`（`import_layering_test` 的唯一放行边），不要在别处 import 这些 feature。

## 4. 生命周期信号（`home_page.dart`）

每项各自维护 `_campusCardInFlight` / `_electricityInFlight`（在途计数）、`_campusCardAttempted` / `_electricityAttempted`（是否尝试过）、`_electricityNotConfigured`（配置缺失）。

- 刷新：刷新前若已有新鲜缓存则直接展示、**不发网络**；否则在途计数 +1 并计入「已尝试」，`await` 完成后在 `finally` 里 -1。值只在服务成功落盘后经 `CampusDataChangeBus` 回流，刷新方法**绝不写死字符串**。
- 启动顺序：`_refreshDeferredContent` 先 `await` 校园卡刷新，再 `Future.wait` 并发发起课表 / 电费 / 考试 / 成绩。因此冷启动首帧可能只有校园卡处于真实在途（显示转圈），电费还在 `preparing`（静态 `--`）；校园卡完成后电费才转为 `loading`。两项的**展示状态**仍彼此独立（一项失败 / 刷新不影响另一项）。
- 电费配置：请求前先查 `hasElectricityRoomConfig()`（按当前 unified owner 归属，他人 owner = 无配置），无配置即置 `_electricityNotConfigured`，呈现「未设置」，**不伪装成加载**。
- 身份变化（登录 / 登出 / 换号 / 同号重登）经 `_onUnifiedAuthChanged`：推进认证世代 `_authGeneration`（作废在途私有刷新结果）并 `_resetAssetLifecycle()`（清零在途计数与「已尝试 / 未配置」标记），再按当前 owner 重新采纳内存投影——登出 / 换号后旧值立即回落，不保留上一身份内容。请求前捕获世代，迟到的旧 owner 结果一律丢弃。
- 身份变化后的补刷：前台 `CampusRefreshCoordinator` 虽也监听 `UnifiedAuthService` 并刷新服务层缓存，但它不经过本页的「在途 / 已尝试 / 未配置」信号，复位后资产行会一直停在 `preparing`（失败也进不了「获取失败」）。因此**已登录且 bootstrap 已就绪**时，`_onUnifiedAuthChanged` 会排一次校园卡 + 电费刷新（`_scheduleAssetRefreshAfterLogin`）：等 `PageTransitionActivity.whenIdle`，并核对认证世代未再推进；登出不排（资产行为「待登录」）；bootstrap 未就绪时由 bootstrap 完成后的 `_refreshDeferredContent` 负责。
- 去重：`_refreshCampusCardBalance` / `_refreshDormElectricity` 在该项在途计数 > 0 时直接 no-op（含「获取失败」被连点重试、登录补刷与启动刷新重叠），不并发再发请求。

## 5. 视觉与无障碍（`home_asset_strip.dart`）

- 状态文案（`_displayText`）：`preparing`「--」（次要色，尚未发起请求）/ `loading`「获取中」/ `recovering`「正在恢复」/ `waiting`「待登录」/ `error`「获取失败」/ `notConfigured`「未设置」；`ready` / `refreshing` 显示真实值。
- 小转圈**只在真实请求在途**（`isBusy`，即 `loading` / `refreshing`）出现；`preparing`（还没发起，显示 `--`）/ `waiting` / `recovering` 是静态文案，**不假装加载**（避免假转圈与 `pumpAndSettle` 挂起）。系统「移除动画」（`MediaQuery.disableAnimations`）时转圈降级为静态小圆点，仍表达「进行中」但不引入持续动画。
- 高度稳定：`minHeight: 64`，含文本容器不写死高度，大字号自然增高。
- 语义（`_semanticsText`）：每个状态各自准确播报，例如「校园卡余额获取失败，点按重试」「宿舍电费未设置」「校园卡余额尚未获取」（`preparing`）；不给所有无数据状态统一播报「未获取」。内层 `InkWell` 关闭自身语义，外层 `Semantics(button: true, excludeSemantics: true)` 补等价 tap 动作，保证无障碍可激活。
- 低电量是**唯一** error 双通道（error 圆点 + error 数值）；校园卡余额（含低余额）一律常规色。

## 6. 失败重试

仅 `error`（无可展示值）且宿主提供了 retry 回调时，资产行整块**点击改为受控重试**；其余状态（含 `refreshing` 有缓存值）保持既有的「进入对应详情页」导航——不改变正常状态的手势语义。校园卡与电费各自 retry，一项失败不影响另一项的展示。

## 7. 边界与未验证

- 无真实账号 / 余额 / 电费数据时**无法做端到端人工验收**；覆盖依赖 widget 测试（冷启动真实在途 + 转圈、有缓存后台刷新保留旧值 + 转圈、失败停止加载、`preparing` 静态不转圈、单侧失败 + 重试、两项独立、系统「移除动画」静态点、窄屏 360 / 深色 / 字号 2x 不溢出且行高稳定）与 `resolveHomeAssetState` 纯函数断言。
- 不改变后端协议、缓存 TTL、存储 key 与身份来源；未登录判定仍以 `UnifiedAuthService.isLoggedIn`（会话 active 且账号非空）为准，不得把未知 CAS Cookie 当登录。
