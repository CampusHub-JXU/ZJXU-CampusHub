# 全页面视觉统一化方案（UI Unification Plan）

状态：方案稿，待评审。基线：`master` @ `3fb92b9`（含 `5ee9f8e feat(ui): simplify list pages and share tab wallpaper backdrop`）。
关系：本文是 `docs/design.md`（Design System Audit，P0–P2 已完成）的下一阶段，规则落地后回写 `docs/design-guidelines.md`。

## 1. 目标与结论

**目标**：所有页面看起来出自同一套系统，并且新页面/重构页面「照着搭就对」，不再逐页调像素。

**结论**：Token 层（圆角 / 间距 / 阴影 / Badge）和基础卡面（`AppCard` / `AppTileSurface`）已经收敛，剩下的不一致集中在**页面组装层**：

1. 页面没有「分型」，同类页面各自决定页边距、页头、刷新方式、加载态；
2. 行级组件（分组标题、开关行、信息行、横幅）仍在各 feature 私有复制；
3. 字号、反馈（SnackBar / Dialog）绕过主题直接写；
4. 没有防回退机制，重构完的页面会被后续改动重新打散。

因此下一步不是再换视觉语言，而是：**定页面分型 → 补齐共享件 → 加棘轮守卫 → 按分型分批迁移**。

## 2. 现状盘点

统计口径：`grep` 粗略计数（含注释与少量误报），只用来判断量级和优先级，不作为精确验收数字。

### 2.1 已经收敛、不要再动的部分

| 项 | 现状 |
|---|---|
| 圆角 | `AppRadius` 已收敛为单档内容面 16 + 独立 badge/chip/sheet/dock/floating 档 |
| 卡面 | `AppCard` / `AppTileSurface` / `appSurfaceColor` 统一平色 + 玻璃 tint 配方，`ShipCard` 已删 |
| 状态视图 | `AppEmptyView` / `AppErrorView` / `AuthRequiredView`（新增 `AcademicLoginRequiredView`）+ `AppStateViewTransition` |
| 页面转场 | `AppThemeBuilder.pageTransitionsTheme` 全局统一，禁止逐路由 `pageBuilder` |
| 分组列表 | `lib/shared/widgets/plain_list.dart`：`PlainSectionHeader` / `PlainListGroup` / `PlainListRow`，已用于 我的 / 设置 / 关于 |
| Tab 背景 | `AppWallpaperBackdrop`（`lib/core/theme/widgets/`），首页与我的共用 |
| 硬编码颜色 | features 内 `Color(0x…)` 仅 schedule 6、second_classroom 4，均为课程配色/品牌色，可接受 |

### 2.2 逐页对齐矩阵

「分型」见第 3 节。✅ 已对齐目标形态；◐ 部分对齐；✗ 仍是旧写法。

