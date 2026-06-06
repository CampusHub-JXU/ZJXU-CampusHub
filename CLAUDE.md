# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

**嘉兴大学-智能中台** — 嘉兴学院校园服务聚合 App，将校园内分散的服务整合到一个 Flutter App 中。功能模块：课表查询、成绩查询、校园卡、服务大厅、设置。

## MCP Tools Priority

本项目涉及大量逆向工程需求（逆向学校教务系统 API），**优先使用 Chrome DevTools MCP** 进行调试和分析：

1. **Chrome DevTools MCP**（首选）
   - 用于抓包分析教务系统 HTTP/HTTPS 请求
   - 分析请求头、Cookie、表单数据、响应结构
   - 逆向 JavaScript 加密/签名逻辑
   - 调试 WebView 中的网页行为

2. **Flutter DevTools**（次选）
   - 调试 Flutter UI 和状态
   - 网络请求监控（仅限应用内直接发起的请求）

### 逆向工作流程

当需要逆向新的教务系统接口时：

1. **使用 Chrome DevTools MCP 抓包**：
   ```
   - 启动 Chrome DevTools 监听目标网站
   - 捕获登录、查询等关键操作的完整请求/响应
   - 分析请求参数、Headers、Cookie 变化
   - 如有加密，定位并分析前端 JavaScript 加密逻辑
   ```

2. **提取关键信息**：
   - 请求 URL、Method、Headers
   - 表单参数或 JSON Payload
   - 响应数据结构
   - 必要的 Cookie/Session 机制

3. **在 Flutter 中实现**：
   - 在 `lib/core/network/` 中实现对应 API 调用
   - 使用 `DioClient` 配置必要的拦截器
   - 在 `lib/features/<module>/` 中实现对应 Service 和 Page

### 注意事项

- 教务系统可能有反爬机制，注意控制请求频率
- 部分接口可能需要特定的 `Referer` 或 `User-Agent`
- 登录流程可能涉及验证码、Token 等，需要完整逆向整个流程

## Commands

```bash
# 运行应用
flutter run

# 构建
flutter build apk           # Android
flutter build ios           # iOS

# 静态分析（lint）
flutter analyze

# 运行测试
flutter test

# 运行单个测试文件
flutter test test/widget_test.dart

# 获取/更新依赖
flutter pub get
```

## Testing（强制）

**每次修改必须跑 `flutter test`，全量 228+ 测试必须全部通过。**

### 测试目录结构

```
test/
├── helpers/
│   ├── test_setup.dart            # resetTestEnvironment() — 统一重置所有 Singleton
│   ├── pump_app.dart              # pumpApp() / pumpPage() widget 测试工具
│   └── mock_http_client_adapter.dart  # Dio HTTP mock
├── features/<module>/             # 按功能模块
├── core/                          # 基础设施
└── shared/widgets/                # 共享组件
```

### 测试约定

1. **Service 测试**：用 `SharedPreferences.setMockInitialValues({})` + `debugReset()` 隔离，不依赖网络
2. **缓存测试**：先写 SharedPreferences → `restoreCache()` → 验证 getter → 验证 `isCacheFresh`
3. **Widget 测试**：用 `pumpApp()` 包裹，避免直接 `MaterialApp(home: ...)`（除非需要自定义 Theme）
4. **HTTP mock**：用 `MockHttpClientAdapter.registerJson()` 注册假响应，注入 `DioClient.instance.dio.httpClientAdapter`
5. **新增 Service 必须同步**：在 `test/helpers/test_setup.dart` 的 `resetTestEnvironment()` 中添加 `XxxService.instance.debugReset()`
6. **禁止 `pumpAndSettle` 搭配无限动画**：有 `CircularProgressIndicator` 等用 `pump()` + `Duration`

## Architecture

**无状态管理库**，当前仅使用 Flutter 内置 `StatelessWidget` / `StatefulWidget`，未引入 Riverpod / Bloc / Provider 等。

**路由**：`go_router ^14`，集中定义在 `lib/app/routes.dart`，所有路由以命名路由方式跳转（`context.pushNamed('route-name')`）。

**主题**：Material 3，seed color `#1565C0`（深蓝），light/dark 双主题定义于 `lib/app/theme.dart`，跟随系统。

**目录结构**：

```
lib/
├── main.dart               # 入口
├── app/
│   ├── app.dart            # MaterialApp.router 根组件
│   ├── routes.dart         # GoRouter 路由表
│   ├── theme.dart          # AppTheme（light + dark）
│   └── app_bootstrap_controller.dart  # 启动阶段管理
└── features/               # 按功能模块划分
    ├── home/               # 首页（2×2 功能卡片入口）
    ├── schedule/           # 课表
    ├── grades/             # 成绩
    ├── exam/               # 考试安排
    ├── campus_card/        # 校园卡
    ├── dorm_electricity/   # 宿舍电费
    ├── service_hall/       # 服务大厅
    └── settings/           # 设置
```

新功能模块放在 `lib/features/<module_name>/` 下，页面文件命名为 `<module_name>_page.dart`，并在 `lib/app/routes.dart` 中注册路由。

### 启动阶段（AppBootstrapController）

App 启动分阶段，定义在 `lib/app/app_bootstrap_controller.dart`：

| 阶段 | 含义 | 可用数据 |
|------|------|----------|
| `idle` | 初始状态 | 无 |
| `warming` | 恢复会话和缓存中 | 无 |
| `localStateReady` | 本地数据就绪 | 课表、考试、电费、余额缓存 |
| `completed` | 全部完成 | 同上 |

