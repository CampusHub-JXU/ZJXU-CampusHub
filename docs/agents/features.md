# Feature Narratives & Shared UI / Cache Contracts

> 本文自仓库根目录 AGENTS.md「Project Snapshot」拆分（渐进式加载，2026-10-01）。AGENTS.md 只留一行不变量 + 指针，**完整叙述与「未验证」边界以本文为准**。同步约束见 AGENTS.md 的「AGENTS.md 维护约束」。
>
> 与其它拆分文档的分工：认证 / 会话 / Cookie / 选路 / 教务 H5 入口协议在 `@docs/agents/networking-auth-security.md`；原生通道契约在 `@docs/agents/platform-channels.md`；构建 / 设备 / R8 在 `@docs/agents/build-and-run.md`；测试与设备集成纪律在 `@docs/agents/testing.md`。本文放「功能侧叙述」：UI 设计系统、缓存、课表、课表日历同步、校园卡 / 电费、教务处通知、体测。

## 目录

1. UI 设计系统与共享组件（Theme / Shell / Shared surfaces / Motion / 首页功能区）
2. 缓存与前台刷新（Cache / 私有缓存 / Foreground refresh）
3. 课表隐私与恢复（Schedule privacy/recovery）
4. 课表日历同步（Course calendar sync）
5. 校园卡 / 电费 / epay100
6. 教务处通知同步 / 详情 / 搜索
7. 受保护 WebView 与 WebView 下载
8. 体测成绩（Physical test）
8a. 学业情况（Academic progress，含 8a.1 学业数据导出）
9. 教务 H5 入口（指针）
10. 本分支新增的共享 helper（先复用，不要重复实现）
11. 已退役 / 已删除项

---

## 1. UI 设计系统与共享组件

### 1.1 Theme / 视觉语言 / 字号角色

Material 3 seed theme in `lib/app/theme.dart`, light/dark follows system. Visual language (design-guidelines §1): Apple shell + Swiss-style content — no decoration or looping motion in the content layer, three number tiers (readout 76 / overview 48 / row value 24, tabular figures). Global `fontFamily: 'Inter'` is bundled as a Latin + digits subset (`assets/fonts/inter/`, Inter 4.1, SIL OFL 1.1, weights 400–700, ~336KB); CJK falls back to the system font — never bundle a CJK font or license-restricted system fonts such as `DIN Alternate`. Content-layer text roles live in `lib/core/theme/app_typography.dart` (`AppTypography` ThemeExtension registered in both themes, read via `context.appText`: `label` 13 w600 / `listTitle` 16 / `rowTitle` 15 w600 / `secondary` 13 / `meta` 12 / `tag` 11 w600 / `readout` 76 / `overview` 48 / `rowValue` 24 / `unit` 22; falls back to the current ColorScheme when the extension is absent) — use it instead of `TextStyle(fontSize: …)`.

**无装饰性分割线**（design-guidelines §1.2，Issues #56/#59）：内容区域（概览卡、统计列、表单分组、个人信息网格、普通列表行）**不再用横线 / 竖线分组**，改用 `AppSpacing` 留白、字号 / 字重层级、列对齐与低对比背景分区；禁止用 `Divider` / `VerticalDivider`、`Container(width:1)` / `Container(height:1)`、`BorderSide` / `BoxDecoration.border` 细条伪装分隔线，也不得用边框 / 阴影替换旧线。交互焦点、输入框边界、容器自身极弱轮廓（顶栏下边、磁贴亮边、chip / 卡片圆角）、图表 / 时间轴连线、真实表格语义网格与网页原文边界各有独立语义，保留。

短选项分段切换器（`SegmentedButton`）的统一外观由 `AppThemeBuilder._segmentedButtonTheme` 在**浅 / 深两个主题**里注册为 `ThemeData.segmentedButtonTheme`（`lib/core/theme/app_theme_builder.dart`），不要再在页面里写大段 `ButtonStyle`：`side = BorderSide.none`（同时去掉外框与段间分隔线）、`shape = RoundedRectangleBorder(AppRadius.segment = 11)`（替代 MD3 默认 StadiumBorder 胶囊）、轨道 + 亮滑块（浅色轨道 `surfaceContainerHighest`、滑块 `surfaceContainerLowest`；深色轨道 `surfaceContainerHigh`、滑块为 `surfaceContainerHighest` 叠 16% `onSurface`）、字色 `onSurfaceVariant` → `onSurface`、视觉高度 40（移动端 padded 命中区由框架补到 48）、`primary` 淡化的键盘焦点提示。新增 `SegmentedButton` 调用点（如 `personalization_background_section.dart`、`theme_settings_sections.dart`）直接继承该主题。完整契约与未验证边界见 `docs/segmented-control-style.md`（`test/core/theme/segmented_button_theme_test.dart` 守卫）。

### 1.2 反馈 / 列表 / 状态组件

- Toasts, confirm dialogs and bottom sheets go through `lib/shared/widgets/app_feedback.dart` (`AppFeedback.toast` / `toastOn` / `confirm` / `sheet`, acrylic routes underneath) instead of raw `showSnackBar` / `showDialog` / `showModalBottomSheet`.
- List data pages (成绩 / 考试 …) build rows with `lib/shared/widgets/app_list_tile.dart` (`AppListTile`: rowTitle + meta + detail lines + trailing value/tag on a flat `surfaceContainerLow` squircle — deliberately NOT `AppTileSurface`, whose real backdrop blur must not repeat per row) and status pills with `app_status_tag.dart` (`AppStatusTag`, tones neutral / positive / attention / danger mapped to ColorScheme containers only).
- Inline banners (keep stale data, say what is wrong) use `app_banner.dart` (`AppBanner`, neutral / error tones); a single horizontal chip filter row uses `app_filter_chips.dart` (`AppFilterChips<T>`, the grades-term chip style — rounded-rect `AppRadius.chipBorder`, unselected `surfaceContainerHighest`, no outline; `wrap: true` for the wrapping chips inside a 「筛选」 sheet, as on 第二课堂; `AppFilterChips.multi` for multi-select such as the 「导出给 AI」 module picker) — never several dropdowns side by side in a scrolling row (docs/ui-unification-plan.md §4.5).
- 下拉选择只用 `AppDropdown`（见 `@docs/agents/code-style.md`）。
- 写死字号 / `Color(0x…)` 颜色值、绕过 `AppFeedback` 的裸 `showSnackBar` / `showDialog` / `showModalBottomSheet`、裸 `Card(` 均属设计系统绕行，新增代码不得引入；既有存量只在迁移对应页面时顺手收敛。

### 1.3 Shell

`AppShellPage` uses a `StatefulShellRoute` whose `navigatorContainerBuilder` is `AppShellBranchContainer` (IndexedStack-equivalent keep-alive; on branch switch the new branch fades in **over** the still-visible old one — never fade the whole shell, it flashes the scaffold colour). 同级分支切换**只淡入、不位移**（`AppMotion.switchFade` 180ms；反复切换时位移会叠成左右晃动），过渡未结束再次切换直接落位、不重播淡入。

### 1.4 Shared surfaces

`AppCard` / `AppTileSurface` provide standard content surfaces; list pages (我的 / 设置 / 关于) use grouped cards from `lib/shared/widgets/plain_list.dart` (`PlainSectionHeader` + `PlainListGroup` + `PlainListRow` (optional `titleBadge`), plus `PlainSwitchRow` / `PlainSliderRow` used by 个性化, gutter `kPlainListGutter`=24; `PlainListGroup` reuses the `AppTileSurface` recipe (`appSurfaceColor` + constant `kSurfaceTintOpacity` tint when acrylic is on + squircle `AppRadius.tile`; fill only, no blur) so lists and Feature Hub tiles share one material; no in-group dividers; tab page 我的 uses the 0.8.2-style simplified layout (headlineMedium title + subtitle 「嘉兴大学」 with no identity digits; the page shows no identity digits anywhere — the v0.9.3 full-screen identity watermark was removed because the page holds nothing worth anti-leak marking, do not reintroduce it), a 「账号 · 点按进入对应服务」 header in the 功能 section-header style, 统一认证 / 教务系统 as two equal-height square `AppTileSurface` tiles side by side (medium `AppIconBadge` on top, title + status; logged-in shows a primary dot, logged-out tints 「去登录」 primary), then one wide 设置 tile (badge + title/subtitle + faint chevron), and a version footer just above the dock linking to 关于) and sits on the same `AppWallpaperBackdrop` as 主页 (`lib/core/theme/widgets/app_wallpaper_backdrop.dart`: wallpaper + shader fade scrim, falling back to `HomeAmbientBackground`), pushed pages (设置 / 关于) stay text-only; value on the right, subtitle only for exceptions); the home page stays frameless; `ShipCard` has been removed.

Data pages follow the cache-first async contract (`docs/page-redesign-async-plan.md`, design-guidelines §4.5): first frame renders the service cache, network refresh is non-blocking, refresh state lives in the shared `RefreshStatusLine` (`lib/shared/widgets/refresh_status_line.dart`, 「HH:mm 更新 · 正在刷新」) with `SkeletonBox` (`skeleton_box.dart`, static on purpose so `pumpAndSettle` terminates) for no-cache first loads; no full-width refresh buttons.