| 页面 | 分型 | 骨架/表面 | 状态视图 | 刷新方式 | 结论 |
|---|---|---|---|---|---|
| `home/home_page` | A Tab | 壁纸背景 + 无框 | — | — | ✅ |
| `my/my_page` | A Tab | 壁纸背景 + PlainList + 图标 | — | — | ✅ |
| `settings/settings_page` | B 分组列表 | PlainList（经 `_GroupCard/_SettingsRow/_SwitchRow` 本地别名） | — | — | ◐ 别名应上移 shared |
| `settings/about_page` | B 分组列表 | PlainList | — | — | ✅ |
| `settings/personalization_page` + `widgets/personalization_*_section` | B 分组列表 | `AppCard` + 私有 `_SectionHeader`(w600) + `_SwitchRow` + `_Hairline` 分隔线 | — | — | ✗ 与设置页同级却是两套样式 |
| `settings/appearance_page` + `widgets/theme_settings_sections` | B 分组列表 | `SwitchListTile` + `_PaletteCard` | — | — | ✗ |
| `settings/desktop_background_page` | B 分组列表 | `AppCard` + 私有 `_SectionHeader` | — | — | ✗ |
| `dorm_electricity/dorm_electricity_settings_page` | B 分组列表 | 自建 | Err + Auth | — | ✗ |
| `notification_center/notification_center_page` | C 列表 | 自建 pill 标签 + `_NoticeTile` + `_AuthStaleBanner` | Empty/Err/Auth | 下拉刷新 | ◐ 横幅与 notice 重复 |
| `notice/notice_list_page` | C 列表 | 自建 | Empty/Err/Auth | 下拉 + 顶栏按钮 | ◐ 横幅重复 |
| `sjjx_notice/sjjx_notice_list_page` | C 列表 | 自建 | Empty/Err/Auth | 下拉 + 顶栏按钮 | ◐ |
| `grades/grades_page` | C 数据 | `AppCard` | Empty/Err/学术登录 | 仅顶栏按钮（按钮内转圈） | ◐ 无下拉刷新 |
| `exam/exam_page` | C 数据 | 裸 `Card` ×2 | Empty/Err/学术登录 | 仅顶栏按钮 | ◐ 裸 Card |
| `schedule/schedule_page` | C 数据（特例） | 自绘课表网格 | Empty/Err/学术登录 | 仅顶栏按钮 | ◐ 只收字体与反馈 |
| `campus_card/campus_card_page` | C 数据 | `AppCard` + tile | Auth | 下拉 + 顶栏按钮 ×2 | ◐ |
| `campus_card/campus_card_payment_page` | C 数据 | `AppCard` | Err + Auth | 顶栏按钮 ×3 | ◐ |
| `campus_card/campus_card_fallback_payment_page` | C 数据 | 裸 `Card` | Err | 顶栏按钮 | ✗ |
| `dorm_electricity/dorm_electricity_page` | C 数据 | 裸 `Card` | Empty | 下拉 + 顶栏按钮 | ✗ |
| `physical_test/physical_test_page` | C 数据 | `AppCard` | Empty/Err/Auth | 下拉 + 顶栏按钮 | ✅ 可作 C 型样板 |
| `library/library_borrows_page` / `library_book_page` | C 数据 | `AppCard` | Empty/Err | 无 | ◐ |
| `second_classroom/second_classroom_page` | C 数据 | `AppCard` | 无共享状态视图 | 下拉 | ✗ 状态视图自建 |
| `changxing_jiada/changxing_jiada_page` | C 数据 | `AppCard` | Err/Auth | 下拉 + 顶栏按钮 | ◐ SnackBar 41 处 |
| `changxing_jiada/changxing_{leave,back_school,overtime}_form_page` | D 表单 | 裸 `Card` + `ListTile` | 无 | — | ✗ |
| `settings/push_debug_page` | 调试页 | 裸 `Card` | — | — | 不纳入 |
| `shuati/…`、各 WebView 页 | E WebView | `WebViewPage` | 共享 | — | ✅ 不动 |

### 2.3 散落写法（按 feature）

| feature | 行数 | `fontSize:` 字面量 | 直接 `SnackBar(` | 裸 `showDialog` / `showModalBottomSheet` | 自建 `CircularProgressIndicator` | 数字边距 `EdgeInsets.*(数字)` |
|---|---:|---:|---:|---:|---:|---:|
| settings | 4149 | 33 | 23 | 4 / 1 | 2 | 18 |
| home | 3826 | 38 | 3 | 0 / 0 | 0 | 0 |
| schedule | 4649 | 25 | 0 | 0 / 2 | 1 | 8 |
| dorm_electricity | 4194 | 19 | 2 | 0 / 3 | 5 | 3 |
| campus_card | 3168 | 12 | 9 | 0 / 0 | 5 | 3 |
| library | 1459 | 11 | 3 | 0 / 0 | 3 | 0 |
| grades | 1620 | 8 | 0 | 0 / 0 | 2 | 7 |
| exam | 1271 | 7 | 0 | 0 / 0 | 1 | 3 |
| notification_center | 719 | 6 | 0 | 0 / 0 | 2 | 3 |
| changxing_jiada | 4187 | 2 | **41** | 1 / 0 | 8 | 8 |
| second_classroom | 3169 | 1 | 7 | 0 / 2 | 5 | 4 |
| shared/widgets | 7761 | 21 | 7 | 3 / 3 | 8 | 6 |

