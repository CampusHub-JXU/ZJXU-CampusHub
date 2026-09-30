# 全页面视觉统一化方案（UI Unification Plan）

- 状态：方案 v2，待评审
- 基线：`master` @ `3fb92b9`，包含 `5ee9f8e feat(ui): simplify list pages and share tab wallpaper backdrop`
- 前序文档：`docs/design.md`（Design System Audit，P0–P2 已完成）
- 落地方式：规则确定后回写 `docs/design-guidelines.md` 与 `AGENTS.md`

## 1. 结论

Token 层已经收敛：圆角、间距、阴影、Badge、`AppCard` / `AppTileSurface` 卡面、空/错/未登录状态视图、页面转场都已统一。5ee9f8e 又把「我的 / 设置 / 关于」统一到了 `PlainList` 分组卡片。

剩下的不一致集中在**页面组装层**：

1. **页面没有分型。** 同类页面各自决定页边距（16 / 20 / 24 混用）、刷新方式（下拉 / 顶栏 / 页内按钮随意组合）和加载态（3 种自建写法）。
2. **重复模式没有共享件。** 键值行有 9 种写法，状态标签 9 种（圆角 4 / 6 / 8 / 10 / 999 都有），横幅 4 种，分组标题 3 种，筛选控件 4 种，大数字 5 种。
3. **字号和反馈绕开了主题。** 共 198 处 `fontSize:`；最常用的 13 号和 15 号（合计 77 处）在主题里没有档位。SnackBar 调用有 86 处，另有 5 份私有 `_showSnackBar` 包装。毛玻璃弹层路由在页面里几乎没人用。
4. **没有防回退机制。** 重构完的页面会被后续提交重新打散。

因此下一步不换视觉语言，按以下顺序推进：

> **定分型 → 补字体档位和共享件 → 加棘轮测试 → 按分型分批迁移**

## 2. 现状盘点

统计口径：`lib/features/**` + `lib/shared/**` 的 grep 结果，用途分类依据上下文人工判断。数字用来判断量级和优先级，不作为精确验收值。

### 2.1 已收敛、不要再动

| 项 | 现状 |
|---|---|
| 圆角 | `AppRadius` 单档内容面 16，另有 badge / chip / sheet / dock / floating 档 |
| 卡面 | `AppCard`（默认 padding h20 v16）/ `AppTileSurface` / `appSurfaceColor` |
| 状态视图 | `AppEmptyView` / `AppErrorView` / `AuthRequiredView` / `AcademicLoginRequiredView` + `AppStateViewTransition` |
| SnackBar 外观 | 全局 `snackBarTheme`（`app_theme_builder.dart:247/471`）：floating + inverseSurface + squircle。逐调用写 `behavior` 属于冗余 |
| 分组列表 | `plain_list.dart`：`PlainSectionHeader` / `PlainListGroup` / `PlainListRow`，已用于我的、设置、关于 |
| Tab 背景 | `AppWallpaperBackdrop`，首页与我的共用 |
| 页面转场 | `AppThemeBuilder.pageTransitionsTheme` |

### 2.2 逐页对齐矩阵

「分型」见第 3 节。✅ 已是目标形态；◐ 部分对齐；✗ 旧写法。

