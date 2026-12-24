# 页面重做与异步懒加载执行文档（个性化 / 校园卡 / 成绩 / 调课提醒 / 寝室电费）

> 状态：**§1–§5 已落地（2026-09-30，未提交）**。§1 电费、§2 校园卡、§3 成绩、§4 调课提醒 sheet、§5 个性化均已按本文实现并补测试；均未做真实校园网/设备端到端验收，个性化只做了 widget 测试 + 预览渲染。
> §5 实现偏差：保留「复原位置与缩放」行（仅在预览里拖动/捏合过壁纸后出现，替代旧「居中」按钮）；「功能」「我的」预览场景的 dock 为同材质静态示意，不是真实 `GlassNavBar`；旧 `personalization_glass_section.dart` / `personalization_shader_section.dart` 合并为 `personalization_effects_section.dart`。
> **§9 已落地（2026-09-30，未提交）**：`lib/shared/widgets/detail_readout.dart` + 两页改造 + 测试已完成；只做了 widget 测试，未做设备 / 真实校园网验收。
> **§9（2026-09-30 第二轮）**：校园卡与电费详情页统一为「无框读数 + 三格动作」，**取代 §1.2 与 §2.2 的卡片式目标 UI**（§1.3 / §2.3 的数据与加载改造不变）。设计稿：https://claude.ai/artifact/7ZnGdR4jrx6fDCqBre4zsG 画板「定稿 · 寝室电费」「定稿 · 校园卡」。
> 设计稿：Design 画布 https://claude.ai/artifact/U4FcAfVmefkmVtmCfFZLjS （6 块画板：个性化 Main / 校园卡 / 成绩 / 调课提醒 / 寝室电费 / 电费首次加载）。
> 通用规则已并入 `docs/design-guidelines.md` §4.5「加载与状态反馈」、§4.6「页面内控件选型」，本文按页落地。
> 文中 `file:line` 为 2026-09-30 调研快照，开工前以实际代码为准。

---

## 0. 目标与原则

用户原话的两个痛点：
1. 电费页「必须等好几秒获取电费才能进页面」——整页转圈阻塞。
2. 刷新按钮「太肥硕」——校园卡、电费底部通栏 `FilledButton`。

统一目标：**进页即出内容（缓存优先），网络只在后台补齐**；刷新入口收成 AppBar 图标 / 下拉刷新 / 状态行小图标；页面视觉按设计稿收敛为主题色、单列、少卡片。

### 0.1 统一异步加载契约（五页共用）

| 阶段 | 表现 | 禁止 |
|---|---|---|
| 首帧 | 同步读 service 已恢复的缓存（bootstrap 已 `restoreCache`/`restoreBalance`），有缓存直接渲染真实值 | 有缓存还显示整页 `CircularProgressIndicator` |
| 无缓存首次加载 | 主数值位 `--` + 骨架条（pulse），其余区块（设置行、充值入口、导航）立即可点 | 用整页 spinner 挡住非数据区块 |
| 后台刷新中 | 主数值卡底部一行 12sp 状态行：12px 小 spinner +「HH:mm 更新 · 正在刷新」 | 通栏「正在刷新」按钮 / 遮罩 |
| 刷新入口 | AppBar `IconButton`（有 tooltip）或 `RefreshIndicator` 下拉；电费可在状态行尾放 44×44 小图标 | 通栏 `FilledButton`「刷新xx」 |
| 刷新失败 | 保留缓存值，状态行改「HH:mm 更新 · 刷新失败」+ SnackBar 或卡内细横幅带重试 | 失败清空缓存值 |
| 明确认证失效 | 仅此时清缓存 / 显示登录引导（沿用各 service 既有语义） | 网络未知当成认证失效 |
| 迟到结果 | 继续沿用各页现有 ticket / generation / owner / epoch 守卫 | 为了简化删守卫 |

状态行时间格式：当天 `HH:mm 更新`；非当天 `M月d日 HH:mm 更新`。建议抽一个共享组件（见 §6 步骤 1）：

```
lib/shared/widgets/refresh_status_line.dart
  RefreshStatusLine({DateTime? updatedAt, bool refreshing, bool failed, VoidCallback? onRefresh, String? refreshTooltip})
```
- 只用 `onSurfaceVariant` / `error` 主题色；spinner 12px、strokeWidth 2。
- `onRefresh` 非空时尾部渲染 44×44 `IconButton(Icons.refresh)`（仅电费用）。
- 带 `Semantics(liveRegion: true)`，文本变化可被读屏播报。

骨架条：`lib/shared/widgets/skeleton_box.dart`（`SkeletonBox(width,height,radius)`，`surfaceContainerHighest` + 1.4s 透明度脉冲，尊重「减弱动效」时静止）。

---

## 1. 寝室电费（优先级 P0，用户主诉）

