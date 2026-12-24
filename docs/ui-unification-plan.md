# 全页面视觉统一化方案（UI Unification Plan）

- 状态：方案 v3，7 项决策已全部确定；批次 0（基建）已落地，批次 1–6 待开工
- 基线：`master` @ `562112b`，包含 `f1dcce2 refactor(ui): unify data pages and personalization on shared readout widgets`
- 相关文档：
  - `docs/design-guidelines.md` §4.5–4.7：已定的加载、控件、单值详情页规则。本文**引用而不复述**。
  - `docs/page-redesign-async-plan.md`：电费 / 校园卡 / 成绩 / 调课 / 个性化的逐页落地记录。
  - `docs/archive/design.md`：Design System Audit，P0–P2 已完成。
- 本文负责三件事：
  1. 定下全 App 的**风格定位**；
  2. 把 f1dcce2 在五个页面上验证过的做法**推广到其余页面**；
  3. 加**防回退机制**。

## 0. 风格定位：往哪收敛

### 0.1 现在是什么风格

三层各自接近不同的风格：

| 层 | 现在的样子 | 接近的风格 | 代码证据 |
|---|---|---|---|
| **外壳层**（导航、列表骨架、弹层） | 亚克力悬浮 dock 和顶栏、squircle 圆角、无分隔线的分组卡片、浅色模式零投影 | **Apple HIG / iOS** | `GlassNavBar`、`AppShape`、`plain_list.dart`、`app_surface_style.dart` |
| **内容层**（数据怎么排） | 无框大数字直接落在页面底色上、单位写在数字后且缩小变灰、等宽数字、左对齐、少套卡、单列行、状态色只取主题、文案是客观短句 | **瑞士国际主义排版（Swiss / International Typographic Style）** | `detail_readout.dart`（76 号 w700 数字 + 22 号单位，基线对齐，左对齐，不套卡）、`grades_page.dart` 概览（48 号 GPA 直接放在页面上）、`grades_course_row.dart`（左标题 + 元信息，右边 24 号成绩） |
| **氛围层** | 壁纸 + shader 渐隐遮罩，只出现在首页和我的 | 个性化装饰 | `AppWallpaperBackdrop` |

**是的，内容层已经是瑞士式排版，而且 f1dcce2 让它更彻底了。**这一轮删掉了电费的点阵矩阵条、DIN 字体、校园卡的余额卡框和「¥」前缀，换成：
- 无框读数；
- 一条 6dp 实心电平条；
- 只取主题的状态色。

这些都是瑞士风格的核心主张：
- 靠字号和字重的对比建立层级，不靠框、色块、装饰；
- 数字就是主角；
- 网格和左对齐；
- 颜色只作功能性强调。

但整个 App 不是纯瑞士风格：外壳是 iOS 的亚克力材质，Tab 页有壁纸氛围。这是有意为之，而且三层互不冲突，**关键是把各层的边界写下来**。

### 0.2 收敛目标

> **Apple 的外壳 + 瑞士式的内容。装饰只留在外壳和 Tab 页，不进入内容。**
> 一句话：外壳像 iOS，内容像一张排好版的数据海报。

**已定（2026-09-30）**：`docs/design-guidelines.md` §1 已改写为下面的三层表述，并新增 §1.1「内容层排版规则（瑞士式）」，明确 **MD3 是工程底座（控件、语义色角色），不是视觉语言**。

**① 外壳层：Apple HIG（维持现状）**

- 亚克力材质只用于 dock、顶栏、弹层；squircle 圆角；分组卡片列表；浅色模式零投影。

**② 内容层：瑞士式排版（全 App 推行）**

1. **左对齐。**例外只有空状态、错误视图和付款码。
2. **层级靠字号和字重。**不靠边框、色块、竖条、图标。卡片不嵌套卡片；能不套卡就不套（设计规范 §4.6「数字即主角，卡片少套」）。
3. **数字三档。**同一页最多出现一个最大档：

   | 档 | 字号 | 用于 | 现有实现 |
   |---|---|---|---|
   | 读数 | 76 w700，字距 -2.5 | 单值详情页的主数值 | `DetailReadout` |
   | 概览 | 48 w600，字距 -1 | 多指标页的主指标 | 成绩 GPA |
   | 行值 | 24 w700 | 列表行右侧的关键值 | 成绩行 |

   三档都用等宽数字；单位写在数字后，缩小变灰，基线对齐；无数据写 `--`（`outlineVariant`）。
4. **标签在数字上方。**13 w600 `onSurfaceVariant`（`DetailReadout` 的标签行）。说明「这是什么数」，不另加图标。
5. **网格。**4pt 基准；页边距只有两档（§4.2）；并列的动作或信息用等宽列（`DetailActionGrid` 三等分）。
6. **颜色克制。**中性灰阶加主题 `primary`。状态只用 ColorScheme 角色：正常 `secondaryContainer`，提醒 `tertiaryContainer`，异常 `error` / `errorContainer`。**不写死颜色值**（设计规范 §4.6）。
7. **文案客观。**值不写成句子；副标题写状态或去向，不写空话。

