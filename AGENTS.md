# AGENTS.md

Guidance for agentic coding assistants working in this repository.

## Project Snapshot
- App: **嘉兴大学-智能中台 (JXU-CampusHub)**, a Flutter campus hub for 嘉兴大学.
- Version: `0.5.3+12`
- Stack: Flutter + Dart 3 (SDK ^3.11.0) + Material 3 + `go_router` + `dio`.
- Architecture: feature-first modules under `lib/features/`.
- State: Flutter local state only (`StatefulWidget` + `setState`). No Provider/Bloc/Riverpod.
- Routing: centralized in `lib/app/routes.dart`, navigation via `context.pushNamed(...)`.
- Theme: Material 3 seed theme in `lib/app/theme.dart`, light/dark follows system.
- Shell: `AppShellPage` uses `StatefulShellRoute.indexedStack` for bottom tab navigation.
- Feature Hub: service entry metadata is defined in `lib/core/config/feature_entry_catalog.dart`.

## Key Dependencies
- `go_router ^14.0.0` — 路由
- `dio ^5.7.0` + `cookie_jar` + `dio_cookie_manager` — 网络 & Cookie 持久化
- `flutter_secure_storage ^9.2.2` — 凭证存储
- `pointycastle ^3.9.1` — 加密（RSA/AES/MD5 等逆向工程算法）
- `flutter_inappwebview ^6.1.5` — 内嵌 WebView
- `html ^0.15.6` — HTML 解析
- `shared_preferences ^2.3.0` — 轻量 KV 存储
- `connectivity_plus ^6.0.0` + `internet_connection_checker_plus ^2.5.0` — 网络状态检测
- `path_provider ^2.1.0` — 文件路径
- `file_picker ^10.1.9` — 文件选择
- `flutter_svg ^2.0.0` — SVG 渲染
- `flutter_staggered_grid_view ^0.7.0` — 功能页交错网格卡片布局
- `qr_flutter ^4.1.0` — QR 码生成
- `mobile_scanner ^6.0.5` — 原生扫码
- `charset ^2.0.1` — 编码处理
- `flutter_local_notifications ^18.0.1` — 本地通知
- `workmanager ^0.9.0` — 后台任务调度
- `image_picker ^1.1.2` — 图片选择
- `palette_generator ^0.3.3+4` — 调色板提取
- `url_launcher ^6.3.1` — 外部链接启动
- `package_info_plus ^8.0.0` — 应用信息

## MCP Tools Priority (Reverse Engineering Focus)

本项目核心挑战是**逆向学校教务系统 API**，因此 MCP 工具使用优先级如下：

| 优先级 | MCP 工具 | 用途 |
|-------|---------|------|
| **P0** | **Chrome DevTools MCP** | 抓包分析教务系统 HTTP/HTTPS 请求、逆向 JS 加密、分析 Cookie/Session 机制 |
| P1 | Flutter DevTools | Flutter UI 调试、应用内网络监控 |

### 逆向工程工作流

1. **需求分析**：确定需要逆向的教务功能（如课表查询、成绩查询）
2. **Chrome DevTools 抓包**：
   - 在浏览器中打开教务系统
   - 使用 Chrome DevTools MCP 捕获关键操作的网络请求
   - 分析请求 URL、Headers、Payload、Response 结构
   - 如有加密/签名，定位前端 JS 代码并逆向算法
   - 涉及教务系统页面结构、登录态判断、Cookie/Session 行为时，优先直接用 Chrome DevTools MCP 抓真实页面和网络数据，不要用 `webfetch`、网页摘要或搜索结果替代，除非用户明确允许
3. **API 封装**：在 `lib/core/network/` 或对应 feature 的 service 中实现
4. **UI 开发**：在 `lib/features/<module>/` 中实现页面

### 关键注意点

- 教务系统通常有反爬机制，需控制请求频率
- 注意处理登录态（Cookie/JWT）的获取和刷新
- 验证码识别可能需要额外处理
- 部分接口需要特定 Headers（如 `Referer`, `X-Requested-With`）