### 1.1 现状
- `lib/features/dorm_electricity/dorm_electricity_page.dart`（710 行）
  - `_loading = true` 初值（L40）；`initState`（L67-73）调 `_load(forceRefresh: true, blocking: true)` → 整页 spinner「正在获取电量…」（L348-367），网络返回前页面不可用。
  - `_load`（L184-249）先 await `hasRoomConfig` / `getAlertEnabled` / `getAlertThreshold` 再 `fetchElectricity`；守卫 `_loadTicket`、`_identityGeneration`、`_refreshTicket`、`_RequestCapture`（L20-27）、`_isCaptureCurrent`（L96-110）。
  - `_refresh()`（L255-266）已是非阻塞。
  - 底部通栏 `FilledButton`「刷新电量 / 正在刷新」（L545-560）；「去微信充值」`TextButton`（L562-573）；错误横幅（L586-630）。
  - `ElectricityBatteryHeader` 无 loading 态。
- `DormElectricityService`：`cachedElectricity`（L187-191）同步、按 owner 过滤；`restoreCache()`（L225-281）**已在 bootstrap 调用**（`app_bootstrap_controller.dart:144`）；TTL 30 分钟（`hasFreshCache`）；`EpaySessionUnavailableException` 置 `_requiresAuthentication` 且保留缓存。
- 协调器 `lib/app/campus_refresh_coordinator.dart:105-163` 每分钟检查，配置了寝室就后台拉电费。

### 1.2 目标 UI（画板「寝室电费」「电费首次加载」）
> 已被 §9 取代（主卡、矩阵电池条、通知列表行、充值通栏按钮均不再使用），保留作第一轮记录。
- AppBar：返回 + 标题「寝室电费」+ 右侧「选择寝室」图标（保持）。
- 主卡（`AppCard`，圆角走 `AppRadius.card`）：
  - 顶行：楼栋 · 寝室（13sp 次级）+ 右侧状态 tag（充足/适中/偏低，`secondaryContainer` / `errorContainer`，不写死颜色）。
  - 大数字 52sp w600 tabular + 「度」。
  - 电池条：沿用 `ElectricityBatteryHeader` 现有矩阵动画，新增 `loading` 态（骨架条）。
  - 底部 `RefreshStatusLine(onRefresh: _refresh, refreshTooltip: '刷新电量')`。
- 低电量通知：单行 `PlainListGroup` + `PlainListRow`（标题「低电量通知」，副标题「低于 N 度时推送」/「未开启」，右值「已开启」，chevron）。更新时间、预警阈值两行并入：更新时间进状态行，阈值进副标题。
- 「去微信充值」：主按钮样式 `FilledButton`（48 高、胶囊），这是页面唯一主动作（刷新降级后腾出的位置）。
- 首次无缓存：大数字 `--`（`outlineVariant` 色）+ 状态 tag 骨架 + 电池条骨架 + 状态行「正在获取电量…」；通知行与充值按钮立即可用。

### 1.3 数据与加载改造
1. `_loading` 初值改为 `false`；`initState` 先同步读 `cachedElectricity` 填首帧，再 `unawaited(_load(forceRefresh: !service.hasFreshCache, blocking: false))`。
2. `hasRoomConfig` 未知时（首帧 await 前）按「有缓存 ⇒ 视为已配置」渲染；await 后若确认未配置再切 `AppEmptyView`「尚未配置寝室」。不得在首帧对无缓存用户闪一下空态：首帧无缓存时显示骨架，配置结果回来后再决定空态 / 加载。
3. `blocking` 参数只保留给「选择寝室后首次拉取」（此时旧房间数据不应显示），其余路径全部非阻塞。
4. 删除底部 `FilledButton` 刷新（L545-560）；新增 `RefreshIndicator` 包裹 ListView，`onRefresh: _refresh`。
5. 错误：有缓存时失败 → 状态行 failed + SnackBar「电量刷新失败」；无缓存时失败 → 主卡内细横幅（沿用 L586-630 逻辑，改为卡内）+ 重试。`EpaySessionUnavailableException` 保持现有登录引导。
6. 守卫全部保留：`_loadTicket` / `_identityGeneration` / `_refreshTicket` / `_RequestCapture` 不动；新首帧同步读也要在 owner 校验通过后才展示（`cachedElectricity` 已按 owner 过滤）。

### 1.4 需要更新的测试
`test/features/dorm_electricity/dorm_electricity_page_test.dart`
- L321 / L615 / L629 对 `find.text('刷新电量')`、`'正在刷新'` 的断言：改为 `find.byTooltip('刷新电量')` 与 `find.textContaining('正在刷新')`（状态行）。
- L424-711 并发测试：逻辑不改，只改触发入口（tooltip 图标 / 下拉）。
- 新增：
  - 有缓存进页首帧（`pump()` 一次）即显示缓存数值、无 `CircularProgressIndicator` 整页态；
  - 无缓存首帧显示 `--` 与「充值」按钮可点；
  - 刷新失败保留数值并出现 SnackBar；
  - 配置未知 → 未配置时不闪空态再闪数据。