**③ 氛围与动效：只在外壳和 Tab 页**

- 壁纸和 shader 属于 A 型 Tab 页（首页、我的），不进入 B / C 型页面。
- 内容层的动效只有两种：一次性的入场或过渡（电平条 600ms，状态视图 240ms），和刷新中的小转圈。**不使用循环装饰动效**，这一条 f1dcce2 已在电费页落实。
- 所有动效都必须尊重 `MediaQuery.disableAnimationsOf`。`DetailLevelBar` 和 `AppStateViewTransition` 已经做到；新组件照此执行。

### 0.3 字体：瑞士风格靠字体，但声明的字体并没有生效

- （打包前的状态）`AppThemeBuilder` 设置了 `fontFamily: 'Inter'`，但 **`pubspec.yaml` 没有声明任何字体，仓库里也没有字体文件**。在 Android 上实际显示的是系统字体：拉丁字母和数字用 Roboto，中文用各厂商字体（MiSans、HarmonyOS Sans、Noto Sans CJK 等）。所以 76 号读数的观感会随手机品牌变化，而这恰恰是新设计里最重的元素。
- 建议：**只打包一款拉丁字母 + 数字字体，中文继续跟随系统**（打包中文字体要 8–16MB，不划算）。
  - 首选 **Inter**（SIL OFL）：它已经是主题里声明的字体，打包后按设计意图生效。它的 `tnum` 等宽数字表现很好。只保留拉丁和数字子集，约 100–300KB。
  - 如果不打包，就删掉 `fontFamily: 'Inter'`，避免「代码写的」和「实际显示的」不一致。
- **已定（2026-09-30）**：打包 Inter 4.1 拉丁 + 数字子集，400 / 500 / 600 / 700 四个字重，合计约 336KB（`assets/fonts/inter/`，附 OFL 许可和重新生成说明）。中文继续跟随系统字体。

## 1. 结论

f1dcce2 已经把电费、校园卡、成绩、调课提醒、个性化五个页面收敛到了新语言，并沉淀出三组共享件：
- `DetailReadout` / `DetailLevelBar` / `DetailActionGrid`
- `RefreshStatusLine` / `SkeletonBox`
- `PlainSwitchRow` / `PlainSliderRow` / `PlainTag`

设计规范 §4.5–4.7 也已写明加载、控件选型、单值详情页的规则。

**剩下的工作是推广和守住：**

1. 其余约 15 个页面仍是旧写法，逐页清单见 §2.2。
2. 字号仍有 173 处写死，其中首页 38 处、课表 22 处、设置 13 处。13 号和 15 号仍没有主题档位。
3. SnackBar 仍有 87 处直接调用，还有 5 份私有包装。毛玻璃弹层路由在页面里只有 2 处调用。
4. 没有防回退机制。设计规范 §4.6 禁止写死颜色值，但第二课堂仍有 4 处 `Color(0xFF168A52/E08A00)`，也没有任何测试能拦住新增。

## 2. 现状盘点

统计口径：`lib/features/**` + `lib/shared/**` 的 grep，基线 `562112b`。数字只用来判断量级。

### 2.1 已收敛（不要再动）

| 项 | 现状 |
|---|---|
| Token | `AppRadius`（内容面 16 单档）、`AppSpacing`、`AppElevation`、`AppBadgeSize` |
| 卡面 | `AppCard` / `AppTileSurface` / `appSurfaceColor` |
| 分组列表 | `PlainSectionHeader` / `PlainListGroup` / `PlainListRow`（+ `titleBadge`）/ `PlainSwitchRow` / `PlainSliderRow` / `PlainTag` |
| 单值详情 | `DetailReadout` / `DetailLevelBar` / `DetailActionGrid`（设计规范 §4.7） |
| 加载与刷新 | `RefreshStatusLine`、`SkeletonBox`（设计规范 §4.5） |
| 状态视图 | `AppEmptyView` / `AppErrorView` / `AuthRequiredView` / `AcademicLoginRequiredView` + `AppStateViewTransition` |
| 材质 | 亚克力始终开启（无用户开关），`GlassStyleController` 作为唯一参数来源 |
| SnackBar 外观 | 全局 `snackBarTheme` |
| 转场 | 全局 `pageTransitionsTheme`；Shell 分支切换由 `AppShellBranchContainer` 负责 |

### 2.2 逐页对齐矩阵

✅ 已是目标形态 / ◐ 部分对齐 / ✗ 旧写法。「分型」见 §3。

