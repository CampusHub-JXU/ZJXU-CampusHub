# Design System Audit & Improvement Plan

> 本文档基于对 `lib/` 全量代码的探索提取，记录当前 UI 设计系统的现状、组件清单、不一致点与改进建议。
> 配合已有的 `docs/design-guidelines.md`（设计原则）使用，本文聚焦**工程实现层面**。

---

## 1. 主题系统现状

### 1.1 色彩

| Token | 值 | 出处 |
|-------|------|------|
| `AppColors.primary` | `#8B1A2D` (酒红) | `lib/app/theme.dart` |
| `AppColors.primaryDark` | `#6B0F1F` | 同上 |
| `AppColors.primaryLight` | `#B85C6E` | 同上 |
| `AppColors.gold` | `#D4AF37` | 同上 |
| `AppColors.success` | `#2E7D32` | 同上 |
| `AppColors.warning` | `#F57C00` | 同上 |
| `AppColors.error` | `#C62828` | 同上 |
| `AppColors.info` | `#1565C0` | 同上 |

**预设调色板**（`lib/core/theme/app_theme_palette.dart`，8 个）：嘉大红、嘉大蓝、湖青 `#00A6A6`、紫罗兰 `#6C5CE7`、樱粉 `#E94B9B`、暖橙 `#FF8A00`、松绿 `#2E7D32`、石墨 `#455A64`。

**种子模式**（`AppThemeController`）：品牌红 / 莫奈取色 / 预设颜色 / 自定义颜色。深色模式支持 AMOLED 纯黑。

### 1.2 字体

- 全局 `fontFamily: 'Inter'`（在 `AppThemeBuilder` light/dark 中硬编码）。
- 无自定义 TextTheme 覆盖，依赖 MD3 默认 type scale。
- **实际使用中字号散落硬编码**，未集中定义：

| 场景 | 字号 / 字重 | 出处示例 |
|------|------------|----------|
| Header 大标题（第N周） | 22 / w700 | `home_header_card.dart:291` |
| 卡片标题 | 16 / w700 | 各 home card |
| 卡片副文本 | 13 / w400 | 各 home card |
| 成绩 GPA 大数字 | 44 / w900 | `grades_page.dart:633` |
| 余额数字 | 32-48 / bold | `home_campus_card_balance_card`, `campus_card_page` |
| 功能页入口标题 | titleSmall / w700 | `service_hub_page.dart:441` |
| 功能页入口副文本 | bodySmall 12 / w400 | `service_hub_page.dart:452` |
| 列表行标题 | 14-16 / w600 | `home_page.dart:586`, `my_page.dart:212` |
| 图标 Badge 内图标 | 20-22 | 各处 |

### 1.3 圆角

**无统一 token，散落硬编码，且存在冲突**：

| 组件 | 圆角 | 出处 |
|------|------|------|
| `HomeCardContainer` | 20 | `home_card_container.dart:49` |
| `ShipCard`（非对称） | top 16 / bottom 8 | `ship_card.dart:31` |
| Service Hub tile | 18 (`_surfaceRadius`) | `service_hub_page.dart:11` |
| Service Hub icon badge | 13 (`_iconBadgeRadius`) | `service_hub_page.dart:12` |
| Home icon badge (小卡) | 9 | `home_exam_countdown_card.dart:51` |
| Home icon badge (列表行) | 10 | `home_page.dart:577` |
| Grade card | 16 | `grades_page.dart:781` |
| GPA summary card | 20 | `grades_page.dart:619` |
| Search field (service hub) | 18 | `service_hub_page.dart:547` |
| Search field (grades) | 14 | `grades_page.dart:411` |
| Input decoration (theme) | 12 | `app_theme_builder.dart:71` |
| My page status card | 20 | `my_page.dart:365` |
| Card theme (全局) | 16 | `app_theme_builder.dart:41` |
| Bottom sheet top | 20 | `app_theme_builder.dart:88` |
| Chip | 8 | `app_theme_builder.dart:122` |

