# 组件清单 / Component Inventory

> 审计对象：`lib/shared/widgets/**`（40 个文件）+ `lib/core/theme/widgets/**`（4 个文件）= **44 个文件**。
> 目的：让设计侧不打开代码即可回答「我要改的组件是哪一个、会影响多少处」。
> 本文只记录**现状**，不提出重设计方案。统计时间 2026-11-09，基线 commit 与工作区一致。

## 0. 统计口径

| 项 | 定义 |
|---|---|
| 调用点（call sites） | `lib/` 内、**定义文件之外**出现的构造调用次数：`Class(` 或 `Class<...>(`。静态门面按 `Class.method(` 计。 |
| 涉及文件（files） | 出现调用点的不同文件数。 |
| 测试引用（test） | `test/` + `integration_test/` 中该符号出现次数，只用于判断「是否被测试钉住」，不等于调用点。 |
| 设计规约计数 | 与 `tools/architecture/check_design_ratchet.dart` 完全相同的正则与豁免（去行注释、只扫 `features` + `shared/widgets`），因此可与 `test/structure/design_ratchet_test.dart` 对账。 |

复现方式（任一计数都可复核）：

```powershell
rg -n "AppCard\(" lib --glob '!lib/shared/widgets/app_card.dart'
rg -o "AppFeedback\.\w+" lib | ForEach-Object { ($_ -split ':')[-1] } | Group-Object
dart run tools/architecture/check_design_ratchet.dart   # 不带 --write 时只打印总数
```

已知口径限制（影响 ±1 的误差，不影响量级）：

- 泛型构造（`AppDropdown<T>(`、`AppFilterChips<T>(`）单独用 `rg` 校正过。
- 同一个文件内以 `if` / 三目写两次的调用按 2 次计。
- 测试文件里的 `find.byType(X)` 不计入调用点。

---

## 1. 全量清单（44 行）

### 1.1 `lib/shared/widgets/`（40 文件）