| 页面 | 分型 | 现状 | 结论 |
|---|---|---|---|
| home、my | A | 壁纸 + 无框 / 磁贴 | ✅（首页 38 处字号待收，见批次 6） |
| settings | B | PlainList，但仍有本地别名 `_GroupCard/_SettingsRow/_SwitchRow`，5 处 SnackBar，4 个裸 `showDialog` | ◐ 别名改用 `PlainSwitchRow` 等共享件 |
| about、personalization（含 background / effects / home 三个 section） | B | PlainList | ✅ |
| **desktop_background** | B | `AppCard` + 私有 `_SectionHeader/_GroupCard/_Hairline`，7 处 SnackBar | ✗ 个性化子页中唯一没迁的 |
| **appearance** / `theme_settings_sections` | B | 设置 → 外观，仍在使用（主题模式、主题色、纯黑模式、文字缩放）；`SwitchListTile` ×3 + `_PaletteCard` + 私有 `_SectionTitle` | ✗ 迁移到 PlainList（不删除） |
| **dorm_electricity_settings** | B | 自建，3 个裸 `showModalBottomSheet`，7 处字号，裸转圈 | ✗ |
| dorm_electricity | C1 单值 | `DetailReadout` + `DetailLevelBar` + `DetailActionGrid` + `RefreshStatusLine` + `SkeletonBox` | ✅ **单值详情页样板** |
| campus_card | C1 单值 | `DetailReadout` + `DetailActionGrid` + `RefreshStatusLine` | ✅ **单值详情页样板** |
| grades | C2 列表 | 48 号概览 + `ChoiceChip` 学期 + 分布条 + 单列行 + `RefreshStatusLine` + `SkeletonBox` | ✅ **列表数据页样板**（行容器是自写 `Container`，见 §4.4） |
| **exam** | C2 列表 | 裸 `Card`（圆角 12 + 描边）、竖条标题、有数据也整页转圈、无下拉刷新 | ✗ 最该按成绩页重做 |
| **physical_test** | C2 列表 | `AppCard` + 年份标题 + 行，裸转圈 | ◐ |
| **library_borrows / library_book** | C2 列表 | `AppCard`、`SegmentedButton`（符合设计规范 §4.6）、自建登录提示、无刷新 | ◐ |
| **second_classroom** | C2 列表 | `AppCard` 活动卡、裸 `TextField` 搜索、5 个 `AppDropdown` 筛选、**4 处写死颜色值**、6 处 SnackBar | ✗ |
| **changxing_jiada** 主页 | C2 列表 | `AppCard` 个人卡 + 指标 + 申请卡，自建横幅和状态标签 | ◐ |
| **changxing 三个表单页** | D | 裸 `Card` + `ListTile`，SnackBar 41 处 | ✗ |
| notification_center | C2 列表 | 无框列表行 + 自建 pill 标签 + `_AuthStaleBanner`，页边距 20 | ◐ |
| **sjjx_notice_list** | C2 列表 | 自建 `_NoticeCard`（r12 实底标签）+ `FilterChip` 条 | ✗ |
| notice_detail（新） | 阅读页 | 原生重排（设计规范「教务处公告原生阅读」） | ✅ |
| schedule | 定制 | 自绘网格；调课 sheet 已在 f1dcce2 重做 | ◐ 只收字号（22 处） |
| campus_card_payment / fallback_payment | 定制 | 付款码。兜底页是裸 `Card(elevation 4)`、页边距 24 | ◐ |
| shuati、受保护 WebView | E | `WebViewPage` | ✅ |

### 2.3 仍然散落的写法

| feature | `fontSize:` | `showSnackBar` | 裸 `showDialog` / `showModalBottomSheet` | 页面级裸转圈 | 写死颜色值 |
|---|---:|---:|---:|---:|---:|
| home | 38 | 3 | 0 / 0 | 0 | 0 |
| schedule | 22 | 0 | 0 / 1 | 1 | 0 |
| settings | 13 | 22 | 4 / 1 | 2 | 0 |
| library | 11 | 3 | 0 / 0 | 3 | 0 |
| dorm_electricity（主要在设置页） | 10 | 4 | 0 / 3 | 3 | 0 |
| grades | 9 | 0 | 0 / 0 | 0 | 0 |
| my | 8 | 3 | 1 / 0 | 0 | 0 |
| campus_card（主要在兜底付款页） | 7 | 9 | 0 / 0 | 4 | 0 |
| exam | 7 | 0 | 0 / 0 | 1 | 0 |
| notification_center / sjjx_notice | 6 / 5 | 0 / 0 | 0 / 0 | 5 / 2 | 0 |
| second_classroom | 1 | 7 | 0 / 2 | 5 | **4** |
| changxing_jiada | 2 | **41** | 1 / 0 | 8 | 0 |
| shared/widgets | 30 | 7 | 3 / 3 | 9 | 1 |

f1dcce2 新增的共享件自己也写死了字号（`DetailReadout` 13 / 76 / 22，`DetailActionGrid` 15 / 12，成绩页 48 / 24），这是 §4.1 要解决的「字号没有主题档位」问题的直接体现。

### 2.4 反馈与弹层