### 1.5 验收
- 模拟器有缓存进页：首帧即见数值（录屏/`flutter run --profile` 目测 < 1 帧），后台刷新时仅状态行转圈。
- 清缓存（先备份）后进页：骨架 + 充值按钮立即可点，拿到数据后替换。
- 断网刷新：数值保留 + 失败提示。

---

## 2. 校园卡详情（P0）

### 2.1 现状
- `lib/features/campus_card/campus_card_page.dart`（761 行）已缓存优先：首帧读 `CampusCardService.instance.cachedBalance`（service L184-191，owner + epoch 校验）与 `lastUpdated`，TTL 5 分钟（`isStale`），bootstrap `restoreBalance()`（`app_bootstrap_controller.dart:160`），无整页 spinner。
- AppBar：刷新 `IconButton`（tooltip「刷新余额」，L228-233）+ Android 专有 `PopupMenuButton`「更多操作」→「添加至桌面」（L239-253）。
- Body：`RefreshIndicator` ListView → 余额 `AppCard`（眼睛切换 L432-448；失败横幅与「登录统一认证 / 重新登录 / 点击查询余额」L487-503）→ 付款码 / 账单 / 充值 `AppTileSurface`（L290-312）→ 底部通栏 `FilledButton`「刷新余额 / 正在刷新」（L314-330）。
- `BalanceFailureKind`：authRequired、authExpired（清缓存）、serviceUnavailable、network（保留缓存）；C900901 未单独处理。

### 2.2 目标 UI（画板「校园卡」）
> 余额卡与三动作网格的视觉已被 §9 取代；⋮ 菜单与刷新入口的约定继续有效。
- AppBar：标题「校园卡」+ 右侧 **仅 ⋮**（`PopupMenuButton`，tooltip「更多操作」）；菜单项：「刷新余额」、「添加付款码到桌面」（Android 专有，原「添加至桌面」改名，用户评审要求收进 ⋮）。
  - 刷新改由下拉刷新 + 状态行承担；AppBar 刷新图标移除，⋮ 里保留「刷新余额」给不会下拉的用户。
- 余额卡：`primaryContainer` 底 / `onPrimaryContainer` 字（不写死 `#FFD9DD`）；顶行「余额」+ 眼睛按钮（44×44）；¥ 22sp + 金额 48sp w600 tabular；底部 `RefreshStatusLine`（文案「正在同步」→统一为「正在刷新」）。
- 三动作等宽网格（`GridView` 3 列，间距 10，高 96）：
  - 付款码 = 主动作：`primary` 底 / `onPrimary` 字；
  - 账单、充值：`AppTileSurface`（亚克力），图标主色。
  - 图标上、标题下、左对齐（与设计稿一致）。
- 底部一行说明（12sp 次级）：「下拉可立即刷新；余额 5 分钟内有效，离开页面也会在后台补齐。」
- 删除底部通栏刷新按钮。

### 2.3 数据与加载改造
- 数据流基本不动（已符合契约）；仅：
  1. 刷新中状态从通栏按钮迁到 `RefreshStatusLine`；
  2. 失败提示：network / serviceUnavailable 有缓存时状态行 failed + SnackBar；无缓存保留卡内「点击查询余额」重试入口；authRequired / authExpired 保留卡内登录按钮（L487-503 逻辑不变）。
  3. 可选（不阻塞本期）：C900901（门户未绑定）归入 serviceUnavailable 并给出文案「一卡通门户未绑定」——需另行确认 epay 返回结构，不在本期强制。
- `CampusCardPage.debugAutoRefreshTriggered` 保留。

### 2.4 需要更新的测试
`test/features/campus_card/campus_card_page_test.dart`
- `find.widgetWithText(FilledButton, '刷新余额')`：删除或改为打开 ⋮ 后 `find.text('刷新余额')`（遵循「UI 测试走真实入口」：先 tap `find.byTooltip('更多操作')`）。
- `find.byTooltip('刷新余额')`：改为 ⋮ 菜单路径或 `RefreshIndicator` 下拉（`tester.fling`）。
- `'点击查询余额'` 保留。
- 「添加至桌面」断言改为「添加付款码到桌面」。
- 新增：刷新中出现「正在刷新」状态行；失败后缓存金额仍在。

### 2.5 验收
- 进页首帧余额可见；下拉触发刷新仅状态行转圈；⋮ 两项可用；付款码格为主色实底。

---

## 3. 成绩（P1）