Single-value detail pages (校园卡余额 / 寝室电费) share the frameless skeleton in `lib/shared/widgets/detail_readout.dart` (design-guidelines §4.7): `DetailReadout` (44-high label row + 76sp tabular number with the unit AFTER it — 「128.50 元」, never 「¥」 in front — directly on the page background, no card), `RefreshStatusLine` below it (optional `prefix`, e.g. 「67% · 满电 100 度」), then `DetailActionGrid` (three equal tiles; the page's main action is `primary` solid, the rest are `AppTileSurface`), AppBar keeps only a ⋮ menu. `DetailLevelBar` (6dp solid bar, first frame already at the target length — cached readouts never replay a 0→target fill on remount / rotation / theme change / same-value refresh; only a real post-mount value change animates 600ms ease-out from the current length, and reduced motion jumps straight, no looping animation) is only for bounded values — 电费 uses it, 校园卡 does not. The old dot-matrix battery header (`dorm_electricity/widgets/electricity_battery_header.dart`) is removed; do not reintroduce 点阵 / 矩阵 / 流光 level animations.

`GlassContainer` and glass routes are reserved for floating surfaces (dock/nav bar, overlays), not ordinary brand actions.

浮动 Dock（`GlassTier.nav`）与「我的」页 4 张入口卡片（`GlassContainer(liquid: true)`）在 Impeller 后端额外启用「液态玻璃」折射（`lib/core/theme/glass_refraction.dart` + `shaders/liquid_glass.frag`，`ImageFilter.shader`）：由 `LiquidGlassBoundsTracker` 在绘制前写入全局屏幕坐标 `u_bounds`（滚动时联动重绘），并在非 bounded 模糊层上做 `compose(outer: refraction, inner: blur)`（`refraction(blur(source))`；不用 `bounded: true`，避免 Impeller 下卡片底部被裁成黑块），只在轮廓内侧 `band=28dp` 边带内沿圆角矩形 SDF 法线弯折背景，叠加纯竖直方向透镜缩放（不做横向缩放，避免宽胶囊左右拉扯），最大位移 `displacement=18dp`、RGB 通道错开 `chroma=0.8dp` 的微弱 IOR 色散，另加严格留在控件纹理内的纯纵向 `mirror=14dp` 镜面折叠场（上下边缘把采样点沿纵轴折向内侧深处取样，绝不越界取到透明黑像素，中心区保持中性不变形）；shader 内侧不叠加泛白高光或暗化环带，轮廓方向性高光与挖空外投影统一由 Dart 侧 `_NavLiquidEdgePainter` / `_NavOuterShadowPainter` 负责。无用户开关；`LiquidGlass.isReady` 不满足（非 Impeller / shader 未预载）时静默退回纯磨砂（模糊系数 1.0 即 σ≈18.8、填充保底 0.18–0.26、描边 scale 1.0）。液态玻璃生效时模糊系数收至 0.15（σ≈2.82，保住边缘可弯折细节与色散对比）、填充收为浅色 0.18–0.26 / 深色 0.10–0.18、白描边按 `scale: 0.35` 收轻；首页密集磁贴网格仍用 `AppTileSurface` 纯亚克力，不做逐卡折射。

Surface material is acrylic-only: acrylic is always on — there is no user toggle any more (the old 「亚克力材质」 and preview-only 「课表卡片毛玻璃」 switches were removed and their prefs keys are purged on restore; `GlassStyleController.enabled` stays only so tests can exercise the solid path; the grain user toggle was also retired, see below); `AppTileSurface` renders real acrylic (ClipRSuperellipse > `BackdropFilter.grouped` blur — host pages (home, 我的) wrap their body in one `BackdropGroup` so all tiles share a single backdrop read; per-tile blurs made the home scroll raster-bound at ~30fps (NOT `bounded` — bounded blur + saturation draws a violet/cyan band near the tile bottom on Impeller OpenGLES) > frosted translucent fill + grain + white edge). 磨砂配方（v0.10.0）：`MaterialRecipe` 的亚克力档 `blurSigma = kSurfaceBlurBase * 1.2 + 2`、`surfaceOpacity = kSurfaceTintOpacity * 0.50`、`saturation = 1.2`、`borderOpacity = 0.30`；填充经 `frostedFillColor`（`app_surface_style.dart`）在底色上先叠一层乳白雾（浅色 18% 白 / 深色 6% 白）再按 `surfaceOpacity` 半透明，描边经 `frostedBorderColor`（浅色白色亮边 alpha 0.60，深色淡白发丝线）。细颗粒由 `lib/shared/widgets/frost_grain.dart` 提供（Issue #47）：一张**离线预生成**的 512×512 灰度 + alpha **白色细小闪点（约 1–3 dp，覆盖 ≈ 4%）**贴图 `assets/textures/frost_grain_peaks.png`（生成器 `tools/materials/generate_frost_grain.py`，纯标准库、确定性），经 `DecorationImage`（`ImageRepeat.repeat`，`frostGrainImage(isDark:)` 浅 / 深各一档 opacity，深 0.55 / 浅 0.90）平铺在 `AppTileSurface` / `AppAppBar` / `GlassContainer` 的装饰上，随 squircle / 圆角裁剪、不额外占 widget 层。**用户开关已下线**：个性化「效果」分组不再提供「磨砂闪粉」开关（旧 `PlainSwitchRow` key `personalization_frost_grain` 已移除），`GlassStyleController.frostGrainEnabled` 恒为 **false**（仅测试可经 `setFrostGrainEnabled` 覆盖）；旧持久化键 `frost_grain_enabled_v1` 并入 `_retiredKeys`，`restore()` 时一并清除，确保旧版本开过闪粉的用户升级后回到默认关闭；贴图资产与 `frostGrainImage` 调用点保留（`grain` 恒 false 时 `image` 恒 null，等价于贴图层关闭）。`AppTileSurface` / `AppAppBar` / `GlassContainer` 监听合并信号 `GlassStyleController.surfaceChanged`（`enabled` ∪ `frostGrainEnabled`），关闭（默认）时 `image` 置 null，`BackdropFilter` 不动。**静态**：无动画 / 定时器 / 逐帧生成，天然尊重系统「移除动画」；贴图 `scale` 2 + 显式 `fit: BoxFit.none`（缺省 `scaleDown` 会按组件短边 / 256 缩小闪点）→ **256 逻辑 dp** 平铺周期、**与 DPR 和组件尺寸无关**；贴图由 `ImageCache` 按 (asset, scale) 缓存，widget 重建 / 切主题不重新解码。参考实现（Pulse Windows）的 5.2s 反相位呼吸**未实现**（baseline-gated，等 #49 真实视觉 / 性能基线）。旧实现（64×64 逐像素白 / 黑噪点、运行时 PNG 编码、scale 3 ≈ 21dp 周期）已删除，**勿恢复逐帧或运行时逐像素生成的颗粒**；参数、出处与「不是 SVG `feTurbulence` 逐位等价、也不是 Windows Composition 移植」的边界见 `docs/sparse-acrylic-grain.md`。滤镜经 `acrylicBackdropFilter`（磁贴 / 顶栏 / 弹层共用，组件不要各拼 `ImageFilterConfig`）：提饱和只在**非 bounded**（`AppTileSurface`）时叠加，bounded 的顶栏 / `GlassContainer` 只做模糊；饱和度为 1 时不合成颜色矩阵。Net effect: Feature Hub tiles and 我的 tiles blur the wallpaper (the home today/asset/notice sections stay frameless), while `AppCard` is a flat solid card (no blur, no toggle-driven tint); the glass/acrylic selector and blur/opacity sliders were removed and their retired prefs keys are purged on `restore()`. The glass/mica recipes, `AppMaterialSurface` (merged into `GlassContainer`) and the style/blur/tint setters are gone — blur/tint strength are constants (`kSurfaceBlurBase` / `kSurfaceTintOpacity` in `surface_material.dart`) and only `enabled` is reactive (test-only). `showGlassModalBottomSheet` draws its own 32×4 drag handle inside the glass surface (`showDragHandle: false` is passed down to Material, whose handle would float over the scrim); dragging is still handled by the underlying `BottomSheet`.

**外观与个性化页**（2026-11-18 拆分为两页）：`appearance_page.dart` / `personalization_page.dart` 已删除，拆为 `theme_material_page.dart`（「主题与材质」`/appearance/theme`：普通 `Scaffold`+`AppAppBar`+滚动列表，`theme_material_scroll` key，`ThemeSettingsSections` 主题模式 / 主题色彩含自定义 HSV seed / 纯黑 / 文本缩放 / 首页卡片文字）与 `home_personalization_page.dart`（「首页个性化」`/appearance/personalization`：**真抽屉布局**——`Stack` 底层 `AppWallpaperBackdrop` + `HomeSurfaceScene` + `GlassNavBar` 全屏 1:1 真实首页实体（路由注入 `ExampleCampusSnapshot.presentation`），预览无磨砂遮罩（旧 `_EdgeFrost` 已删），「实时预览」旁有放大切换（`_previewExpanded`：抽屉收至最小档 12%、预览实体铺满到屏底、Dock 贴最小档上沿保持可见、fit chips 隐藏，再点还原）；上层 `DraggableScrollableSheet`（0.28/0.12/0.92，snap，`DraggableScrollableController`）内圆角面板 + 把手装四组：`PersonalizationBackgroundSection`/`PersonalizationWallpaperCard`（壁纸）→ `PersonalizationEffectsSection`（只留「流体 Shader」总开关，四根滑条隐藏；亚克力、课表卡片毛玻璃、磨砂闪粉开关均已下线）→ `PersonalizationHomeSection`（首页内容开关）→ `PersonalizationIconSection`（应用图标）；`personalization_scroll` key 挂 sheet 的 ListView，预览 scrollController 照旧传 `AppWallpaperBackdrop`；fit chips 为控件级小磨砂 pill 不横跨屏幕；Dock 初始态完整可见不被 sheet 遮；顶层 SafeArea 返回键 + 白字阴影标题）。桌面图标：manifest 预注册一组 `<activity-alias>`，`AppPreferencesController` 按 `appIconStyle`（青瓷 · 黛瓦 / 跟随主题色 / 深色反色 · 红黑 / 嘉大红）与 seed / 预设色板经 `resolveAppIconLauncherAlias` 映射出固定 alias，再由 `AppIconSwitcher`（`app_icon` 通道）去重后切换；「图标跟随主题色」「深色模式深色图标」开关与 `iconFollowThemeColor`/`iconDarkInvert` 偏好已退役（旧键在 `AppPreferencesStore.load` 清理），用户直接选 4 款固定风格；自定义主题色在桌面匹配最接近的预设色；通道失败只记 warn 日志。深浅款靠资源限定符随系统夜间模式渲染（青瓷默认 mipmap 带 `drawable-night` 黛瓦，跟随主题色用 `LauncherTheme{N}Auto`），**运行时绝不随主题模式翻转 alias**；且 alias 切换排队到 `MainActivity.onStop` 才执行——前台禁用「启动当前任务」的 launcher 组件会被 HyperOS 把任务退回桌面（`DONT_KILL_APP` 无效）。**深色款不做粗暴反色**：跟随主题色时帆 = 种子色 `ColorScheme.fromSeed(seed, dark).primary`（tonalSpot T80）、底 = `AppThemeBuilder._darkSeedTone` 同款种子调暗面（HSL 饱和 ×0.72 夹紧、明度 0.14）、波纹沿用帆→底 24%/48% 渐变带；Dart `AppIconColors._themeDark` 与 `tools/brand/make_icons.py::_palette_dark_spec`（`TonalPalette(hue, 36).get(80)`，需 `material-color-utilities`）按同一公式两端同步，改公式必须一起改。「深色反色 · 红黑」是保留的独立固定风格，不参与该派生。

> **以代码为准**：`PlainListGroup` 是 `Material(color: appSurfaceColor(... glass tint ...), RoundedSuperellipseBorder(AppRadius.tileBorder), clipBehavior: antiAlias)`，与磁贴共用「填充色 + squircle」配方，但**不模糊壁纸**；只有 `AppTileSurface`（Feature Hub 磁贴、我的页磁贴）走 BackdropFilter 真实模糊。旧文档「`PlainListGroup` all blur the wallpaper」的说法已作废。

### 1.5 Motion

Motion tokens live in `AppMotion` (`lib/core/theme/app_design_tokens.dart`: `quick` 150 / `switchFade` 180 / `page` 450 / `scroll` 360, `standard` easeOutCubic + `standardReverse` easeInCubic, `emphasized` = `Curves.fastEaseInToSlowEaseOut`（Android `fast_out_extra_slow_in`）+ `emphasizedReverse` = its `FlippedCurve`, `reduced(context)`) — new motion uses these instead of literal durations. 原则：高频可来回切换的交互只做短促淡入、不加位移；只有层级跳转（push/pop）保留方向位移。Page transitions live in `AppThemeBuilder`'s `pageTransitionsTheme` (Android: `_SharedAxisPageTransition`，对齐 Android 14+ 系统 Activity 转场 / Material「共享轴 X」（AOSP `activity_open/close_enter/exit`）：`AppMotion.page` 450ms；上层页位移 10% ↔ 0、下层页反向视差 0 ↔ -10%，位移曲线 `emphasized` + 显式 `reverseCurve: emphasizedReverse`（不写 reverseCurve 时 pop 会把正向曲线倒放，观感退化成「先慢后快」）；只有上层页做快速交叉淡化（push `Interval(0.111, 0.296)` 淡入 / pop `reverseCurve: Interval(0.738, 0.922)` 淡出，≈83ms），下层页**不淡出**、始终不透明垫底以免透出窗口底色；无缩放；snapshotted via `SnapshotWidget` while animating; iOS/macOS keep Cupertino；未接入手势驱动的 predictive back（manifest 未开 `enableOnBackInvokedCallback`），未做真机观感验证) — do NOT add per-route `pageBuilder` transitions. 系统「移除动画」（`MediaQuery.disableAnimations`）时页面转场直接返回 child、壳层分支直接切换、dock 指示器 duration 归零。壳层分支切换期间**旧分支**经 `SnapshotWidget` 栅格化（与页面转场同策略，避免其亚克力磁贴每帧重模糊）；新分支刻意不快照（dock「功能」切换后立即锚点滚动，快照会先定格再跳变）。首页校徽水印用 `Image.asset(color:, colorBlendMode: srcIn)` 一次着色，不要再套 `Opacity` + `ColorFiltered`。 State views (`AppEmptyView` / `AppErrorView` / `AuthRequiredView`) share an entrance animation via `AppStateViewTransition` (240ms fade + slight rise, aligned with `login_shell`'s modal timing); don't wrap their call sites in extra animation widgets. 动效测试须覆盖 push 与 pop 两个方向（模板 `test/core/theme/app_page_transitions_test.dart`，见 testing.md）。

