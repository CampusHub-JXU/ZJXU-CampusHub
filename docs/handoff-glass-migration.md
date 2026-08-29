# 视觉改造（玻璃材质）交接文档

> 写于 2026-08-29。供新会话接手「毛玻璃/液态玻璃 Apple 质感视觉改造 + bugfix」后续工作。
> 分支 `master`，版本 `0.5.4+13`，全部改动已推送 origin。

## 已完成（按 commit）

| Commit | 内容 |
|--------|------|
| `67d4f36` 及更早 | 学期自动识别 bugfix 前置（CurrentTermResolver、周一对齐、假期语义） |
| `0b7efb6` | 微信拉起通道 / service hall |
| `76255d2` | 课表学期 bugfix：自动识别学年学期、未开学语义、周一对齐、真机验证通过 |
| `59f309c` | Property-based Testing（另一会话产出，周一对齐模型） |
| `77e98e6` | 玻璃基建 Phase 1：AppRadius/AppShape(squircle)、GlassContainer、GlassNavBar 悬浮胶囊底栏（74 高）、主题组件 squircle 化 |
| `e7dfc03` | 学期解析单测 |
| `feat(theme)` (8/29) | Phase 2a：玻璃参数收敛 GlassStyleController（enabled/blurSigma/tintOpacity 持久化）、HomeCardContainer 薄包装、个性化页全局材质开关（总开关+模糊强度+透明度滑条）、新增 AppAppBar/GlassAppBarSpace |
| `refactor(ui)` (8/29) | Phase 2c：32 处 `AppBar(` → `AppAppBar(`（28 页）+ campus_card SliverAppBar 接 GlassAppBarSpace |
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