### 1.4 阴影

同样散落且不一致：

| 组件 | blur | offset | alpha | 出处 |
|------|------|--------|-------|------|
| `HomeCardContainer` (无玻璃) | 8 | (0,3) | 0.04 | `home_card_container.dart:93` |
| `HomeCardContainer` (玻璃) | 14 | (0,3) | 0.06 | 同上 |
| My page 状态卡 | 10 | (0,2) | 0.05 | `my_page.dart:374` |
| ShipCard (elevation>0) | elevation×4 | (0,elevation) | 0.08 | `ship_card.dart:52` |

### 1.5 间距

| 场景 | 值 | 出处 |
|------|------|------|
| 首页卡片间距 | 10 | `home_page.dart:418,449` |
| 首页左右列间距 | 12 | `home_page.dart:436` |
| 首页边距 | 16 | `home_page.dart:396` |
| 功能页边距 (窄) | 16 | `service_hub_page.dart:114` |
| 功能页边距 (宽≥900) | 24 | 同上 |
| 功能页 grid gap | 14 (`_gridGap`) | `service_hub_page.dart:13` |
| 功能页 section 间距 | 30 | `service_hub_page.dart:161,265` |
| 卡片内边距 | 16-20 (各处不同) | 多处 |

---

## 2. 组件清单

### 2.1 共享组件 (`lib/shared/widgets/`)

| 组件 | 用途 | 圆角 | 特点 |
|------|------|------|------|
| `ShipCard` | 通用卡片容器 | 非对称 16/8 | 签名组件，支持 gradient/elevation |
| `BalanceCard` | 校园卡余额展示 | ShipCard | 余额隐藏/显示，action chips |
| `AuthRequiredView` | 未登录占位 | Card 默认 16 | 图标+标题+说明+按钮 |
| `LoginShell` | 登录模态壳 | — | — |
| `LoginWidget` | 登录表单 | — | — |
| `UnifiedAuthLoginWidget` | 统一认证登录 | — | — |
| `UpdateDialog` | 更新弹窗 | — | — |
| `WebViewPage` | 通用 WebView | — | — |

### 2.2 首页组件 (`lib/features/home/widgets/`)

| 组件 | 高度 | 圆角 | 特点 |
|------|------|------|------|
| `HomeCardContainer` | 可变 | 20 | 玻璃/实色双模，border+shadow |
| `HomeHeaderCard` | 自适应 | 12(实)/20(玻璃) | 渐变背景+装饰圆+SVG纹理 |
| `HomeCampusCardBalanceCard` | 148 | 20(经 Container) | 余额+付款码入口 |
| `HomeDormElectricityCard` | 126 | 20 | 图标+标题+数值 |
| `HomeExamCountdownCard` | 126 | 20 | 图标+标题+倒计时 |
| `HomeGradeChartCard` | 126 | 20 | 图标+标题+学分概览 |
| `HomeMoreServicesCard` | 自适应 | 20 | 列表行样式 |
| `HomeDormServicesCard` | — | 20 | 列表行样式 |
| `HomeNextCourseContent` | — | — | 下节课内容 |
| `HomeBackgroundLayer` | 全屏 | — | 图片+shader 滤镜 |

### 2.3 功能页组件 (`lib/features/service_hub/`)

| 组件 | 特点 |
|------|------|
| `ServiceHubHeader` | 纯文本标题+说明 |
| `_ServiceHubEntryTile` | 18 圆角，border，icon badge 38/13 |
| `_ServiceHubSearchField` | 18 圆角 filled input |
| `_PinnedIndicator` | 圆形 pin 标记 |
| `_EntryActionIndicator` | 圆形 chevron |
| `_EntryIconBadge` | icon + 背景色 |
| `_SectionTitle` | 标题+副标题行 |
| `_ServiceHubSearchEmptyState` | 空状态卡 |