| 文件 | 导出类 / 符号 | 一句话用途 | 调用点 | 文件 | test |
|---|---|---|---:|---:|---:|
| `academic_web_entry_page.dart` | `AcademicWebEntryPage` | 受信教务 H5 入口壳：先做登录态预检，再决定直连 / WebVPN 打开 | 1 | 1 | 2 |
| `glass_top_bar.dart` | `GlassTopBar`、`GlassAppBarSpace` | 全局亚克力 / 磨砂 AppBar；`GlassAppBarSpace` 是给 sliver 预留的同款占位 | 32 / 0 | 31 / 0 | 9 / 0 |
| `app_banner.dart` | `AppBanner`、`AppBannerTone` | 页面内提示条：图标 + 一句话 + 可选行动按钮，颜色只取 ColorScheme | 7 | 7 | 2 |
| `app_card.dart` | `AppCard` | 纯平色内容卡片（**不做模糊**），squircle + 默认 16 圆角 | 12 | 7 | 6 |
| `app_dropdown.dart` | `AppDropdown`、`AppDropdownItem` | 菜单 / 内联两种形态的下拉选择控件，自带 overlay | 7 / 9 | 6 / 6 | 37 / 17 |
| `app_empty_view.dart` | `AppEmptyView` | 居中空状态：56px 图标砖 + 标题 + 说明 + 可选动作 | 15 | 12 | 4 |
| `app_error_view.dart` | `AppErrorView` | 居中错误状态（含重试） | 19 | 17 | 4 |
| `app_feedback.dart` | `AppFeedback`（`toast` / `toastOn` / `dismiss` / `confirm` / `sheet` / `resetDedupe`） | 唯一被声明为「唯一允许路径」的 SnackBar / 确认框 / 底部弹层门面 | 63 | 28 | — |
| `app_filter_chips.dart` | `AppFilterOption`、`AppFilterChips` | 单选过滤 chip 行（横向或换行） | 13 / 9 | 6 / 7 | 5 / 6 |
| `app_icon_badge.dart` | `AppIconBadge`、`AppIconBadgeSize` | 着色图标砖，三档 36 / 38 / 40 | 6 | 3 | 9 |
| `app_list_tile.dart` | `AppListTile` | 实色列表行：标题 + meta + details + `trailing`，**没有 leading 槽位** | 6 | 5 | 2 |
| `app_search_field.dart` | `AppSearchField` | 标准搜索输入框（含清空） | 4 | 4 | 4 |
| `app_state_view_transition.dart` | `AppStateViewTransition` | 状态视图首次出现时的一次性淡入 + 微上移 | 4 | 4 | 0 |
| `app_status_tag.dart` | `AppStatusTag`、`AppStatusTone` | 状态药丸，色板绑定 ColorScheme | 17 | 9 | 4 |
| `app_surface_style.dart` | `appSurfaceColor`、`appSurfaceDecoration`、`appSurfaceShadows`、`frostedFillColor`、`frostedBorderColor`、`acrylicBackdropFilter` | 表面配方（平色 / 磨砂 / 亚克力）的纯函数层 | 2 / 3 / 3 / 4 / 3 / 3 | 3 | 0 |
| `app_tile_surface.dart` | `AppTileSurface` | 可点击磁贴：亚克力或实色，squircle，跟随 `GlassStyleController` | 7 | 4 | 7 |
| `auth_required_view.dart` | `AuthRequiredView`、`AcademicLoginRequiredView` | 未登录 / 需登录状态视图（内含仓库里唯一的裸 `Card(`） | 14 / 4 | 11 / 4 | 2 / 0 |
| `copy_text_feedback.dart` | `copyTextWithFeedback` | 复制到剪贴板并弹提示，**自己 new SnackBar** | 5 | 5 | 0 |
| `detail_readout.dart` | `DetailReadout`、`DetailLevelBar`、`DetailAction`、`DetailActionGrid` | 大数字读数（`readout` 76 + `unit` 22 + `label` 13）+ 6dp 水平量条 + 动作网格 | 3 / 2 / 6 / 2 | 3 / 2 / 2 / 2 | 3 / 10 / 6 / 2 |
| `external_url_launcher.dart` | `openInExternalBrowser`、`launchExternalUriFromWebView`、`scrubSensitiveUrl`、`isSafeExternalScheme`、`isExternalHttpUrl`、`isSensitiveAuthIntermediateUrl`、`isExternalHttpUri`、`debugResetExternalUrlLauncher` | 外链安全启动：scheme 白名单、日志脱敏 | 2 / 3 / 4 / 1 / 1 / 1 / 0 / 0 | — | 62 |
| `frost_grain.dart` | `frostGrainImage` | 生成静态闪粉 `DecorationImage`（256dp 平铺，无动画） | 3 | 3 | 12 |
| `glass_container.dart` | `GlassContainer` | 亚克力容器（现为 `AppMaterialSurface` 的透传子类） | 5 | 4 | 15 |
| `glass_dialog_route.dart` | `GlassOverlaySurface`、`showGlassDialog`、`showGlassModalBottomSheet` | 玻璃弹窗 / 底部弹层的路由与表面 | 0 / 3 / 1 | 0 / 3 / 1 | 7 |
| `glass_nav_bar.dart` | `GlassNavBar`、`GlassNavBarDestination` | 浮动 dock 导航条（圆角取 `AppRadius.dock`=20） | 1 / 3 | 1 / 1 | 3 / 9 |
| `info_popover_button.dart` | `InfoPopoverButton` | 48dp 的「?」点按说明气泡 | 1 | 1 | 0 |
| `login_parts.dart` | `RememberAccountTile`、`CaptchaRow` | 登录页零件：记住账号复选行、验证码输入行 | 2 / 2 | 2 / 2 | 2 / 2 |
| `login_shell.dart` | `LoginShell`、`showUnifiedAuthLoginModal`、`showAcademicSystemLoginModal` | 登录模态壳 + 两个模态启动函数 | 0 / 20 / 13 | 0 / — / — | 72 |
| `login_widget.dart` | `LoginWidget` | 教务（正方）登录表单 | 1 | 1 | 5 |
| `network_error_toast.dart` | `NetworkErrorToast` | Dio 异常 → 人话文案的 Toast（5 类映射 + 去重） | 12 | 5 | 12 |
| `plain_list.dart` | `PlainListGroup`、`PlainSectionHeader`、`PlainListRow`、`PlainTag`、`PlainSwitchRow`、`PlainSliderRow` | 分组列表系统：组卡片 / 小节标题 / 行 / 小标签 / 开关行 / 滑条行 | 32 / 49 / 44 / 1 / 14 / 4 | 16 / 18 / 13 / 1 / 7 / 3 | 3 / 0 / 0 / 0 / 0 / 0 |
| `qr_scanner_page.dart` | `QrScannerPage` | 二维码扫描页（仅 WebView 菜单调用） | 1 | 1 | 0 |
| `refresh_status_line.dart` | `RefreshStatusLine` | 「HH:mm 更新 · 刷新」状态行，可挂 44dp 刷新按钮 | 13 | 10 | 7 |
| `skeleton_box.dart` | `SkeletonBox` | 静态骨架占位块（无动画） | 20 | 10 | 1 |
| `system_downloader.dart` | `SystemDownloader.enqueue` | 走 Android DownloadManager 的下载入队（带 Cookie / referer） | 2 | 2 | 0 |
| `unified_auth_login_widget.dart` | `UnifiedAuthLoginWidget` | 统一认证（CAS）登录表单 | 2 | 2 | 30 |
| `unified_auth_protected_webview_page.dart` | `UnifiedAuthProtectedWebViewPage` | 受保护 WebView 壳：登录态判定 + 取消 H5 登录 | 5 | 5 | 21 |
| `update_dialog.dart` | `showUpdateDialog`、`showManagedUpdateDialog` | 应用内更新弹窗（受管下载 / 外链两种） | 3 / 1 | 2 / 1 | 3 / 1 |
| `webview_page.dart` | `WebViewPage`、`WebViewMainFrameLoadFailure` | 通用 WebView 页面壳（进度、菜单、下载、外链） | 3 / 0 | 3 / 0 | 9 / 1 |
| `webview_page_build.dart` | （`part of webview_page.dart`） | 构建扩展：快速填充条、溢出菜单、错误页 | 内部 | — | — |
| `webview_page_helpers.dart` | （`part of webview_page.dart`）`isWebViewCasLoginEntryUrl`、`isSsoIntermediateLandingUrl`、`isZhengfangQuickFillTarget`、`selectLoadedWebViewUrl`、`isServiceHallHomeUrl` | URL 分类纯函数 | 6 / 1 / 2 / 2 / 0 | — | 35 |

