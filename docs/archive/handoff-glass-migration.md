# 视觉改造（玻璃材质）交接文档

> 写于 2026-08-29。供新会话接手「毛玻璃/液态玻璃 Apple 质感视觉改造 + bugfix」后续工作。
> 分支 `master`。**2026-08-29 第三批工作（首页信息架构重构 + 文字缩放修复）已完成但未提交**，见「第三批工作日志」；第一/二批日志同样未提交，见文末。

## 已完成（按 commit）

| Commit | 内容 |
|--------|------|
| `67d4f36` 及更早 | 学期自动识别 bugfix 前置（CurrentTermResolver、周一对齐、假期语义） |
| `0b7efb6` | 微信拉起通道 / service hall |
| `76255d2` | 课表学期 bugfix：自动识别学年学期、未开学语义、周一对齐、真机验证通过 |
| `59f309c` | Property-based Testing（另一会话产出，周一对齐模型） |
| `77e98e6` | 玻璃基建 Phase 1：AppRadius/AppShape(squircle)、GlassContainer、GlassNavBar 悬浮胶囊底栏（74 高）、主题组件 squircle 化 |
| `e7dfc03` | 学期解析单测 |
| `feat(theme)` (8/29) | Phase 2a：玻璃参数收敛 GlassStyleController（enabled/blurSigma/tintOpacity 持久化）、HomeCardContainer 薄包装、个性化页全局材质开关（总开关+模糊强度+透明度滑条）、新增 GlassTopBar/GlassAppBarSpace |
| `refactor(ui)` (8/29) | Phase 2c：32 处 `AppBar(` → `GlassTopBar(`（28 页）+ campus_card SliverAppBar 接 GlassAppBarSpace |
| `05093f2` | Phase 2d（3 个并行子智能体完成）：AppCard 接全局参数+squircle、ShipCard 描边/阴影对齐、课表信息横幅玻璃化+圆角 token 化、功能页 tile 玻璃 tint 面（无新增模糊） |

质量门现状：`flutter analyze` 0 issue；`flutter test` 414 过 / 1 跳过；`test_diagnostics` 0 error / 2 warning（均为历史超大文件：changxing_jiada 840 行、second_classroom 958 行）。

真机验证（小米 2510DRK44C，设备 id `8d0d9702`）：亮色首页/功能/我的/设置、深色首页均截图检查通过。

## 设计体系硬约束（后续改动必须遵守）

1. **参数单一来源**：所有玻璃组件读 `GlassStyleController.instance`（`lib/core/theme/glass_style_controller.dart`），不要自建开关。
2. **三级材质** `GlassTier`：`card`（默认不模糊，tint+描边）/ `nav`（sigma 24，每屏至多 1）/ `overlay`（sigma 30，弹层）。**每屏 BackdropFilter ≤ 3**；shell 标签页底栏+顶栏已占 2，卡片一律 `blurred: false`。
3. **BackdropFilter 裁剪铁律**：ClipRRect/ClipRect 必须放在 BackdropFilter 的**祖先**位置——它作用于整个父层 backdrop，不裁剪会糊整屏（踩过坑）。
4. 嘉大红是唯一 accent；WCAG AA 对比度；深浅两套同步；中文文案；零功能变更；不引入 Provider/Bloc/Riverpod。
5. 玻璃 tint=渐变（顶部受光高光+底部回光），gradient 会覆盖 color，需用 `Color.alphaBlend` 合成进渐变色。

## 环境 / 工具

- **Dart MCP 已装好**：`dart_mcp_server 1.1.1`（pub global），项目根 `.mcp.json` 指向它（本机绝对路径，已 gitignore）。**新会话启动即生效**，提供 hot_reload/hot_restart/widget_inspector/get_app_logs/list_devices/launch_app 等——UI 验证优先用它，别再 adb 手点坐标（截图是缩放图，物理坐标=图上坐标×1.2565，容易点错）。
- 真机调试装机：`flutter build apk --release` + `adb install -r`；小米会弹 USB 安装确认框，需在手机上点允许。
- 本地 CI：`.\tools\ci_test.ps1 -SkipFullTest`；结构诊断：`python tools\test_diagnostics.py`。

## 后续方向（Phase 3 候选，等用户拍板）