### 3.1 现状
- `lib/features/grades/grades_page.dart`（681 行）：bootstrap 恢复缓存（`app_bootstrap_controller.dart:165`），`fetchGrades` 命中 15 分钟新鲜缓存（owner/epoch 校验）；spinner 仅 `_loading && _grades.isEmpty`（L420、L573-593）。
- AppBar 标题「成绩查询」+ 刷新图标（L391-406）。
- 学期：`AppDropdown`（L442-449），含「全部学期」（`allTermKey='__all__'`），默认最新学期（`GradesTermResolver`）。
- `_buildStatsRow`（L540-569）：GPA = gpaPoints>0 课程的学分加权；学分 = 这些课程学分和；均分 = 数值型 `percentageScore` 平均；课程数。
- `GradesDistributionCard` 可折叠；分段 `grades_score_palette.dart:16-25`：优≥90 / 良≥80 / 中≥70 / 及格≥60 / 不及格<60。
- `AppSearchField`（L477-484）按课程名 / 考核方式 / 考试性质过滤。
- 2 列 `SliverGrid` aspect 1.5（L503-509）的 `GradesGradeCard`，不可点。
- 守卫：`_identityOwner` / `_identityRevision` / `_fetchGeneration` / `_acceptFetchResult`（L129-138）；认证过期弹 `showAcademicSystemLoginModal`。

### 3.2 目标 UI（画板「成绩」）
- AppBar：标题改「成绩」+ 右侧搜索图标（tooltip「搜索课程」）+ 刷新图标（tooltip 保持现有文案）。
  - 搜索点开后 AppBar 下方展开 `AppSearchField`（或 `SearchAnchor` 风格的顶栏替换），关闭清空关键字；默认不占位。
- 学期：横向可滚动 `ChoiceChip` 行（左右 16 gutter，间距 8，高 34）替代 `AppDropdown`；标签短写「2025–26 秋」「2024–25 春」…，末项「全部」（仍映射 `allTermKey`）。选中 `secondaryContainer`，未选 outline。
- 概览（无卡片）：左侧「学期绩点」12sp + GPA 48sp w600 `primary` tabular；右侧 3 列「学分 / 均分 / 课程」11sp 标签 + 17sp w600 值。选「全部」时标签改「总绩点」。
- 分布：一条 8 高圆角堆叠条（段间 2px 缝）+ 图例「优 3 / 良 4 / 中 1 / 及格 1 / 不及格 N」（0 的段省略）。颜色取主题 `primary` 的透明度梯度（优 1.0 → 良 0.6 → 中 0.35）+ 及格 `outline`、不及格 `error`；替代可折叠 `GradesDistributionCard`。
- 列表：区头「课程」+ 右侧排序切换文字按钮（「按成绩 ↓」/「按学期」/「按学分」，点按循环）；单列行（`AppTileSurface` 或 `surfaceContainerLow` 圆角 16，行间距 8）：
  - 左：课程名 15sp w500 单行省略；元信息 12sp「4 学分 · 考试 · 绩点 4.5」；
  - 右：成绩 24sp w700 tabular，≥90（或 优）`primary`、<60（或 不及格）`error`、其余 `onSurface`。
- 无缓存首次加载：概览数字 `--` + 分布骨架 + 3 条骨架行（替代整页 spinner）。

### 3.3 数据与加载改造
- 首帧同步读缓存（已具备）；`_loading && _grades.isEmpty` 的整页 spinner 改为骨架。
- 刷新中：概览下方插 `RefreshStatusLine`（无 onRefresh），替代无提示的静默刷新。
- 统计口径不变（沿用 `_buildStatsRow` 计算，抽成纯函数 `computeGradesSummary(List<GradeEntry>)` 以便测试）。
- 学期 chip 列表从现有 term 选项生成，顺序最新在前；「全部」固定末尾。
- 排序为纯前端本地状态，不落盘。
- 守卫、认证弹窗逻辑不动。
- `GradesGradeCard` 与 `GradesDistributionCard` 若无其他引用则删除（先 grep）；`grades_score_palette.dart` 的分段阈值保留，颜色映射改为主题派生。

### 3.4 需要更新的测试
- `test/features/grades/grades_page_test.dart`：L157「全部学期」→ 改点 chip「全部」；dropdown 相关 finder 改 `find.widgetWithText(ChoiceChip, …)`；标题「成绩查询」→「成绩」。
- `grades_widgets_visual_test.dart`：分布卡 / 网格卡用例替换为堆叠条 + 单列行用例（含 textScale 1.3、深色、360 宽溢出检查）。
- palette 测试：阈值断言保留，颜色断言改为主题色派生。
- 新增 `computeGradesSummary` 单测（空列表、全等级制、混合）。

### 3.5 验收
- 360dp 宽、字体 1.3× 无溢出；学期 chip 可横滑；排序切换正确；离线进页用缓存。