### 1.2 `lib/core/theme/widgets/`（4 文件）

| 文件 | 导出类 | 一句话用途 | 调用点 | 文件 | test |
|---|---|---|---:|---:|---:|
| `app_wallpaper_backdrop.dart` | `AppWallpaperBackdrop` | tab 页（首页 / 我的）壁纸 + shader 背景，无壁纸时退化 | 2 | 2 | 3 |
| `home_ambient_background.dart` | `HomeAmbientBackground` | 未设壁纸时的渐变氛围底，`RepaintBoundary` 缓存 | 2 | 2 | 0 |
| `home_background_layer.dart` | `HomeBackgroundLayer` | 背景选择器：壁纸 / 流体 / 氛围三选一 | 2 | 2 | 5 |
| `home_fluid_background.dart` | `HomeFluidBackground` | fragment shader 流体壁纸（静态时钟驱动） | 1 | 1 | 41 |

**规模**：44 文件 / 51 个公开类 / 另有 5 个纯函数文件（`app_surface_style`、`copy_text_feedback`、`external_url_launcher`、`frost_grain`、`webview_page_helpers`）。

---

## 2. 功能族

### 2.1 页面骨架（app bar / dock / shell）

`GlassTopBar` 是唯一高频骨架件（32 处 / 31 文件），全 App 的顶栏几乎都走它，改它等于改全站。`GlassNavBar` 只有 1 个调用点（`lib/app/app_shell_page.dart:98`），`GlassNavBarDestination` 3 个都在同一文件，说明 dock 是单点组件、风险集中但影响面小。`GlassAppBarSpace` 是**零调用**的 sliver 占位（`glass_top_bar.dart` 内导出，仅测试引用 0 次）。

真正意义上的「页面壳」有三套且互不复用：`WebViewPage`（3 处）、`UnifiedAuthProtectedWebViewPage`（5 处）、`AcademicWebEntryPage`（1 处，`lib/app/routes.dart:320`）。三者共享 AppBar / 进度条思路，但各自 build 一份 Scaffold。

### 2.2 表面与材质（card / tile surface / frost grain / glass / acrylic）

存在**四种**并列的内容表面，选择依据是「要不要模糊 + 要不要圆角组」：

| 表面 | 实现 | 调用点 | 形态 |
|---|---|---:|---|
| `AppCard` | 平色 `ShapeDecoration` + squircle，默认 16 圆角 | 12 | 单块卡片 |
| `AppTileSurface` | 亚克力 / 实色，`RoundedSuperellipseBorder`，跟随 `GlassStyleController` | 7 | 可点击磁贴 |
| `PlainListGroup` | 与磁贴同配方（glass tint + squircle），组内不画分隔线 | 32 | 分组容器 |
| `GlassContainer` | 亚克力容器（`GlassTier` 分层） | 5 | 弹窗 / banner / dock 内部 |

配方本身由 `app_surface_style.dart` 的 6 个纯函数提供，`frost_grain.dart` 只负责闪粉贴图（3 处：`glass_top_bar.dart`、`app_tile_surface.dart`、`glass_container.dart`）。

关键不变量：**`AppCard` 明确不做 BackdropFilter**（`app_card.dart:14-17` 注释），模糊只允许出现在磁贴 / dock / 弹窗上。

### 2.3 列表与行原语（app_list_tile / plain_list / detail_readout）

| 原语 | 调用点 | 有 leading？ | 有组容器？ | 典型场景 |
|---|---:|---|---|---|
| `PlainListRow` | 44（13 文件） | 有（`leading`，`plain_list.dart:94`） | 需外包 `PlainListGroup` | 设置页、关于页、诊断页 |
| `AppListTile` | 6（5 文件） | **无** | 无（自带实色底） | 考试、成绩、通知列表 |
| 裸 `ListTile(` | 7（6 文件） | 有（框架自带） | 无 | 校园卡、刷题、房间选择 |
| `PlainSwitchRow` | 14（7 文件） | 无 | 需外包 | 开关项 |
| `PlainSliderRow` | 4（3 文件） | 无 | 需外包 | 滑条项 |

`PlainListRow` 右侧可以放：`value`（静态值，26 处）、`trailing`（自定义控件，12 处）、`titleBadge`（2 处）、自动 chevron（`onTap != null && trailing == null`，显式 `showChevron` 22 处）。

### 2.4 输入与控件（search / dropdown / chips / segmented）

`AppSearchField` 4 处、`AppDropdown` 7 处、`AppFilterChips` 9 处（另有 `AppFilterOption` 13 处构造）。`SegmentedButton` 有 **9 个调用点 / 8 个文件**，样式统一由 `ThemeData.segmentedButtonTheme` 给出（`app_theme_builder.dart`），调用点不各写 `ButtonStyle`。

这个族里唯一的越界：`changxing_leave_form_page.dart:355` 直接用 Material `FilterChip`，没有走 `AppFilterChips`。