| 页面 | 分型 | 容器 | 页边距 | 加载 | 刷新 | 结论 |
|---|---|---|---|---|---|---|
| home | A | 壁纸 + 无框 | 24 | — | — | ✅ |
| my | A | 壁纸 + PlainList + 图标 | 24 | — | — | ✅ |
| settings | B | PlainList（经本地别名 `_GroupCard/_SettingsRow/_SwitchRow`） | 24 | — | — | ◐ 别名应上移到 shared |
| about | B | PlainList | 24 | — | — | ✅ |
| personalization 四个 section | B | `AppCard` + 私有 `_SectionHeader`（13 w600）+ `_SwitchRow` + `_Hairline` | — | — | — | ✗ |
| appearance / theme_settings_sections | B | `SwitchListTile` + `_PaletteCard` | — | — | — | ✗ |
| desktop_background | B | `AppCard` + 私有 `_SectionHeader` | — | — | — | ✗ |
| dorm_electricity_settings | B | 自建，3 个裸 `showModalBottomSheet` 选择器 | — | 裸转圈 | — | ✗ |
| grades | C | `AppCard` 统计行 + 两列网格 | 16（字面量） | 自建 36px 转圈 + 文案 | 仅顶栏，按钮换转圈 | ◐ |
| exam | C | **裸 `Card`，圆角改成 12 + 描边** | 16 | 裸转圈（有数据也整页遮挡） | 仅顶栏 | ✗ |
| schedule | C 特例 | 自绘网格 | — | 裸转圈 + 顶部细条 | 仅顶栏 | ◐ 只收字体和反馈 |
| campus_card | C | `AppCard` 余额 + `AppTileSurface` 动作 | 16（token） | — | 下拉 + 顶栏 + 页内按钮 | ◐ 三种刷新并存 |
| campus_card_payment | C 特例 | `AppCard` 二维码 | 20 | 裸转圈 | 按钮 | ◐ |
| campus_card_fallback_payment | C 特例 | **裸 `Card(elevation 4)`** | 24 | 裸转圈 | 按钮 | ✗ |
| dorm_electricity | C | **裸 `Card`** + 电池头 | 16 | 自建 36px 转圈（与成绩页一样） | 下拉 + 页内按钮 | ◐ |
| physical_test | C | `AppCard` | 16（token） | 裸转圈 | 下拉 + 顶栏 | ✅ 可作 C 型样板 |
| library_borrows | C | `AppCard` + `SegmentedButton` | 16（token） | FutureBuilder 转圈 | **无** | ✗ 登录提示是手搭的，未用 `AuthRequiredView` |
| library_book | C | `AppCard` | 16（token） | 裸转圈 | **无** | ◐ |
| second_classroom | C | `AppCard` + 裸 `TextField` 搜索 | 16 | 自建 34px 转圈 | 仅下拉 | ◐ 搜索框未用 `AppSearchField` |
| changxing_jiada | C | `AppCard` | 16 | 行内转圈 | 下拉 + 顶栏 | ◐ |
| changxing 三个表单页 | D | 裸 `Card` + `ListTile` | — | 裸转圈 | — | ✗ SnackBar 41 处 |
| notice_list | C | **自建 `Material`（r12, elev 0.5）** | 16 | 裸转圈 | 下拉 + 顶栏 | ✗ |
| sjjx_notice_list | C | 复制了 notice 的 `_NoticeCard` + `FilterChip` 条 | 16 | 裸转圈 | 下拉 + 顶栏 | ✗ |
| notification_center | C | 无框列表行 + 自建 pill 标签 | **20** | 裸转圈 | 仅下拉 | ◐ 标题写死 18 号 |
| shuati / 受保护 WebView | E | `WebViewPage` | — | 细进度条 | — | ✅ |

### 2.3 重复模式（≥3 页出现）