**规则**：依赖本地缓存的页面（如校园卡、考试）必须等 `localStateReady` 之后再做自动操作（自动弹窗、跳转）。用 `AppBootstrapController.instance.phase.addListener()` 监听阶段变化。

### 数据缓存模式

各 Service 统一采用「内存 + SharedPreferences」双层缓存：

| Service | 缓存键前缀 | 刷新窗口 | 恢复方法 |
|---------|-----------|---------|---------|
| `ScheduleService` | `schedule_` | 30 min | `restoreCache()` |
| `DormElectricityService` | `dorm_` | 30 min | `restoreCache()` |
| `ExamService` | `exam_` | 6 h | `restoreCache()` |
| `CampusCardService` | `zjxu_campus_card_` | 无（WebView 抓取） | `restoreBalance()` |

所有 `restoreCache()` 在 `AppBootstrapController._runWarmUp()` 中并行调用。

**新增 Service 缓存规范**：
1. 实例字段 `_cachedXxx` + `_lastSavedAt`
2. `restoreCache()` 从 SharedPreferences 读 JSON → 解析 → 写入 `_cachedXxx`，恢复 `_lastSavedAt`
3. `isCacheFresh` getter：`DateTime.now().difference(_lastSavedAt) < refreshWindow`
4. `fetchXxx()` 非强制刷新时优先返回 `isCacheFresh ? _cachedXxx : null`，网络成功后 `_persistCache()`
5. `debugReset()` 方法（`@visibleForTesting`）：`_cachedXxx = null; _lastSavedAt = null`

### 通知与后台任务

电费后台检查采用双机制：

1. **主机制 — `zonedSchedule` + `alarmClock`**（`flutter_local_notifications`）
   - 底层用 Android `AlarmManager.setAlarmClock()`，Doze 模式不阻塞，App 被杀仍能触发
   - 每天 08:00 触发，显示最近一次缓存电量值
   - 需要 `SCHEDULE_EXACT_ALARM` 权限（已声明在 AndroidManifest.xml）

2. **备用 — WorkManager**（`workmanager`，8 小时周期，`ExistingPeriodicWorkPolicy.keep`）

3. **前台检查** — `AppLifecycleListener`（`main.dart`）
   - App 恢复前台时调用 `BackgroundTaskService.instance.foregroundCheckAndNotify()`
   - 低于阈值立即通知，同时更新次日 `zonedSchedule` 内容

## Claude + Codex 协作模式

**Claude 做 Planner，Codex 做 Executor。**

- **Claude（规划者）**：负责分析需求、拆解任务、制定详细实现计划（包括具体文件路径、修改内容、代码结构设计）。大多数时候 Claude 应输出清晰、可执行的计划，而非直接动手写大量代码。
- **Codex（执行者）**：适合干重活——接收 Claude 的详细计划后，负责批量代码编写、重构、文件创建等实现工作。
- **分工原则**：
  - 小改动（几行代码、单文件修改）：Claude 直接完成即可。
  - 中大型任务（多文件改动、新功能模块、大规模重构）：Claude 先出详细计划，再委派给 Codex 执行。
  - Claude 在计划中应包含：要改哪些文件、每个文件的具体改动、新建文件的完整路径和内容概要、需要注意的边界情况。
- **使用方式**：通过 `/codex:rescue` 调用 Codex，传入详细的任务描述和文件引用（`@file` 语法）。
  - 必须使用 `/codex:rescue` 子命令，而非普通的 `/codex`
  - `/codex:rescue` 会在遇到权限问题时自动处理，提高执行成功率

## Git Commit 规则（强制）

> **⚠️ 重要：每完成一轮修改后，必须进行 Git 提交，并追加审计日志。**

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

### 提交时机
- 每完成一个功能单元/模块
- 每轮会话结束前
- Bug 修复完成后
- 代码重构完成后

### 提交流程
```bash
# 检查修改
git status
git diff

# 暂存并提交
git add -A
git commit -m "<type>: <description>"

# 推送
git push
```

### Commit Message 格式（中文）
- `feat`: 新功能
- `fix`: 修复
- `refactor`: 重构
- `docs`: 文档
- `style`: 格式
- `test`: 测试
- `chore`: 工具

**示例：**
```
feat: 添加宿舍电费查询功能

- 新增 DormElectricityService
- 新增电费查询页面
- 支持阈值预警
```

## Android 模拟器时区配置

本项目面向中国用户，开发测试时需要使用东八区时区。

### 快速启动（推荐）

使用项目提供的脚本启动模拟器，自动配置东八区：

```powershell
# PowerShell 脚本（推荐）
.\tools\emulator_zh.ps1

# 或指定模拟器名称
.\tools\emulator_zh.ps1 -EmulatorName "Pixel_9"
```

```cmd
:: 或 CMD/Batch
.\tools\emulator_zh.bat
.\tools\emulator_zh.bat Pixel_9
```

### 手动配置

如果模拟器已在运行：

```bash
# 设置时区为东八区
adb shell settings put global time_zone GMT+8

# 禁用自动时间和时区
adb shell settings put global auto_time 0
adb shell settings put global auto_time_zone 0

# 设置24小时制
adb shell settings put system time_12_24 24

# 验证
adb shell date
adb shell settings get global time_zone
```

### 从命令行启动时指定时区

```bash
emulator -avd Pixel_9 -timezone Asia/Shanghai
```