### 2.4 Shader 资源

3 个 Fragment Shader（`shaders/`）：
- `home_glass_background.frag` — 玻璃背景
- `home_ribbon_background.frag` — 流光丝带
- `home_collage_background.frag` — 流体纹理

通过 `HomeBackgroundLayer` + `HomeGlassBackgroundFilter` 应用，支持强度/不透明度/动画速度/模糊等参数。

---

## 3. 布局架构

### 3.1 导航结构

`StatefulShellRoute.indexedStack` + `NavigationBar`（3 tab：主页 / 功能 / 我的）。底部导航为标准 MD3 贴底布局，无悬浮/玻璃。

### 3.2 首页布局

```
Stack
├── HomeBackgroundLayer (可选背景图+shader)
├── 状态栏遮罩 (surface 0.94 alpha)
└── SafeArea > Column
    ├── SizedBox(28)
    ├── HomeHeaderCard (渐变头部，16 水平边距)
    ├── SizedBox(16)
    └── SingleChildScrollView > Row(两列)
        ├── 左列: 校园卡 → 寝室服务 → 学习入口列表
        └── 右列: 电费 → 考试 → 成绩 → 更多服务
```

**特点**：双列瀑布流式布局，非等高，卡片高度由内容决定（小卡固定 126-148）。

### 3.3 功能页布局

```
Scaffold + AppBar("功能")
└── SafeArea > ListView(maxWidth 980 居中)
    ├── ServiceHubHeader
    ├── SearchField
    └── 常用区(可选) + 分类Section×N
        └── GridView(2-4列自适应, 18圆角 tile)
```

### 3.4 我的页布局

```
Scaffold + AppBar("我的")
└── ListView(16边距)
    ├── 账户中心标题行
    ├── 统一认证状态卡 (20圆角, border+shadow)
    ├── 教务系统状态卡
    └── 设置入口卡
```

---

## 4. 发现的问题与不一致点

### 4.1 设计 Token 缺失（高优先级）

**问题**：没有集中的 design token 文件。圆角、阴影、间距值散落在各文件硬编码。

**影响**：
- 同一语义的圆角有 3-4 个不同值（卡片：16/18/20）
- 修改一个 token 需要全局搜索替换
- 新组件开发者无从参考标准值

**建议**：创建 `lib/core/theme/app_design_tokens.dart`，集中定义：
```dart
class AppRadius {
  static const double card = 20;
  static const double cardAlt = 16;      // ShipCard 风格
  static const double tile = 18;
  static const double badge = 12;
  static const double input = 14;
  static const double chip = 8;
  static const double sheet = 20;
}
class AppSpacing { ... }
class AppElevation { ... }
```

### 4.2 图标颜色解析失效（高优先级）

**问题**：`AppThemeController.resolveIconColor()` 的签名接收 `fallback` 参数，但实现**始终返回 `Theme.of(context).colorScheme.primary`**，完全忽略传入的 accentColor。

```dart
// app_theme_controller.dart:158
Color resolveIconColor(BuildContext context, Color fallback) {
  return Theme.of(context).colorScheme.primary;  // fallback 从未使用
}
```

**影响**：`feature_entry_catalog.dart` 中为每个入口定义的 `accentColor`（如考试 `#7B61FF`、电费 `#FFB300`、第二课堂 gold 等）**全部失效**，所有图标颜色退化为统一主题色。功能页和首页的图标缺乏视觉区分度。

**建议**：修正实现，在非莫奈/高对比模式下返回 `fallback`，或提供模式开关。

### 4.3 卡片组件不统一（中优先级）

**问题**：存在三套并行的卡片实现：
1. `ShipCard` — 非对称圆角(16/8)，无 border，tonal surface
2. `HomeCardContainer` — 对称 20 圆角，有 border+shadow，支持玻璃
3. 各页面内联 `Container` — 手动定义圆角/border/shadow（grades, my_page, service_hub）