补充观察：

- **features 内没有任何一处用 `showGlassDialog` / `showGlassModalBottomSheet`**，与 `design-guidelines.md` §2「弹层统一走 glass 路由」的规定不符。
- 字号字面量合计约 189 处，前五名是 **13（49）/ 12（40）/ 15（28）/ 14（23）/ 11（17）**。其中 **13 和 15 在 `_appleTextTheme` 里没有对应档位**（主题只有 11/12/14/16/20/22…），这是字号无法收敛到主题的根因。`PlainList` 自己也写死了 13/14/16。
- **页边距有三套**：`kPlainListGutter = 24`（我的/设置/关于/首页功能区）、`AppSpacing.pageMargin = 16` 和字面量 16（功能页主流，约 60 处）、字面量 20（约 10 处）。
- **刷新入口不一致**：成绩/考试/课表只有顶栏按钮；二课/通知中心只有下拉；其余两者都有；校园卡付款页顶栏最多 3 个刷新图标。
- **私有组件重复**：`_SectionHeader` 5 份（settings 各 section，字重 w600，与 `PlainSectionHeader` 的 w500 不一致）、`_SwitchRow` 4 份、`_AuthStaleBanner` 2 份（notice / notification_center）、`_InfoRow` / `_DetailRow` 各 2 份。

## 3. 页面分型（Page Archetypes）

每个页面必须归入一种分型，按分型套骨架，不再逐页决定布局参数。

| 分型 | 适用 | 背景 | 页头 | 页边距 | 内容容器 | 刷新 |
|---|---|---|---|---|---|---|
| **A Tab 页** | 首页、我的 | `AppWallpaperBackdrop` | 20 号粗体页内标题，无 AppBar | 24 | 无框 / `PlainListGroup` + 小号 `AppIconBadge` | 由各 tab 自己定 |
| **B 分组列表页** | 设置及其全部子页、关于、寝室设置、通知设置 | `surface` | `AppAppBar` | 24 | `PlainSectionHeader` + `PlainListGroup` + `PlainListRow`，**不加图标、组内不加分隔线** | 无 |
| **C 数据页** | 成绩、考试、课表、校园卡、电费、体测、图书馆、第二课堂、畅行嘉大、通知列表 | `surface` | `AppAppBar`（最多 1 个刷新动作） | 16 → 统一后见 §4.2 | 可选「摘要区」`AppCard` + 列表（`AppCard` 或 `PlainListGroup`） | **下拉刷新为主**，顶栏刷新按钮可选、最多 1 个 |
| **D 表单页** | 请假 / 返校 / 加班申请、登录 | `surface` | `AppAppBar` | 16 | 实色 MD3 输入框（禁止玻璃），分组用 `PlainSectionHeader` | 无 |
| **E WebView 页** | 刷题、受保护 H5 | — | `WebViewPage` 自带 | — | — | — |

课表网格、首页 hero、校园卡付款码属于**定制可视化**：只要求字体、反馈、状态视图走统一规则，内部布局保留。

## 4. 统一规则

### 4.1 字体：补齐两档，禁止新增字面量

- 在 `_appleTextTheme` 之外增加两档 app 语义字号，推荐对齐 Apple HIG 命名：`footnote`（13，w400）和 `subheadline`（15，w400）。实现方式二选一：
  1. `ThemeExtension<AppTypography>`，通过 `context.appText.footnote` 访问（推荐，能跟随主题和文字缩放）；
  2. 若不想新增 extension，就把 13 并入 `bodySmall`（12）、15 并入 `bodyMedium`（14）。视觉上会有变化，需要逐页确认。
- 其余字号一律映射到 `textTheme`：11→`labelSmall`、12→`bodySmall`/`labelMedium`、14→`bodyMedium`/`titleSmall`、16→`bodyLarge`/`titleMedium`、20→`titleLarge`。
- 颜色只改 `copyWith(color: cs.xxx)`，不再在字面量里重复写字重和行高。
- `PlainList` 自身先迁移，作为示范。

### 4.2 页边距：两档，按分型选