- **SnackBar**：87 处调用，另有 5 份私有包装：changxing 表单 ×3 的 `_showSnackBar`、settings 的 `_showSnack`、desktop_background 的 `_showSnackBar`，以及 second_classroom 带 action 的 `_showSnackBar`。已有的共享 helper 是 `copyTextWithFeedback` 和 `NetworkErrorToast.show`（按类型 5 秒去重）。
- **弹层**：`showGlassDialog` / `showGlassModalBottomSheet` 在页面里只有 2 处调用（`update_dialog` 和 schedule 一处）。其余确认框、选择框、底部弹层都是 Material 原生路由。`login_shell` 的登录弹窗是有意定制的，不纳入。

## 3. 页面分型

| 分型 | 适用 | 页头 | 页边距 | 骨架 | 样板 |
|---|---|---|---|---|---|
| **A Tab 页** | 首页、我的 | 页内大标题 | 24 | 壁纸 + 无框 / 磁贴 | home、my |
| **B 分组列表页** | 设置及全部子页、关于、寝室设置 | `GlassTopBar` | 24 | `PlainSectionHeader` + `PlainListGroup` + `Plain*Row`，**不加图标，组内不画分隔线** | settings、personalization |
| **C1 单值详情页** | 校园卡、寝室电费（以后：网费、图书馆欠款等） | `GlassTopBar`，右侧只留 ⋮ | 16 | `DetailReadout` → `DetailLevelBar`（有上限才加）→ `RefreshStatusLine` → `DetailActionGrid` → 页脚说明（设计规范 §4.7） | dorm_electricity、campus_card |
| **C2 列表数据页** | 成绩、考试、体测、图书馆、第二课堂、畅行嘉大、通知中心、sjjx 通知 | `GlassTopBar`，最多一个直达图标 + ⋮ | 16 | 可选概览（48 号数字，不套卡）→ 筛选（`ChoiceChip` / `SegmentedButton`）→ `RefreshStatusLine` → 单列行列表；首次加载用 `SkeletonBox`；支持下拉刷新 | grades |
| **D 表单页** | 请假 / 返校 / 加班申请 | `GlassTopBar` | 16 | 实色 MD3 输入框，分组用 `PlainSectionHeader` | — |
| **E WebView / 阅读页** | 刷题、受保护 H5、公告详情 | 自带 | — | — | notice_detail |

**保留定制布局的页面**（只要求字号、颜色、反馈、状态视图走统一规则）：课表网格、首页 hero、两个付款码页、第二课堂活动卡（封面图 + 报名进度）、畅行个人卡。

## 4. 统一规则（设计规范 §4.5–4.7 之外还需要补的）

### 4.1 字体：新增 `AppTypography` 扩展

项目里还没有 `ThemeExtension`。文字缩放由 `AppTextScaleScope` 在 `MediaQuery.textScaler` 层全局生效（0.7–1.2），扩展只需给出普通 `fontSize` 就会自动跟随缩放。

13 号和 15 号是稳定的两类用途：
- 13 号：`DetailReadout` 标签、`PlainSectionHeader`、次要文字；
- 15 号：`DetailActionGrid` 标题、成绩行标题、各类行标题。

所以应作为独立档位，而不是并进 12 / 14 / 16。

| 角色 | 规格 | 来源 / 取代 |
|---|---|---|
| `label` | 13 w600 `onSurfaceVariant` | `DetailReadout` 标签行、`PlainSectionHeader`（现为 w500，已定统一为 w600） |
| `rowTitle` | 15 w600（成绩行现为 w500，已定统一为 w600） | `DetailActionGrid` 标题、成绩行、各页行标题 |
| `secondary` | 13 w400 `onSurfaceVariant`，行高 1.3 | 次要文字、横幅文字 |
| `meta` | 12 `onSurfaceVariant` | 成绩行元信息、`DetailActionGrid` 副标题、`RefreshStatusLine`（= 主题 `bodySmall`） |
| `tag` | 11 w600 | 状态标签；9–10.5 号一并收到这一档 |
| `readout` / `overview` / `rowValue` | 76 w700 -2.5 / 48 w600 -1 / 24 w700，均为等宽数字 | §0.2 数字三档 |
| `unit` | 22 w600 `onSurfaceVariant` | `DetailReadout` 单位 |

补充规则：

- `PlainListRow` 标题是 16 w400，这是 B 型的「设置风格」，保留，与 C 型的 15 w600 并存，写进规范。
- 离群值收敛：12.5→12，13.5→13，17→16，bold / w800 / w900→w700。
- 首页有 31 处 `textTheme.X.copyWith(fontSize:)` 覆盖了主题字号，基础档位和最终字号对不上，应改为直接选对档位。

### 4.2 页边距：只保留两档

- A / B 型：`kPlainListGutter`（24），建议并入 `AppSpacing.listGutter`，旧名保留为别名。
- C / D 型：`AppSpacing.pageMargin`（16）。
- 待修正：通知中心的 20、兜底付款页的 24 改为 16。