**影响**：视觉不统一，圆角和阴影表现不一致。

**建议**：统一为 2 种卡片：
- **主卡片**（内容卡）：统一 20 圆角 + 轻量 border + 标准阴影
- **品牌卡**（渐变卡）：用于余额/GPA 等大数字展示，渐变背景

### 4.4 搜索框样式不一致（低优先级）

- Service Hub 搜索框：18 圆角
- Grades 搜索框：14 圆角
- 全局 input theme：12 圆角

**建议**：搜索框统一为 14 或 16，或抽为共享组件 `AppSearchField`。

### 4.5 Icon Badge 尺寸不统一（低优先级）

| 位置 | 尺寸 | 圆角 | 图标 |
|------|------|------|------|
| 首页小卡 | 36×36 | 9 | 20 |
| 首页列表行 | 36×36 | 10 | 20 |
| 功能页 tile | 38×38 | 13 | 21 |
| My 页状态卡 | 40×40 | 12 | 22 |

**建议**：统一为 2 档：小 badge 36/10/20，大 badge 40/12/22。

### 4.6 功能页 Accent 色板未充分利用

`feature_entry_catalog.dart` 定义了丰富的 accent 色板，但因 4.2 问题全部失效。修正后需验证色板在浅/深色模式下的可读性。

### 4.7 首页双列布局的空状态

当某列卡片少时（如未登录，考试/成绩卡无数据），双列高度不均，视觉失衡。当前无占位/填充策略。

### 4.8 文字对比度风险

`HomeTextColorMode` 提供 system/dark/light 三模式，但默认 `system` 模式下，当背景图较亮时，`cs.onSurface` 可能在渐变头部上对比度不足。`home_header_card.dart` 的 fallback 是 `Colors.white`，但 system 模式下返回的是 `cs.onSurface`（浅色模式为深色），在深色渐变头部上可读性差。

---

## 5. 完整改进方案 (Implementation Roadmap)

> 本节为执行级路线图。按 P0→P3 分阶段，每项标注「改什么 / 怎么改 / 验收口径」。
> 已遵守 `docs/design-guidelines.md`：卡片材质统一为**标准毛玻璃**（`BackdropFilter + ImageFilter.blur`），不引入折射/形变拟态；底部导航、输入区、长列表保持实色。

### P0-0 术语对齐：液态玻璃 → 标准毛玻璃 ✅
- **改什么**：`docs/design-guidelines.md` 全文将“液态玻璃 (Liquid Glass)”改为“标准毛玻璃 (Standard Frosted Glass)”，并明确材质实现为 `BackdropFilter` 高斯模糊 + 半透明 Surface。
- **背景**：当前卡片材质实现（`HomeCardContainer` / `HomeHeaderCard`）本就是标准毛玻璃，仅文档术语与实现不一致。
- **范围**：纯文档，不动代码。`shaders/home_glass_background.frag` 属“背景 Shader”装饰特效，独立于卡片材质语义，不在本次术语收敛范围。
- **验收**：guidelines 内不再出现“液态玻璃/Liquid Glass”；允许场景红线维持不变。

### P0-1 建立 Design Token 层
- **改什么**：新建 `lib/core/theme/app_design_tokens.dart`，集中定义圆角/间距/阴影/badge 尺寸 token。
- **怎么改**：
  ```dart
  class AppRadius {
    static const double card = 20;      // HomeCardContainer / GPA / My 状态卡
    static const double cardAlt = 16;   // ShipCard 品牌卡、Grade card、全局 CardTheme
    static const double tile = 18;      // Service Hub entry tile
    static const double badge = 12;    // icon badge（基准）
    static const double input = 14;    // 搜索框/输入框
    static const double chip = 8;      // Chip
    static const double sheet = 20;    // Bottom sheet 顶部
  }
  class AppSpacing { static const xs=4,sm=8,md=12,lg=16,xl=24,xxl=30; }
  class AppElevation { level1 / level2 / level3 各含 blur/offset/alpha }
  class AppBadgeSize { small(36/12/20), medium(38/13/21), large(40/12/22) }
  ```