| 模式 | 变体数 | 现有写法（尺寸为 padding / 圆角 / 字号） |
|---|---|---|
| 大数字 + 标签 | 5 | 成绩统计 20 w800 + 10.5 标签；校园卡余额 40 w600 + 13；电费 60 w700 DIN；畅行 `titleLarge` w700 + `labelSmall`；体测 13 w600 |
| 键值行 | 9 | exam `_InfoRow`（图标 14 + 13）；borrows `_BorrowLine`（56 宽标签 12 + 值 12.5）；book `_DetailLine`（84 宽标签 13）；dorm `_InfoRow`（上 11 下 14 w700）；changxing `_InfoCell` 两列网格；体测行（14 / 13）；二课 `_MetaLine`（图标 15）…… |
| 状态标签 | 9 | 成绩 `_InfoChip`（h7 v3 r6 10）；考试补考（h8 v2 r8 11）、倒计时（h10 v4 r8 13）；借阅到期（h8 v3 r999 11）；二课 `_TinyBadge`（h8 v4 r999）；畅行 `StatusChip`（h9 v4 r10）；通知分类（h8 v4 **r4 实底** 12）；通知中心（h6 v2 r4 11）；电费状态（h10 v5 r999） |
| 横幅 | 4 | `_AuthStaleBanner` ×2（notice / notification_center，h14 v10 r12 errorContainer@0.45）；电费（h16 v12 r12 描边）；畅行（h12 v11 r16 errorContainer）；校园卡（h10 v8 r10） |
| 分组标题 | 3 | 考试（4×18 竖条 + 16 bold + 计数胶囊）；畅行（`titleSmall` w700 + 右侧计数）；`PlainSectionHeader`（13 w500 灰）；settings 私有 `_SectionHeader`（13 w600 +0.2 字距） |
| 筛选控件 | 4 | `AppDropdown`（成绩、二课）；`SegmentedButton`（借阅）；`FilterChip` 条（sjjx）；自建 pill（通知中心） |
| 更新时间行 | 4 | 校园卡（图标 13 + 12）；电费（信息格 14 w700）；二课（概览条 `bodySmall`）；畅行（信息格） |
| 加载视图 | 3 | 36px 转圈 + 文案（成绩、电费，代码一致）；34px（二课）；裸 `Center(CircularProgressIndicator())`（约 22 处） |

### 2.4 字号实际用途

共 198 处 `fontSize:`：189 处字面量、6 处 `compact ? a : b` 三元、3 处变量。其中 167 处是裸 `TextStyle(fontSize:)`；31 处是 `textTheme.X.copyWith(fontSize:)`，而且基础档位和最终字号对不上，例如 `headlineSmall→25`、`labelSmall→13`、`bodyMedium→15`，集中在首页。

| 字号 | 次数 | 主要用途 |
|---|---:|---|
| 9–10.5 | 6 | 课表格子、成绩卡的极小标签 |
| 11 | 17 | 标签 / 徽标（约 11），说明（约 6） |
| 12 | 40 (+2×12.5) | 次要 / 说明文字（约 28） |
| **13** | 49 (+3×13.5) | **次要文字 / 设置行副标题（约 24）、分组标题 13 w600（约 10）**、横幅文字（约 7）、链接 / 按钮（约 7） |
| 14 | 23 | 行值、正文 |
| **15** | 28 | **行 / 卡片标题 w600–700（约 20）**、首页 hero 状态文字（约 7） |
| 16–18 | 11 | 页 / 区块标题 |
| 20 | 5 | 区块标题、单位符号、成绩统计值 |
| 24–60 | 6 | 大数字（每个值各用一次） |

字重：w600 65、w700 58、w500 27，另有 w800 / w900 / bold 共 9 处。`FontFeature.tabularFigures` 11 处。

### 2.5 反馈与弹层

- **SnackBar**：86 处调用，分布在 24 个文件；畅行嘉大 41 处（三个表单页），设置 19 处，二课 6 处。
  - 私有包装 5 份：changxing 三份 `_showSnackBar`、settings `_showSnack`、desktop_background `_showSnackBar`、second_classroom `_showSnackBar({action})`。
  - 已有共享 helper：`copyTextWithFeedback`、`NetworkErrorToast.show`（按类型 5 秒去重）。
  - 写法混用：有的先 `hideCurrentSnackBar` 再弹，有的直接弹；有的在 await 前先拿到 messenger；无 context 时走 `rootScaffoldMessengerKey`。
- **弹窗 / 弹层**：确认框 3 个（退出登录、清缓存、关日历同步），选择框 3 个，信息框 1 个，底部弹层 8 个以上。**只有 `update_dialog` 用了 `showGlassDialog`，`showGlassModalBottomSheet` 零调用。**登录弹窗（`login_shell` 的 `showGeneralDialog`）是有意定制的，不纳入。
- **转圈**：约 56 处 Circular + 4 处 Linear。整页首次加载约 22 处，按钮内约 20 处，顶栏换转圈 4 处，粗细有 2 / 2.5 / 3 三种。