**返回首页的转场让路**：`PageTransitionActivity`（`lib/core/theme/page_transition_activity.dart`）。首页壁纸 Shader 在转场期间暂停推进，返回后的刷新 / 数据变更重建推迟到转场结束；登记由 `_SharedAxisPageTransition` 在每次 push / pop 动画期间 `acquire` / `release`，计数制，且带**看门狗**（超过 `maxHold`=2s 没有新的 acquire / release 即视为陈旧，`isBusy` 报空闲、`whenIdle` 最多等 `maxHold`），漏配对的登记不会让壁纸永远定格 / 首页永不刷新。首页 `_pushFeatureRoute` 与我的页 `_refreshAfterReturn`（设置 / 一卡通 / 教务 H5 返回）在 push 的 Future 完成（pop 刚开始）后先 `await whenIdle()` 再刷新（否则返回转场中 setState 会让被快照的整页重新栅格化亚克力 + Shader，返回卡顿），流体 Shader 让路期间监听 `PageTransitionActivity.active`、转场一结束下一帧即恢复（旧实现 100ms 轮询，返回后多冻结最多 100ms；500ms 兜底定时器只为看门狗陈旧登记），数据变更广播（`CampusDataChangeBus`）在转场期间也只记一笔、转场结束后采纳一次（合并多次 ping，不丢数据）；程序化颗粒已换成 `frost_grain.dart` 的平铺 PNG（见 §1.4），不再有逐帧噪点坐标。这些是基于代码推断的减负，模拟器（x86，任意帧 raster 约 17–20ms 的下限）上没测出可区分的差异，**未做真机验证**；曾试验过把整个外壳在转场期间快照化（`SnapshotWidget`），模拟器上首帧反而更慢，已放弃。

**流体 Shader 壁纸（默认开启，帧率可调）**：`lib/core/theme/widgets/home_fluid_background.dart`（`HomeBackgroundLayer` 在 `shaderEnabled` 时使用；旧的 glass 滤镜实现与多模式枚举已删除）。`shaders/home_collage_background.frag` 是纯程序化着色器，颜色只来自 uniform（主题色 + 壁纸取色板），`u_texture` 只取 alpha——**它替换壁纸画面而不是给壁纸加滤镜**，但它**不依赖壁纸**：未设壁纸时按主题色配色、照常渲染（`AppWallpaperBackdrop` 仅在「无壁纸且关了 Shader」时退回 `HomeAmbientBackground`）；设了壁纸则 Shader 替换壁纸画面（着色器未就绪 / 出错回退为原壁纸图）。实现要点与不变量：

- 渲染：着色器作为普通 `Paint.shader` 画进 `renderScale = 0.3` 的子树（像素数约 9%），再由 `ImageFilter.matrix` 双线性放大铺满；`u_texture` 绑一张 1×1 不透明图（壁纸 alpha 不再参与遮罩，透明 PNG 的透明区也会被着色器填满）。**`u_size` 必须传逻辑像素尺寸**（`FlutterFragCoord` 是画布局部坐标；传物理像素会让 uv 只覆盖图案一角、细节全丢，已踩过）。着色器外观为 Apple 动态壁纸式「液态渐变」：5 层低频正弦场扭曲坐标（幅度按 fi^1.45 衰减）+ 两层低频 value noise，扭曲相位做柔和褶皱明暗，噪声驱动的白（浅色）/ 近黑（暗色）色团混入；不叠高频 fbm / 细噪点（旧版因此像烟雾），也不加高光 / 亮片。配色取 Monet 主色 + 互补色（未设壁纸时 `getMonetColors()` 返回空、由 `HomeFluidBackground` 按主题色推导），uniform 布局不变。单像素约 20 次 sin，远低于旧版。着色器未就绪 / 绘制抛错 / 无界约束时回退 `fallback`（原始壁纸图）。
- 帧率：设置 → 个性化 → 流体 Shader →「帧率」滑条（`PersonalizationController.shaderFps`，键 `home_shader_fps`，档位 30 / 45 / 60 / 90 / 120，**默认 60**，非档位值吸附到最近档，仅 Shader 开启时显示，改动即时生效）。档位 ≥ 屏幕刷新率（`View.display.refreshRate`）= 每个 vsync 一帧；低于刷新率用 `Timer` 把下一帧排到该到的 vsync（`HomeFluidBackground.frameIntervalFor`）。**不能换回 `Ticker`**：Ticker 每个 vsync 都会让框架提交整屏帧并让 raster 线程重绘（含首页磁贴的 `BackdropFilter` 背景模糊），在回调里自己节流并不能减少帧数；`home_fluid_background_test.dart` 有「节流时节拍之间不请求任何帧」用例守住。45fps 在 60Hz 屏上是 16/33ms 交替（均值 45，有轻微不均匀，物理上无法更匀）。
- 让路条件（均不依赖原生通道）：`TickerMode` 关闭（非当前分支 / 被不透明路由盖住）、App 非 resumed、`PageTransitionActivity.isBusy` 转场期间（含看门狗，用 `isBusy` 而非原始 `active`；转场一结束下一帧即恢复，加 500ms 兜底定时器）、背景完全滚出视口（`scrollController` 可选透传，主页与「我的」已接线，滚回视口由 offset 变化唤醒）、`MediaQuery.disableAnimations`（只画静态一帧）、动画速度滑条为 0。**自适应帧率**（2026-11-23 起，替代旧的「滚动停帧 + scrollBoostFps」）：有活动指针（`GestureBinding.pointerRouter` 全局路由，只认 down/up/cancel）、滚动 / 惯性（`isScrolling`）或最后一根指针抬起后 400ms 内按 `targetFps` 档位出帧；否则收紧到 `idleFps`（默认 30fps，降低闲置时磁贴 `BackdropFilter.grouped` 重算负载）。暂停期间的时间不补算，恢复不跳变。**未做** Android 省电模式检测（需新增原生方法 / 广播，暂不引入）。
- **共享时钟**：主页与「我的」各有一个 `HomeFluidBackground` 实例，若各自计时，切 tab 时两页相位不同、画面会突兀跳变。因此所有实例共用一份静态时钟（`HomeFluidBackgroundState._sharedTimeSeconds` / `_sharedStamp`）：同一帧时间戳只推进一次（两页同时可见也不会变两倍速），任一实例暂停 / 恢复都不让时间跳变（单步增量仍受 `maxFrameDelta` 限制）；测试用 `debugResetSharedClock()` 复位。
- 磁贴的背景模糊每次出帧都要重采样下层，**帧率就是功耗**；RepaintBoundary 挡不住 backdrop 重采样。
- 默认值：`PersonalizationController.kShaderEnabledDefault = true`，键 `home_shader_enabled`。`init()` 优先读已存的值（含显式 false 与旧键 `home_color_filter_enabled`）；键缺失且 prefs 里已有壁纸路径 = 升级前的老用户，保持关闭并落盘为显式 false（避免静默把他们的壁纸替换成程序化图）；其余（全新安装）为开。「移除壁纸」仍会把它写成 false。
- 成本数据（x86 模拟器 profile，**仅供参考，无真机数据，电量 / 发热未测**）：模拟器 raster 约 35ms/帧、受限于约 22–25fps，且「强制连续出帧」下 Shader 开 / 关、旧 / 新着色器几乎无差别（均 ≈22fps / ≈35ms）——说明模拟器上单帧成本由整屏合成（磁贴背景模糊等）主导，**分辨不出着色器本身的差异**；能确认的只有「出帧数」：节流到 15fps 时实测 15fps / 24ms 每帧。着色器本身的节省需真机（GPU 时间）验证。

### 1.6 首页功能区（Function zone）

`lib/features/home/function_zone/function_zone_section.dart`，首页单滚动页底部的「功能」锚点段落（dock「功能」经 `HomeZoneController` 锚点滚动到它）。结构：段落头（「功能」+「长按置顶」）→ 搜索框 →「常用」分组 → 按 `FeatureEntryCategory`（`feature_entry_catalog.dart`：学习教务 / 校园生活 / 办事与通知，顺序即展示顺序，每个 `FeatureEntryDefinition` 必须带 `category`，可带搜索别名 `keywords`）固定分类的磁贴网格。

- **磁贴**：全部是 `AppTileSurface` 亚克力磁贴（`_WideFunctionTile` 唯一一块宽磁贴 + `_SmallFunctionTile` 小磁贴；窄屏 2 列、宽 ≥600 为 3 列、≥840 为 4 列，间距 10），整页由 `home_page.dart` 的一个 `BackdropGroup` 共用一次背景读取；**不是**无框小格子。
- **「常用」**：置顶项全部进入，其次按访问次数降序补到至少 5 个（`_commonMinCount`），仍不足时按 `schedule` / `grades` / `exam` / `campus-card` / `dorm-electricity` 兜底；首位渲染为唯一的宽磁贴（可带校园卡余额 / 电费实时副文案）。「常用」只是快捷方式，入口本体仍完整留在各自分类里。排序 / 置顶 / 访问统计复用 `ServiceHubUsageStore`，点击磁贴必须 `recordVisit`。
- **搜索**：`_FunctionSearchTile` 把 `AppSearchField(borderless: true)` 嵌在与磁贴同款的 `AppTileSurface` 卡面里（聚焦时卡面描边换 primary；`borderless` 形态无底色 / 无描边、固定 36dp 高，图标位按小号徽标几何排版以便与相邻磁贴左缘对齐）。按空白拆词，每个词都要命中标题 / 短标签 / 副标题 / `keywords` 之一（忽略大小写），结果按目录 `sortOrder` 排列；输入时「常用」与分类分组收起、只显示「搜索结果 · N」，无结果显示「没有找到相关功能」。不做 A–Z 侧边索引。
- 学业情况已并入「成绩查询」入口（见 §8a），功能区不再单独列出；`grades` 的 `keywords` 含「学业情况 / 培养方案 / 毕业审核」以便搜索命中。`campus_action_registry.dart` 仍保留 `academic-progress.open` 动作（旧快捷方式 / 置顶不失效）。
- 视觉与设备验收：截图在 `docs/captures/home_*.png`，**未做真机验收**。

### 1.7 首页资产行状态（Home asset row）

首页第一屏「校园卡余额 + 宿舍电费」资产行不再用 `--` 反推加载态（`--` 曾同时表示未登录 / 未配置 / 加载中 / 失败四种语义）。每项持有独立的显式状态 `HomeAssetState`（`models/home_asset_state.dart`，`HomeAssetPhase` = `recovering` / `waiting` / `preparing` / `loading` / `refreshing` / `ready` / `error` / `notConfigured`），由纯函数 `resolveHomeAssetState(...)`（`home_presentation_resolver.dart`）从**真实可观察信号**（身份就绪 / 是否有值 / 是否有在途请求 / 是否已尝试 / 是否认证缺失 / 是否配置缺失）派生，经 `HomeSnapshot` 可选字段 → `HomeStatusPresentation.campusCardState` / `electricityState` → `HomeAssetStrip`；旧字符串字段保留以便未改动调用点仍可编译。硬不变量：有可展示值**永远优先**（配置 / 认证提示不得覆盖真实值）；小转圈**只在真实请求在途**（`isBusy` = `loading` / `refreshing`）出现，`preparing`（已登录但还没发起请求）/ `waiting` / `recovering` 是静态文案不假装加载（`preparing` 与 `loading` 分开正是为避免身份复位后「假永久转圈」），系统「移除动画」时降级静态点；仅 `error`（无值 + 提供回调）时整行点击改为受控重试，其余状态保持进入详情页导航；身份变化推进 `_authGeneration` + `_resetAssetLifecycle()` 丢弃旧 owner 迟到结果、旧值立即回落。电费「未配置」（按当前 owner 归属的房间配置缺失）显式呈现「未设置」，不伪装加载。跨 feature 服务 / 身份访问仍只经 `campus_snapshot_coordinator.dart`。完整契约与边界见 `docs/home-asset-state.md`（**未做设备端到端验收**，仅 widget 测试 + 纯函数断言）。