### 2.5 状态呈现（empty / error / skeleton / transition / refresh / status tag）

三个状态视图是**同一骨架的三份拷贝**：`AppEmptyView`（15）、`AppErrorView`（19）、`AuthRequiredView`（14）。三者都是 `AppStateViewTransition` → `Center` → `Padding(32/24)` → `ConstrainedBox(maxWidth: 420)` → 56×56 图标砖 → `titleMedium w700` 标题 → 说明 → 主按钮，仅色板与按钮类型不同；`AuthRequiredView` 还额外套了一层裸 `Card`（`auth_required_view.dart:32`）。

`SkeletonBox` 20 处、`RefreshStatusLine` 13 处、`AppStatusTag` 17 处；`AppStateViewTransition` 自身被 4 处直接使用（其余被上面三个状态视图复用）。

### 2.6 反馈与浮层（app_feedback / glass dialog / update dialog / info popover）

`AppFeedback` 63 次调用（28 文件），是反馈层的事实主干：`toast` 26、`toastOn` 22、`sheet` 11、`confirm` 3、`dismiss` 1。玻璃路由：`showGlassDialog` 3 处业务调用 + `update_dialog.dart` 2 处 + `app_feedback.confirm` 内部 1 处；`showGlassModalBottomSheet` 仅 `schedule_page.dart:140` 一处直连（其余 11 处走 `AppFeedback.sheet`）。`InfoPopoverButton` 仅 1 处（桌面组件设置页），`showUpdateDialog` 3 处、`showManagedUpdateDialog` 1 处。

### 2.7 认证与 WebView 壳

两层认证 UI 各一套：教务用 `LoginWidget`（1 处，`login_shell.dart:333`），统一认证用 `UnifiedAuthLoginWidget`（2 处）。两者合计约 400 行重复逻辑（验证码刷新、错误映射、自动登录偏好），这是已知问题，但本文只登记「两个组件并存」这一事实。

`LoginShell` 自身**在生产代码中 0 个外部调用点**（只在 `login_shell.dart` 内部 275/326 行被自己的两个模态函数使用），全部 72 次引用来自测试；真正的入口是两个模态函数（20 / 13 次）。

WebView 壳：`WebViewPage` 3 处、`UnifiedAuthProtectedWebViewPage` 5 处、`AcademicWebEntryPage` 1 处；`SystemDownloader.enqueue` 2 处（`notice_detail_page.dart:115`、`webview_page.dart:484`）；`QrScannerPage` 1 处（`webview_page.dart:760`）。

### 2.8 品牌与装饰

`AppBanner` 7 处（提示条）、`AppIconBadge` 6 处（3 文件）、`app_surface_style` 6 个配方函数、`frost_grain` 3 处、首页背景链 4 个组件（`AppWallpaperBackdrop` 2、`HomeBackgroundLayer` 2、`HomeAmbientBackground` 2、`HomeFluidBackground` 1）。这一族几乎没有重复实现，风险最低。

---

## 3. 分歧证据（核心）

### 3.1 Toast / SnackBar 路径

`app_feedback.dart:6-8` 自我声明：

```dart
/// 页面不再直接调 `showSnackBar` / `showDialog` / `showModalBottomSheet`：
```

事实是：`lib/features/` 内**没有任何一处**直接 `showSnackBar` / `SnackBar(` / `showDialog` / `showModalBottomSheet`。

`lib/features/` 内的直接调用（全量）：

| 位置 | 内容 |
|---|---|
| `second_classroom_page.dart:212,275,394,457,470` | 私有 `_showSnackBar(...)`，共 **5 个调用点** |
| `second_classroom_page.dart:526` | `void _showSnackBar(String m) { if (!mounted) return; AppFeedback.toast(context, m); }` |
| `campus_card_page.dart:102` | `ScaffoldMessenger.of(context).hideCurrentSnackBar();`（仅收起，不弹） |

即：**0 个页面绕过 AppFeedback 弹 toast**。任务简报里「`second_classroom_page` 在约 8 处调用自己的 `_showSnackBar`」实测为 **5 处**，且该包装函数**内部转调 `AppFeedback.toast`**（`second_classroom_page.dart:526-529`），属于命名夹层而非绕行。

真正不经过 `AppFeedback` 的 SnackBar 构造，全部在 `lib/` 的非页面层：

| 文件:行 | 用途 | 是否合规替代 |
|---|---|---|
| `lib/shared/widgets/copy_text_feedback.dart:17` | 复制成功 / 失败提示，**裸 `SnackBar(`** | 被 `app_feedback.dart:16` 点名允许 |
| `lib/shared/widgets/webview_page.dart:226` | `_showHint`（WebView 内 10 个调用点：`webview_page_build.dart` 7 + `webview_page.dart` 3） | 否，未走 AppFeedback |
| `lib/shared/widgets/network_error_toast.dart:27` | 网络错误分类 Toast（12 个调用点） | 被 `app_feedback.dart:15` 点名允许 |
| `lib/app/app.dart:119` | 启动期代理警告，需要 root messenger + 自定义时长 + 不可关闭 | 否（启动期无 Scaffold） |
| `lib/core/actions/campus_action_executor.dart:84` | 微信跳转结果 + 「复制链接」action | 否（执行器无 context 依赖） |