## 3. 页面分型（Page Archetypes）

每个页面必须归入一种分型，按分型套骨架，不再逐页决定参数。

| 分型 | 适用 | 背景 | 页头 | 页边距 | 内容容器 | 刷新 |
|---|---|---|---|---|---|---|
| **A Tab 页** | 首页、我的 | `AppWallpaperBackdrop` | 页内 20 号粗体标题，无 AppBar | 24 | 无框 / `PlainListGroup` + 小号 `AppIconBadge` | 各 tab 自定 |
| **B 分组列表页** | 设置及全部子页、关于、寝室设置、通知设置 | `surface` | `AppAppBar` | 24 | `PlainSectionHeader` + `PlainListGroup` + `PlainListRow`。**不加图标，组内不画分隔线** | 无 |
| **C 数据页** | 成绩、考试、课表、校园卡、电费、体测、图书馆、第二课堂、畅行嘉大、通知类列表 | `surface` | `AppAppBar` | 16 | 可选摘要区（`AppCard` + `AppMetric`）→ 可选筛选条 → 列表（`AppCard` 或 `PlainListGroup`） | **必须支持下拉刷新**；顶栏刷新 ≤ 1 个，用 `AppRefreshAction` |
| **D 表单页** | 请假 / 返校 / 加班申请 | `surface` | `AppAppBar` | 16 | 实色 MD3 输入框（禁止玻璃），分组用 `PlainSectionHeader` | 无 |
| **E WebView 页** | 刷题、受保护 H5 | — | `WebViewPage` 自带 | — | — | — |

**定制可视化**只要求字体、反馈、状态视图、页边距走统一规则，内部布局保留：课表网格、首页 hero、电费电池头（DIN 60 号）、两个付款码页、成绩两列网格卡、二课活动卡（封面 + 报名进度）、畅行个人卡。

**通知中心**的无框列表行是有意为之（高密度未读列表），保留行样式，页边距从 20 改为 16。

## 4. 统一规则

### 4.1 字体：新增 `AppTypography` 扩展

项目里还没有 `ThemeExtension`。文字缩放由 `AppTextScaleScope` 在 `MediaQuery.textScaler` 层全局生效，因此扩展里只要给普通 `fontSize`，就会自动跟随缩放。

13 号和 15 号合计 77 处，而且用途稳定（次要文字 / 行标题），**应作为独立档位，而不是并进 12 / 14 / 16**。建议的角色表：

| 角色 | 规格 | 取代 | 访问 |
|---|---|---|---|
| `sectionHeader` | 13 w600 onSurfaceVariant，字距 0.2 | settings 私有 `_SectionHeader`、`PlainSectionHeader`（统一为 w600） | `context.appText.sectionHeader` |
| `rowTitle` | 15 w600，行高 1.25 | 约 20 处 15 号标题 | 同上 |
| `rowTitleDense` | 15 w400（未读 w500） | 通知类高密度列表 | 同上 |
| `secondary` | 13 w400 onSurfaceVariant，行高 1.3 | 约 24 处 13 号次要文字、横幅文字 | 同上 |
| `rowValue` | 14 w400（强调 w600 + primary） | `PlainListRow` 值、键值行的值 | 主题 `bodyMedium` |
| `caption` | 12 onSurfaceVariant | 12 号说明文字 | 主题 `bodySmall` |
| `tag` | 11 w600 | 所有状态标签；9–10.5 的极小字一并收到 11 或 10 | 主题 `labelSmall` + w600 |
| `pageTitle` | 20 w700 | A 型页内标题；通知中心写死的 18 号去掉，改回 AppBar 默认 | 主题 `titleLarge` |
| `metricSmall` / `metric` / `metricLarge` | 20 / 28 / 40，w700，等宽数字 | 成绩统计、畅行指标 / 24–26 散值 / 校园卡余额 | `context.appText.metric*` |

