# Flutter 侧 Design System v2 落地记录

> 对应契约：`docs/design-baseline/DESIGN.md`（v2）。本文件只记录**代码里已经改了什么**，
> 设计口径以 DESIGN.md 为准；两者冲突时以 DESIGN.md 为准并修代码。

## 1. 已落到 `lib/` 的内容

| 层 | 文件 | 变化 |
|---|---|---|
| 字阶 | `lib/core/theme/app_typography.dart` | 重写为 v2「7 文本 + 5 数字」角色；`O1–O5` 白名单以 `AppScheduleType` / `AppArticleType` / `AppCompactMetricType` / `AppHeroType` / `AppChromeType` 五个常量类暴露；新增 `AppTextScaleGuard`（`.scheduleGrid` 钳 `[0.95, 1.08]`、`.chrome` 只压上限 `1.10`） |
| 表面令牌 | `lib/core/theme/app_surface_tokens.dart`（新） | `AppSurfaces` 扩展：`scaffold/card/tile/pressed/ink1·2·3`、玻璃 `glassFill/glassRim/scrim`、`matrixLine`、语义 tint，以及 8 色课表色板（Light / Dark / AMOLED 三套）与 `dimmedHue`；`hueFor()` 用 FNV-1a 稳定哈希（不用 `String.hashCode`，避免跨版本换色） |
| 圆角 | `lib/core/theme/app_design_tokens.dart` | 七档对齐 Flutter `AppRadius`：`tag 6 / cell 9 / control 13 / segment 14 / badge 14 / card 20 / dock 26 / sheet 30`（2026-11 卡片/控件上调以对齐新版 OEM 系统，课表 `cell` 保持 9）；`input→control`、`chip→control`、`floating/sheet 30`、`badgeSmall→cell` 保留旧名做别名 |
| 主题接线 | `lib/core/theme/app_theme_builder.dart` | 中性种子浅色阶梯 `#F3F4F6 / #FFFFFF / #ECEEF2`；深色 `#111315 / #1A1D21 / #22262B`；纯黑 `#000000 / #0D0F12 / #16191E`；亮/深/纯黑三套都注册 `AppTypography` + `AppSurfaces` |
| 课表 | `lib/features/schedule/widgets/` | `schedule_course_cell` 用 8 色色板做**左侧 3dp 颜色条 + 中性白 / 黑卡面**（不再整块染色），课名最多 7 行、非本周走 `dimmedHue`；`schedule_grid` 去掉按主题色算 HSL 的 `_themeCourseColor`，网格线改 `AppSurfaces.matrixLine`，整块套 `AppTextScaleGuard.scheduleGrid`；`schedule_day_headers` 改为「周几 + 日期」+ 今日胶囊；`schedule_slot_column` 用 `O1` 节次字阶；`scheduleGridSlotColumnWidth` 48→30dp（让日列拿到 ~36dp 文字宽度，`11sp` 刚好 3 个汉字/行） |
| 液态玻璃 | `shaders/liquid_glass.frag`（新）/ `lib/core/theme/glass_refraction.dart`（新）/ `glass_container.dart` / `app_surface_style.dart` / `my_page.dart` | `ImageFilter.shader`（Impeller）实现圆角矩形 SDF 驱动的边缘折射：由 `LiquidGlassBoundsTracker` 写入屏幕物理坐标 `u_bounds`，折射带 `band = 28dp`、最大位移 `displacement = 18dp`、严格夹在控件纹理内的纵向镜面折叠 `mirror = 14dp`、沿位移向量的微弱 RGB 色散 `chroma = 0.8dp`（无内侧泛白高光或暗化带）；方向性轮廓高光与挖空外投影由 `_NavLiquidEdgePainter` / `_NavOuterShadowPainter` 绘制。`composeLiquidGlassLayers` 必须 `outer: refraction, inner: blur`（非 bounded 模糊，避免 Impeller 下卡片底部被裁成黑块）；非 Impeller / 预载失败自动退回纯磨砂（`LiquidGlass.ready` 就绪后重建）。生效时模糊系数收至 `0.15`（σ≈2.82）、填充浅色 `0.18–0.26` / 深色 `0.10–0.18`、白描边 `scale 0.35`；退回纯磨砂时系数 `1.0`（σ≈18.8）、填充 `0.18–0.26`。用于浮动 Dock（`GlassTier.nav`）与「我的」页 4 张核心卡片（`GlassContainer(liquid: true)`），首页密集磁贴仍用 `AppTileSurface` |
| 首页 | `lib/features/home/widgets/` | Hero 课名走 `AppHeroType.forTitle`（34/28/22 三档、最多 2 行）；资产读数走 `AppCompactMetricType.value`（20/700）；时间行用 `AppChromeType.topBar` |
| 首页纸面 | `lib/features/home/home_page.dart` | 背景层从「整屏固定 `Stack`」移进滚动内容：`Positioned(height: 屏高)` 只覆盖首屏并随内容上滚；**只有功能区那一段（含 dock 下方留白）铺纯白 `#FFFFFF` / 纯黑 `#000000`**，Hero / Today / 资产行 / 公告继续跟随主题色与流体背景 |
| 背景渐隐 | `lib/core/theme/widgets/app_wallpaper_backdrop.dart` | 未改动（`fadeColor` 试点后回退：页面主体仍跟随主题色，只有功能区自带纸面） |
| 状态视图 | `lib/shared/widgets/app_empty_view.dart` / `app_error_view.dart` | 44dp 圆形状态图标 + `rowTitleStrong` / `meta` 字阶（六态状态机里「空」与「拉取失败」仍由两个组件分责） |
| 通知正文 | `lib/features/notice/notice_detail_page.dart` | 正文改用 `AppArticleType.body`（`O2`，17/400/1.75） |
| 外观与个性化合并页 | `lib/features/settings/appearance_page.dart` / `personalization_page.dart` / `widgets/personalization_*_section.dart` / `theme_settings_sections.dart` | 「主题设置」与「个性化」合并为单一「外观与个性化」页（`PersonalizationPage` 保留为兼容壳直接转发）；顶部占位缩略预览移除，改为右上角「按住预览」：按住时全屏淡入 1:1 真实首页实体（壁纸 / 流体 Shader / 首页内容 / 液态玻璃 Dock，经 `BackdropGroup` 包裹），松开立即回到原滚动位置；同时下线「柔和强调色按钮」「磨砂闪粉」「亚克力材质」「课表卡片毛玻璃」等开关，「效果」分组只剩流体 Shader |
| 桌面动态图标 | `lib/core/theme/app_icon_style.dart`（新）/ `lib/core/system_surface/app_icon_switcher.dart`（新）/ `widgets/personalization_icon_section.dart` / `AndroidManifest.xml` | Nanhu Sail 桌面图标经 Android `<activity-alias>` + `app_icon` MethodChannel（`setIconAlias` / `getIconAlias`）动态切换：「应用图标」分区提供 4 款固定风格（青瓷·黛瓦 / 跟随主题色 / 深色反色·红黑 / 嘉大红，每行带实时小图预览，用户直接点选，无深浅翻转开关）；`resolveAppIconLauncherAlias` 把风格映射为固定 `Launcher*` alias（跟随主题色按 sRGB 距离取最近预设 `LauncherTheme{N}Auto`），Dart 侧 `safeInvoke` 降级，`AppBrandIcon` 做页内预览。真正的 alias 启停延迟到 `Activity.onStop`（前台禁用启动当前任务的 launcher 组件会被系统退回桌面）；深浅款走 `drawable-night`/`values-night` 资源限定符随系统夜间模式渲染，不随运行时主题翻转。深色款按色彩系统派生：帆 = 种子色 tonalSpot T80、底 = `_darkSeedTone` 种子调暗面（L 0.14），`AppIconColors._themeDark` 与 `make_icons.py::_palette_dark_spec` 同公式两端同步，不再粗暴红黑反色（红黑仅「深色反色·红黑」独立风格保留） |