结论：反馈路径实际有 **5 条**（AppFeedback / NetworkErrorToast / copyTextWithFeedback / WebView `_showHint` / 启动期 root messenger）。其中 2 条有文档豁免（`copyTextWithFeedback` 5 处、`NetworkErrorToast` 12 处），另 3 条是历史直连共 **12 个提示点**（`_showHint` 10、启动警告 1、微信执行器 1）。设计师若要统一 toast 外观，`AppFeedback` 影响 63 处，这 3 条直连需要单独处理。

### 3.2 列表行变体

| 变体 | 使用页面 |
|---|---|
| `PlainListRow`（44） | `settings_page`(15)、`performance_diagnostics_page`(8)、`about_page`(5)、`personalization_background_section`(3)、`ai_export_page`(2)、`dorm_electricity_settings_page`(2)、`changxing_leave_form_page`(2)、`changxing_jiada_widgets`(2)、`changxing_back_school_form_page`、`changxing_jiada_page`、`second_classroom_widgets`、`desktop_background_page`、`theme_settings_sections` |
| `AppListTile`（6） | `exam_page`(2)、`sjjx_notice_list_page`、`grades_course_row`、`academic_progress_view`、`second_classroom_widgets` |
| 裸 `ListTile(`（7） | `campus_card_page`(2)、`dorm_room_picker_sheet`、`shuati_webview_page`、`settings_page`、`calendar_legacy_cleanup_dialog`、`changxing_back_school_form_page`（`CheckboxListTile`） |
| 手写行类（19 个） | 见下 |

`AppListTile` 的构造参数里**没有 `leading`**（`app_list_tile.dart:18-25`：`title / titleTrailing / meta / details / trailing / onTap / dimmed / titleMaxLines`），而 `PlainListRow` 有 `leading`（`plain_list.dart:94`）。结果是「带左侧图标砖的行」只能选 `PlainListRow` 或手写——这解释了为什么 `AppIconBadge` 的 6 个调用点里有 2 个出现在 `my_page.dart` 的 `AppTileSurface` 磁贴里，而不是列表行里。

**右侧 affordance 光谱**（全部实测）：

| 形态 | 实现 | 计数 |
|---|---|---:|
| 静态值 | `PlainListRow.value` | 26 |
| 自动 / 显式 chevron | `showChevron`（默认 `onTap && trailing == null`） | 22 显式 |
| 开关 | `PlainSwitchRow` | 14 |
| 状态药丸 | `AppStatusTag` | 17 |
| 行内小标签 | `PlainTag` / `titleBadge` | 1 / 2 |
| 自定义按钮 | `trailing: IconButton` 等 | 12 |
| 下拉 | `trailing: AppDropdown` | 7 |
| 步进器 | — | **0（仓库内不存在 stepper）** |

**同组混用**：`PlainListGroup` 内部没有出现过 `AppListTile` 混排（脚本扫描 16 个组的 40 行窗口，0 命中）。但**同一张底部弹层**内混用两种行：`second_classroom_widgets.dart` 的 `_SubscriptionSheet` 先用 `AppListTile` + `ListView.separated` 渲染活动列表（:371），下面紧接着 `PlainSectionHeader` + `PlainListGroup` + `PlainSwitchRow`（:383-390）。视觉上会出现「实色单行卡片」与「分组卡」两种底。

手写行 / 磁贴类 19 个，其中行语义的 11 个：`_MyAccountTile`（my_page:766）、`_NoticeTile`（notification_center:695）、`_AttachmentTile`（notice_detail:701）、`_NoticeRow`（home_campus_notice_section:67）、`_ViewAllRow`（:107）、`_DetailRow`（schedule_course_cell:280）、`_DetailRow`（second_classroom_widgets:511）、`_PerfStatRow`（performance_diagnostics:553）、`_InfoRow`（desktop_background:374）、`_NotificationChannelSettingsRow`（second_classroom_widgets:409）、`_UpdateRouteRow`（settings_page:933）。

### 3.3 卡片变体

| 变体 | 数量 | 圆角 | squircle | 模糊 |
|---|---:|---|---|---|
| `AppCard` | 12 处 / 7 文件 | 默认 16（`AppRadius.card`） | 是（`ShapeDecoration` + `RoundedSuperellipseBorder`） | 否 |
| `AppTileSurface` | 7 处 / 4 文件 | 16（`AppRadius.tileBorder`） | 是 | 视配方 |
| `PlainListGroup` | 32 处 / 16 文件 | 16（`AppRadius.tileBorder`） | 是 | tint，不模糊壁纸 |
| 手写卡片 | **10 处 / 6 文件** | 10 / 12 / 16 / 18 混用 | **除 1 处外全部否** | 否 |
| 裸 `Card(` | 1 处（`auth_required_view.dart:32`） | 框架默认 | 否 | 否 |

手写卡片清单（`Container` / `Material` + `BoxDecoration`/`borderRadius`，具备内容卡语义）：