---

## 4. 调课提醒 sheet（P1）

### 4.1 现状
- `lib/features/schedule/widgets/schedule_change_sheet.dart`（491 行）；入口 `schedule_page.dart:139-160`（`showModalBottomSheet` + `DraggableScrollableSheet` 0.68 / 0.38 / 0.94）。
- 模型 `schedule_change_rule.dart`：`CourseChangeType {cancel, reschedule, makeup}`；`CourseChangeRule`（type、originalLesson / targetLesson、courseName、teacherName、originalClassroom、classroom、rawMessage、publishedAt、termContext）；`CourseChangeNoticeStatus {reflected, unapplied}`。
- 结构：「课表已显示 (N)」分组（L113）+「待确认提醒 (N)」可折叠分组（L148/L170）；状态 tag 已显示 / 学期待确认（termContext 为 null）/ 课表未显示。
- 文案：`_formatRuleSummary`（L458-478）用 `->`；`_formatSlot`（L480-490）「第N周 周X 第a-b节」；教室 `"$originalClassroom → $classroom"`（L378）或「教室：…」（L396）；原文「原文：…」（L415-425）常显。
- **硬编码颜色**（必须清掉）：L115 `0xFF2E7D32`；L172 `0xFFE65100`；L277-281 `0x334CAF50` / `0xFFE8F5E9` / `0x33FF9800` / `0xFFFFF3E0` / `0xFF81C784` / `0xFF2E7D32` / `0xFFFFB74D` / `0xFFE65100`。类型色已用 `cs.primary / error / tertiary`。

### 4.2 目标 UI（画板「调课提醒」）
- 走 `showGlassModalBottomSheet`（overlay 档，统一弹层材质），保留 `DraggableScrollableSheet` 尺寸。
- 头部：拖拽条 → 「调课提醒」20sp w600 + 右侧「本周 · 第 N 周」13sp 次级（无当前周时显示「共 N 条」）。
- 分段控件（`SegmentedButton<CourseChangeNoticeStatus>`，全宽）：「已显示 N」/「待确认 N」；默认有已显示选已显示，否则选待确认（沿用 L58 的默认展开逻辑）。一次只显示一组，取代两个折叠分组。
- 卡片（`surfaceContainerLow` 圆角 18，内边距 16/18，间距 12）：
  - 顶行：类型 tag（调课 / 停课 / 补课 / 换教室）+ 课程名 17sp w600 + 教师 12sp 次级靠右。
  - 调课 / 补课：两行对照网格——「原」11sp 次级 + 原时段·教室（删除线、`outline` 色）；「改」11sp `primary` w600 + 新时段·教室 w600。
  - 换教室（type=reschedule 且 original/target slot 相同、教室不同，纯展示层判定）：单行「周三 1–2 节  ~~9-102~~ → **11-210**」。
  - 停课：单行删除线原时段 +「停课」。
  - 原文：`ExpansionTile` 风格折叠「查看原文」（默认收起），替代常显「原文：…」。
- 待确认卡：虚线/`outlineVariant` 1px 描边、无填充；tag「停课 · 待确认」用 `tertiaryContainer / onTertiaryContainer`；副行「第 8 周 周五 5–6 节 · 学期未标注，请核对原文」（termContext null）或「· 课表未显示」。
- 时段格式统一改「周X a–b 节」（本周内省略「第N周」，跨周显示「第N周 周X a–b 节」）；箭头统一「→」。
- 颜色：已显示 tag `secondaryContainer`，待确认 `tertiaryContainer`，类型 tag 同 `secondaryContainer`；**零硬编码色**。

### 4.3 数据改造
- 无网络 / 数据层改动；只改展示。换教室判定写成纯函数 `isRoomOnlyChange(rule)` 并单测。
- 「本周 · 第 N 周」读 sheet 调用方已有的当前周（`schedule_page.dart` 传入，新增可选参数，缺省回退「共 N 条」）。

### 4.4 需要更新的测试
`test/features/schedule/schedule_change_sheet_test.dart`
- `'课表已显示 (N)'` / `'待确认提醒 (N)'` → `'已显示 N'` / `'待确认 N'`（SegmentedButton 段）；tap 待确认改为 tap 段。
- `'已显示'` / `'学期待确认'` / `'课表未显示'` tag 文案：已显示 tag 在分段后可删（分段即状态），待确认卡保留「待确认」+ 原因副行——断言相应调整。
- `'A → B'` 教室断言保留（换教室单行仍含「→」语义，改为分离 Text 时用 `find.textContaining`）。
- slot 字符串断言改新格式。
- 「共 N 条」在无当前周时保留。
- 小屏 / 大字 / 深色溢出检查全部保留并新增「查看原文」展开后的溢出检查。
- 新增：源码中无 `Color(0x` 字面量（可用结构测试 grep 该文件）。

