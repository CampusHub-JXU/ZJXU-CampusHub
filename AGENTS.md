# AGENTS.md

Guidance for agentic coding assistants working in this repository.

## Repository Model

本项目采用 **双仓库模型**：
- **dev 仓库（闭源）**：主开发仓库，包含完整的专有实现（WebVPN 逆向、加密算法等）
- **public 仓库（开源）**：开源镜像，使用 GitHub Actions 同步 dev 仓库中的可公开代码

凡是影响 App 构建、运行、登录、原生桥接、更新、跳转的代码，dev/public **必须保持一致**，否则 public 仓库产出的 release 将不可用。
凡是仅服务于私有开发流程、内部文档、代理说明、逆向分析过程的文件，可以仅保留在 dev。
不要为了“美化开源仓库”而删改运行必需实现；只要代码是 App 正常运行所依赖的，就应纳入 public 同步范围。

AGENTS.md 仅存在于 **dev 仓库**中，public 仓库通过 CI/CD 从 dev 仓库同步。
Release 构建以 dev 仓库为唯一权威来源：GitHub Actions 在 dev 仓库内构建 APK，并将同一产物分发到 public GitHub Release 与 Gitee public Release；public 仓库不再单独承担权威 APK 构建。

## Project Snapshot
- App: **嘉兴大学-智能中台 (JXU-CampusHub)**, a Flutter campus hub for 嘉兴大学.
- Version: `0.2.4+1`
- Stack: Flutter + Dart 3 (SDK ^3.11.0) + Material 3 + `go_router` + `dio`.
- Architecture: feature-first modules under `lib/features/`.
- State: Flutter local state only (`StatefulWidget` + `setState`). No Provider/Bloc/Riverpod.
- Routing: centralized in `lib/app/routes.dart`, navigation via `context.pushNamed(...)`.
- Theme: Material 3 seed theme in `lib/app/theme.dart`, light/dark follows system.
- Shell: `AppShellPage` uses `StatefulShellRoute.indexedStack` with `PageView` for bottom tab navigation (首页 / 我的).
- Feature Hub: `service_hub` uses Dart-defined staggered card metadata in `lib/core/config/feature_entry_catalog.dart`, with `span.compact`/`span.expanded` responsive layout fields; cards with `h=1` show a right-centered chevron, cards with `h>1` show a bottom-right chevron to indicate tap affordance.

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
  main.dart                           # 入口
  app/
    app.dart                          # MaterialApp.router 根组件
    app_bootstrap_controller.dart      # 启动初始化编排
    app_shell_page.dart               # 底部导航 Shell（首页 + 我的）
    app_route_observer.dart           # 路由观察器
    routes.dart                       # GoRouter 路由表
    theme.dart                        # AppTheme（light + dark）
    theme_mode_controller.dart        # 主题模式控制
    text_scale_controller.dart        # 字体缩放控制
  core/
    auth/
      credential_store.dart           # 凭证安全存储
      unified_auth.dart               # 统一认证登录（含 WebVPN 直连检测）
      zhengfang_auth.dart             # 正方教务登录（含 WebVPN CAS AES 加密）
    config/
      app_config.dart                 # 第三方 App ID/URL 配置
      feature_entry_catalog.dart      # 功能入口 Dart 配置与卡片布局元数据
    logging/
      app_logger.dart                 # 日志系统（PII 脱敏、环形缓冲、文件轮转）
    network/
      cookie_interceptor.dart         # Cookie 拦截器（平台抽象）
      cookie_interceptor_io.dart
      cookie_interceptor_stub.dart
      dio_client.dart                 # 单例 Dio 客户端
      network_settings.dart           # 网络设置
      proxy_mode.dart                 # 代理模式
      proxy_mode_io.dart
      proxy_mode_stub.dart
    semester/
      semester_calendar.dart          # 学期日历（周次计算）
    shortcut/
      app_shortcut_service.dart       # Android 桌面快捷方式
    update/
      update_model.dart               # 更新检查模型
      update_service.dart             # GitHub/Gitee Release 更新检查
    wechat/
      wechat_launcher.dart            # 微信拉起通道
  features/
    campus_card/                      # 校园卡（余额、充值、消费码、账单）
    changxing_jiada/                  # 长兴嘉大（请假/离校/返校/加班）
    dorm_electricity/                 # 宿舍电费（查询、设置、缓存）
    grades/                           # 成绩查询
    home/                             # 首页（服务入口、课表卡片、状态栏）
    library/                          # 图书馆入口（统一认证 + WebVPN 会话兜底）
    my/                               # 我的（登录入口、教务服务）
    notice/                           # 通知公告
    schedule/                         # 课表查询（调停课、周视图、缓存）
    service_hall/                     # 服务大厅
    settings/                         # 设置（主题、代理、字号、更新检查）
    sjjx_notice/                      # 实践教学通知（sjjx.zjxu.edu.cn）
  shared/
    widgets/
      login_widget.dart               # 教务登录组件
      login_shell.dart                # 登录弹窗壳
      unified_auth_login_widget.dart  # 统一认证登录（含 direct/webVpn 模式）
      auth_required_view.dart         # 登录提示视图
      webview_page.dart               # 通用 WebView
      webvpn_protected_webview_page.dart  # WebVPN 受保护 WebView
      unified_auth_protected_webview_page.dart  # 统一认证受保护 WebView
      zhengfang_protected_webview_page.dart    # 教务受保护 WebView
      qr_scanner_page.dart           # 原生扫码页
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
当前测试覆盖范围: `test/core/auth/`, `test/core/config/`, `test/core/network/`, `test/core/update/`, `test/features/` (campus_card, changxing_jiada, dorm_electricity, home, my, schedule, service_hub, settings, sjjx_notice), `test/shared/widgets/`。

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
- Store credentials only via `CredentialStore` (`flutter_secure_storage`).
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
- 测试基线重置统一走 `test/helpers/test_setup.dart`，新增可缓存状态的 service 时补充 `debugReset()` 或等价测试钩子。
- 涉及 `PopupMenuButton`、对话框、平台通道等交互时，测试需先触发真实 UI 入口，再断言菜单项或回调结果，避免直接查找懒加载菜单内容。
- 变更日志、认证、WebView、网络层时，优先回归 `test/core/auth/`、`test/core/update/`、`test/shared/widgets/`、`test/features/campus_card/`、`test/features/grades/`。