## Repository Structure
```text
lib/
  main.dart
  app/
    app.dart
    app_bootstrap_controller.dart
    app_route_observer.dart
    app_shell_page.dart
    routes.dart
    text_scale_controller.dart
    theme.dart
    theme_mode_controller.dart
  core/
    auth/
      academic_auth_guard.dart
      connect_mode_resolver.dart
      credential_store.dart
      unified_auth.dart
      zhengfang_auth.dart
    config/
      app_config.dart
      feature_entry_catalog.dart
    crypto/
      auth_crypto.dart
      auth_crypto_config.dart
    logging/
      app_logger.dart
    network/
      cookie_interceptor.dart
      cookie_interceptor_io.dart
      cookie_interceptor_stub.dart
      dio_client.dart
      network_settings.dart
      proxy_mode.dart
      proxy_mode_io.dart
      proxy_mode_stub.dart
    semester/
      current_term_resolver.dart
      schedule_term_context.dart
      semester_calendar.dart
    shortcut/
      app_shortcut_service.dart
    notification/
      app_notification_service.dart
      background_task_service.dart
    theme/
      app_design_tokens.dart
      app_theme_builder.dart
      app_theme_palette.dart
      glass_style_controller.dart
    update/
      update_checker.dart
      update_model.dart
      update_service.dart
      update_source.dart
  features/
    campus_card/
      campus_card_page.dart
      campus_card_payment_page.dart
      campus_card_service.dart
      ecard_service.dart
    changxing_jiada/
    dorm_electricity/
    exam/
    grades/
    home/
      home_controller.dart
      home_page.dart
      widgets/
        home_campus_card_balance_card.dart
        home_card_container.dart
        home_dorm_electricity_card.dart
        home_dorm_services_card.dart
        home_grades_card.dart
        home_header_card.dart
        home_header_schedule_status.dart
        home_exam_countdown_card.dart
        home_more_services_card.dart
        home_next_course_content.dart
        home_notice_card.dart
    library/
    my/
    notice/
    notification_center/
      notification_center_page.dart
    schedule/
      schedule_page.dart
      schedule_service.dart
      schedule_model.dart
      schedule_cache_snapshot.dart
      schedule_change_rule.dart
      schedule_constants.dart
      schedule_slot_times.dart
      schedule_term_context.dart
      schedule_week_view_model.dart
      controllers/
        schedule_page_controller.dart
      widgets/
        schedule_change_sheet.dart
        schedule_course_cell.dart
        schedule_day_headers.dart
        schedule_grid.dart
        schedule_info_banner.dart
        schedule_slot_column.dart
    second_classroom/
    service_hall/
    service_hub/
      service_hub_page.dart
      service_hub_usage_store.dart
    shuati/
      shuati_asset_service.dart
      shuati_webview_page.dart
    settings/
      settings_page.dart
      personalization_page.dart
      theme_settings_page.dart
      widgets/
        personalization_background_section.dart
        personalization_glass_section.dart
        personalization_shader_section.dart
    sjjx_notice/
  shared/
    widgets/
      app_app_bar.dart
      auth_required_view.dart
      balance_card.dart
      glass_container.dart
      glass_nav_bar.dart
      login_shell.dart
      login_widget.dart
      network_error_toast.dart
      qr_scanner_page.dart
      scholar_button.dart
      ship_card.dart
      unified_auth_login_widget.dart
      unified_auth_protected_webview_page.dart
      update_dialog.dart
      webview_page.dart
      webvpn_protected_webview_page.dart
      zhengfang_protected_webview_page.dart
```

Feature 文件命名约定:
- Page: `<module_name>_page.dart`
- Service: `<module_name>_service.dart`
- Model: `<module_name>_model.dart`

## Build / Lint / Test Commands
Run commands at repo root: `<repository-root>`

### Setup
```bash
flutter pub get
```

### Run
```bash
flutter run
```
For local Android debugging with less platform log noise:
```powershell
.\tools\flutter_run_clean.ps1
.\tools\flutter_run_clean.ps1 -OnlyAppLogs
```

### Sync Bundled Shuati PWA
```powershell
.\tools\sync_shuati_pwa.ps1              # builds ..\shuatipwa and syncs dist into assets/shuatipwa
.\tools\sync_shuati_pwa.ps1 -SkipBuild   # syncs an already-built dist
.\tools\sync_shuati_pwa.ps1 -Install     # runs npm install/ci before build
.\tools\flutter_with_shuati_pwa.ps1 run --release
```
`assets/shuatipwa/` is the committed app-bundled copy. Do not manually copy `dist`; use the script so `embed_manifest.json` records the PWA package version, source commit, dirty flag, file count, and dist hash.
When actively editing the PWA source locally, use `tools/flutter_with_shuati_pwa.ps1` instead of raw `flutter run --release`; it builds/syncs the sibling `..\shuatipwa` project before invoking Flutter. If the app is already installed/running, rebuild/reinstall through the wrapper after PWA source changes because the bundled WebView reads installed Flutter assets, not the live source tree. The release workflow and optional CI APK smoke test checkout `FHfanshu/shuatipwa`, build it, and sync it before `flutter build`; set `shuati_pwa_ref` for a branch/tag/commit, and add `SHUATI_PWA_REPO_TOKEN` if that repo is private.