---

## 2. 缓存与前台刷新

2026-10-15 性能调整：冷启动电费周期任务注册时带 15 分钟 `initialDelay`（8 小时频率不变），避免身份恢复触发「取消→重新注册」后立刻在首屏旁启动后台 Flutter 引擎。主引擎在本地身份/缓存就绪且 resumed 后非阻塞执行一次 `foregroundCheck`，继续按当前 owner/revision 判断提醒；前台检查复用 30 分钟新鲜缓存，过期/缺失仍查询。每日提醒、用户手动强刷不变。第二课堂 `checkRecruitingMatches(automatic: true)` 只在同 isolate 内单飞并按成功时间限频 5 分钟，订阅增删立即失效，失败与时钟回拨不误命中新鲜期；默认手动调用不节流。

### 2.1 Cache

Reusable read-through caching lives in `lib/core/cache/` (`CachePolicy` + `CachedResource` + `JsonCacheStore`). Cache only explicitly classified idempotent resources; auth exchanges and mutations must never be cached. Dorm-electricity catalog RPCs use the catalog policy, while balance remains on its existing short-lived cache. 测试要求见 testing.md（冷启动并发 / fresh / SWR / 过期回源 / 失败重试 / 损坏恢复）。

### 2.2 Private-cache identity & TTL

成绩/考试 TTL 15 分钟、校园卡余额 TTL 5 分钟。私有缓存落盘用**固定 storage key + owner 元数据**（另有 `updatedAt` 时间戳），读取与展示时按当前账号归属校验；内存 inflight 由 `sessionRevision` 守卫，登出/换号后旧 revision 的迟到结果丢弃。暖启动（`AppBootstrapController`）先恢复正方/统一认证身份，再恢复按账号隔离的私有缓存；`background_task_dispatcher` 逐项隔离注册/前台检查失败，通知磁盘 `reload` 先于网络检查。

### 2.3 Foreground refresh

`lib/app/campus_refresh_coordinator.dart` 在主引擎暖启动就绪、登录提交、恢复前台、网络恢复与每分钟检查时刷新到期资源；成绩/考试与课表 15 分钟、校园卡 5 分钟、电费沿用 30 分钟缓存策略。各资源失败隔离，成功由 service 条件落盘；退到后台时暂停轮询并取消本协调器在途的自动登录（后台刷新 / 登录由 WorkManager 任务负责，策略允许后台自动登录，见 `@docs/agents/networking-auth-security.md`「后台自动登录」）。教务恢复按 owner+revision+epoch 单飞，`guardWithSession` 返回原会话或真实 receipt 证明的身份版本，成绩/考试落盘与课表重试不得重读“同 owner 最新版本”推断归属。busy/cooldown/瞬时失败不撤销身份，未知响应不覆盖最后成功数据；CAS 探测不推进 epoch，教务探测只认正向成功标记。（认证侧细节：`@docs/agents/networking-auth-security.md`「前台认证恢复与定时刷新」。）

---

## 3. 课表隐私与恢复

`ScheduleService` 只对主课表 POST 使用 `AcademicAuthGuard`，学期 GET 与调课 POST 不追加 OCR；自动回退上学期不会取得第二轮 guard/OCR。课表缓存（含首页投影）必须有当前已验证的正方 owner 才可展示，不从 `_lastStudentId` 或旧 prefs 复活；同账号重登、登出和换号的迟到结果不得覆盖新会话。单 storage key 整 map 的写入仅保证同 isolate 串行，不宣称跨 isolate 原子性；只读课表 POST 的有界再查询尚未做服务端幂等性设备验证。

课程详情弹层（`schedule_course_cell.dart`，经 `showGlassModalBottomSheet`）：拖拽把手画在玻璃表面内（§1.4），内容区上内边距 8 把标题与把手隔开；`test/features/schedule/schedule_course_detail_sheet_test.dart` 守住把手 / 标题布局。

特定日期课程编辑（`ScheduleDateOverride` 的 UI 面）：长按**本周**课程块进入编辑模式（`HapticFeedback.mediumImpact` + iOS 式抖动，共享一条 `AnimationController` 周期驱动、按课程 FNV-1a 相位错开；`AppMotion.reduced` 时不抖动、改主色描边高亮）；非本周灰块绝不参与。编辑模式下 `PageView` 锁 `NeverScrollableScrollPhysics`、顶部提示条 +「完成」，`PopScope` 先退编辑再退页面。交互三条写路径归一到 `widgets/schedule_date_override_editing.dart::buildCourseEditOverride`：①编辑模式拖拽落点（网格内 `GestureDetector` 长按拖动——**坑：块内 `InkWell` 的长按必须随编辑态关闭，否则先入竞技场赢掉外层拖拽**；落点列号 0..6→星期 1..7、行号 0..12→节次 1..13，保持原节数跨度）；②编辑模式点击块 / 详情弹层「调整此日课程」打开 `schedule_course_edit_sheet.dart`（`AppDropdown` 星期 / 开始节 / 结束节 + 地点 / 老师 `TextField`）；③详情弹层与编辑弹层共用「快捷回退」→ `revertDateOverride(id)`。已命中的课显示「已调」徽标；编辑已移动过的课保留 `source*` 只改 `target*`（去重靠 `sourceSignature`）。持久化走 `_persistWriteChain`：widget 测试里 `SharedPreferences` 通道写只在**真实事件循环**完成，`tester.pump` 不够，须 `tester.runAsync` 冲刷（见 `test/features/schedule/schedule_edit_mode_test.dart` 的 `flushAsync`）。

首页假期态：`resolveHomePresentation` 把法定节假日（`lib/core/semester/china_public_holidays.dart` 静态表，国务院年度安排，**每年 11 月发布后需手动追加次年**，表外年份不猜测）当天视为无课（今日列表与下一节课扫描都跳过），调休上班日不在表内、交给调课规则；另由课表推断「停课日」（权威课表当天原本有课但被调课/停课规则全部取消）。今天放假且明天不上课时 Hero 为 `HomeHeroKind.holiday`：只有 kicker（法定节假日「国庆节 · 放假中」，停课推断为「放假中」，`HomeHeroPresentation.kicker` 覆盖默认值）+ 轻松大字（法定假期首日用节日问候，其余按日期轮换且同一天稳定；`headlineLarge` 32 与课程 Hero 同档，第一个「，」后换行），**不写复课日期、不提示何时有课**；Today 段落同样**不预览之后的课**（`_resolveTodayPresentation` 对 holiday 直接返回当天空列表），也不再出现下一节课提醒——只有「明天就有课」（`nextCourseLabel == '明天'`）时才回到 `nextCourseUpcoming`，即下一节课提醒只在复课前一天出现。假期判定只在已有课表数据且在扫描今天时进行。Today 段落为空时首页只保留一段段间距（不是两段）。首页环境行为「第 N 周 · 10月2日 周五」（周次在前、日期在后；未开学无周次时只剩日期）。个性化「今日全部课程」只决定 Today 行数上限（开 6 条 / 关 3 条）：**已结束的课两种模式都不显示**，`HomeTodayCourseRow.isDone` 目前不会被放入列表。依赖真实时钟的 widget 测试须置 `debugChinaPublicHolidaysOverride = const []`。

共享纯函数（自 `features/schedule`、`features/exam` 下沉到 `lib/core/academic/`）：课表 / 考试模型、`AcademicRequestException`、`postZhengfangQuery`（成绩 / 考试共用的正方 query POST）、`buildEffectiveWeekCourses`（周课程展开纯函数，课表页与日历投影共用）。新代码从 `core/academic/` import，不要在 feature 内重建这些模型或重复实现正方 POST。

---

## 4. 课表日历同步（Course calendar sync）

`lib/core/calendar/` 持有 MethodChannel facade（`MethodChannel('edu.zjxu.jxucampushub/calendar_sync')`）、纯 DTO 与按账号/授权批次预持久化的私有 ledger（单 JSON storage key、同 isolate 串行）；原生实现 `android/.../platform/calendar/`。默认关闭、**仅前台**（不在 WorkManager 后台引擎注册、不后台自动登录），只投影当前已确认学期且开学日与 `snapshot.termContext` 同属该学期的事件；事件按每次课独立（非 RRULE）以便调课重算，默认课前 20 分钟提醒（设置页可调，`CalendarReminderSettings` 单整数持久化；改动后前台协调器下一轮 diff 按新值 upsert 已归属事件）。归属标记（CUSTOM_APP_URI）只含随机 opaqueId，不含学号/课名/业务键（`CUSTOM_APP_PACKAGE=packageName`，`CUSTOM_APP_URI=jxucampushub://calendar-event/<随机 opaqueId>`）；事件标题 / 地点可包含课程名；事务顺序为 `persist pending(random opaqueId+businessKey+generation+calendarId) → native batch → persist committed eventIds`，重启按 `CUSTOM_APP_URI` 查询恢复未完成批次，pending 在失败/拒绝时保留。仅当当前已验证教务学号与绑定账号**不同**（真正换号）时才**暂停同步（落盘 `paused`）并保留原账号已写入事件**；教务登出 / 会话过期 / 冷启动尚未 `restoreSession`（无已验证身份）**不暂停**，持久态保持 `enabled`、绑定与事件保留，仅进入派生的「等待身份」（`CalendarSyncControl.isWaitingForIdentity`，不落盘；设置页开关保持开启，副标题「等待登录教务系统后继续同步」），期间不写系统日历，同学号重登自动继续；旧账本保留至用户明确关闭同步时才遍历清理并报告删不掉的项目；同账号重登不暂停但旧批次结果不得写新批次账本。

控制层 `CalendarSyncControl` / `CalendarSyncControlStore`（`lib/core/calendar/calendar_sync_control.dart`）默认 `off` 零写入，仅用户显式 `enable` 后绑定已验证正方 owner + 目标日历（单 JSON key；读盘损坏失败关闭为 off）；`pauseIfOwnerMismatch` 仅在当前已验证 owner 非空且不同于绑定 owner 时暂停并保留全部旧账本（空/缺失 owner 不暂停；同账号重登恢复，含旧版本因登出落盘的 `paused`；任何身份/操作代际变化都推进 generation，跨 await 旧结果不落账本）；`reconcilePending` 用 `queryOwnedEvents` 把核验到的 eventId 只补记回**原批次**（不晋升 active）；`disableAndCleanup` 先阻断新写入再遍历全部 owner/批次，只对确认删除项 `removeEntries`，残留按 notDeleted / 权限拒绝 / 日历不可用 / pending 未复核如实报告，绝不 `clearAll` 假装清干净。Issue #48 遗留清理另加 `scanLegacyOwnedEvents()`（**只读**扫描 → `CalendarLegacyCleanupScan`，不改 provider、不改控制态以外的数据）、`cleanupLegacyOwnedEvents(preview)`（**只接受与最近一次扫描同一个对象实例**，否则 `invalidPreview`；只删重新核验过的精确 `(calendarId, opaqueId, eventId)` 三元组）、`dismissLegacyCleanupPreview(preview)`（非确认退出时释放预览，不删任何东西）与 `setBeforeCleanupDrain(...)`（清理前让协调器 `stopAndDrainForCleanup` 停写并排空在途批次）。DTO 与失败枚举在 `lib/core/calendar/calendar_legacy_cleanup.dart`（由 `calendar_sync_control.dart` re-export）。