### 4.5 验收
- 深浅色均无绿/橙；360 宽 1.3× 无溢出；分段切换保留滚动到顶。

---

## 5. 个性化（P2，改动面最大）

### 5.1 现状
- `lib/features/settings/personalization_page.dart:11-48`：`PersonalizationPage(homeSceneBuilder)` → `GlassTopBar`「个性化」→ `AppearancePreview(maxHeight: 320)` → ListView（Background / Shader / Glass / Home 四个 section，`widgets/personalization_*_section.dart`，各自复制了私有 `_SectionHeader` / `_Hairline` / `_SwitchRow` / `_PrefRow`）。
- `AppearancePreview`（`widgets/appearance_preview.dart:16-320`）只预览首页，捏合/拖动改 alignment/scale。
- 路由 `routes.dart:211-218`。无页面 widget 测试、无 Key；控制器测试 `test/core/theme/personalization_controller_test.dart`、`glass_style_controller_test.dart`。
- 设置项与字段（`PersonalizationController`，除注明外）：

| 设置 | 字段 | 范围 / 默认 |
|---|---|---|
| 壁纸 | `backgroundImagePath`（image_picker → `background-editor` 路由；移除同时关 shader） | – |
| 壁纸不透明度 | `backgroundOpacity` | 0–1，20 档，默认 1.0 |
| 填充方式 | `backgroundFit`（`HomeBackgroundFit`：cover / contain / fill / none / fitWidth） | 默认 cover |
| 对齐 / 缩放 | `backgroundAlignment`（±2）/ `backgroundScale`（0.5–3） | 预览手势 |
| 流体 Shader | `shaderEnabled` | 默认 false |
| 速度 / 强度 / 叠加不透明度 | `shaderAnimationSpeed`（0–2，1.0）/ `shaderStrength`（0–1，0.45）/ `shaderOpacity`（0–1，1.0） | – |
| 亚克力材质 | `GlassStyleController.enabled` | 默认 true |
| 课表卡片毛玻璃 | `headerGlassEnabled` | 默认 false |
| 校徽水印 | `emblemWatermarkEnabled` | 默认 true |
| 今日全部课程 | `fullDayCoursesEnabled` | 默认 true |
| 首页校园公告 | `homeCampusNoticeEnabled` | 默认 false |

### 5.2 目标 UI（画板 Main，含用户在画布上的修改）
- 顶部**固定预览区**：默认高约 300，页面下滑时**收缩到 120 高**（`SliverPersistentHeader`，min 120 / max 300）；预览下方分段控件「主页 / 功能 / 我的」切换预览场景。
- 下方分组（`PlainSectionHeader` + `PlainListGroup`，与设置页同语言）：
  1. **壁纸**：「更换壁纸」行（缩略图 + 标题 + 右值「自定义 / 默认」+ chevron）→「填充方式」分段（铺满 / 适应 / 居中）→「壁纸不透明度」滑条（右侧百分比）→「移除壁纸」文字按钮（`error` 色，仅有壁纸时显示）。
  2. **效果**：「亚克力材质」开关（副标题「顶栏、底部导航与功能卡片模糊透出壁纸」）→「流体 Shader」开关（标题后小 tag「耗电」，副标题「对壁纸做块状取样与流体扰动，持续占用 GPU」）→ 开启时展开 速度（`0.6×`）/ 强度（%）/ 叠加不透明度（%）三滑条 →「课表卡片毛玻璃」开关（设计稿遗漏，**保留**，放效果组末尾）。
  3. **首页内容**：「校徽水印」（副标题「状态区右下角」）/「今日全部课程」（「已结束的课不显示；开启最多 6 条，关闭最多 3 条」）/「校园公告」（「不影响通知中心与提醒」）。

### 5.3 决策（已定）
- **填充方式 3 档映射**：铺满 = `cover`，适应 = `contain`，居中 = `none`。`fill` / `fitWidth` 不再在 UI 暴露；已存了 `fill`/`fitWidth` 的用户：分段显示为「未选中」态不强制迁移，用户点任一档即覆盖（不改 prefs 读写格式，不做迁移代码）。
- **预览切换器是新增工作**：`AppearancePreview` 增加 `scene` 参数（home / functions / my）；「功能」「我的」场景用静态示意（壁纸 + `AppTileSurface` 占位磁贴 + 真实 dock），不跑真实页面树与网络；捏合/拖动仅在「主页」场景生效。
- **section 私有组件去重**：四个 section 文件的 `_SectionHeader` / `_Hairline` / `_SwitchRow` / `_PrefRow` 统一换成 `plain_list.dart` 的公共组件（必要时给 `PlainListRow` 增加 `trailing` switch / 下挂滑条的变体 `PlainSliderRow`，放 `lib/shared/widgets/plain_list.dart`）。
- 控制器 API 不改（纯 UI 重排）。