| 文件:行 | 圆角 | squircle | 备注 |
|---|---|---|---|
| `lib/features/ai_export/ai_export_page.dart:356` | 16（`AppRadius.cardBorder`） | 否（`BoxDecoration` + `BorderRadius`） | 复制块容器 |
| `lib/features/campus_card/campus_card_payment_page.dart:569` | 16 | 否 | 白色 + 自定义阴影，明暗模式下不自适应 |
| `lib/features/dorm_electricity/dorm_electricity_page.dart:511` | **12** | 否 | 12 + 1px `outlineVariant` 边框 |
| `lib/features/schedule/widgets/schedule_change_sheet.dart:237` | **18** | 否 | 全仓唯一的 18 |
| `lib/features/schedule/widgets/schedule_change_sheet.dart:489` | 10 | 否 | 说明块 |
| `lib/features/second_classroom/second_classroom_widgets.dart:502` | 16（`AppRadius.card`） | 否 | 详情分区 |
| `lib/features/settings/widgets/theme_settings_sections.dart:235` | 16（`AppRadius.cardBorder`） | 否 | 可选中卡片 |
| `lib/features/settings/widgets/theme_settings_sections.dart:297` | 16（`AppRadius.cardBorder`） | 否 | 可选中卡片 |
| `lib/features/notice/notice_detail_page.dart:393` | **12** | 否 | `Material` + 12 |
| `lib/features/notice/notice_detail_page.dart:731` | **12** | 否 | 附件行表面（行语义的卡片） |

另有两处「卡片形状但语义是提示」未计入上表：`campus_card_page.dart:387`（10 圆角提示块）、`dorm_electricity_page.dart:511` 已计入。`theme_settings_sections.dart:346`、`hsv_color_picker_sheet.dart:140`、`about_page.dart:137/183` 是圆形色块 / 图片裁剪 / ink 涟漪，不算卡片。

圆角字面量分布（`lib/features`，`BorderRadius.circular(n)`）：8×7、12×9、16×4、10×1、14×1、18×1、20×1、999×1、1/2/4 各 1。也就是说 **16 只占 4 次**，而 token 用法 `AppRadius.*` 约 57 次，字面量与 token 并存。

### 3.4 图标徽标变体

`AppIconBadge` 只有三档（`app_design_tokens.dart:158-174`）：36 / 38 / 40，对应圆角 9 / 13 / 12。实际调用 6 处 / 3 文件（`my_page` 2、`function_zone_section` 2、`changxing_jiada_page` 2）。

族外还有**第四档 56px**，出现在三个状态视图与一处支付页：

| 文件:行 | 尺寸 | 圆角 | 底色 |
|---|---|---|---|
| `app_empty_view.dart:44` | 56 | 16（普通 circular） | `surfaceContainerHighest` |
| `app_error_view.dart:45` | 56 | 16 | `errorContainer` |
| `auth_required_view.dart:40` | 56 | 16 | `primary @12%` |
| `campus_card_payment_page.dart:457` | 56 | 16 | `primaryContainer` |

内联 `Container` + `Icon` 徽标（非上述状态视图）：**1 处**，即 `campus_card_payment_page.dart:457`（56×56，`Icons.credit_card_outlined`）。除此之外没有发现其它 28–60px 的图标砖（脚本按 `width`+`height`+`Icon`+`decoration` 扫描全部 `lib/features`，仅命中 4 处，其中 3 处是 shared 状态视图）。

结论：徽标体系「尺寸缺一档」——36/38/40 用于列表与磁贴，56 用于状态视图，但 56 未进 `AppBadgeSize`，且 `AppIconBadge` 用的是 `BorderRadius.circular`，不是 squircle。

### 3.5 小节标题

共享实现存在且是主流：`PlainSectionHeader`（`plain_list.dart:55`）**49 处 / 18 文件**，13 w600 `onSurfaceVariant`，`padding: bottom 8`，带 `Semantics(header: true)`。

但页面级标题另有 3 套手写实现：

| 实现 | 字号 / 字重 | 颜色 | 内边距 | 右侧 |
|---|---|---|---|---|
| `PlainSectionHeader`（`plain_list.dart:55-70`） | 13 / w600 | `onSurfaceVariant` | bottom 8 | — |
| `NoticeGroupHeader`（`notice_group_section.dart:72-105`） | 13 / w600（复用 `appText.label`） | `onSurfaceVariant` | bottom 8 | 可选 trailing 文本 |
| `_MySectionHeader`（`my_page.dart:737-767`） | **20 / w700** | `onSurface` | 无 | 「点按管理应用」12 号 |
| `_FunctionZoneHeader`（`function_zone_section.dart:441-455`） | `titleLarge`（主题 22）/ w700 | `onSurface` | 无 | 「长按编辑」`meta` 12 |

并排摘录（证分歧）：

```dart
// plain_list.dart:66-69
Text(title, style: context.appText.label)          // 13 w600

// my_page.dart:744-752
style: Theme.of(context).textTheme.titleMedium?.copyWith(
  fontSize: 20, fontWeight: FontWeight.w700, height: 1.2)   // 20 w700

// function_zone_section.dart:447-450
style: Theme.of(context).textTheme.titleLarge
    ?.copyWith(fontWeight: FontWeight.w700, height: 1.2)    // 22 w700
```

即：首页 / 我的页的「页面级分区」比列表页的「组标题」大 7–9 号字，且没有共享件。要改「小节标题」，`PlainSectionHeader` 一处改影响 49 处，但首页与我的页需要单独改 2 个私有类。