补充规则：

- `PlainListRow` 的标题当前是 16 w400，与数据页的 15 w600 并存。**待决策**：列表行统一用 `rowTitle`（15 w600），还是保留 B 型 16 w400 的“设置风格”？建议保留 B 型 16 w400（接近 iOS 设置页观感），数据页用 15 w600，两者都写进规范。
- 离群值收敛：12.5→12，13.5→13 或 14，17→16，24/25/26→28，bold / w800 / w900→w700。电费 60 号 DIN 作为唯一的特例保留。
- 用 `copyWith(fontSize:)` 覆盖主题档位的写法一律改为直接选对档位。

### 4.2 页边距：只保留两档

| 常量 | 值 | 用于 |
|---|---:|---|
| `AppSpacing.listGutter`（由 `kPlainListGutter` 改名，旧名保留为别名） | 24 | A / B 型 |
| `AppSpacing.pageMargin` | 16 | C / D 型 |

- 通知中心和付款页的 20、兜底付款页的 24 都改为 16。
- C 型列表统一用 `EdgeInsets.fromLTRB(pageMargin, sm, pageMargin, xl)`，列表项间距统一为 `md`（12）。

### 4.3 加载与刷新

- **首次加载**用 `AppLoadingView`，替换约 22 处整页转圈，以及成绩、电费、二课那三份自建版本。
- **已有数据时刷新**不整页遮挡：用顶部细条 `AppLoadingView.linear`（课表已经这样做），或者只让下拉刷新的指示器转。考试页“有数据也整页转圈”要修掉。
- **C 型必须支持下拉刷新**。目前借阅、图书详情、成绩、考试不支持，需要补上。
- **顶栏刷新按钮最多 1 个**，统一用 `AppRefreshAction(loading:, onPressed:)`：加载中就地换成 20px 转圈并禁用，这是成绩页现在的写法。校园卡去掉页内的「刷新余额」按钮或顶栏按钮中的一个；电费页只保留页内按钮，这样合规。
- **有缓存时刷新失败**：保留旧数据，用 `AppBanner` 提示，不整页切到错误态。这与现有的校园卡规则一致。

### 4.4 反馈与弹层

- 页面里不再直接调 `showSnackBar`、`showDialog`、`showModalBottomSheet`，统一走 `AppFeedback`（见 §5）。
- 确认框、选择框、底部弹层底层都走 `showGlassDialog` / `showGlassModalBottomSheet`。现有 glass API 已经支持 `isScrollControlled`、`showDragHandle`、`constraints` 等参数，能覆盖现有 8 个底部弹层。
- 保持现状、不纳入：`login_shell` 的登录弹窗；`WebViewPage` 的顶部进度条。

### 4.5 行文案

沿用 5ee9f8e 定下的规则，推广到全部 B 型页面：左边标题、右边灰色值，不写成句子；副标题只用于例外状态；强调值用 `cs.primary`，不用红绿色。

## 5. 共享件清单与 API

新增文件放在 `lib/shared/widgets/`，`AppTypography` 放在 `lib/core/theme/`。每个组件都配 widget test，并在亮 / 暗主题 × 1.0 / 1.2 文字缩放下各做一张 golden（缩放上限 1.2，见 `text_scale_controller.dart`）。

### 5.1 基础件（批次 0）