- **验收**：token 文件存在；首页卡片 / 头部 / 个性化预览的圆角硬编码替换为 `AppRadius.*`；`flutter analyze` 通过。

### P0-2 修正图标颜色解析
- **改什么**：`AppThemeController.resolveIconColor` 当前恒返回 `colorScheme.primary`，导致 `feature_entry_catalog.dart` 的 `accentColor` 全部失效。
- **怎么改**：
  ```dart
  Color resolveIconColor(BuildContext context, Color fallback) {
    return switch (seedMode.value) {
      AppThemeSeedMode.monet => Theme.of(context).colorScheme.primary,
      _ => fallback,  // brandRed / preset / custom 透传入口 accent 色
    };
  }
  ```
- **验收**：非莫奈模式下功能页/首页图标呈现各自 accent 色；莫奈模式仍跟随取色主题；新增 `resolveIconColor` 单测覆盖 brandRed / monet 两分支。

### P1-1 统一卡片体系 ✅
- **改什么**：收敛三套并行卡片（`ShipCard` / `HomeCardContainer` / 内联 `Container`）为「主卡片 + 品牌卡」两类。
- **怎么改**：新建 `lib/shared/widgets/app_card.dart`（`AppCard`，token 化圆角/边框/阴影，毛玻璃可选参数，不依赖 HomeController）；`my_page` 的 `_AccountStatusCard`、设置卡改用 `AppCard`；`ShipCard` 保留为渐变品牌卡；`grades` 内联卡圆角改用 `AppRadius.card`/`cardAlt` token。
- **验收**：圆角/阴影/描边语义统一；`flutter analyze` 通过；my_page 测试通过。

### P1-2 抽取共享搜索框 ✅
- **改什么**：service_hub (18) 与 grades (14) 搜索框圆角不一致。
- **怎么改**：新建 `lib/shared/widgets/app_search_field.dart`（`AppSearchField`），圆角统一为 `AppRadius.input`；替换 service_hub `_ServiceHubSearchField` 与 grades `_GradesSearchField` 两处重复实现。
- **验收**：两处搜索框样式一致；圆角取自 token；相关测试通过。

### P2-1 统一 Icon Badge ✅
- **改什么**：badge 尺寸四档不统一（36/38/40 + 圆角 9/10/12/13 + 图标 20/21/22）。
- **怎么改**：新建 `lib/shared/widgets/app_icon_badge.dart`（`AppIconBadge`，small/medium/large 三档，取自 `AppBadgeSize` token）；替换 home 小卡（electricity/exam/grade_chart）、home 列表行（learning entry/dorm services/more services）、service_hub tile、my 状态卡的手动 `Container`。
- **验收**：badge 尺寸收敛为三档；圆角取自 token；图标色经 `resolveIconColor` 解析，accent 色板生效。

### P2-2 首页空状态策略 ✅
- **改什么**：双列瀑布流在未登录/无数据时高度失衡。
- **怎么改**：左列 learning entries 为空时补一张轻量提示卡 `_buildEmptyLearningSlot`（「更多学习入口在功能页」），保持左右列视觉平衡。
- **验收**：考试/成绩/电费无数据时左右列仍视觉平衡。

### P2-3 文字对比度保障 ✅
- **改什么**：`HomeTextColorMode.system` 下头部渐变上文字对比度不可控（fallback 为 `Colors.white`，浅背景图下不可读）。
- **怎么改**：`AppThemeController` 新增 `resolveHomeTextColorForBackground` / `resolveHomeSecondaryTextColorForBackground`，system 模式下按背景色亮度（luminance < 0.42）自动选 light/dark 文字；`HomeHeaderCard` 文字色改用此方法，以头部渐变色为背景。
- **验收**：浅/深背景图下头部主/副文字均满足 WCAG AA；dark/light 显式模式不受影响。