`lib/app/calendar_event_projector.dart` 是纯投影 `projectCurrentTermCalendarEvents`：只读已验证当前学期课表快照 + 已确认学期/开学日/now，经 `buildEffectiveWeekCourses` 展开 20 周为每次课事件（Asia/Shanghai 固定墙钟，businessKey 只留私有账本，不触 provider/网络/凭据，不生成 opaqueId），任何不可证明情况抛 `CalendarProjectionException` fail closed、调用方据此不做差量删除。清理只删 `calendar_id + owner + URI` 三元组命中的自有事件，返回 `deleted/notDeleted`，用户把事件移到别的日历时按未删返回、不谎称清干净，绝不删除日历行或其他事件。

`lib/app/calendar_sync_coordinator.dart` 已由 `lib/main.dart` 在**主引擎前台**启动（`runApp` 后 `start()`；监听正方身份 / `CampusDataChangeBus.revision` / 学期开学日 / 控制态 / 生命周期，不注册 WorkManager、不后台自动登录），只读 `CurrentTermResolver.knownCurrentTerm`（无网络解析、不日期 fallback）与当前已验证 owner 的 `ScheduleService.preferredSnapshot`（无已验证 owner，即 `!isLoggedIn` 或空白时 `_run` 返回 `noWork`、不写日历）；每个 await 后复核 token+前台+身份+`canWriteFor`，先 `reconcilePending`（仍有 pending 不差量），新增走 `beginPendingBatch → upsertEventBatch → commitBatch`；**只差量删除当前学期**本 App 陈旧事件，换学期/历史学期课程保留至用户明确关闭时由 `disableAndCleanup` 全 owner 清理。`features/settings/` 的「课表日历」开关仅在 Android 展示（开关 / 目标日历选择 / 遗留清理预览，只调 core 控制门面）：开关关闭走**只读扫描 → 预览 → 用户确认**（`CalendarLegacyCleanupPreviewSheet`，`features/settings/calendar_legacy_cleanup_dialog.dart`），无删除按钮时不落任何写入，非确认退出对同一预览对象调 `dismissLegacyCleanupPreview`。

**遗留清理 UI（Issue #48）**：关闭开关先 `scanLegacyOwnedEvents()`，扫描会把控制态落到 `cleanupPending`（**不删任何日程**，用户关掉开关但未确认 = 无删除）；预览只对 `writable == true` 的可删候选展示删除按钮，`dismissible` / 归属未知 / 只读一律不给删除、如实标「未确认范围」。确认才 `cleanupLegacyOwnedEvents(scan)`；`complete == false` 或结果 `residualCount > 0` 文案为「清理未完成；仍有未能确认的范围」，禁止写「0 残留 / 全部清理」；扫描过期（`invalidPreview`）提示「扫描已过期，请重新扫描」。**存在不可删的自有事件**（只读 `writable == false` 或归属未知 `writable == null`，且 `ownedCount > 0`）时额外显示手动处理指引：只读 → 在系统日历查看 / 恢复可写权限 / 联系日历提供方；未知 → 「重新授权或确认日历可访问后，再扫描」（**不承诺**一定可写）；并说明同步保持关闭直到重新扫描确认遗留已解决——本页只如实说明，**不代**只读日历删除、**不承诺** App 内一定能删。core 修复后**不完整预览不得收敛回 `off`**（即使已知残留为 0），预览 reason 以 typed `failures` 上报（`aborted` → 「操作已中断」、`ledgerUnavailable` → 「本地记录读取失败」）。正文（标题 / 原因 / 日历行 / 脚注 / 指引）同处一个有界 `ListView.builder`：`shrinkWrap` 按需构建、日历数由 core 收敛（≤ 300），窄屏 + 2 倍字号时正文整体滚动、动作行固定底部（不 `RenderFlex` 溢出），不显示任何原始 `calendarId` / `opaqueId` / 学号 / 课名，日历名不截断、按钮 ≥48。扫描态（`cleanupPending`）下显示「扫描遗留日程」入口，重新扫描直接以新预览替换旧预览。

**OPEN / NOT VERIFIED**：设备 provider 端到端安全 gate 仍未完成，不得宣称已上线；设备 fixture `integration_test/calendar_sync_provider_test.dart` 只是合成 provider 契约自检（仅 `.dev`、合成课程 + 随机 opaqueId），不是真实账号/真实课表端到端验收。Issue #48 遗留清理的 UI 与 Dart 层单测（`test/features/settings/calendar_legacy_cleanup_ui_test.dart`、`calendar_sync_settings_test.dart`）已通过、core 原生 debug 构建已成功，但**真机 provider 删除 / 权限拒绝 / 只读日历**仍未设备验证。平台通道契约见 `docs/agents/platform-channels.md`；阶段进度见 `.slim/deepwork/calendar-course-sync-2026-09-23.md`。

---

## 5. 校园卡 / 电费 / epay100

- epay100 共享网关 `lib/core/epay100/epay100_gateway.dart`（`Epay100Gateway`，隐藏 WebView 页面上下文发 RPC；电费查询与一卡通付款码共用）。会话绑定统一认证账号 + auth-epoch：登出/切账号/同账号重登即销毁会话并定向清 epay token/client_uuid（不清全局 Cookie），旧 epoch 迟到结果一律拒绝；禁止原生 dio 直连。调用方直接 import core（旧兼容 shim `features/dorm_electricity/epay_electricity_gateway.dart` 已删除）。协议见 `docs/dorm-electricity-epay100-api.md`；完整约束见 `@docs/agents/networking-auth-security.md`。
- CAS captcha loading has a 20-second preparation budget, transport cancellation, and no redundant direct-only probe. Campus-card balance is fetched through the shared `Epay100Gateway` RPC `app.yktservice.getBalance` (same hidden epay100 session as dorm electricity / payment code); the interactive statement page still uses `CampusCardService.prepareStatusPage` through protected WebView's `prepareAuthenticatedUrl`: gateway first, target CAS second, then direct/WebVPN URL selection. Network-unknown failures and an unbound portal (C900901) preserve cached balance and offer retry; only explicit auth expiry (`EpaySessionUnavailableException`) clears it.
- 校园卡用本次 `selectedMode` 构造 URL，不读全局 `ZhengfangAuth.mode`（选路见 networking 文档）。
- 校园卡页「最近账单」内嵌区块（2026-11-19）：余额读数与动作格之间，原生展示近 30 天流水预览，不再必须点进 H5。数据经 `CampusCardService.fetchBillPreview` → epay100 RPC `app.portal.getBillList`（`startDate`/`endDate` 为 `yyyyMMdd`、间隔 ≤31 天硬限、首条为最近），取首页前 4 条；**`app.yktservice.getBill` 对本账号返回「虚拟卡交易流水禁止查看」（服务端限制，勿再试）**。service 侧为纯内存缓存（不落盘，TTL 5 分钟），owner 归属校验 + 采纳侧 owner/revision/durable epoch/fetch 序号守卫，身份通知随余额同批次清空；页面局部 `setState` 三态：骨架行（静态 `SkeletonBox`，非无限转圈）/「近 30 天无交易」/「账单加载失败 + 重试 + 去 H5 查看」，失败不升格为登录问题；`type==1` 或名目含「充值」按充值渲染（「充值」PlainTag + tertiary 金额色），行与「更多 ›」均进受保护 H5 完整账单，下拉刷新余额与账单同刷。分页未接（预览只取第一页）。
- 身份读取统一用 `UnifiedAuthService.instance.verifiedAccount`（校园卡 / 畅行嘉大 / 电费后台已采用），不要再各自从保存的凭据或 CAS Cookie 猜账号。
- 付款码页（`campus_card_payment_page.dart`，2026-11-18 精简）：AppBar 仅标题 + ⋯（PopupMenuButton，单项「旧版备用码」，运行时 push `CampusCardFallbackPaymentPage(routeObserver: appRouteObserver)`，无命名路由；「官方网页」入口已删）。内容区只留学工号 / 二维码卡 / 手动刷新 / 忘记密码；防御性提示文案已移除。`campus_card_fallback_payment_page.dart`（旧版备用码）文件保留，入口在 ⋯ 菜单内；绑定流程的「前往官方付款页」保留。旧版备用码校外经 WebVPN 代理兜底，`EcardService` 在直连发生传输错误且网关会话就绪后重试一次。`appRouteObserver` 是 `RouteObserver<PageRoute>`（非 ModalRoute）：PopupRoute/DialogRoute 不算遮挡，否则点开 ⋯ 菜单就会把付款码清掉重拉。

---

## 6. 教务处通知同步 / 详情 / 搜索

**同步闭环**：教务处通知同步在 `lib/core/notice/`（三态抓取协议，抓取经 `CasAuthBroker.getResource` 逐跳建立 CMS Cookie + 独立锁文件的状态存储 `NoticeSyncStore` + 待播报队列状态机 `NoticeSyncService`，唯一入口 `sync(trigger)`）；`features/notice/` 只剩 UI 与 `notice_background.dart`。通知中心与首页经 `NoticeSyncStore.instance.unreadSummary`（ValueListenable）消费未读，跨 isolate 一致性靠 store 的 `reload()`（冷启动 / resumed / 进入通知中心）。设计文档 `docs/notice-sync-prd.md`。公告正文必须经 `warmUpAsResource` 走 `getResource`（20 秒总预算 + 到期取消 Dio），资源 URL 不是 CAS service。三个教务处服务（同步 / 详情 / 搜索）共用 `lib/core/notice/jwc_html_fetch.dart` 的 `getResource` 抓取与三态结果（`JwcHtmlOk` / `JwcHtmlAuthRequired` / `JwcHtmlUnavailable`），新增教务处抓取先复用它。后台会话过期时的 CAS 自动恢复见 `@docs/agents/networking-auth-security.md`「后台自动登录」。

**公告详情原生阅读页**：jwc.zjxu.edu.cn 无移动版（`/m/`、`/wap/` 404，页面无 viewport），`isJwcNoticeDetailUrl` 命中的详情默认进原生阅读页 `/notice-detail`（`features/notice/notice_detail_page.dart`）：`core/notice/notice_detail_service.dart` 经 `getResource` 抓取（20 秒预算，不落盘缓存），`notice_detail.dart` 纯解析标题/发表时间/段落（缩进、加粗、红字强调、链接）/图片/表格/附件；表格解析成带起始坐标与 `rowspan`/`colspan` 的单元格（占用矩阵 + 行列/单元格上限 + 冲突与畸形跨度检查，`th` 表头语义保留，嵌套表格判为不支持），原生页面用有界自绘布局（固定列宽 + 逐格测量行高 + `Stack` 定位 + 自绘网格）真实还原合并单元格与单元格内换行，窄屏局部横向滚动；结构不认识 fail closed 为「查看原网页」（旧受保护 WebView extras），仅嵌套 / 畸形 / 超限等明确不支持的表格才回退原网页；附件 `DownloadAttachUrl` 需 jwc JSESSIONID，经 `SystemDownloader.enqueue(cookieHeader:)` 注入统一认证 CookieJar 的 Cookie。**NOT VERIFIED**：仅离线 fixture 与 12 篇真实页面本地解析验证，未做设备端到端验收。

**通知中心视觉**：列表用 `PlainListGroup` squircle 分组卡（`notification_center/notice_group_section.dart`：灰色小标题 + 计数），校园公告分「未读 / 已读（无未读时为「最近」）/ 更早（在线分页）」，实践通知与搜索结果同样成组；卡内行不画分隔线。