### Lint / Analyze
```bash
flutter analyze
```
Lint config is inherited from `package:flutter_lints/flutter.yaml` via `analysis_options.yaml`.

### Tests
```bash
flutter test
flutter test test/path/to/file_test.dart
flutter test --plain-name "case name substring" test/path/to/file_test.dart
```

### Local CI / Diagnostics
```powershell
.\tools\ci_test.ps1 -SkipFullTest       # 快速回归：workflow、排障、格式、analyze、重点测试
.\tools\ci_test.ps1 -WithCoverage       # 完整本地 CI：含 flutter test --coverage
python tools\test_diagnostics.py        # 结构性排障报告
python tools\test_diagnostics.py --list-checks
```
`tools/test_diagnostics.py` 会输出 `build/test_diagnostics/test_diagnostics.md` 与 `.json`，并覆盖路由/功能入口一致性、命名、超大文件、feature 测试缺口、feature 层直接 `Dio()`、绕过 `AppLogger` 等结构性风险。CI 默认 `--fail-on error`，warning 用于集中暴露待治理风险，不应被忽略。

### Build
```bash
flutter build apk
flutter build ios
```

## Code Style Guidelines
Follow Dart/Flutter defaults first, then these project conventions.

### Imports
- Group imports in this order:
  1) Dart SDK (`dart:*`)
  2) Package imports (`package:*`)
  3) Relative project imports (`../`, `../../`)
- Keep one blank line between groups.
- Prefer relative imports for local files (matches existing codebase).

### Formatting and File Design
- Run `dart format .` after edits.
- Use trailing commas to keep formatter output stable.
- Keep files focused (one major widget/service/model per file).
- **Single file must not exceed 1000 lines.** If a file grows past ~800 lines, proactively extract widgets, helpers, or sub-services into separate files.
- After splitting files, keep dependencies as a DAG: lower-level models/services/widgets may be imported upward, but avoid circular imports between pages, widgets, controllers, and services.
- Prefer `const` constructors/widgets where possible.
- Prefer `final` for locals/fields unless mutation is needed.

### Types and Null Safety
- Keep strict null safety; avoid nullable fields unless required by flow.
- Use explicit return types for services/models (e.g., `Future<List<GradeEntry>>`).
- Parse remote payloads defensively (`as String? ?? ''`, `tryParse`, sane defaults).
- Prefer typed Dio calls (`get<Map<String, dynamic>>`, `post<String>`, etc.).

### Naming
- Files: `snake_case.dart`
- Classes/enums/typedefs: `PascalCase`
- Methods/variables/params: `camelCase`
- Private members: leading underscore (`_field`)
- Route names/paths: kebab-like strings (e.g., `'campus-card'`, `'/campus-card'`)
- Keep UI text Chinese when surrounding UI is Chinese.

### Widgets, State, and Routing
- Keep page state local inside `State` classes.
- Do not introduce Provider/Bloc/Riverpod unless explicitly requested.
- For async UI work, check `mounted` before `setState` after `await`.
- Keep loading/error/content branch patterns used by existing pages.
- Register new pages in `lib/app/routes.dart` and navigate by route name.

### Networking, Auth, and Security
- Use shared `DioClient.instance.dio`; do not instantiate ad-hoc Dio clients.
- Keep HTTP calls in `*_service.dart`, not in widget build methods.
- Preserve cookie/session handling through existing cookie interceptor setup.
- 教务业务接口必须使用 `ZhengfangAuth.instance.academicDio` 并通过 `buildPortalUrl(...)` 生成绝对地址，确保直连与 WebVPN 模式使用各自正确的 CookieJar；不要直接使用固定的 `DioClient.instance.dio` 请求教务接口。
- Store credentials only via `CredentialStore` (`flutter_secure_storage`).
- 校外教务登录是明确的两阶段流程：先用 `UnifiedAuthService` 为 `ZhengfangAuth.webVpnGatewayServiceUrl` 建立 CAS/WebVPN 网关会话，再由 `ZhengfangAuth` 获取正方教务验证码并提交教务账号；CAS 成功不得直接标记为教务登录成功。
- 一卡通统一认证凭据与正方教务凭据必须分别使用 `saveUnifiedAuthCredentials` 和 `saveCredentials` 存储，不得复用同一输入或互相覆盖。
- `jwzx.zjxu.edu.cn` 当前通过 WebVPN 的 HTTPS 代理路径访问；构造代理 URL 时必须保留源站协议，不要回退到旧 `/http/` 教务前缀。
- 校园卡 FineReport 页面 `mobilehall.zjxu.edu.cn` 在校外必须先建立 WebVPN 网关会话，再完成目标服务 CAS，并使用对应 HTTPS WebVPN 代理地址；余额刷新请求需合并并发调用，避免重复签发 CAS ticket。
- Never log plaintext credentials, tokens, or cookies.
- 日志中已对学号、密码、手机号、JSESSIONID 做正则脱敏（见 `AppLogger._scrub`）。