### 5.4 测试
- 新增 `test/features/settings/personalization_page_test.dart`：各开关 Key（`Key('personalization_acrylic')` 等）切换写回控制器；Shader 关闭时三滑条不存在；无壁纸时「移除壁纸」不存在；填充分段 → `backgroundFit` 映射；预览随滚动收缩到 120（读 `RenderBox` 高度）；360 宽 1.3× 无溢出。
- 预览渲染：`test/preview/preview_render_test.dart` 增加个性化页场景，跑 `tools/render_previews.ps1`。

### 5.5 验收
- 滑动时预览平滑收缩；三场景切换无网络请求；开关与滑条即时反映在预览。

---

## 6. 实施顺序与分工

| 步骤 | 内容 | 依赖 | 建议执行者 |
|---|---|---|---|
| 1 | 共享组件 `RefreshStatusLine` + `SkeletonBox` + 单测 | – | 主 agent 或 1 个子 agent |
| 2a | 寝室电费（§1） | 1 | 子 agent A |
| 2b | 校园卡（§2） | 1 | 子 agent B |
| 2c | 成绩（§3） | 1 | 子 agent C |
| 2d | 调课提醒 sheet（§4） | – | 子 agent D |
| 3 | 个性化（§5，含 `PlainSliderRow`、`AppearancePreview.scene`） | – | 子 agent E（独占 `plain_list.dart` 修改） |
| 4 | 独立 reviewer：守卫未删、零硬编码色、测试更新真实、溢出 | 2–3 | 新子 agent |
| 5 | 集成验证 + 预览渲染 + 模拟器安装 | 4 | 主 agent |

- 子 agent 一律 Sonnet 5.5 高推理（精确 ID `claude-sonnet-5-5`；**不要用 `model: "sonnet"` 别名**，它解析到 Sonnet 5；会话里没有钉死该 ID 的 agent 定义时由主 agent 自己做）；文件所有权互不重叠：A 只动 `features/dorm_electricity/` 与其测试，B 只动 `features/campus_card/`，C 只动 `features/grades/`，D 只动 `features/schedule/widgets/schedule_change_sheet.dart` + `schedule_page.dart` 调用处 + 测试，E 只动 `features/settings/`（个性化相关）+ `plain_list.dart`；步骤 1 的两个共享组件只由步骤 1 创建，2a–2c 只读引用。
- 不改 service / 网络 / 认证层（§2.3 的 C900901 除外，且本期可跳过）。

## 7. 验证清单
1. `flutter analyze` 零新增问题。
2. 受影响测试单文件跑通，再全量 `flutter test --concurrency=1`。
3. `python tools/test_diagnostics.py`（新增共享组件 / 大文件拆分后）。
4. `tools/render_previews.ps1` 重渲染并逐张看五页（深浅色）。
5. 模拟器：`flutter build apk --debug --target lib/main.dart` → `adb -s emulator-5554 install -r -t build/app/outputs/flutter-apk/app-debug.apk`（**不用 `flutter run` / integration test**，保数据设备）。
6. 手测：电费/校园卡有缓存首帧、清缓存（先备份 Cookie/prefs）首次加载骨架、断网刷新失败保留值、⋮ 菜单、成绩 chip/排序/搜索、调课 sheet 分段与原文折叠、个性化预览收缩与三场景。

## 8. 不在本期范围
- service 层缓存策略、TTL、协调器轮询频率。
- ~~电费电池条矩阵动画本身的视觉~~（第二轮已整体移除，见 §9）。
- 付款码页、账单 WebView、充值流程。
- C900901 精确识别（记为可选项）。
- 首页资产行、功能区、我的页（已在上一轮完成）。
- AGENTS.md 快照：本期只动 UI，不触发维护约束；落地后若新增共享组件（`refresh_status_line.dart` / `skeleton_box.dart`），按「新增 `lib/shared/widgets/` 组件」规则同步更新 AGENTS.md 与本文件状态。

---

## 9. 第二轮：校园卡 × 电费详情页统一（无框读数 + 三格动作）

用户反馈「校园卡详情页和电费详情卡设计有点割裂」。评审过 A/B/C 三个方向与四种点阵用法后定稿：**C 的无框读数 + 校园卡现有的三格动作排布，点阵动效整体放弃**（电费页也不留，个性化滑条也不用）。通用规则已写入 `docs/design-guidelines.md` §4.7。

### 9.1 已定决策
| # | 决策 |
|---|---|
| 1 | 不用点阵 / 矩阵动效，任何页面都不用。 |
| 2 | 电费保留一条 6dp 细实心电平条（有上限的量才配条）；校园卡不配条。 |
| 3 | 电费「选择寝室」从 AppBar 图标移入第三格瓦片；AppBar 右侧改为 ⋮。 |
| 4 | 「低电量通知」从列表行改为第二格瓦片，点按进入设置页调阈值与开关。 |
| 5 | 校园卡金额写「128.50 元」，不写「¥ 128.50」，与「46.8 度」同构。 |