**通知中心搜索**：本地收件箱匹配（「最近通知」）之外，`core/notice/notice_search_service.dart` 调教务处站内全文检索 `sousuo.jsp`（GET，`newskeycode2`=Base64(UTF-8 关键词)、`range=0` 精确、`order=1` 时间倒序、`currentnum` 翻页，每页 10 条，覆盖标题+正文全部年份；同样经 `getResource`，20 秒预算，不缓存、不记录关键词），`features/notification_center/campus_notice_site_search.dart` 500ms 防抖 + generation/CancelToken 丢弃旧结果，未登录给统一认证登录入口；模板标识 `table.listFrame`+`#orderSelect` 缺失 fail closed。**NOT VERIFIED**：仅离线 fixture + 模拟器校园网实测。

### 6.1 通知渠道与优先级（2026-11-18 重组）

`lib/core/notification/app_notification_service.dart`。横幅（high importance）白名单仅两类：**二课堂抢课命中/结果**与**登录失效**；其余全部 default/low，课表日历提醒走系统日历不在此列。渠道按业务划分不合并（保住用户既有渠道设置）；Android 不允许改已建渠道 importance，故降级渠道一律新建 id：

| 渠道 ID | 用途 | 重要性 |
|---|---|---|
| `second_classroom_activity_reminder` | 二课堂订阅命中/报名结果 | HIGH（原 id 不变） |
| `auth_alert` | 登录失效提醒（自 `jwc_notice` 拆出，`notice_sync_service.dart`） | HIGH |
| `jwc_notice_v2` | 教务处通知 | DEFAULT（旧 `jwc_notice` 常量 deprecated，已建渠道无法降级） |
| `dorm_electricity_alert_v2` | 寝室电费提醒（前台即时 + 后台每日排期） | DEFAULT |
| `jxu_low` | 预留后台琐事 | LOW/MIN |
| `app_update`（Kotlin） | 下载/更新完成提示 | DEFAULT（老设备上已建渠道无法降级） |

统一发送入口 `showAppNotification(..., priority:)` 按 high/normal/low 路由渠道，原三个专用方法保留为薄封装。已排期电费提醒在下次身份对账时以相同通知 id 重排到新渠道。

---

## 7. 受保护 WebView 与 WebView 下载

- Protected WebView never hands the CAS H5 login page to users: prepare/warm-up results and navigations hitting `/cas/login` (including WebVPN-proxied `webvpn.zjxu.edu.cn/.../cas/login`) are cancelled into the native `AuthRequiredView`/login modal; resource pages stop after one automatic bounce retry (no auto-prompt loop while a local session exists) and must not clear the global CAS session on bounce. WebView quick fill is Zhengfang-only — unified-auth/一卡通 recognition, credential loading and the「一卡通快速填充」UI are removed.（详见 networking 文档。）
- WebView downloads: `WebViewPage`'s `onDownloadStartRequest` routes attachments through `SystemDownloader` (`lib/shared/widgets/system_downloader.dart`) to Android `DownloadManager` via JNIgen direct call (`DownloadChannelHandler.enqueueDownload`). The system download process does not share the WebView cookie jar, so the target URL's cookies + current page as `Referer` are injected as request headers; on API < 29 the destination falls back to the app-external dir to avoid `WRITE_EXTERNAL_STORAGE`. POST/blob-based downloads cannot be reproduced and are not supported.（契约见 platform-channels.md。）
- WeChat links: `WechatLauncher.openUrlDetailed` returns a structured `WechatLaunchResult` (`launched`/`not_installed`/`unsupported_url`/`no_handler`/`launch_failed`/`channel_unavailable`) plus a `sanitizedUrl` with one-time auth params (`ticket`/`code`/`state`/`oauth_token`/`auth_code`) stripped by `sanitizeWechatShareUrl`; `openUrl` stays as a bool `isLaunchRequested` wrapper. Native `WeChatLaunchPlanner` only fires public `ACTION_VIEW` (exported-checked via `resolveActivity` + `activityInfo.exported`; `SDKWebViewUI`/`WebViewUI` internal activities are no longer targeted). `CampusActionExecutor.executeWechat` treats `launched` as request-sent only — never page-load success; `noHandler` auto-copies the clean link regardless of the auto-copy flag. All callers offer link copying; recharge launch failures auto-copy with clipboard failure feedback.
- 微生活（`micro-life.open`）/ 校务服务（`one-stop-service.open`）已不再有独立页面，统一由 `CampusActionRegistry` 的 `RouteActionTarget('external-webview', extra: {...})` 承接（微生活为应用内普通 WebView；校务服务为 `requireUnifiedAuthProtection` + `warmUpAsResource` 的受保护 WebView）。`RouteActionTarget` 带 `extra`，`AppActionDispatcher` 与快捷方式冷启动挂起分支均用 `pushNamed(routeName, extra: target.extra)` 透传。

---

## 8. 体测成绩（Physical test）

`/physical-test`，`lib/features/physical_test/` 是原生，不是 WebView：`PhysicalTestService` parses the current (`healthscore`) and historical (`scoreTotal` / `scoreDetails`) score HTML; `CasService.physicalTest` registers `http://jkjy.zjxu.edu.cn/weixin/login.jsp` and WebVPN routes via the `jkjy.zjxu.edu.cn` host mapping. The menu page and historical detail GETs go through `CasAuthBroker.getResource` (resource URLs, never `CasSession.ensure`); the `/spQuery` POSTs use the unified-auth Dio against the same resource URLs rebuilt per selected mode, both detecting bounces with `CasAuthBroker.isCasLoginExchange`. Identity (hidden `stuNo` / `schoolid`) comes only from the menu page; historical detail links must pass the same-origin/identity whitelist and are rebuilt from trusted params. Auth bounce gets exactly one recover-and-retry (second bounce → `CasAuthExpiredException`, no global-session clearing；一次恢复重试由 `CasRoutedAccess.withRecoverOnce` 实现，畅行嘉大同样使用); account/auth-epoch changes clear the cache and drop late results. **NOT VERIFIED**：验证仅浏览器抓包 + 脱敏 fixtures + 离线测试，未做设备端到端验收。（更细的约束见 networking 文档与 testing.md。）

---

## 8a. 学业情况（Academic progress）

成绩页「学业进度」分段（`GradesPage(initialView: GradesPageView.progress)`；旧路由 `/academic-progress` 与 action `academic-progress.open` 直接打开该分段），`lib/features/grades/progress/` 原生替代正方「学生学业情况查询」H5（gnmkdm `N105515`）。协议见 `docs/academic-progress-xsxyqk-api.md`。一次查询 = GET `xsxy/xsxyqk_cxXsxyqkIndex.html`（`#alertBox` 统计 + 8 个隐藏参数 + inline script 生成的学分要求树）+ 对每个末节点串行 POST 课程明细（`jdkcsx=1` / `qtkcxfyq` → `xsxyqk_cxJxzxjhxfyqKcxx.html`，课程组 → `xsxyqk_cxJxzxjhxfyqFKcxx.html`），全部经 `AcademicAuthGuard.guardWithSession`，课程请求中途 epoch 变化即整份作废。树解析按节点代码段（`if($("#ul{父}").size()==0&&'{父}'!='')` 开头）取首个属性串，结构不认识返回 `null` → fail closed，不猜。私有缓存 `academic_progress_private_cache_v1`（`PrivateOwnerCache`，15 分钟，owner+epoch 校验）；不在暖启动恢复，由页面首次进入时 `restoreCache()` 后先展示磁盘缓存、再按 TTL 决定是否联网。`#alertBox` 姓名、根容器学号不进入模型。嵌入视图 `AcademicProgressView` 不自带 Scaffold，AppBar 按钮经 `AcademicProgressViewState.buildAppBarActions()` 交给宿主，`onChromeChanged` 通知宿主重建；不可见时不自动弹登录框。页面只保留两项：顶部 `DetailReadout`「主修平均学分绩点」（取 `summary.gpa` 原文，缺失时显示 `--`，绝不用本地 `computeGradesSummary` 猜算或填 0）+ `RefreshStatusLine` + 一行口径说明（教务培养方案口径，与「课程成绩」按所选学期计算可能不同），下方 `Expanded + ClipRect` 铺满剩余视口的培养方案 Graph（`requirement_tree_canvas.dart`：纯函数 `layoutRequirementTree` 从左到右排布，节点高度随系统文字缩放放大以免大字号溢出；`InteractiveViewer(constrained: false)` 可拖动 / 缩放、平移受树边界限制，最小缩放 = 整树放得下；节点与校园卡动作格同色同描边（`surfaceContainerLowest` + hairline）但不用 `AppTileSurface` 真实模糊；画布不放进可滚动列表以免手势冲突）。已删除旧的平铺课程列表 / 状态筛选 Chips / 四格门数瓦片 / 列表-树状图切换；点末节点经 `AppFeedback.sheet` 仅展示该节点的要求 / 已获学分与课程名称 + 修读状态，不复刻完整成绩页（不显示成绩 / 补考 / 重修数字）。**NOT VERIFIED**：仅 WebVPN 形态抓包 + 假数据 fixture + 离线测试；直连形态、`cxcyqkxfyq` 有数据、XDZT 5–10、GPA 明细 / 修读详情弹窗未覆盖，未做设备端到端验收。

### 8a.1 「导出给 AI」（Issue #88）

入口：**「我的」页「导出给 AI」磁贴**（`_MyTile`，与「设置」同款）→ 独立页 `/ai-export`（`_appRoute`，`lib/features/ai_export/`）；成绩页不再有导出入口（单一入口）。导出功能本身**只依赖 core/shared**，各模块的取数来源由 `lib/app/ai_export_sources.dart` 注入（`buildAiExportSources()`，`_allowedFeatureEdges` 未增）。