```dart
// lib/core/theme/app_typography.dart
class AppTypography extends ThemeExtension<AppTypography> {
  final TextStyle sectionHeader, rowTitle, rowTitleDense, secondary,
      metricSmall, metric, metricLarge;
  // copyWith / lerp；颜色在 AppThemeBuilder 里按 colorScheme 注入
}
extension AppTypographyX on BuildContext {
  AppTypography get appText => Theme.of(this).extension<AppTypography>()!;
}

// lib/shared/widgets/app_feedback.dart
enum AppToastTone { info, success, error }
abstract final class AppFeedback {
  /// context 为 null 时走 rootScaffoldMessengerKey；默认先清掉当前这条；
  /// 未挂载时静默；dedupeKey 用于合并短时间内的同类提示。
  static void toast(BuildContext? context, String message, {
    AppToastTone tone = AppToastTone.info,
    String? actionLabel, VoidCallback? onAction,
    Duration? duration, String? dedupeKey,
  });
  static void dismiss(BuildContext? context);
  static void networkError(BuildContext context, Object? error); // 包装 NetworkErrorToast
  static Future<bool> confirm(BuildContext context, {
    required String title, String? message,
    String confirmLabel = '确定', String cancelLabel = '取消',
    bool destructive = false,
  }); // showGlassDialog
  static Future<T?> pick<T>(BuildContext context, {
    required String title, required List<AppPickOption<T>> options, T? selected,
  }); // showGlassDialog 或 sheet
  static Future<T?> sheet<T>(BuildContext context, {
    required WidgetBuilder builder, bool scrollControlled = false,
    bool dragHandle = true, BoxConstraints? constraints,
  }); // showGlassModalBottomSheet；返回未 await 的 route future，
      // 以兼容寝室设置页依赖 dismissed future 的写法
}

// lib/shared/widgets/app_loading_view.dart
class AppLoadingView extends StatelessWidget {
  const AppLoadingView({String? message});      // 整页居中，32px，stroke 3，带入场动画
  const AppLoadingView.inline({double size = 20}); // 按钮 / 顶栏，stroke 2
  const AppLoadingView.linear({double? value});  // 顶部 2px 细条
}
class AppRefreshAction extends StatelessWidget {
  const AppRefreshAction({required bool loading, required VoidCallback? onPressed, String tooltip = '刷新'});
}

// lib/shared/widgets/plain_list.dart（扩充）
class PlainSwitchRow extends StatelessWidget {  // 取代 4 份 _SwitchRow 和 SwitchListTile
  const PlainSwitchRow({required String title, String? subtitle,
      required bool value, required ValueChanged<bool>? onChanged});
}
```

### 5.2 数据页件（批次 2 引入，随试点页定稿）

| 组件 | 取代 | API 草案 |
|---|---|---|
| `AppBanner` | `_AuthStaleBanner` ×2、电费 / 畅行 / 校园卡横幅 | `AppBanner({required message, tone: error/warning/neutral, icon?, actionLabel?, onAction?})`，h14 v10，圆角 `AppRadius.chip`，文字 `secondary` |
| `AppStatusChip` | 9 种状态标签 | `AppStatusChip({label, color?, filled = false, shape: pill/rounded})`，h8 v3，`tag` 字体，底色为该色 12% 透明度；固定两种形状 |
| `AppKeyValueRow` | 9 种键值行 | `AppKeyValueRow({label, value, icon?, labelWidth?, emphasized = false})`，标签用 `secondary`，值用 `rowValue`，行距 4 |
| `AppMetric` / `AppMetricRow` | 成绩统计、畅行指标、校园卡余额 | `AppMetric({value, label, unit?, size: small/medium/large, color?})`；`AppMetricRow(children)` 负责 hairline 分隔 |
| `AppSectionHeader` | 考试竖条标题、畅行标题 | `AppSectionHeader({title, count?, trailing?})`，16 w700 + 计数胶囊。**不带竖条**，与 `PlainSectionHeader` 区分：前者用于 C 型内容分区，后者用于 B 型设置分组 |
| `AppUpdatedAt` | 4 种更新时间行 | `AppUpdatedAt({DateTime? at, bool cached = false, bool syncing = false})` |
| `AppFilterBar` | sjjx `FilterChip` 条、通知中心 pill | `AppFilterBar<T>({items, selected, onSelected})`，横向滚动 pill，选中色为 primary 14% 透明度；`AppDropdown` 和 `SegmentedButton` 保留给「多维筛选」与「二选一」 |
| `AppPageBody`（可选） | C 型手写的 loading / error / empty / auth 分支 | `AppPageBody({required AppPageState state, Future<void> Function()? onRefresh, required WidgetBuilder builder, ...})`。只做「状态 → 视图」和下拉刷新，**不接管 AppBar，不引入状态管理**。先在考试、成绩试点，API 稳定后再推广 |