- A / B 型：`kPlainListGutter`（24），建议并入 `AppSpacing`，命名为 `AppSpacing.listGutter`。
- C / D 型：`AppSpacing.pageMargin`（16）。
- 字面量 20 的约 10 处逐个归入上面两档，**不新增第三档**。
- 待决策：C 型是否也改成 24，与 A/B 视觉对齐。建议保持 16，因为数据页信息密度更高；在评审时确认一次，之后写进规范。

### 4.3 加载 / 刷新

- 首次加载：新增 `AppLoadingView`（居中进度 + 可选文案，复用 `AppStateViewTransition` 入场动画），替换页面级裸 `CircularProgressIndicator`。按钮内和行内的小转圈不在替换范围。
- 刷新：C 型统一用 `RefreshIndicator`；顶栏刷新按钮最多 1 个，加载中禁用而不是替换成转圈（避免顶栏跳动）。
- 有缓存时刷新失败：保留旧数据，用 `AppInlineBanner` 提示（见 §5），不整页切成错误态。这与现有「校园卡刷新失败保留余额」的规则一致。

### 4.4 反馈

- Toast：新增 `AppFeedback.toast(context, msg, {action})`，底层用 `ScaffoldMessenger` / `rootScaffoldMessengerKey`，统一样式和时长。features 内不再直接 `SnackBar(`。
- 确认 / 弹层：一律走 `showGlassDialog` / `showGlassModalBottomSheet`，封装为 `AppFeedback.confirm(...)` / `AppFeedback.sheet(...)`。
- 复制类反馈继续用现有 `copy_text_feedback.dart`。

### 4.5 行文案（沿用 5ee9f8e 已定规则，推广到全部 B 型）

标题 + 右侧灰色值，不写成句子；副标题只用于例外态；强调值用 `cs.primary`，不用红绿。

## 5. 需要补的共享件

全部放在 `lib/shared/widgets/`（字体 extension 放 `lib/core/theme/`）。每一项都应配 widget test，并在亮/暗、1.0/1.3 文字缩放下各做一张 golden。

| 组件 | 替换对象 | API 草案 |
|---|---|---|
| `PlainSwitchRow` | settings 中 4 份 `_SwitchRow`、`SwitchListTile` | `PlainSwitchRow({title, subtitle?, value, onChanged, enabled = true})`，点整行即切换 |
| `PlainListRow` 补 `leading` 约定 | — | 已有；文档化「A 型带图标、B 型不带」 |
| `AppInlineBanner` | 2 份 `_AuthStaleBanner`、各页「缓存过期/刷新失败」提示 | `AppInlineBanner({icon, message, tone: info/warning/error, action?})` |
| `AppLoadingView` | 页面级 `CircularProgressIndicator`（22 个文件） | `AppLoadingView({message?})` |
| `AppFeedback` | 97 处 `SnackBar(`、裸 `showDialog` / `showModalBottomSheet` | `toast` / `confirm` / `sheet` 三个静态方法 |
| `AppTypography`（ThemeExtension） | 约 189 处 `fontSize:` | `footnote` / `subheadline` + 访问器 `context.appText` |
| `AppSpacing.listGutter` / `groupGap` | `kPlainListGutter` / `kPlainListGroupGap` | 保留旧常量作为别名，逐步替换 |
| （可选）`AppPageBody` | C 型页面手写的 loading/error/empty/auth 分支 | `AppPageBody<T>({state, onRefresh, builder})`，只负责「状态 → 视图」和下拉刷新，**不接管 AppBar、不引入状态管理框架**；先在 exam/grades 试点，API 稳定后再推广 |

## 6. 防回退：设计棘轮测试

新增 `test/structure/design_ratchet_test.dart`，机制参考 `import_layering_test.dart` 的 `_allowedFeatureEdges`：

- 扫描 `lib/features/**` 与 `lib/shared/widgets/**`，按文件统计下列模式出现次数：
  `fontSize:\s*\d`、`SnackBar\(`、`showDialog\(`、`showModalBottomSheet\(`、`[^a-zA-Z]Card\(`、`BorderRadius\.circular\(\d`、`Color\(0x`。