- **用途预设**（顶部单选分段）：「学业规划」= 学业进度 + 成绩（全部学期，含分学期汇总绩点）；「近期安排」= 课表 + 考试 + 第二课堂 + 近 30 天教务处通知（仅标题 / 日期 / 栏目 / 链接，**无正文**）；「全部」= 全部七个模块（含体测），打开页面默认选「全部」即**默认全勾**。下方每个模块一行勾选清单（`PlainListRow` + 行首 `Checkbox`，整行可点切换，未勾行标题降灰），勾选变化实时联动预览，勾选与预设不一致时分段变为未选中（自定义）；仅剩一个勾选时该框禁用（至少保留一项，页面层强制，控制器层不设限）。
- **「给 AI 的背景说明」**（每份导出开头，`export_background.dart`）：学校 / 导出日期 / 当前学期与教学周（`CurrentTermResolver.knownCurrentTerm`，无则按日期推算并标注；周次来自 `SemesterCalendar`）、绩点口径、课程性质与考试性质原文统计、各模块新鲜度与缺失模块。**只陈述应用逻辑与本次数据可推出的事实**：教务逐门给出「绩点」列，应用**没有也不使用**百分制 / 等级制到绩点的换算表；等级制只列「本次数据观测到的 等级 → 绩点」；应用汇总绩点 = Σ(绩点×学分)÷Σ学分，仅绩点 > 0，含补考 / 重修记录、不做去重（教务官方口径可能不同）；课程性质含义「以教务为准，应用不解释」。第二课堂明确「已报名 ≠ 已签到 ≠ 已认定学时」，「标称学时」列只是活动标称学时，应用无法得知学校是否已认定。背景说明里引用的字段一律用 Markdown 里读者能看到的列 / 段名（「绩点」「缺口」「子节点关系」「整学期课表底稿」「第 N 周有效课表」「标称学时」），不出现 JSON 字段名。
- **各模块来源**：成绩 `GradesService.cachedGrades` / `fetchGrades`（服务按 `showCount=100` 逐页翻页至短页，至多 `maxPages`=10 页；条数触及 `maxEntries`=1000 则导出标「仅前 N 条，可能不全」部分结果；若服务端忽略 `currentPage` 而重复返回同一页，只留一页、**无法**判为截断，未做设备验证）；学业进度 `AcademicProgressService.cachedReport` / `fetchReport`；考试 `ExamService.cachedExams` / `fetchExams`（当前学期）；课表 `ScheduleService.preferredSnapshot()` / `loadScheduleSnapshot()`，用 `buildEffectiveWeekCourses` 给出当前周与下一周**已应用调课**的有效课表 + 整学期底稿；体测 `PhysicalTestService.peekCachedSnapshot()`（只读内存缓存，不论 TTL）/ `fetchSnapshot`；教务处通知 `NoticeSyncStore.reload()` 收件箱 / `NoticeService.fetchNoticesRaw`（至多 6 页，不写同步状态；列表有置顶 / 补录混排，**不按日期提前停止**，取回后再统一筛 30 天窗口；只有翻到站点最后一页才算覆盖完整，中途某页失败或页数预算用尽仍有后续页则标「部分结果」并保留「重新获取」，窗口内为空时不写「没有通知」；本地收件箱读取路径同样标部分结果，因其只含同步到的最新通知、不能证明覆盖完整窗口）；第二课堂**无本地读取**（活动缓存按查询存放且不含账号，无法证明归属），只现取：`SecondClassroomService.searchActivities`（状态「全部」按即将开始排序，至多 6 页 × 50 条，超出如实标注），筛 `isRegistered` 且未结束。
- **按需获取**：打开页面只读本机已有数据，**不自动联网**。每个所选模块一行（`PlainListRow`）显示状态：已获取 / 已过期（「刷新」，强制刷新）/ 未获取（「获取」）/ 获取中（进度）/ 需登录（「去登录」）/ 失败（原因 + 「重试」）。获取走各模块**既有**服务与鉴权守卫（`AcademicAuthGuard` / `CasAuthBroker` 路径），单模块失败不影响其它模块数据。**导出页永不自动登录**：未登录直接「需登录」、不发请求；「去登录」只是用户点按后复用既有登录弹窗（教务 / 统一认证），第二课堂（微信授权）则打开第二课堂页；登录成功后仅获取该模块。注意：「获取」与对应模块页的刷新走**同一条服务 / 守卫路径**，因此服务内部可能像这些页面一样对**已有**会话做静默续期（含 `AcademicAuthGuard` 的恢复），导出页不额外增减；导出页自身**绝不发起全新登录**。
- **归属与隐私**：记录类逐字段白名单映射（`lib/app/ai_export_sources.dart` 与 `export_model.dart`），**不整体序列化**业务模型；输出不含学号 / 姓名 / 凭据 / 支付信息。学业 / 统一认证两个登录域各自绑定当时的已验证账号，账号切换或登出立即清空该域全部已载入数据（先清后读，读取器自带 owner 校验）并提示一次；身份快照同时包含各登录域的**会话修订号**（`ZhengfangAuth` / `UnifiedAuthService.sessionRevision`），**同账号重登**也会清槽并重读本机缓存（不弹「账号已变化」提示）；在途获取以「域代」校验，迟到结果丢弃——仅同账号续期 / 重登导致的丢弃（获取自身经守卫静默续期也会推进修订号）会用新会话自动重取**一次**，换号 / 登出不自动重取；第二课堂无账号标识，任一登录域变化都清空，且只存在于页面内存。
- **预览与输出**：底部「预览」小节把 `_content` 交给 `flutter_markdown_plus` 的 `MarkdownBody`（`selectable: true` 整块可选中复制，样式接 AppTypography/主题色，表格真渲染成 `Table`），264 高内嵌滚动 + 右上角「放大预览」图标打开全屏只读页（同一渲染组件 + AppAppBar 返回）。注意 `material_ui` 的 `SelectableText` 与 `package:flutter/material.dart` 同名不同类，flutter_markdown_plus 用后者，测试里不能用 `is SelectableText` 断言（走 `EditableText.controller.text` 取纯文本）。复制 / 保存（`学业数据导出_YYYYMMDD_HHMM.md`）/ 分享仍是**原始 Markdown** `text/markdown`（用户决定：不提供 JSON / CSV，页面无格式选择器与 CSV 模块选择），序列化沿用 `ExportText`（Markdown 单元格转义，缺失显示 `—`），未获取的模块以「未获取」段落明确标注、不用空表伪装。系统分享经 `share_plus 12.0.2`（精确版本，仅用户点「分享」时调用），以文本分享；`ShareResultStatus.dismissed`（用户取消）**不算成功**、不提示。
- **未做设备端到端验收**：Android Sharesheet / FileProvider 临时文件、目标 App 对 Markdown 的解析、第二课堂 `sfbm` / `sfqd` 标记语义（`status=全部` 查询的实际返回与分页量）、体测 / 通知 / 课表在真实校园网下的联网获取均未在设备上确认；不含校园卡流水、电费、图书馆与通知正文。

---

## 8b. 性能诊断（离线帧时仪器化，Issue #49）

设置页性能守卫：`CalendarReminderSettings.load()` 每次仍读取并消毒本地值，但仅首次加载或有效值变化才通知协调器；同值恢复不应触发 Provider 查询 / upsert。Android 日历通道把 Provider I/O 放到串行后台 TaskQueue，权限 UI 留主线程，细节与主机回归见 `platform-channels.md`。模拟器对照记录见 `../perf-cold-start-settings-results.md`。

`lib/core/perf/` 三个模块 + `lib/features/settings/performance_diagnostics_page.dart`。

- 开关：编译期 `bool.fromEnvironment('JXU_PERF_DIAGNOSTICS')`（默认 false）。未启用时
  `关于` 页入口整行不出现，路由 fail closed（只显示「性能诊断未启用」，无开启开关）。
  **不**靠 `kDebugMode` 自动开。
- 采集：只在显式 `start()` 后注册 `SchedulerBinding.addTimingsCallback`；上限 5000 帧 /
  60 秒；退后台（paused/hidden/detached）停止；站内导航不停止（App 级单例，页面 dispose
  只注销界面监听）；不请求新帧、不建持续 ticker、不逐帧 `setState`。
- 时间戳：起点之前的迟到批次丢弃并计数；每次运行唯一 epoch，重启后旧回调按 epoch +
  时间戳丢弃，避免上一场景的帧混入。
- 统计：`p50/p95/p99/max`（nearest-rank）+ 固定 8.333 ms 预算的超预算比例，标签写死
  「超过120Hz理论间隔比例，非系统掉帧总数」。`totalSpan` = vsync→光栅结束的流水线跨度，
  不是 `build + raster`，也不是 GPU 真实耗时。
- 隐私：只含固定场景 id / 时长数字 / 元数据白名单；不联网、不读 `AppLogger`、不含
  身份 / URL / 课表 / 日历 / 通知 / 日志；设备型号、Android SDK、Impeller 后端、GPU、
  温度记为 `unknown`（未引入 `device_info_plus`，不猜测）；Flutter 版本是配置基线常量。
- 导出：应用私有目录 `perf_diagnostics` 固定 3 槽轮转（`perf_diagnostics_1..3.{json,csv}`），
  原子写；剪贴板复制为用户主动动作；文件目录其它应用不可读，跨设备用复制。**采集中禁用
  导出 / 复制**（结果区标注「最近一次已完成」，避免把上一次快照当成当前场景）。
- **诚实边界**：仅仪器化；真机 120 Hz / 骁龙 8 Elite 端到端未测；不宣称 120 FPS 达标或
  瓶颈已修复。详见 `docs/performance-diagnostics.md`。

---

## 8c. 第二课堂（Second classroom）

校内直连兑换并探测会话。校外遇到第二课堂的 WebVPN 改道时，在网关代理路径上兑换 ticket，`/dekt/mobile/*` 沿用通过身份探测的路由及其 Cookie。

`lib/features/second_classroom/`：CAS service 固定 `https://twdekt.zjxu.edu.cn/dekt/`（`CasService.secondClassroom`），**不能**用 `/dekt/wx/index`（CAS 会签 ticket，但第二课堂不消费）。`SecondClassroomAuth` 独立完成 ticket 兑换与 `POST /dekt/mobile/index` 身份校验，清理范围限于 `twdekt` host-only Cookie 及第二课堂代理路径的 `SESSION`，不调用全局 `UnifiedAuthService.validateSession` / `markLoggedOut`，也不提交凭据。API 使用 `DioClient.instance.unifiedAuthDio`，不再使用正方 jar；页面登录入口复用 `showUnifiedAuthLoginModal`，未登录只显示「登录后查看报名状态」，微信跳转保留为降级。详情报名状态三态：`extend.sfbm=true` 或 `extend.hdbm` 非空 → 已报名（标签取 `hdbm.shzt.label`）；已认证但两者都为空 → 未报名；未认证 → 未知。`mobile/search.sfbm` 不可信（已报名活动也可能为 null），列表徽标**不**以它为准，改由 `mobile/wdhd` 的报名记录提供（页面在登录、详情报名/取消后、下拉刷新活动列表时静默联动刷新；`my` 学时与 `wdhd` 两路独立容错，单路失败保留另一路与既有状态并在「我的二课」顶部横幅提示）；`mobile/wdhd` 按 `page/limit` 分页逐页拉取（上限 20 页、按报名记录 ID 去重、分页元信息缺失按单页），其记录 `id` 是报名 ID、`hdjl.id` 才是活动 ID。协议、实测证据与未验证边界见 `docs/second-classroom-cas-auth.md`。

**关键词订阅与自动报名（2026-11-18 起）**：除旧的「按完整活动名」订阅（`second_classroom_subscriptions_v2`）外新增规则订阅——`second_classroom_matcher.dart` 把活动名规范化（去空格/标点/全半角/小写）后按子串包含匹配，订阅词按空白拆成多个 keyword **全部命中**才算命中（「经院 开跑」命中「经院学子 开跑啦」）；内置学院别名表（经院↔经济学院等），只订学院词可过滤学院开头活动。规则存 `second_classroom_rule_subscriptions_v1`，管理入口：第二课堂页 AppBar ⋮「关键词订阅规则」，或铃铛「订阅管理」弹层里的同名行（`second_classroom_rules_page.dart`）。命中检查复用现有前台 + WorkManager 每小时轮询路径（`checkRecruitingMatches`），通知走高优先级 `second_classroom_activity_reminder` 渠道，正文带命中关键词与课表冲突课程名（`second_classroom_schedule_conflict.dart`：活动时间 vs `CourseEntry` 节次经 `ScheduleSlotTimes`+`SemesterCalendar` 换算；冲突只提示不阻止）。

**自动报名已验证可用**（2026-11-18 主会话实测）：`POST /dekt/mobile/bm?hdId=N` 空 body、纯 `SESSION` cookie 鉴权、**不依赖微信**（SPA `data-wx=false`，bundle 无 openid/jscode）；服务端自带幂等校验（已报名/已截止活动返回 `code=-1` 拒绝，不会重复写入）。`SecondClassroomEnrollGateway`（`second_classroom_enroll_gateway.dart`）：prefs 开关 `second_classroom_auto_enroll` 默认关——关时命中只发通知、点按进详情页确认；开时命中走 `submit()`，pending/done/failed 三态按 `账号+活动ID` 存 prefs，提交后调 `detail.sfbm/hdbm` 二次核验，pending>15min 先核验再重试，接口异常不计尝试；`extend.sfthdmb=true`（需填报名表）的活动不自动提交、标记「需手动填表」走正常提醒；会话失效返回「请确认是否登录成功」先经 `SecondClassroomAuth` 重续一次。**黑名单**：`mobile/qxbm`/`qxdwbm`/`dwbm`（取消/单位报名）任何路径不得自动触发。已知限制：prefs 占位非跨 isolate 原子，极端并发下可能重复提交（由 detail 核验兜底）。

---