## 6. 防回退：设计棘轮测试

新增 `test/structure/design_ratchet_test.dart`，沿用 `import_layering_test.dart` 的“精确清单 + 过期条目也报错”机制，只是把白名单从“边”换成“每个文件的计数”：

```dart
/// 模式 → 正则。只扫 lib/features/** 与 lib/shared/widgets/**。
const _patterns = {
  'fontSize': r'fontSize:\s*[\d.]',
  'showSnackBar': r'\.showSnackBar\(',
  'showDialog': r'\bshowDialog\s*[<(]',
  'showModalBottomSheet': r'\bshowModalBottomSheet\s*[<(]',
  'rawCard': r'(?<![A-Za-z_])Card\(',
  'circularRadius': r'BorderRadius\.circular\(\s*\d',
  'rawSpinner': r'\bCircularProgressIndicator\(',
};

/// 每个文件每个模式的上限（首次由脚本生成，之后只许调低）。
const _baseline = <String, Map<String, int>>{
  'features/settings/settings_page.dart': {'fontSize': 3, 'showSnackBar': 5, ...},
  ...
};

/// 合法实现处永久豁免。
const _exempt = {
  'shared/widgets/app_feedback.dart',
  'shared/widgets/glass_dialog_route.dart',
  'shared/widgets/app_loading_view.dart',
  'shared/widgets/login_shell.dart',
  ...
};
```

判定规则：

- 实际计数 > 基线 → 失败，提示改用对应共享件。
- 实际计数 < 基线 → **同样失败**，提示把基线调低。这与 `_allowedLegacyEdges` 的 stale 检查同理，防止基线虚高后被悄悄用回去。
- 不在基线里的新文件 → 上限为 0。
- 附带一个 `tools/` 下的小脚本（或测试里的 `--update` 模式）用来重新生成基线，迁移 PR 里跑一次，diff 只会出现数字变小。

这个测试**只拦新增**，所以可以从第一天起就作为普通 `flutter test` 阻断 CI，不需要先挂成 warning。新增测试文件会影响测试基线，按 AGENTS.md 维护约束 §5 同步更新 `AGENTS.md` 和 `docs/agents/testing.md`。

## 7. 迁移批次

原则：

- 共享件和棘轮测试先合入。
- 一个 PR 只迁一个 feature。
- 迁移只改表现层，service / auth / cache 代码不动（如确需改动，拆成单独 PR）。