### Logging Conventions
- 使用 `AppLogger.instance.log(...)` 或分类快捷方法（如 `auth/network/webview/ui`），不要继续新增无分类字符串日志。
- 日志级别使用原则：`debug` 仅保留排障细节，`info` 用于关键状态变化，`warn` 用于可恢复异常或回退分支，`error` 用于真实失败。
- `webview` 与 `network` 明细日志默认视为高噪音信号，应受 `LogConfig` 开关控制，不要默认常开。
- 需要捕获异常时优先传入 `error` / `stackTrace` 参数，不要把完整堆栈硬编码拼进 message。
- 调整日志系统时，应同时检查 `main.dart` 全局异常捕获、`settings_page.dart` 调试开关与相关测试。

### Error Handling
- Catch `DioException` for network failures with user-friendly messages.
- Use broad `catch` as fallback to avoid UI crashes.
- Surface errors to UI state (`_error`) and provide retry actions.
- Swallow errors only when intentionally non-blocking (e.g., captcha refresh).

### Common Pitfalls
- Do not create a new `Dio()` in features; always use `DioClient.instance`.
- Do not put HTTP calls directly in `build`; keep them in services.
- Do not call `setState` after `await` without verifying `mounted`.
- Do not add new routes without updating `lib/app/routes.dart`.
- Do not edit generated output in `build/` or `.dart_tool/`.

## Testing Guidance
- Add or update tests for parsing, auth flows, and non-trivial widgets.
- Prefer unit tests for model parsing and service mapping boundaries.
- Use widget tests for state transitions (loading -> error -> content).
- Name tests in `snake_case` and end files with `_test.dart`.
- 新增 feature 时，应同步补充 `test/features/<module>/` 下的 parser/service/widget 覆盖；暂未覆盖会被 `feature_test_presence` 诊断为 warning。
- 新增或修改路由、功能入口、日志、网络调用、文件拆分时，必须运行 `python tools/test_diagnostics.py` 或 `.\tools\ci_test.ps1 -SkipFullTest`，不要只依赖 `flutter analyze`。
- 扩展排障规则时，按 `docs/test-diagnostics.md` 注册新的 `DiagnosticCheck`，先用低误报规则；历史问题先以 warning 暴露，确定会破坏构建、路由、登录、数据或安全时再升级为 error。
- 测试基线重置统一走 `test/helpers/test_setup.dart`，新增可缓存状态的 service 时补充 `debugReset()` 或等价测试钩子。
- 涉及 `PopupMenuButton`、对话框、平台通道等交互时，测试需先触发真实 UI 入口，再断言菜单项或回调结果，避免直接查找懒加载菜单内容。
- 变更日志、认证、WebView、网络层时，优先回归 `test/core/auth/`、`test/core/update/`、`test/shared/widgets/`、`test/features/campus_card/`、`test/features/grades/`。

## Agent Workflow Checklist
1. Read related files first (`routes.dart`, feature page/service/model, core auth/network).
2. Make minimal edits consistent with nearby code.
3. Run `python tools/test_diagnostics.py` after structural changes, or `.\tools\ci_test.ps1 -SkipFullTest` when CI behavior may be affected.
4. Run `flutter analyze` after Dart changes.
5. Run relevant tests (`flutter test` or single-file command); use `.\tools\ci_test.ps1 -WithCoverage` before release/CI-sensitive changes.
6. Avoid new state-management frameworks unless requested.
7. Do not edit generated artifacts (`build/`, `.dart_tool/`, generated platform files).

## AGENTS.md 维护约束

**当发生以下重大变更时，必须更新本文件：**