### 9.2 共享组件（新增 `lib/shared/widgets/detail_readout.dart`）
两页分属不同 feature，不能互相 import，骨架抽到 shared：
- `DetailReadout({label, trailing, valueText, unit, muted})`：44 高标签行（标签 13sp w600 `onSurfaceVariant` + 行尾元素）+ 大数字（76sp w700 tabular，`FittedBox` 超宽等比缩小）+ 22sp 单位。`muted` 时数字用 `outlineVariant`（`--` 占位）。
- `DetailLevelBar({fraction, color})`：6dp 细条，600ms ease-out 入场，减弱动效时直接到位；无限动画一律不加（`pumpAndSettle` 要能结束）。
- `DetailActionGrid({actions})` + `DetailAction({icon, title, subtitle, onTap, primary})`：三等分瓦片，最小高 104、间距 10；`primary` 格为 `colorScheme.primary` 实色 `Material`，其余为 `AppTileSurface`。
- `RefreshStatusLine` 新增可选 `prefix`（「47% · 满电 100 度」），拼在时间文案之前，语义与 liveRegion 不变。

### 9.3 寝室电费
- AppBar：标题 + ⋮（tooltip「更多操作」）→「刷新电量」「选择寝室」。
- 读数：标签「剩余电量」+ 行尾状态（小圆点 + 充足/适中/偏低/不足；偏低与不足用 `error`，其余 `primary`；加载中为骨架）；数字 + 「度」。
- `DetailLevelBar(fraction: 度数/100)`。
- 状态行：`RefreshStatusLine(prefix: 'NN% · 满电 100 度', onRefresh: _refresh, refreshTooltip: '刷新电量')`。
- 无缓存失败 / 需登录：沿用原横幅文案与「登录」按钮，放在状态行下方（不再有主卡）。
- 三格：充值（primary，副标题「微信」）/ 低电提醒（副标题「低于 N 度」或「未开启」）/ 寝室（副标题「点按更换」——`DormRoomConfig` 只持久化 ID，不存楼栋房间名，本期不改 service，故不显示具体房间）。后两格都进 `dorm-electricity-settings`。
- 页脚：「下拉可立即刷新；电量 30 分钟内有效，离开页面也会在后台补齐。」
- 删除 `widgets/electricity_battery_header.dart`（含 `_PixelMatrixBarPainter`）与页面里的两个矩阵 `AnimationController`、`TickerProviderStateMixin`。
- `_loadTicket` / `_identityGeneration` / `_refreshTicket` / `_RequestCapture` / `_onAuthChanged` / 低电量通知逻辑**一律不动**。

### 9.4 校园卡
- AppBar 不变（仅 ⋮：「刷新余额」「添加付款码到桌面」）。
- 读数：标签「校园卡余额」+ 行尾眼睛按钮（44×44，tooltip 不变）；金额 + 「元」；隐藏「****」，无数据「--」。
- 状态行：`RefreshStatusLine`（不带行尾刷新图标——用户此前要求校园卡的刷新收进 ⋮，下拉刷新照旧）；余额为空时改显示原失败说明 + 登录 / 重试按钮（逻辑不变）。
- 三格：付款码（primary，「出示扫码」）/ 账单（「消费明细」）/ 充值（「微信」）。
- 页脚文案不变。
- `_handleLogin` / `_refreshBalance` / `_pendingLoginPull` / `_pullEpoch` 等调度逻辑**一律不动**。

### 9.5 测试
- 新增 `test/shared/widgets/detail_readout_test.dart`（读数、muted、电平条入场可 settle、三格点击与 primary 配色跟随主题）；`refresh_status_line_test.dart` 补 `prefix`。
- `dorm_electricity_page_test.dart`：「电量详情」→「剩余电量」；去掉「剩余」；「去微信充值」`FilledButton` → 点「充值」瓦片；充值按钮跟随主题色的断言改为 primary 瓦片 `Material` 颜色；补「低电提醒」「寝室」瓦片进设置页、⋮ 菜单两项。
- `campus_card_page_test.dart`：「余额」→「校园卡余额」；补「元」与副标题断言；其余入口（瓦片标题、眼睛、⋮）不变。

### 9.6 验收与未验证项
- `flutter analyze`、两页与共享组件单文件测试、`python tools/test_diagnostics.py`、全量 `flutter test --concurrency=1`。
- 预览渲染 `tools/render_previews.ps1` 看深浅色两页。
- 未做：真实校园网 / 设备端到端验收（保数据模拟器只允许 `adb install -r -t`）。