- 基线表 `_baseline = {'lib/features/settings/settings_page.dart': {'fontSize': 12, ...}}` 由首次运行生成。
- 规则：**计数只能减少或持平**；新文件默认 0；计数下降时提示同步更新基线，防止基线虚高。
- 白名单：`glass_dialog_route.dart`、`AppFeedback` 实现文件、课表配色文件等「合法实现处」永久豁免。
- 同时在 `tools/test_diagnostics.py` 中把该测试列为 warning 级（不阻断），全部迁移完成后再升为 error。

这一项**必须最先合入**：你正在重构的页面一旦迁完，就被守卫锁住，不会被后续提交重新打散。

## 7. 迁移批次

原则：共享件和守卫先合；每个 PR 只迁一个 feature；迁移只改表现层，不碰 service / auth / cache 逻辑。

| 批次 | 内容 | 说明 |
|---|---|---|
| **0 基建** | `AppTypography`、`AppSpacing.listGutter`、`PlainSwitchRow`、`AppInlineBanner`、`AppLoadingView`、`AppFeedback`、棘轮测试；`PlainList` 自身改用 typography | 纯新增和替换，不改页面布局 |
| **1 B 型收尾** | settings 全部子页（personalization 四个 section、appearance、desktop_background）、dorm_electricity_settings；删除 settings 内的 `_GroupCard/_SettingsRow/_SwitchRow/_SectionHeader/_Hairline` | 与已完成的设置页同级，最容易看出不一致，优先做 |
| **2 C 型试点** | exam、grades（裸 `Card` → `AppCard`，补下拉刷新，试点 `AppPageBody`） | 结构简单，用来验证 API |
| **3 C 型推广** | physical_test（样板复核）、library、notice、sjjx_notice、notification_center（横幅合并） | |
| **4 C 型重页** | campus_card（3 个页面，精简顶栏刷新）、dorm_electricity、second_classroom（接入共享状态视图） | |
| **5 SnackBar 大户** | changxing_jiada（41 处 SnackBar，3 个表单页转 D 型） | 表单页逻辑多，单独一批 |
| **6 定制可视化** | home、schedule：只收字体、反馈、状态视图 | 不重排布局 |

与进行中重构的协作：你正在改的页面由你收口，我这边只做批次 0（仅新增文件和共享件）。等你的分支合入后，再按页面分配批次 1–6，避免在同一文件上冲突。

## 8. 单页验收清单

每个迁移 PR 在描述中逐条勾选：

- [ ] 页面属于哪个分型，已套用该分型的背景、页头、页边距、容器
- [ ] 无新增 `fontSize:` 字面量，棘轮基线已下调
- [ ] 无直接 `SnackBar(` / `showDialog(` / `showModalBottomSheet(`
- [ ] 首次加载用 `AppLoadingView`，空 / 错 / 未登录用共享状态视图
- [ ] C 型：支持下拉刷新，顶栏刷新按钮 ≤ 1
- [ ] 亮 / 暗模式、玻璃开 / 关、文字缩放 1.3 下截图无溢出（优先用 golden，没有 golden 的在 PR 附截图）
- [ ] `flutter analyze`、相关 widget test、`test/structure/` 全部通过
- [ ] service / auth / cache 代码零改动（如有，拆到单独 PR）

## 9. 不做的事

- 不更换视觉语言，不扩大毛玻璃使用范围（仍然只用于 dock / 弹层 / 顶栏）。
- 不引入 Provider / Bloc / Riverpod；`AppPageBody` 只接收状态值。
- 不做全仓一次性 codemod：字号替换跟随各页迁移 PR，避免产生无法评审的大 diff。
- 不迁移 `push_debug_page` 等调试页。

## 10. 待决策

1. 13 / 15 号字：新增 `AppTypography` 两档（推荐），还是并入主题现有 12 / 14？
2. C 型页边距：保持 16（推荐），还是与 A/B 型统一为 24？
3. `AppPageBody` 是否要做：先试点再决定，还是直接只用 `AppLoadingView` + 现有状态视图手写分支？