### 4.3 刷新入口（在设计规范 §4.5 基础上补一条）

- C2 列表页必须支持下拉刷新。现在考试、图书馆两页不支持。
- 如果 AppBar 放了刷新图标，就不要在 `RefreshStatusLine` 行尾再放一个。二选一，避免同屏出现两个刷新图标。

### 4.4 行容器：收敛为一个共享件

目前「列表里一行一张圆角底」有 4 种写法：
- 成绩行：自写 `Container(surfaceContainerLow, r16)`；
- 考试：裸 `Card(r12 + 描边)`；
- 体测（**#55/#60 已重排**：最新学年主读数 + 历年轻量选择器 + 单列明细，不再套 `AppCard`，见 `docs/physical-test-layout.md`）、借阅：`AppCard`；
- 通知：自建 `Material`。

抽出 `AppListTile`（**批次 2 已落地**，`lib/shared/widgets/app_list_tile.dart`），取代以上四种写法：
- **容器**：平色 `surfaceContainerLow` + squircle 圆角（成绩行原有的底色）。**不用** `AppTileSurface`：它现在是真实背景模糊，列表里每行都模糊会超出每屏模糊预算（设计规范 §2）；
- **左侧**：标题（`rowTitle`）+ 元信息（`meta`，用「 · 」连接）；
- **右侧**：`rowValue` 或 `PlainTag`，可点时显示 chevron。

成绩行作为第一个迁移对象。

### 4.5 筛选区：一行 chip + 一个「筛选」面板

规则（补充设计规范 §4.6「短选项集用分段 / chip，不用下拉」）：

- **最常用的那一个维度**用一行横向 `ChoiceChip` 平铺，做法与成绩页学期 chip 相同：选中用 `secondaryContainer`、不显示对勾、`AppRadius.chipBorder` 圆角矩形 + 未选中 `surfaceContainerHighest` 填充（不再用 stadium 胶囊 + 细描边，与 `SegmentedButton` 同族）。
- **排序**不算筛选，放在列表上方那一行的右侧，用一个轻量的「文字 + ▾」按钮，点开是菜单。
- **其余维度**收进一个「筛选」按钮，点开用 `AppFeedback.sheet`（亚克力底部弹层）。弹层里每个维度一个 `PlainSectionHeader`，下面是可换行的 chip（`Wrap`）。选项多（例如学院）时也用换行 chip，不用下拉。弹层底部放「重置」和「完成」。
- 有生效中的筛选时，按钮文字写成「筛选 · 2」并改用主色，让用户知道列表被过滤了。
- **不要**把多个 `AppDropdown` 横向排成一行、靠横向滚动才能看全：后面几个会被挡在屏幕外，用户根本不知道它们存在。

第二课堂按这个规则重排后：

```
[ 搜索活动名称、地点或组织            ]   ← AppSearchField
( 全部 )( 正在招募 )( 活动预热 )( 正在进行 )( 已结束 )   ← 状态 chip，横滑
共 36 个活动          即将开始 ▾    筛选 · 2   ← 计数 / 排序 / 筛选
─ 活动卡片列表 ─
```

「筛选」弹层内容：组织类型（全部 / 学生部门 / 学生社团）、活动分类、所属学院，以及原状态里的「全部活动（含未开放）」，放在最下方作为一个开关。

其他页面照同样的规则处理：sjjx 通知的分类 `FilterChip` 条已经是「一行 chip」的形态，只需统一样式；通知中心的自建 pill 标签改用同一种 chip。

### 4.6 反馈与弹层

- 页面里不再直接调 `showSnackBar` / `showDialog` / `showModalBottomSheet`，统一走 `AppFeedback`（§5）。
- 确认框、选择框、底部弹层底层都走 `showGlassDialog` / `showGlassModalBottomSheet`，使外壳层统一为亚克力材质。
- 保持现状、不纳入：`login_shell` 的登录弹窗，以及 WebView 的顶部进度条。

## 5. 共享件：已有与待补