## 8d. 新手欢迎向导（Welcome flow）

`lib/features/welcome/welcome_page.dart`：4 页 PageView（连接校园身份 → 打开通知提醒 → 同步课程到日历 → 准备好了）+ 圆点指示器 + 跳过/下一步/开始使用。主线是「登录 + 授予权限」设置向导：每个动作页一个主动作（去登录/去开启/去设置，FilledButton），点按后先关闭向导再由 `WelcomeAction(navigator)` 回调跳目标页，附「下一步」文字按钮可先浏览完。动作落点由调用方注入——首启 `app.dart` `_defaultWelcomeGate` 注入 `goNamed('my')` / `pushNamed('desktop-background')` / `pushNamed('settings')`；设置页重放走分支导航栈，日历一步为 no-op（用户本就在设置页）。`welcome_completed` flag 直存 `SharedPreferences`（不进 `AppPreferencesStore`）；`welcomeGate` 注入点首帧后经 `GoRouterDelegate.navigatorKey` 向根导航 push `MaterialPageRoute(fullscreenDialog)`（不走 showDialog，不动 routes.dart；navigatorKey 未就绪逐帧重试上限 5 次）。根 widget 必须 `Material` 而非 `Scaffold`（否则启动代理 SnackBar 会被复制）。**重放入口在设置主页「其他」分区「重放新手引导」**（`settings_page.dart`，常驻可见）；`resetTestEnvironment` 调 `WelcomeFlow.debugReset()`。

---

## 9. 教务 H5 入口（指针）

协议、结果类型、兜底矩阵、`onMainFrameLoadFailure` 契约、入口 / 我的页 logout 行为与 OPEN / NOT VERIFIED 清单全部在 `@docs/agents/networking-auth-security.md`「教务 H5 入口」。核心不变量：never mutate global `ZhengfangAuth.mode`, never `markLoggedOut` / log out, never clear the unified CAS CookieJar, never bypass TLS。

---

## 10. 本分支新增的共享 helper（先复用，不要重复实现）

| 位置 | 用途 |
|---|---|
| `lib/core/academic/*` | 教务纯模型（课表 / 考试 / 调课规则 / 节次时间 / 缓存快照）、`AcademicRequestException`、`postZhengfangQuery`、`buildEffectiveWeekCourses` |
| `lib/core/async/`（`runIsolated` / `SerialQueue` / `Debouncer`） | 单项任务异常隔离并记录继续、串行队列、去抖 |
| `lib/core/platform/safe_invoke.dart`（`safeInvoke`） | MethodChannel 调用统一降级（`MissingPluginException` → missing；`PlatformException` → 记日志后 failed）。**不适用于**需要抛类型化异常（calendar_sync）或带超时 / 隐私日志（验证码 OCR）的通道 |
| `lib/core/storage/atomic_json_file.dart`（`AtomicJsonFile`） | 应用支持目录单 JSON 文件：临时文件 + rename 原子写、带 `onCorrupt` 回调的读取；只管 IO，锁（`AuthFileLock`）与损坏策略由调用方负责 |
| `lib/core/network/cancel_token_x.dart` | `CancelToken?.throwIfCancelled()` 扩展 |
| `lib/core/network/webview_direct_route.dart`（`WebViewDirectRoute.acquireIfDartDirect`） | `startGlobal`（`main.dart` 启动）随 `ignoreSystemProxy`（默认开）让本 App 全部 WebView 强制直连；教务 H5 入口页另持页面租约（引用计数 + `ProxyController`），避免与 Dart 直连出口 IP 不一致；其他页面无需再申请，详见 `networking-auth-security.md`「教务 H5 入口」 |
| `lib/core/notice/jwc_html_fetch.dart` | 教务处 `getResource` 抓取 + 三态结果（同步 / 详情 / 搜索共用） |
| `lib/core/actions/pending_action_inbox.dart`（`PendingActionInbox`） | 深链 / 快捷方式冷启动动作挂起至导航就绪后下一帧投递（只保留最新一条；`canDeliver` 不满足时保留） |
| `lib/core/calendar/calendar_legacy_cleanup.dart` | Issue #48 遗留清理的纯 DTO / 固定失败枚举（`CalendarLegacyCleanupScan` / `CalendarLegacyCleanupResult` / `CalendarLegacyCleanupFailure`）、候选三元组 helper 与 `isDeletable`（== `writable == true`）；由 `calendar_sync_control.dart` re-export（拆分以满足 `large_dart_files`）。注意：设置页预览组件 `lib/features/settings/calendar_legacy_cleanup_dialog.dart` 是 **feature 局部** helper（feature → core 单向），**不是**共享 / 全局服务 |
| `UnifiedAuthService.verifiedAccount` / `ZhengfangAuth.verifiedStudentId` | 当前已验证身份的统一读取点（空白账号 / 无可信 metadata 返回 null）；业务层不要自己拼身份 |
| `CasRoutedAccess.withRecoverOnce` | 「attempt → 命中 `CasAuthExpiredException` → recover → 仅再试一次」，二次失败原样上抛、不清全局会话 |
| `test/helpers/fake_inappwebview.dart`（`FakeInAppWebViewPlatform`，`FakeCookieManagerMode` 三档） | 共享 InAppWebView 平台 fake；Cookie 档位刻意保持三档（不提供 / 只接受写入 / 内存罐），不要随意合并 |
| `test/helpers/fake_calendar_sync_native.dart`（`FakeCalendarSyncNative`） | 共享 `calendar_sync` 原生 MethodChannel 合成 handler：覆盖权限 / 日历 / 查询 / 批量 / 删除与 Issue #48 只读 `listOwnedEventCalendars` / `scanOwnedEvents`；设置页关闭流程与遗留清理 UI 测试复用它返回合成 marker 事件（合成 calendarId / opaqueId、内存 provider，删除按精确 `(opaqueId,eventId)` 反映到复扫）。**不是**真实 provider / 账号端到端验收 |
| `lib/core/cache/private_owner_cache.dart`（`PrivateOwnerCache<T>`） | 成绩 / 考试共用的私有缓存核心：固定 key + owner + epoch 信封（v2）、15 分钟 TTL、`sessionRevision` 守卫 inflight、身份可证才落盘；契约测试 `test/core/cache/private_owner_cache_contract_test.dart`（新接入的私有缓存先跑这套） |
| `lib/core/theme/page_transition_activity.dart`（`PageTransitionActivity`） | 「页面转场进行中」计数信号：`_SharedAxisPageTransition`（`app_theme_builder.dart`）在 push / pop 动画期间 `acquire`、结束或销毁时 `release`。首页壁纸 Shader 在转场期间不推进；`HomePage` 把「返回后的刷新」（`_pushFeatureRoute` 的 `await pushNamed` 在 pop **开始**时就完成）与「`CampusDataChangeBus` 重建」经 `whenIdle()` 推迟到转场落定后。身份变更（登出 / 换号）**不**推迟。新增会在返回首页时跑的 UI 线程重活，先看能否也走 `whenIdle()`。**看门狗**：漏配对的登记超过 `maxHold`（2s）无活动即视为陈旧——消费方一律用 `isBusy`（而非原始 `active`）判断让路，`whenIdle()` 最多等 `maxHold`，下次 `acquire` 清陈旧计数，避免壁纸永久定格 / 首页永不刷新 |
| `lib/shared/widgets/frost_grain.dart`（`frostGrainImage`）+ `app_surface_style.dart`（`frostedFillColor` / `frostedBorderColor` / `acrylicBackdropFilter`） | 磨砂亚克力的共用零件：平铺颗粒装饰图、乳白雾填充、白亮边、背景滤镜（提饱和只在非 bounded 时）。磁贴 / 顶栏 / `GlassContainer` 都从这里取，组件不要各自拼 `ImageFilterConfig` 或自画颗粒 |
| `lib/shared/widgets/info_popover_button.dart`（`InfoPopoverButton`） | 行尾 ⓘ：点按弹出说明 popover（`OverlayPortal` 锚定，屏幕下半部向上弹，点外部关闭，实底 + 阴影而非磨砂——磨砂会让下层行文字透出来），尊重「移除动画」，读屏标签「关于 + subject」。把设置行的说明性副标题收起来时用它；**放在 `PlainListRow` 外面**（行内是 `MergeSemantics`，放进 `trailing` 会和行的点按合并）；「桌面与后台」页的 ⓘ 用法已随 2026-11-13 重做下线，勿照搬该页 |
| `lib/core/theme/app_design_tokens.dart`（`AppMotion`） | 动效时长 / 曲线 / `reduced(context)` 单一来源（见 §1.5），新动效不写字面量时长 |
| `lib/shared/widgets/login_parts.dart`（`RememberAccountTile` / `CaptchaRow`） | 教务与统一认证登录组件共用的「记住账号」行与验证码行；登录错误提示直接用 `AppBanner(tone: error)` |
| `lib/features/changxing_jiada/changxing_form_support.dart` | 畅行嘉大三张表单共用的选区、附件上传、加载 / 提交包装与提示 |
| `lib/core/update/apk_update_controller.dart`（`ApkUpdateController` / `ApkUpdateState` / `ApkUpdateRequest`） | 应用内受管 APK 更新 Dart 契约（通道 `.../app_update`）：只投影原生权威状态，不下载 / 不计时 / 不合成进度；可信资产 URL 校验、摘要规范化与请求 idempotency key。原生实现与安全 gate 见 `@docs/agents/platform-channels.md`「In-App Update」与 `docs/in-app-update.md` |
| `tools/check_release_workflow.py` | 发布 workflow 静态守卫单一来源，被 `.github/workflows/ci.yml`（`workflow-smoke`）与 `tools/ci_test.ps1` 共同调用 |

---

## 11. 已退役 / 已删除项

- Firebase 推送已退役：仓库内无 `PushService`，`pubspec.yaml` 与 Android Gradle 无 firebase 依赖；不要重新引入。
- `features/dorm_electricity/epay_electricity_gateway.dart` 兼容 shim 已删除，直接 import `lib/core/epay100/`。
- `lib/shared/widgets/zhengfang_protected_webview_page.dart` 已更名为 `academic_web_entry_page.dart`；旧 `/academic-service` 路由与 `academic_service_page.dart` 已删除。
- 独立的微生活 / 校务服务页面已折叠为 `CampusActionRegistry` + `external-webview`（见 §7）。
- 程序化颗粒绘制器（逐帧生成随机点）与旧 glass 滤镜壁纸（多模式枚举）已删除，分别由 `frost_grain.dart`（§1.4）与 `home_fluid_background.dart`（§1.5）取代。
- `ShipCard`、点阵电池头 `electricity_battery_header.dart`、亚克力 / 玻璃样式选择器与模糊 / 不透明度滑块已移除；glass / mica 材质配方、`AppMaterialSurface`（并入 `GlassContainer`）、`AppCard` 的玻璃分支与 `backgroundBuilder` 也已删除。
- 「磨砂闪粉」用户开关已移除（个性化「效果」分组不再出现；键 `frost_grain_enabled_v1` 并入 `GlassStyleController._retiredKeys`，`restore()` 清理、值恒置关）；`frost_grain.dart` 贴图资产与 `frostGrainImage` 调用点保留。

### 桌面组件后台刷新（2026-10-16）

`app/campus_widget_background.dart` 每 3 小时（联网）刷新课表/考试/通知，后台可经会话门与原有资格裁决自动登录两域；校园卡/电费只读缓存。电费/通知/二课任务结束后只读补推（失败隔离，不改变原任务重试结果）。`WidgetRefreshState` 原子 JSON 持久化，设置页按记录展示，前台返回重读业务缓存。`widget_store` 独立插件负责后台快照落盘与重绘广播。契约 `../desktop-widget-v2.md` §5；模拟器普通会话后台刷新、前台让位已验证，过期重登/真机竞争未验证。