### 3.6 字体纪律

按 `tools/architecture/check_design_ratchet.dart` 同款口径（去注释、只扫 `features` + `shared/widgets`）：

| 指标 | 总数 |
|---|---:|
| 字面量数字字号（`fontSize:\s*[0-9.]`） | **29**（分布在 22 个文件） |
| 直接 `Color(0x` 硬编码色 | 1（`app_surface_style.dart` 阴影） |
| 裸 `showSnackBar(` | 3（`copy_text_feedback`、`network_error_toast`、`webview_page`） |
| 裸 `showDialog` / `showModalBottomSheet` | 0 / 0 |
| 裸 `Card(` | 1（`auth_required_view.dart:32`） |

29 处的完整分布（前 25 条按文件列出，后 4 条并入同表）：

| # | 文件:行 | 字号 | 是否在 appText 角色表 |
|---:|---|---:|---|
| 1 | `features/my/my_page.dart:590` | 12 | 是（meta） |
| 2 | `features/my/my_page.dart:748` | 20 | **否** |
| 3 | `features/my/my_page.dart:757` | 12 | 是 |
| 4 | `features/my/my_page.dart:807` | 15 | 是（rowTitle） |
| 5 | `features/my/my_page.dart:834` | 12 | 是 |
| 6 | `features/my/my_page.dart:892` | 15 | 是 |
| 7 | `features/my/my_page.dart:904` | 12 | 是 |
| 8 | `features/home/widgets/home_asset_strip.dart:184` | 18 | **否** |
| 9 | `features/home/widgets/home_primary_status_hero.dart:336` | 18 | **否** |
| 10 | `features/home/widgets/home_primary_status_hero.dart:465` | 25 | **否** |
| 11 | `features/settings/background_editor_page.dart:101` | 13 | 是 |
| 12 | `features/settings/background_editor_page.dart:129` | 16 | 是（listTitle） |
| 13 | `features/schedule/widgets/schedule_course_cell.dart:253` | 9 | **否** |
| 14 | `features/schedule/widgets/schedule_day_headers.dart:71` | 10.5 | **否** |
| 15 | `features/schedule/widgets/schedule_slot_column.dart:41` | 9.5 | **否** |
| 16 | `features/settings/widgets/personalization_background_section.dart:172` | 16 | 是 |
| 17 | `features/settings/widgets/appearance_preview.dart:227` | 11 | 是（tag） |
| 18 | `features/settings/widgets/appearance_preview.dart:281` | 12 | 是 |
| 19 | `features/settings/widgets/hsv_color_picker_sheet.dart:149` | 15 | 是 |
| 20 | `shared/widgets/app_dropdown.dart:413` | 13.5 | **否** |
| 21 | `shared/widgets/app_dropdown.dart:630` | 13.5 | **否** |
| 22 | `shared/widgets/glass_nav_bar.dart:112` | 12 | 是 |
| 23 | `shared/widgets/login_shell.dart:103` | 16 | 是 |
| 24 | `shared/widgets/login_shell.dart:121` | 17 | **否** |
| 25 | `shared/widgets/login_widget.dart:832` | 12 | 是 |
| 26 | `shared/widgets/qr_scanner_page.dart:77` | 14 | **否** |
| 27 | `shared/widgets/unified_auth_login_widget.dart:637` | 12 | 是 |
| 28 | `shared/widgets/webview_page_build.dart:40` | 14 | **否** |
| 29 | `shared/widgets/webview_page_build.dart:48` | 12 | 是 |

另有 3 处**变量**字号未进上述 29（正则要求数字字面量）：`schedule_course_cell.dart:190/221/238` 使用 `titleFontSize = narrow ? 10.5 : 12.0`、`metaFontSize = narrow ? 9.0 : 10.0`（`:132-133`）。按「出现 `fontSize:` 的行」统计则是 32 行。

**不在 appText 角色表（13/15/16/12/11/76/48/24/22）的字号**：9、9.5、10、10.5、13.5、14、17、18、20、25。它们集中在三处：我的页磁贴（20/15/12）、首页 hero 与资产条（18/25）、课表单元（9/9.5/10/10.5/12）。这三处恰好也是手写卡片 / 手写行最密集的区域。

### 3.7 分割线

| 目录 | `Divider(` | `VerticalDivider(` | 手绘 1px 盒 | 备注 |
|---|---:|---:|---:|---|
| `lib/features`（全部） | **0** | **0** | **0** | 门禁生效 |
| `lib/shared` + `lib/core` | **0** | **0** | **0** | — |
| `tools/architecture/check_decorative_dividers.dart` 豁免表 | — | — | — | 空表（`decorativeDividerAllowlist = []`，:88） |

`BorderSide` 仅 3 处，全部被门禁明确排除为「合法边框」：

| 文件:行 | 形态 | 判定 |
|---|---|---|
| `features/schedule/widgets/schedule_day_headers.dart:36-40` | `Border(bottom: BorderSide(width: 0.7))` | **最接近违规**：课表头与内容之间的横向发丝线，语义上是分割线 |
| `features/home/function_zone/function_zone_section.dart:402` | `BorderSide(color: primary, width: 1.4)` 选中描边 | 选中态，不是分割 |
| `features/grades/progress/requirement_tree_canvas.dart:250` | 节点 squircle 描边 | 图形边框，不是分割 |