| 组件 | 状态 | 说明 |
|---|---|---|
| `PlainSwitchRow` / `PlainSliderRow` / `PlainTag` | ✅ 已有 | settings 本地的 `_SwitchRow` 改用 `PlainSwitchRow` |
| `DetailReadout` / `DetailLevelBar` / `DetailActionGrid` | ✅ 已有 | C1 页面专用 |
| `RefreshStatusLine` / `SkeletonBox` | ✅ 已有 | 替代上一版方案里的 `AppLoadingView` / `AppRefreshAction` |
| `AppTypography`（ThemeExtension） | ✅ 批次 0 | `lib/core/theme/app_typography.dart`，亮 / 暗主题都已注册，`context.appText.label` 访问；未注册时按当前 ColorScheme 现算。`plain_list.dart` / `DetailReadout` / `DetailActionGrid` / `RefreshStatusLine` 已改用它，写死字号清零 |
| `AppFeedback` | ✅ 批次 0 | `lib/shared/widgets/app_feedback.dart`：`toast(context, msg, {actionLabel, onAction, duration, dedupeKey})`（默认先收起上一条）、`toastOn(messenger, …)`（await 前捕获 messenger 的写法）、`dismiss`、`confirm({destructive})` → `Future<bool>`、`sheet<T>`（直接返回路由 future，兼容寝室设置页依赖关闭时机的写法）。`shared/` 不能引用 `app/`，所以不接 `rootScaffoldMessengerKey`。网络异常继续用 `NetworkErrorToast`，复制继续用 `copyTextWithFeedback`；`pick<T>` 等批次 1 迁移选择框时再按需加 |
| `AppListTile` | ✅ 批次 2 | §4.4；成绩行、考试已迁移 |
| `AppBanner` | ✅ 批次 3 | `AppBanner(message, icon, tone: neutral / error, actionLabel, onAction)`，chip 圆角 squircle + `secondary` 字体，色调只映射 ColorScheme container；通知中心 `_AuthStaleBanner`、畅行嘉大错误横幅与生源地选择框错误提示已迁移，兜底页暂停提示随批次 6 迁移 |
| `AppFilterChips<T>` | ✅ 批次 3 | 一行横向单选 `ChoiceChip`（选中 `secondaryContainer`、无勾号、pill 形状），`AppFilterOption(value, label)`；成绩学期、通知中心分栏、实践教学通知分类已迁移；批次 4 加 `wrap: true`（「筛选」弹层里换行排列），第二课堂状态行与筛选弹层已迁移 |
| `AppStatusTag` | ✅ 批次 2 | `AppStatusTag(label, tone: neutral / positive / attention / danger)`，pill 形状 + `tag` 字体，色调只映射 ColorScheme container；考试倒计时与「重修」已迁移，其余页面随批次 3–5 迁移 |
| `AppPageBody` | ✗ 不做（决策 #6） | 新页面照成绩页的写法复制。**骨架屏照常使用**：无缓存、数据还没回来时显示 `SkeletonBox`（设计规范 §4.5） |

## 6. 防回退：设计棘轮测试

**已落地（批次 0）**，沿用 `import_layering_test.dart` 的「精确清单 + 过期条目也报错」机制，清单记录的是每个文件的计数：

- 扫描逻辑：`tools/architecture/check_design_ratchet.dart`（与 `check_import_boundaries.dart` 同目录同写法），只扫 `lib/features/**` 与 `lib/shared/widgets/**`，先去掉行注释再计数。
- 统计的 6 类写法：`fontSize`（写死字号）、`hexColor`（`Color(0x…)`）、`showSnackBar`、`showDialog`、`showModalBottomSheet`、`rawCard`（裸 `Card(`）。原计划里的「通栏刷新按钮」跨行匹配不可靠，没有纳入，改靠设计规范 §4.5 与评审把关。
- 基线：`test/helpers/design_ratchet_baseline.dart`，由 `dart run tools/architecture/check_design_ratchet.dart --write` 生成，不要手改。批次 0 落地时共 57 个文件：写死字号 151、写死颜色 5、直接 `showSnackBar` 36、`showDialog` 6、`showModalBottomSheet` 7、裸 `Card` 11。（直接 `showSnackBar` 是 36 而不是之前说的 87：87 把 `_showSnackBar(...)` 这类私有包装的调用也算进去了。）
- 豁免：`app_feedback.dart`、`glass_dialog_route.dart`（统一入口本身必然包含底层调用）。
- 测试：`test/structure/design_ratchet_test.dart`，外加一条自检用例证明能识别新写法、忽略注释和豁免文件。

判定规则：

- 计数大于基线：失败，提示改用对应的共享件。
- 计数小于基线：**同样失败**，提示把基线调低。这与 `_allowedLegacyEdges` 的 stale 检查同理，防止基线虚高。
- 不在基线里的新文件：上限为 0。

这个测试只拦新增，所以可以从第一天起就作为普通测试阻断 CI。新增测试会影响测试基线，需按 `AGENTS.md` 维护约束 §5 同步更新 `AGENTS.md` 和 `docs/agents/testing.md`。

## 7. 迁移批次

原则：
- 共享件和棘轮测试先合入；
- 一个 PR 只迁一个 feature；
- 只改表现层，service / auth / cache 以及 ticket / generation / owner / epoch 守卫一律不动（与 `page-redesign-async-plan.md` §6 相同）。