- **动效**：Apple 质感四要素中「动」完全未做——按压弹性、卡片入场、页面转场、导航切换动画。
- 深色模式逐页细调（目前只抽查了首页）。
- 对话框/底部弹层/菜单应用 `GlassTier.overlay`（BottomSheetTheme 已 squircle，但未挂模糊层）。
- WebView 内页面、登录壳（login_shell/login_widget）的玻璃化统一。
- 超标文件拆分：changxing_jiada_page(840)、second_classroom_page(958)。
- 教务系统真实页面学期解析验证（CurrentTermResolver 有 warn 日志兜底，未用真实 HTML 验证过）。
- 发布：tag + Release 工作流。

## 本会话遗留小项

- 无未提交代码。`.mcp.json` 在工作区（已 gitignore，勿提交）。
- `lib/shared/widgets/app_card.dart` 的 `glassEnabled=true` 目前**不产生模糊**（纯 tint），只有 my_page 在用且默认关闭；若要它参与模糊需复核每屏预算。

---

## 第三批工作日志（2026-08-29 傍晚，本会话，未提交）

### 1. 首页信息架构重构（Apple-flavored，按 docs/JXU-CampusHub-home-redesign-apple-flavored.md 实施）
- **单一滚动面**：`HomePage` 弃用固定 Header + `Expanded(SingleChildScrollView)` 双列卡片墙，改为 `CustomScrollView + SliverList.list`；信息顺序 Hero →（可选）事件横幅 → Status Strip → 今天 → 本周 → 常用 → 全部校园服务；底部预留 `_bottomNavClearance=110` 净空。
- **展示与数据分离**：新增 `lib/features/home/models/home_snapshot.dart`、`models/home_presentation.dart`、`home_presentation_resolver.dart`（纯函数，Hero 7 态：正在上课 > 下一节课 > 24h 内考试 > 未开学倒计时 > 学期已结束 > 今天没课/近期无课 > 未登录；原 `_buildNextCourseState` 的 14 天扫描与未开学语义完整移植）。
- **新 widgets**：home_primary_status_hero / home_event_banner / home_status_strip / home_today_section / home_week_section / home_quick_actions；`HomeCardContainer` 改 `blurred: false`（内容层去玻璃）。删除旧卡片组件 10 个（grep 确认零引用）。
- **动态优先级**：无考试不出考试卡、无异常不出横幅；低电量(≤10 度)/低余额(≤¥20)/临近考试升级横幅，alert 单条按 考试>低电量>低余额 取舍。
- 测试：resolver 21 用例 + home_page 11 用例（`test/features/home/`），`home_grade_chart_card_test.dart` 随组件删除。

### 2. 顶层文字缩放无障碍修复
- `app.dart` builder 弃用绝对 `TextScaler.linear` 覆盖，改挂 `AppTextScaleScope`（系统 textScaler × 用户倍率；默认 0.9 = 完全跟随系统）。设置页文案补充"在系统字体大小基础上叠加调整"。`test/app/text_scale_controller_test.dart` 增补 3 用例（透传/相乘/组合）。

### 3. 预览场景扩展
- `preview_render_test.dart` 新增 `page_home_rich_light/dark`（超高视口 412x1720 一次呈现全部分区；种子：今天跨下午/晚间课程、明天考试横幅、余额/电费新鲜缓存——缓存命中离线不弹错误 Toast）；`preview_support.dart` 的 `pumpPreviewScene` 增加 `logicalSize` 参数。
- judge 视觉验收：首轮 5/5 pass；深色两处 nice-to-have（事件横幅 errorContainer 过饱和压过 Hero、「N 场考试」小字偏灰）已修——横幅深色改 `alphaBlend(errorContainer@0.70, surfaceContainerLow)`、考试强调色深色下 `Color.lerp(error, white, 0.28)`，复检通过无回归。

### 4. 验收结果
- `flutter analyze` 0 issue；全量 `flutter test` 通过（473+/16 skip）；`test_diagnostics` 0 error / 2 warning（历史大文件）；judge 复检 pass。
- 文档同步：`docs/design-guidelines.md` §5.1 改写为"校园状态页"新 IA；`docs/agents/project-structure.md` home 文件树更新。
- 改动未 commit。Flutter SDK 升级（3.44.4 → 3.47）属设计文档 PR1 项，本批未做（当前 3.44.4 可用，升级涉及 Gradle/依赖兼容，建议单独处理）。

---

## 第二批工作日志（2026-08-29 下午，本会话，未提交）