## 2. 真机已验证（dev 包 `edu.zjxu.jxucampushub.dev`）

- **首页浅色**：16 字思政长课名 `O4` 两行完整显示；资产读数 `¥10.9` / `57.42 度` 为 `O3` 20/700；无溢出。
- **首页深色**：同上，深色石板面可读。
- **课表浅色/深色**：8 色板稳定分工（线性代数B 陶土、篮球3 钴蓝、会计学 琥珀、数字经济学概论 天蓝、跨境电子商务概论 深红、毛泽东思想 森林绿、宏观经济学 钴蓝、习近平新时代 靛蓝）；非本周「形势与政策3」「红船精神…」降饱和并带「非本周」；课名 3 字/行、教室号完整；今日（二 10）品牌淡底胶囊；节次列 30dp 显示 `1/08:00/08:40` 不换行。
- **功能区纸面（14:11 装包实测）**：未滚动时 Hero / 今天 / 资产行仍是主题色 + 流体背景，功能区那一段（含 dock 下方留白）为纯黑 `#000000`；下滑 1200px 后 shader 已随内容滚出视口，整屏功能区坐在纯黑上，搜索框 / 常用 / 学习教务 / 校园生活全部可读，磁贴与 dock 无分割线。状态栏那一条仍是主题色（「上面保持主题色」的直接结果）。

## 3. 未验证 / 已知缺口（不得宣称完成）

1. **纯黑（AMOLED）视觉**：单元测试只断言了 `scaffold #000000 / card #0D0F12`，未在真机实切。
2. **`O5` 壳层锁缩放**：`AppChromeType` 已定义，但当时 `Dock` / `AppBar` / `SegmentedButton` 尚未接 `AppTextScaleGuard.chrome`（分段控件仍走主题 `textStyle`），系统 130% 字号下是否会挤破未测。
3. **功能区「随滚动上滚」的观感**：代码已改，尚未出图确认过渡是否自然（尤其浅色下白面与 shader 的接缝）。
4. **工具链恢复（已验证）**：此前一度出现本机 `0xC0000409`（`dartaotruntime.exe`），已恢复正常；完整 `flutter analyze` 与全量 `flutter test`（3256 项）均已跑通。
5. `design_ratchet_baseline.dart` 已按减少后的计数重生成（`fontSize` 26→24），若后续继续替换硬编码字阶需再跑 `--write`。