| 批次 | 内容 | 样板 |
|---|---|---|
| **0 基建** ✅ | `AppTypography`，并让 `DetailReadout` / `DetailActionGrid` / `RefreshStatusLine` / `plain_list.dart` 改用它（`PlainSectionHeader` 按决策 #3 改为 w600，`PlainTag` 按 `tag` 角色改为 w600）；`AppSpacing.listGutter` / `listGroupGap`（`kPlainListGutter` 保留为别名）；`AppFeedback`；棘轮测试；Inter 字体打包 | — |
| **1 B 型收尾** ✅ | desktop_background、dorm_electricity_settings（三个滚轮选择器改用 `AppFeedback.sheet`，寝室 / 提醒两组 PlainList）、appearance（主题模式改为 `SegmentedButton`，开关与缩放改用 `PlainSwitchRow` / `PlainSliderRow`）；settings 删除本地别名 `_GroupCard/_SettingsRow/_SwitchRow`，确认框改用 `AppFeedback.confirm`，选日历对话框改用 `showGlassDialog`，提示改用 `AppFeedback.toast`；关于页、个性化背景分区、取色弹层同步迁移。`PlainSwitchRow` 新增 `enabled` | personalization |
| **2 C2 列表页（一）** ✅ | 新增 `AppListTile` / `AppStatusTag`；成绩行改用 `AppListTile`（行标题按决策 #4 改为 w600），概览与分布条改用 `AppTypography`；考试按成绩页重做（无缓存骨架、`RefreshStatusLine`、下拉刷新、`PlainSectionHeader`「标题 · 数量」、裸 `Card` 改为 `AppListTile`、倒计时与重修改为 `AppStatusTag`）；体测改为每学年一组 `PlainListGroup` 键值行 + 骨架加载（**#55/#60 已重排为「最新学年主读数 + 历年轻量选择器 + 单列明细」，每学年一组键值行的旧样板作废，见 `docs/physical-test-layout.md`**）。未做 `AppPageBody`（决策 #6） | grades |
| **3 C2 列表页（二）** ✅ | 新增 `AppBanner` / `AppFilterChips`；notification_center（页边距 16，分栏改用 `AppFilterChips`，行文字改用 `AppTypography`，分类标签改用 `AppStatusTag`，认证失效横幅改用 `AppBanner`）、sjjx_notice（分类改用 `AppFilterChips`，行改用 `AppListTile`，骨架加载）、成绩学期 chip 改用 `AppFilterChips`、library 两页（借阅页补下拉刷新与骨架，未登录改用 `AuthRequiredView`，到期提示改用 `AppStatusTag`；图书详情骨架加载） | grades |
| **4 第二课堂** ✅ | 去掉 4 处写死颜色值（招募中 → `AppStatusTag` positive / `secondaryContainer`，已招满 → attention / `tertiaryContainer`，满员进度条 → `tertiary`）；搜索改用 `AppSearchField`（新增可选 `onSubmitted`，仍是提交时才查询）；筛选区按 §4.5 重排（1 行状态 chip + 「共 n 个活动 / 排序 ▾ / 筛选 · n」+ `AppFeedback.sheet` 筛选面板，组织类型 / 分类 / 学院用换行 chip，「全部活动（含未开放）」为开关，底部「重置 / 完成」）；原订阅概览条改为 `RefreshStatusLine`（订阅入口保留在顶栏铃铛角标）；加载改用骨架屏；两个底部弹层改用 `AppFeedback.sheet`，订阅列表行改用 `AppListTile`，小标签改用 `AppStatusTag` | grades |
| **5 畅行嘉大** ✅ | 主页：错误横幅改用 `AppBanner`，申请状态改用 `AppStatusTag`（审批中 attention / 驳回 danger / 通过 positive），三个统计数字改为行值档 24，分区标题改用 `PlainSectionHeader`（「我的申请 · n」），快速办理改为 `PlainListGroup` + `PlainListRow`（去掉组内分隔线），申请加载改为骨架；删除 `ChangxingSectionHeading` / `ChangxingActionRow` / `ChangxingStatusChip` / `ChangxingErrorBanner`。三个表单页转 D 型：页边距 16，`PlainSectionHeader` 分组，时间 / 目的地 / 报到日期 / 附件等选择行由裸 `Card` + `ListTile` 改为 `PlainListGroup` + `PlainListRow`（值在右）；三份私有 `_showSnackBar` 改走 `AppFeedback.toast`。生源地选择框改用 `showGlassDialog`，错误提示改用 `AppBanner` | — |
| **6a 校园卡 / 电费** ✅ | 兜底付款页（裸 `Card(elevation 4)` 改为 `AppCard`，页边距 16，字号改用 `AppTypography`，二维码码点改为固定黑色——原先深色模式下 `onSurface` 是浅色，白底上几乎扫不出；与主付款页一致）；校园卡详情 / 付款页、电费详情页剩余的写死字号与直接 `showSnackBar` 改用 `AppTypography` / `AppFeedback`（电费错误横幅保留原样，登录按钮仍是 `FilledButton.tonal`） | — |
| **6b 首页** ✅ | home：写死字号 32 → 3。能落到现有档位的都换掉——13 → `label` / `secondary`，12 → `meta`，11 → `tag`，15 → `rowTitle`，14 → 主题 `bodyMedium` / `titleSmall` / `labelLarge`（本主题下正好 14），Hero 课程名 32 → `headlineLarge`（正好 32），「功能」20 → `titleLarge`；次日预览降一档用 `_small` / `_name` 两个 helper 表达。刻意保留 3 处展示字号：Hero 时间行 18、状态 Hero 大字 25、资产条数值 18（没有对应档位，改档会改变首页观感，留待首页视觉单独评审）。功能区置顶提示改走 `AppFeedback.toast` | — |
| **6c 课表** ✅ | schedule：写死字号 19 → 3。调课弹层 11 处全部落档：标题 → `titleLarge`，课程名 17 → `titleMedium`（16），正文 14 → `bodyMedium`，12 → `meta`，13 → `secondary`，「原 / 改 / 补」11 → `tag`；类型标签由私有 `_Tag` 改为 `AppStatusTag`（已生效 positive / 待确认 attention，色值与原来一致）。周次头、节次列、提示条的 12 / 14 → `labelMedium` / `titleSmall` / `meta`。课程详情弹层改用 `AppFeedback.sheet`（亚克力，去掉手绘拖拽条）。课表网格里刻意保留 3 处紧凑字号：周标签 10.5、节次时间 9.5、课程格右下角 9（格子按列宽算字号，不适合套档位） | — |