### 1. 预览渲染基建（新）
- `test/preview/preview_render_test.dart`：15 个视觉场景（组件画廊 light/dark、三级玻璃彩色背景对比、顶栏毛玻璃滚动诊断、悬浮底栏 shell、home 三态、service_hub/my/settings/personalization/theme_settings/campus_card）。普通 `flutter test` 全部 skip；`tools/render_previews.ps1` 设 `JXU_PREVIEW_RENDER=1` + `--update-goldens` 输出 PNG 到 `preview/render/`（已 gitignore）。
- `test/helpers/preview_support.dart`：预览垫片——本机字体注册为 'Inter'/'Roboto'/'Ahem' 家族 + MaterialIcons、HttpOverrides 屏蔽外发网络（127.0.0.1:9 立即拒绝）、按钮主题 textStyle 补丁（无 fontFamily 的显式样式在测试环境是豆腐块）。**坑**：FontLoader 必须在 `setUpAll`（真实事件循环）调用，放 `testWidgets` 的 FakeAsync 区会永久挂起。
- grades/schedule 没有页面级场景：离线时网络重试 Timer 触发 flutter_test 的 pending-timer 断言，故从场景集移除（未登录态由 campus_card 场景覆盖）。

### 2. 玻璃真实高斯模糊（核心变更）
- `GlassStyleController.sigmaFor(tier)` 成为三档模糊强度单一来源：card=blurSigma，nav=clamp(blurSigma+10,16,30)，overlay=clamp(blurSigma+16,22,36)；`shouldBlur()=enabled && blurSigma>0.5`（滑条 0 = 全档无 BackdropFilter）。**「模糊强度」滑条此前只影响默认不模糊的 card 层（形同虚设），现在对顶栏/底栏/弹层/卡片全部生效。**
- `GlassTier.card` 默认真实模糊（`blurred:true` 可显式关）；密集列表用 `blurred:false`。
- tint 减淡让磨砂可见（真机上原 0.72 alpha 顶栏近乎白板）：顶栏 light 0.72→0.50 / dark 0.58→0.44；nav light 0.62→0.52 / dark 0.52→0.42；overlay light 0.86→0.66 / dark 0.78→0.58。card 仍跟随用户 tintOpacity（0.2-1.0）。
- 新增 `lib/shared/widgets/glass_dialog_route.dart`（showGlassDialog / showGlassModalBottomSheet / GlassOverlaySurface），update_dialog 已迁移为示范；schedule_change_sheet 等其余弹层待迁移。
- 真机证据链：8/29 截图里顶栏模糊其实生效但 tint 过高看不见；金色渲染（flutter_tester）模糊正常。**改动后尚未真机复检**——建议真机 hot reload 看首页/功能页/设置页的新材质（Dart MCP 可用）。

### 3. 页面视觉统一
- 成绩页配色 token 化：`lib/features/grades/grades_score_palette.dart`（GradeBand 五档 + gradeBandColor），删除硬编码蓝/橙分数与 3px 彩色顶条；分布图柱色同源。及格档=primary HSL 梯度，不及格=error 亮度校准（酒红主题下 primary/error 色相接近，靠亮度错开）。
- 新增 `AppErrorView`/`AppEmptyView`，迁移 9 个页面的裸错误/空态（dorm、campus_card_payment、exam、schedule、notice、sjjx、notification_center、second_classroom、grades、service_hub）。
- 死代码删除：`service_hub_card.dart`、`grades_gpa_card.dart`（零引用）。
- `ScholarButton` 文字样式改 DefaultTextStyle.merge（保留主题字体家族，修复测试环境豆腐块，真机观感不变）。
- 遗留：second_classroom 搜索框是 onSubmitted 提交式，AppSearchField 需加 `onSubmitted` 才能迁移（涉及交互语义，待拍板）；webview 子体系错误分支未动。

### 4. 验收结果
- `flutter analyze` 0 issue；`flutter test` 446 过 / 16 跳过（15 个为预览场景正常 skip）；`test_diagnostics` 0 error / 2 warning（历史超大文件）。
- judge 视觉验收（对 preview/render 15 张）：首轮 3 fail（均为按钮主题字体豆腐块），修复后复检 **15/15 pass、无 must-fix**。
- AGENTS.md（共享组件清单、预览渲染命令）与 `docs/design-guidelines.md`（玻璃三级体系替换旧「底栏禁玻璃」红线）已同步更新。
- 改动未 commit；`preview/`（真机截图）与 `preview/render/`（渲染产物）均不入库，前者当前仍 untracked。