1. **仓库结构重大变更**
   - 新增/删除/重命名 `lib/features/` 下的模块
   - 新增/删除/重命名 `lib/core/` 下的核心服务
   - 新增/删除/重命名 `lib/shared/widgets/` 下的共享组件
   - `lib/app/` 下的架构调整（路由、主题、Shell 等）

2. **依赖变更**
   - `pubspec.yaml` 中新增/删除/升级核心依赖（影响 API 调用、加密、WebView 等）
   - 新增/删除平台通道（MethodChannel/EventChannel）

3. **认证/授权体系变更**
   - 新增/替换登录方式
   - 新增/删除 API 域名或 WebVPN 路由
   - 加密算法变更

4. **架构模式变更**
   - 引入新的状态管理方案
   - 引入新的路由方案
   - 引入新的网络请求方案

5. **CI / 测试排障体系变更**
   - 新增/删除/重命名 `.github/workflows/` 下的 CI 或发布 workflow
   - 新增/删除/重命名 `tools/ci_test.ps1`、`tools/test_diagnostics.py` 或相关排障脚本
   - 调整 `tools/test_diagnostics.py` 的 error/warning 规则、CI 阻断条件或报告产物
   - 新增会影响测试基线、排障报告或本地 CI 入口的仓库规范

**更新 AGENTS.md 后，应同步更新 `docs/design-guidelines.md`（如存在）。**

## Android Emulator Setup

When working with the Android emulator for this China-focused app:

### Recommended: Use the provided script
```powershell
.\tools\emulator_zh.ps1          # PowerShell
.\tools\emulator_zh.bat          # CMD
```

### Manual timezone setup (if needed)
```bash
# Set timezone to GMT+8 (China Standard Time)
adb shell settings put global time_zone GMT+8
adb shell settings put global auto_time 0
adb shell settings put global auto_time_zone 0

# Verify
adb shell date
adb shell settings get global time_zone  # Should output: GMT+8
```

### Launch from command line with timezone
```bash
emulator -avd <emulator_name> -timezone Asia/Shanghai
```

---

## Recent Audit Log Summary

> 以下为 `docs/audit-log.md` 的压缩摘要，完整日志请参阅 `docs/audit-log.md`。

| 日期 | 哈希 | 类型 | 修改摘要 |
|------|------|------|----------|
| 2026-04-11 | `acc6beb` | fix | 版本修正 0.2.2+3，补强 Gitee Release 上传链路 |
| 2026-04-11 | `bc7d954` | fix | 修复 Gitee tag 返回 200 null 时误判已有 release |
| 2026-04-11 | `d18ccf8` | feat | 更新检查切换 Gitee 镜像，新增 GitHub→Gitee 同步工作流 |
| 2026-04-11 | `02d8883` | refactor | 课表分页滚动优化，RepaintBoundary 减少重绘 |
| 2026-04-11 | `01de721` | refactor | 抽取 WebVPN 认证/校验入口，补齐首进校验过渡态 |
| 2026-04-11 | `db06034` | fix | WebVPN 页面首进前置 session 校验 |
| 2026-04-11 | `9df42a2` | fix | WebVPN 受保护页原生登录兜底与模式强制切换 |
| 2026-04-11 | `9d05d73` | fix | 修复非校园网场景误走直连导致 WebVPN session 缺失 |
| 2026-04-11 | `b6ae559` | refactor | 统一登录体，合并三个登录组件，WebVPN 无感切换 |
| 2026-04-10 | `12c274b` | feat | 统一登录弹窗，GitHub Release 更新检查 |
| 2026-04-10 | `de4085d` | fix | 提取硬编码 WeChat App ID 到 AppConfig |
| 2026-04-10 | `8644706` | feat | 实践教学通知模块 sjjx_notice |
| 2026-04-10 | `7fa833c` | feat | Android 桌面快捷方式，课表调课提醒面板 |
| 2026-04-10 | `631cd66` | fix | 拆分统一认证与教务会话存储，代理回退 |
| 2026-04-10 | `3d5920a` | feat | wx.scanQRCode 桥接，原生扫码 |
| 2026-04-10 | `daea2b1` | fix | WebVPN CAS SSO 自动重定向增加 5 秒超时 |
| 2026-04-10 | `c2ed6d7` | fix | 修复 WebVPN 已认证状态下验证码加载 404 |
| 2026-04-10 | `34bb8ce` | feat | WebVPN 一卡通入口统一，微信拉起通道 |