### 畅行嘉大仪表盘（#57 / #58，批次 5 后续）

批次 5 之后，畅行嘉大的个人概览卡仍残留两条横向 `Divider` 与两根 1dp 竖线
（`_MetricDivider`），申请卡内还有第三条 `Divider`，观感像传统后台表格，且
360dp + 2x 字号下「最近申请」行 `RenderFlex` 溢出。已在独立 PR 重排：身份卡
（姓名为主，学号 / 电话 / 紧急联系人收进可发现的「个人资料」折叠）+ 无卡
「概览」段落（办理中为主读数、未读 / 总数为次级小字，外加最近申请单行）+
快速办理 + 我的申请，全程无装饰性分割线。详细版式、不变量与渲染证据见
`docs/changxing-dashboard-layout.md`。全站「消除装饰性分割线」规范由
#56 / #59 单独负责，本页只作为其已合规样板，不在此重复全局实现。

## 8. 单页验收清单

- [ ] 已标明分型，并套用该分型的页头、页边距、骨架
- [ ] 内容层符合 §0.2 第 ② 条的 7 条规则：左对齐、少套卡、数字分档、主题色
- [ ] 棘轮基线只减不增；无新增写死字号或颜色值
- [ ] 页面中没有直接调用 `showSnackBar` / `showDialog` / `showModalBottomSheet`
- [ ] 加载：有缓存时首帧就出内容；无缓存时用 `SkeletonBox`；刷新状态用 `RefreshStatusLine`；C2 页面支持下拉刷新
- [ ] 亮 / 暗主题、亚克力开 / 关、文字缩放 1.2、减少动画开启时都无溢出（有 golden 就跑 golden，没有就在 PR 附截图，或用 `tools/render_previews.ps1`）
- [ ] `flutter analyze`、相关 widget test、`test/structure/` 全部通过
- [ ] service / auth / cache 以及各类守卫零改动

## 9. 不做的事

- 不更换视觉语言；不把亚克力材质、壁纸、循环动效带进内容层。
- 不引入 Provider / Bloc / Riverpod。
- 不做全仓一次性 codemod：字号替换跟随各页的迁移 PR。
- 不迁移 `push_debug_page` 这类调试页，也不迁移 `login_shell` 的登录弹窗。

## 10. 决策记录

| # | 问题 | 建议 |
|---|---|---|
| 1 | 字体：打包 Inter（拉丁和数字子集），还是删掉未生效的 `fontFamily` 声明？ | **已定：打包 Inter**（§0.3） |
| 2 | `design-guidelines.md` §1 是否改写为「Apple 外壳 + 瑞士式内容」三层表述？ | **已定：已改写**，并新增 §1.1 |
| 3 | `PlainSectionHeader` 的字重是 w500，`DetailReadout` 的标签是 w600，要不要统一？ | **已定：统一为 w600**，作为 `label` 角色 |
| 4 | 行标题：成绩行 w500、`DetailActionGrid` w600，统一成哪一种？ | **已定：统一为 15 w600**；B 型的 16 w400 设置风格保留 |
| 5 | `/appearance` 外观页还需要吗？ | **已查清，不需决策**：设置页有入口，功能仍在用，批次 1 迁移到 PlainList |
| 6 | 是否做 `AppPageBody`（按状态自动切换「骨架 / 错误 / 空 / 需登录 / 内容」的包装组件）？ | **已定：不做**，新页面照成绩页的写法复制；**骨架屏保留**，作为无缓存时「数据还在加载」的提示 |
| 7 | 第二课堂的 5 个横排下拉怎么改？ | **已定：按 §4.5 方案重排** |