### P3-1 微交互增强
- **改什么**：卡片点击仅涟漪。
- **怎么改**：卡片按下 scale 0.98（MD3 标准缓动）；列表项 staggered 入场；余额/GPA 数值 count-up。
- **验收**：交互不超过 MD3 标准缓动，无粘滞/夸张弹簧。

### P3-2 加载/错误/空状态统一
- **改什么**：grades/schedule/campus_card 各自实现 loading/error/empty。
- **怎么改**：抽取 `AppStateView` 组件族（`AppLoadingView` / `AppErrorView` / `AppEmptyView`），统一文案与插画位。
- **验收**：三页面状态视图风格一致。

---

## 6. 执行顺序与验证基线

| 阶段 | 任务 | 影响面 | 验证命令 |
|------|------|--------|----------|
| P0-0 | 术语对齐 | 文档 | — |
| P0-1 | Design Token 层 + 圆角替换 | 首页/头部/个性化 | `flutter analyze` |
| P0-2 | 图标色修复 + 测试 | 全局图标 | `flutter test test/app/app_theme_controller_test.dart` |
| P1-1 | 统一卡片体系 | 多页面 | `python tools/test_diagnostics.py` |
| P1-2 | 共享搜索框 | service_hub/grades | `flutter analyze` |
| P2-* | badge/空状态/对比度 | 首页/功能页/我的 | 相关 widget 测试 |
| P3-* | 微交互/状态视图 | 全局 | `flutter test` |

每完成一阶段，统一跑 `.\tools\ci_test.ps1 -SkipFullTest` 回归；发布前 `.\tools\ci_test.ps1 -WithCoverage`。

---

## 7. 现有设计原则回顾

已有 `docs/design-guidelines.md` 定义了核心原则，摘要如下，改进时需遵守：

- **MD3 为骨架，标准毛玻璃为局部材质**（`BackdropFilter + ImageFilter.blur`），不侵入高频操作
- **底部导航必须实色**，不做悬浮玻璃
- **输入表单必须有明确轮廓与实色底**
- **文字对比度必须满足 WCAG AA**
- **动效以 MD3 标准缓动为主**，禁止粘滞形变或夸张弹簧
- **效率至上**，信息获取效率高于装饰

---

## 8. 文件索引

| 关注点 | 文件 |
|--------|------|
| 主题入口 | `lib/app/theme.dart` |
| 主题构建 | `lib/core/theme/app_theme_builder.dart` |
| 调色板预设 | `lib/core/theme/app_theme_palette.dart` |
| 主题控制器 | `lib/app/app_theme_controller.dart` |
| Design Token | `lib/core/theme/app_design_tokens.dart` |
| 共享主卡片 | `lib/shared/widgets/app_card.dart` |
| 共享搜索框 | `lib/shared/widgets/app_search_field.dart` |
| 共享图标徽标 | `lib/shared/widgets/app_icon_badge.dart` |
| 首页控制器 | `lib/features/home/home_controller.dart` |
| 功能入口目录 | `lib/core/config/feature_entry_catalog.dart` |
| 首页卡片容器 | `lib/features/home/widgets/home_card_container.dart` |
| 签名卡片 | `lib/shared/widgets/ship_card.dart` |
| 首页头部 | `lib/features/home/widgets/home_header_card.dart` |
| 功能页 | `lib/features/service_hub/service_hub_page.dart` |
| 我的页 | `lib/features/my/my_page.dart` |
| 成绩页 | `lib/features/grades/grades_page.dart` |
| 校园卡页 | `lib/features/campus_card/campus_card_page.dart` |
| 路由 | `lib/app/routes.dart` |
| Shell | `lib/app/app_shell_page.dart` |
| Shader | `shaders/home_*.frag` |
| 设计原则 | `docs/design-guidelines.md` |