| 批次 | 内容 | 验收重点 |
|---|---|---|
| **0 基建** | `AppTypography`、`AppSpacing.listGutter`、`AppFeedback`、`AppLoadingView`、`AppRefreshAction`、`PlainSwitchRow`、棘轮测试；`PlainList` 自身改用 `AppTypography` | 纯新增和替换，页面零视觉变化（`PlainSectionHeader` w500→w600 除外） |
| **1 B 型收尾** | personalization 四个 section、appearance、desktop_background、dorm_electricity_settings（三个选择器改用 `AppFeedback.sheet`）；删除 settings 内的 `_GroupCard / _SettingsRow / _SwitchRow / _SectionHeader / _Hairline`；settings 的 19 处 SnackBar 和 5 个对话框改用 `AppFeedback` | 设置入口进去的每一级页面，观感与设置首页一致 |
| **2 C 型试点** | exam（裸 `Card` 改为 `AppCard`；有数据时不再整页遮挡；补下拉刷新）、grades（补下拉刷新；统计行改用 `AppMetricRow`）；引入 `AppStatusChip`、`AppKeyValueRow`、`AppSectionHeader`，试点 `AppPageBody` | 两页结构一致；§5.2 组件 API 定稿 |
| **3 列表类** | notice + sjjx_notice（合并 `_NoticeCard` 为一个；统一用 `AppBanner` 和 `AppFilterBar`）、notification_center（页边距改 16，标题改回 AppBar 默认，横幅改用 `AppBanner`）、library 两页（补下拉刷新，登录提示改用 `AuthRequiredView`） | 三份横幅和两份通知卡片合并为一 |
| **4 C 型重页** | campus_card（精简刷新入口，余额改用 `AppMetric(size: large)`）、两个付款页（页边距 16；裸 `Card(elevation 4)` 改为 `AppCard`）、dorm_electricity（裸 `Card` 改为 `AppCard`，横幅改用 `AppBanner`，电池头保留）、second_classroom（搜索改用 `AppSearchField`，加载改用 `AppLoadingView`） | |
| **5 畅行嘉大** | 主页（横幅、状态标签、指标）；三个表单页转为 D 型；41 处 SnackBar 改用 `AppFeedback.toast` | 表单逻辑不动 |
| **6 定制可视化** | home（31 处 `copyWith(fontSize:)` 改为正确档位）、schedule（弹层改用 `AppFeedback.sheet`，字号收敛） | 不重排布局 |

**与进行中重构的协作**：你本地正在改的页面由你收口。批次 0 只新增文件，外加 `plain_list.dart` 的内部实现改动，不碰其他页面文件，可以先行合入。批次 1–6 等你的分支推送后，再按上表认领，避免同一文件同时被两边改。

## 8. 单页验收清单

每个迁移 PR 在描述中逐条勾选：

- [ ] 已标明页面分型，并套用该分型的背景、页头、页边距、容器
- [ ] 棘轮基线只减不增，本页 `fontSize` 字面量已清零，或只剩登记过的定制可视化
- [ ] 页面中没有直接调用 `showSnackBar` / `showDialog` / `showModalBottomSheet`
- [ ] 首次加载用 `AppLoadingView`；空 / 错 / 未登录用共享状态视图；已有数据时刷新不整页遮挡
- [ ] C 型：支持下拉刷新，顶栏刷新入口 ≤ 1 个，并使用 `AppRefreshAction`
- [ ] 亮 / 暗主题、玻璃开 / 关、文字缩放 1.2 下无溢出（有 golden 就跑 golden，没有就在 PR 附截图）
- [ ] `flutter analyze`、相关 widget test、`test/structure/` 全部通过
- [ ] service / auth / cache 代码零改动

## 9. 不做的事

- 不更换视觉语言，不扩大毛玻璃的使用范围（仍只用于 dock、弹层、顶栏）。
- 不引入 Provider / Bloc / Riverpod；`AppPageBody` 只接收状态值。
- 不做全仓一次性 codemod：字号替换跟随各页的迁移 PR 进行，避免产生无法评审的大 diff。
- 不迁移 `push_debug_page` 等调试页，也不迁移 `login_shell` 的登录弹窗。

## 10. 待决策

| # | 问题 | 建议 |
|---|---|---|
| 1 | 13 号和 15 号：新增 `AppTypography` 角色，还是并入 12 / 14 / 16？ | 新增角色（合计 77 处，用途稳定） |
| 2 | 列表行标题：B 型 16 w400 与 C 型 15 w600 并存，还是统一为一种？ | 并存，并写进规范 |
| 3 | C 型页边距：16，还是和 A / B 型一样改为 24？ | 16（数据页信息密度更高） |
| 4 | `PlainSectionHeader` 字重：w500 还是 w600？ | w600，与 settings 现有的 10 处一致 |
| 5 | 是否做 `AppPageBody`？ | 批次 2 试点后再定 |
| 6 | 校园卡的刷新入口保留哪一个：顶栏还是页内按钮？ | 保留顶栏（`AppRefreshAction`），页内按钮只在余额为空时作为重试出现 |