### 3.8 死组件与单点组件

| 组件 | 生产调用点 | 判定 |
|---|---:|---|
| `GlassAppBarSpace` | **0** | 死代码（仅 `glass_top_bar.dart` 内导出，测试 0 次） |
| `LoginShell` | **0**（外部） | 只被自己的两个模态函数与测试使用；作为公开件时是死的 |
| `GlassOverlaySurface` | **0**（外部） | 仅 `glass_dialog_route.dart` 内部使用（属内部实现，不建议外部用） |
| `WebViewMainFrameLoadFailure` | 0 构造 | 数据载体，由 `webview_page.dart:436` 内部构造，不是 UI 死码 |
| `QrScannerPage` | **1** | 单点（`webview_page.dart:760`），不可独立复用 |
| `PlainTag` | **1** | 单点（`performance_diagnostics_page.dart:247`），且 0 测试 |
| `InfoPopoverButton` | **1** | 单点（`desktop_background_page.dart:405`），0 测试 |
| `AcademicWebEntryPage` | **1** | 单点（`routes.dart:320`） |
| `HomeFluidBackground` | **1** | 单点（`home_background_layer.dart:78`），但被 41 次测试引用 |
| `LoginWidget` | **1** | 单点（`login_shell.dart:333`） |
| `DetailLevelBar` / `DetailActionGrid` | 2 / 2 | 近单点（各 2 文件） |
| `RememberAccountTile` / `CaptchaRow` | 2 / 2 | 近单点，被两个登录组件各用一次 |
| `GlassNavBar` | 1 | 单点（`app_shell_page.dart:98`），改它=改全站 dock |
| `AppSearchField` | 4 | 低复用但非死码 |

零测试覆盖（但仍有生产调用）的共享件：`AppStateViewTransition`(0)、`InfoPopoverButton`(0)、`PlainSectionHeader`(0)、`PlainListRow`(0)、`PlainSwitchRow`(0)、`PlainSliderRow`(0)、`PlainTag`(0)、`QrScannerPage`(0)、`SystemDownloader`(0)。

---

## 4. 重设计影响索引

按「改一个组件会影响多少处」排序：

| 组件 | 影响调用点 | 影响文件 | 主要落点 |
|---|---:|---:|---|
| `PlainSectionHeader` | 49 | 18 | 设置 / 长兴 / 二课 / 诊断页 |
| `PlainListRow` | 44 | 13 | `settings_page`(15)、`performance_diagnostics_page`(8) |
| `GlassTopBar` | 32 | 31 | 全站 |
| `PlainListGroup` | 32 | 16 | 设置 / 长兴 / 桌面组件 |
| `SkeletonBox` | 20 | 10 | 各页加载态 |
| `AppErrorView` | 19 | 17 | 各页错误态 |
| `AppStatusTag` | 17 | 9 | 二课(6)、考试、成绩、图书馆 |
| `AppEmptyView` | 15 | 12 | 各页空态 |
| `AuthRequiredView` | 14 | 11 | 受保护页 |
| `PlainSwitchRow` | 14 | 7 | 设置 / 桌面组件 |
| `RefreshStatusLine` | 13 | 10 | 成绩 / 考试 / 电费 / 校园卡 |
| `AppCard` | 12 | 7 | 校园卡(3)、长兴(3)、图书馆(3)、二课(2) |
| `AppFilterChips` | 9 | 7 | 二课(4)、成绩、通知、体测、宿舍 |
| `AppTileSurface` | 7 | 4 | 首页功能区(3)、我的(2) |
| `AppDropdown` | 7 | 6 | 设置(3)、长兴(2) |
| `AppListTile` | 6 | 5 | 考试(2)、成绩、通知、二课 |
| `AppIconBadge` | 6 | 3 | 我的(2)、功能区(2)、长兴(2) |
| `GlassContainer` | 5 | 4 | 弹窗 / dock / banner |
| `AppFeedback` | 63 | 28 | 全站反馈 |

---

## 5. 未验证 / 边界

- **未验证**：视觉层「看起来是否一致」——本文只做符号与调用计数，没有逐页截图比对（`docs/design-baseline/screenshots/` 已有设备截图，但未与本文逐条对照）。
- **未验证**：`showGlassDialog` 在 `app_feedback.confirm` 内部的实际视觉与 `AlertDialog` 直连（`settings_page.dart:805/871`、`changxing_area_picker_dialog.dart:247`）是否一致。
- **未验证**：`AppCard` 的默认内边距 `EdgeInsets.symmetric(horizontal: 20, vertical: 16)`（`app_card.dart:26`）与 `AppSpacing.cardPadding`(16) 不一致是否是有意为之——token 存在但未被 `AppCard` 使用。
- **未验证**：深色模式下 `campus_card_payment_page.dart:570` 的 `Colors.white` 卡片是否另有主题覆盖。
- 本文不覆盖 `lib/app/`（shell、routes、theme 构建）与 `lib/features/*/widgets/` 内部私有组件的逐一清单，只登记与共享层发生竞争的那部分。