## Agent Workflow Checklist
1. Read related files first (`routes.dart`, feature page/service/model, core auth/network).
2. Make minimal edits consistent with nearby code.
3. Run `flutter analyze` after changes.
4. Run relevant tests (`flutter test` or single-file command).
5. **MANDATORY**: After completing changes in each round/session, **you MUST commit the changes**. Follow the commit workflow below.
6. Avoid new state-management frameworks unless requested.
7. Do not edit generated artifacts (`build/`, `.dart_tool/`, generated platform files).

## Git Commit Workflow (MANDATORY)

> **重要规则：每完成一轮修改（或一个完整功能单元），必须进行提交，并追加审计日志。**

### 审计日志要求（强制）
每次完成代码修改并提交后，**必须**在 `docs/audit-log.md` 中追加审计日志条目，记录本次修改的关键信息。

**审计日志条目格式：**
```markdown
## YYYY-MM-DD HH:mm:ss

**提交哈希**: `<commit-hash>`
**修改类型**: feat/fix/refactor/docs/style/test/chore
**修改范围**: <受影响的模块或文件>
**修改摘要**: <一句话描述变更>
**详细说明**:
- 变更点1
- 变更点2
- ...
**关联文件**:
- `lib/features/xxx/xxx_page.dart`
- `lib/features/xxx/xxx_service.dart`
```

**追加日志命令（在提交后执行）：**
```bash
# 获取最新提交哈希
$hash = git rev-parse --short HEAD

# 在 docs/audit-log.md 追加条目（示例）
echo "## $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" >> docs/audit-log.md
echo "" >> docs/audit-log.md
echo "**提交哈希**: \`$hash\`" >> docs/audit-log.md
# ... 追加其他字段
```

### 何时提交
- 完成一个功能模块的开发后
- 完成一轮代码修改后（即使是很小的改动）
- 修复一个 bug 后
- 重构代码后
- 任何会话结束前

### 提交流程

```bash
# 1. 检查修改状态
git status
git diff

# 2. 暂存所有修改（包括新增、删除、修改的文件）
git add -A

# 3. 创建提交（使用清晰的中文描述）
git commit -m "<type>: <description>

<detailed description if needed>

- 变更点1
- 变更点2"

# 4. 推送到远程仓库
git push
```

### 提交信息格式

使用中文描述，格式：

```
<type>: <简短描述>

<可选的详细描述>

<可选的变更点列表>
```

**Type 分类：**
- `feat`: 新功能
- `fix`: 修复 bug
- `refactor`: 重构（不改变功能）
- `docs`: 文档更新
- `style`: 代码格式调整（不影响功能）
- `test`: 测试相关
- `chore`: 构建/工具相关

**示例：**
```
feat: 添加宿舍电费查询模块

- 新增 DormElectricityService 用于电费查询
- 新增 DormElectricityPage 展示电费信息
- 支持自动查询和阈值预警功能
```

## AGENTS.md 维护约束（强制）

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

5. **双仓库模型变更**
   - public 仓库同步策略调整
   - dev/public 仓库拆分边界变化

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

(End of file - total 358 lines)
