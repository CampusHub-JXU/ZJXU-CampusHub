# AGENTS.md

Guidance for agentic coding assistants working in this repository.

## Project Snapshot
- App: **嘉兴大学-校园门户**, a Flutter campus portal for 嘉兴大学.
- Stack: Flutter + Dart 3 (SDK ^3.11.0) + Material 3 + `go_router` + `dio`.
- Architecture: feature-first modules under `lib/features/`.
- State: Flutter local state only (`StatefulWidget` + `setState`). No Provider/Bloc/Riverpod.
- Routing: centralized in `lib/app/routes.dart`, navigation via `context.pushNamed(...)`.
- Theme: Material 3 seed theme in `lib/app/theme.dart`, light/dark follows system.
- Shell: `AppShellPage` uses `StatefulShellRoute.indexedStack` with `PageView` for bottom tab navigation (首页 / 我的).

## Key Dependencies
- `go_router ^14.0.0` — 路由
- `dio ^5.7.0` + `cookie_jar` + `dio_cookie_manager` — 网络 & Cookie 持久化
- `flutter_secure_storage ^9.2.2` — 凭证存储
- `pointycastle ^3.9.1` — 加密（RSA/AES 等）
- `flutter_inappwebview ^6.1.5` — 内嵌 WebView
- `html ^0.15.6` — HTML 解析
- `shared_preferences ^2.3.0` — 轻量 KV 存储
- `connectivity_plus ^6.0.0` + `internet_connection_checker_plus ^2.5.0` — 网络状态检测
- `path_provider ^2.1.0` — 文件路径
- `file_picker ^10.1.9` — 文件选择
- `flutter_svg ^2.0.0` — SVG 渲染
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
    app.dart                     # MaterialApp.router 根组件
    app_bootstrap_controller.dart # 启动初始化编排
    app_shell_page.dart          # 底部导航 Shell（首页 + 我的）
    routes.dart                  # GoRouter 路由表
    theme.dart                   # AppTheme（light + dark）
    theme_mode_controller.dart   # 主题模式控制
  core/
    auth/
      credential_store.dart      # 凭证安全存储
      unified_auth.dart          # 统一认证登录
      zhengfang_auth.dart        # 正方教务登录
    logging/
      app_logger.dart            # 日志系统（PII 脱敏、环形缓冲、文件轮转）
    network/
      cookie_interceptor.dart    # Cookie 拦截器（平台抽象）
      cookie_interceptor_io.dart
      cookie_interceptor_stub.dart
      dio_client.dart            # 单例 Dio 客户端
      network_settings.dart      # 网络设置
      proxy_mode.dart            # 代理模式
      proxy_mode_io.dart
      proxy_mode_stub.dart
    semester/
      semester_calendar.dart     # 学期日历（周次计算）
  features/
    campus_card/                 # 校园卡（余额、充值、流水）
    changxing_jiada/             # 长兴嘉大请假/返校/销假/加班
    dorm_electricity/            # 宿舍电费查询
    grades/                      # 成绩查询
    home/                        # 首页
    my/                          # 我的（登录入口、教务服务）
    notice/                      # 通知公告
    schedule/                    # 课表查询
    service_hall/                # 服务大厅
    settings/                    # 设置
  shared/
    widgets/                     # 通用组件（login_widget, webview_page 等）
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
当前测试覆盖范围: `test/core/auth/`, `test/core/network/`, `test/features/` (campus_card, changxing_jiada, dorm_electricity, home, my, schedule, settings), `test/shared/widgets/`。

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
