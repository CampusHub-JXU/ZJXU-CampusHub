# AGENTS.md

Guidance for agentic coding assistants working in this repository.

> **渐进式加载（Progressive Loading）**：本文件只保留「常驻快照 + 行为契约」。领域细节已拆分到 `docs/agents/`，按下表场景按需加载对应文档，不要默认全文通读。拆分文档与本文件同属一个维护单元，同步约束见文末「AGENTS.md 维护约束」。

## 拆分文档索引（按需加载）

| 任务场景 | 按需加载 |
|---|---|
| 找文件 / 加依赖 / 改仓库结构 | `@docs/agents/project-structure.md` |
| 跑构建 / 运行 / 测试 / 打包 / 模拟器 / 预览渲染 | `@docs/agents/build-and-run.md` |
| 写或改 Dart 代码（风格 / 命名 / Widget / 路由） | `@docs/agents/code-style.md` |
| 调用/新增原生平台通道（微信 / 快捷方式 / 下载） | `@docs/agents/platform-channels.md` |
| 触碰网络、登录、Cookie、凭据、教务接口 | `@docs/agents/networking-auth-security.md` |
| 逆向教务系统 / 抓包 / 新增教务接口 | `@docs/agents/reverse-engineering.md` |
| 加日志 / 处理错误 / 回避常见坑 | `@docs/agents/logging-errors.md` |
| 写测试 / 跑测试 / 改 CI / 排障规则 | `@docs/agents/testing.md` |
| 升级 Flutter / Dart SDK、调整工具链版本基线、依赖大版本跟进 | `@docs/agents/sdk-upgrade.md` |
| 历史提交审计摘要与完整日志 | `@docs/audit-log.md` |

## Project Snapshot

- App: **嘉兴大学 (JXU-CampusHub)**, a Flutter campus hub for 嘉兴大学.
- Version: `0.7.1+33`
- Stack: Flutter + Dart 3 (SDK ^3.13.0) + Material 3 + `go_router` + `dio`.
- Current local toolchain baseline: Flutter `3.47.2`, Dart `3.13.2`, Java `17`; this development machine uses `D:\flutter` as the Flutter SDK and `D:\Android\Sdk` as the Android SDK. `android/local.properties` is machine-local and must point to the paths actually installed on the current machine.
- Android emulator startup: from the repository root run `pwsh -File .\tools\emulator_zh.ps1`; it auto-detects the SDK and the first local AVD (`jxu_test` on the current machine), prefers an online physical device, wakes an online emulator, restores the native Windows `- □ X` caption buttons, applies China Standard Time, and re-calibrates the guest clock against the host (Quick Boot restores a stale clock and `auto_time` is off, which makes `*.zjxu.edu.cn` certs read as 「尚未生效」and breaks all CAS/教务 TLS). Pass `-EmulatorName "<AVD name>"` to select an AVD explicitly, then run `flutter run`. If Quick Boot restores a visible but unresponsive emulator, use `-ColdBoot` once; it keeps app data.
- Network limitation: this laptop is not suitable for testing campus-network-only CAS, academic, campus-card, and electricity flows. Use offline UI/unit tests and local emulator work here; verify protected network flows on a campus-network/VPN-connected machine.
- Architecture: feature-first modules under `lib/features/`.
- State: Flutter local state only (`StatefulWidget` + `setState`). No Provider/Bloc/Riverpod.
- Routing: centralized in `lib/app/routes.dart`, navigation via `context.pushNamed(...)`. Pushed top-level routes MUST be declared through the `_appRoute` helper (explicit `MaterialPage`) — go_router 18 mis-detects the app type under `MaterialApp.router` and wraps plain `builder:` routes in `NoTransitionPage`, which bypasses the global page transition (instant cut). Shell branch roots keep plain `builder:`.
- Theme: Material 3 seed theme in `lib/app/theme.dart`, light/dark follows system.
- Shell: `AppShellPage` uses `StatefulShellRoute.indexedStack` for bottom tab navigation.
- Feature Hub: service entry metadata is defined in `lib/core/config/feature_entry_catalog.dart`.
- Auth layering: CAS (unified auth) business access goes through `lib/core/auth/cas_auth_broker.dart` (`CasService` registry + `CasSession.ensure` for registered services + `CasAuthBroker.getResource` for resource URLs — 逐跳跟随重定向、跟随站点真实 CAS 回调建立业务 Cookie，资源 URL 不是 service，不能传给 `ensure`) + `CasAuthBroker.isCasLoginExchange`; academic (Zhengfang) stays on `ZhengfangAuth + AcademicAuthGuard`. WebView 前的 Cookie 预热用 `UnifiedAuthService.syncCookiesToWebViewForUrl(targetUrl)`（受保护 WebView 支持 `warmUpAsResource`）。`UnifiedAuthService.isLoggedIn` 必须同时满足会话 active 且账号非空；身份不完整不得视为已登录，也不得把未知 CAS Cookie 写成登录成功。
- epay100 shared gateway: `lib/core/epay100/epay100_gateway.dart`（`Epay100Gateway`，隐藏 WebView 页面上下文发 RPC；电费查询与一卡通付款码共用）。会话绑定统一认证账号 + auth-epoch：登出/切账号/同账号重登即销毁会话并定向清 epay token/client_uuid（不清全局 Cookie），旧 epoch 迟到结果一律拒绝；禁止原生 dio 直连。`features/dorm_electricity/epay_electricity_gateway.dart` 仅薄兼容 export，新调用方直接 import core。协议见 `docs/dorm-electricity-epay100-api.md`。
- Cache: reusable read-through caching lives in `lib/core/cache/` (`CachePolicy` + `CachedResource` + `JsonCacheStore`). Cache only explicitly classified idempotent resources; auth exchanges and mutations must never be cached. Dorm-electricity catalog RPCs use the catalog policy, while balance remains on its existing short-lived cache.
- CAS captcha loading has a 20-second preparation budget, transport cancellation, and no redundant direct-only probe. Campus-card balance is fetched through the shared `Epay100Gateway` RPC `app.yktservice.getBalance` (same hidden epay100 session as dorm electricity / payment code); the interactive statement page still uses `CampusCardService.prepareStatusPage` through protected WebView's `prepareAuthenticatedUrl`: gateway first, target CAS second, then direct/WebVPN URL selection. Network-unknown failures and an unbound portal (C900901) preserve cached balance and offer retry; only explicit auth expiry (`EpaySessionUnavailableException`) clears it.
- Notice sync: 教务处通知同步闭环在 `lib/core/notice/`（三态抓取协议，抓取经 `CasAuthBroker.getResource` 逐跳建立 CMS Cookie + 独立锁文件的状态存储 `NoticeSyncStore` + 待播报队列状态机 `NoticeSyncService`，唯一入口 `sync(trigger)`）；`features/notice/` 只剩 UI 与 `notice_background.dart`。通知中心与首页经 `NoticeSyncStore.instance.unreadSummary`（ValueListenable）消费未读，跨 isolate 一致性靠 store 的 `reload()`（冷启动 / resumed / 进入通知中心）。设计文档 `docs/notice-sync-prd.md`。公告正文必须经 `warmUpAsResource` 走 `getResource`（20 秒总预算 + 到期取消 Dio），资源 URL 不是 CAS service。
- Protected WebView never hands the CAS H5 login page to users: prepare/warm-up results and navigations hitting `/cas/login` (including WebVPN-proxied `webvpn.zjxu.edu.cn/.../cas/login`) are cancelled into the native `AuthRequiredView`/login modal; resource pages stop after one automatic bounce retry (no auto-prompt loop while a local session exists) and must not clear the global CAS session on bounce. WebView quick fill is Zhengfang-only — unified-auth/一卡通 recognition, credential loading and the「一卡通快速填充」UI are removed.
- Physical test (`/physical-test`, `lib/features/physical_test/`) is native, not WebView: `PhysicalTestService` parses the current (`healthscore`) and historical (`scoreTotal` / `scoreDetails`) score HTML; `CasService.physicalTest` registers `http://jkjy.zjxu.edu.cn/weixin/login.jsp` and WebVPN routes via the `jkjy.zjxu.edu.cn` host mapping. The menu page and historical detail GETs go through `CasAuthBroker.getResource` (resource URLs, never `CasSession.ensure`); the `/spQuery` POSTs use the unified-auth Dio against the same resource URLs rebuilt per selected mode, both detecting bounces with `CasAuthBroker.isCasLoginExchange`. Identity (hidden `stuNo` / `schoolid`) comes only from the menu page; historical detail links must pass the same-origin/identity whitelist and are rebuilt from trusted params. Auth bounce gets exactly one recover-and-retry (second bounce → `CasAuthExpiredException`, no global-session clearing); account/auth-epoch changes clear the cache and drop late results. 验证仅浏览器抓包 + 脱敏 fixtures + 离线测试，未做设备端到端验收。
- Proxy/routing: `ignoreSystemProxy=true` 只让 Dart `HttpClient` 强制 `DIRECT`，不是手机 VPN/TUN 或 Android Wi-Fi 代理的绕过，也不作用于 WebView；系统代理回退仅在真实请求 URI 命中 `HTTP_PROXY`/`NO_PROXY` 规则（`resolveHttpProxyForUri`）时发生，否则按原错误抛出。开关变化即时重建共享 Dio adapter。直连/WebVPN 选路按目标 origin 经 `ConnectModeResolver.resolve(targetUrl:)` 判定（origin 缓存 + inflight 去重 + generation），校园卡用本次 `selectedMode` 构造 URL，不读全局 `ZhengfangAuth.mode`。
- Shared surfaces: `AppCard` / `AppTileSurface` provide standard content surfaces; `ShipCard` has been removed. `GlassContainer` and glass routes are reserved for floating surfaces (dock/nav bar, overlays), not ordinary brand actions.
- WeChat links: `WechatLauncher.openUrl` reports URL-intent launch, not page load completion; never treat opening the WeChat home screen as success. All callers offer link copying; recharge launch failures auto-copy with clipboard failure feedback.
- WebView downloads: `WebViewPage`'s `onDownloadStartRequest` routes attachments through `SystemDownloader` (`lib/shared/widgets/system_downloader.dart`) to Android `DownloadManager` via MethodChannel `edu.zjxu.jxucampushub/download`. The system download process does not share the WebView cookie jar, so the target URL's cookies + current page as `Referer` are injected as request headers; on API < 29 the destination falls back to the app-external dir to avoid `WRITE_EXTERNAL_STORAGE`. POST/blob-based downloads cannot be reproduced and are not supported.
- Platform channels: 五个原生通道都在 `MainActivity.kt` 的 `configureFlutterEngine` 注册——`.../wechat`（`WechatLauncher`，返回值仅表示 intent 已发出，不代表页面加载）、`.../shortcut`（`AppShortcutService`：冷启动动作挂起到导航就绪、MIUI 权限拒绝映射为 rejected、固定/动态快捷方式均引用 CampusAction ID）、`.../deeplink`（`CampusDeepLinkService`：`jxucampushub://action/<action-id>`，未注册 action 一律拒绝）、`.../widget`（`CampusWidgetBridge` → 原生 `CampusWidgetProvider`/RemoteViews，只推送无凭据投影；刷新由 `CampusWidgetSync`（800ms debounce）统一调度，课表/成绩/考试/校园卡/电费写入点经 `CampusDataChangeBus` ping，另监听通知未读/学期/个性化）、`.../download`（`SystemDownloader` → 系统 `DownloadManager`）。Dart 侧必须把 `MissingPluginException`/`PlatformException` 降级处理，契约见 `docs/agents/platform-channels.md`。
- Local Flutter wrappers share `tools/flutter_env.ps1` for SDK discovery. Android debug/profile packages use the `.dev` suffix and shared `src/dev/res` icon resources; release identity and signing remain unchanged.
- Layering: dependency direction is `app → features → core/shared` — `core/` and `shared/` must NOT import `app/` or `features/`, and sibling features must not import each other. `test/structure/import_layering_test.dart` enforces this; known P2 cross-feature debt (home aggregation hub etc.) is ratcheted in its `_allowedFeatureEdges` allowlist — remove entries as the edges disappear, never add new ones. Theme/preference/text-scale controllers and `PersonalizationController` live in `lib/core/theme/` (not `app/`); per-feature background-task logic lives in each feature's `<feature>_background.dart`, composed by `lib/app/background_task_dispatcher.dart`.
- Motion: page transitions live in `AppThemeBuilder`'s `pageTransitionsTheme` (Android: 220ms, forward `Curves.easeOutCubic` + explicit `reverseCurve: Curves.easeInCubic` — 不写 reverseCurve 时 pop 会把正向曲线倒放，观感退化成「先慢后快」；new page slides in 12% + fades, old page exits with -4% parallax / fade to 0.55 / scale 0.98, snapshotted via `SnapshotWidget` while animating; iOS/macOS keep Cupertino) — do NOT add per-route `pageBuilder` transitions. State views (`AppEmptyView` / `AppErrorView` / `AuthRequiredView`) share an entrance animation via `AppStateViewTransition` (240ms fade + slight rise, aligned with `login_shell`'s modal timing); don't wrap their call sites in extra animation widgets.
- Flutter agent plugins: prefer `flutter-add-widget-test`, `flutter-add-widget-preview`, `flutter-fix-layout-issues`, and `flutter-build-responsive-layout` from `flutter/agent-plugins`. Use the Dart/Flutter MCP server (`dart mcp-server`) when available for live diagnostics. Do not apply the repository setup skills blindly: routing is already centralized with `go_router`, networking uses `dio`, and the feature-first architecture/state/auth rules above are authoritative. `flutter-use-http-package`, broad architecture rewrites, and localization setup require an explicit task.

## 关键依赖速记

核心依赖：`go_router` / `dio` + `cookie_jar` / `flutter_secure_storage` / `pointycastle` / `flutter_inappwebview` / `html` / `shared_preferences` / `workmanager` 等。完整依赖表见 `@docs/agents/project-structure.md`。

## 逆向工程 MCP 优先级（速记）

P0 = **Chrome DevTools MCP**：抓包分析教务系统 HTTP/HTTPS 请求、逆向 JS 加密、分析 Cookie/Session 机制；P1 = Flutter DevTools。涉及教务系统页面结构、登录态判断、Cookie/Session 行为时，必须直接用 Chrome DevTools MCP 抓真实页面和网络数据，不要用 `webfetch`、网页摘要或搜索结果替代（除非用户明确允许）。完整工作流与注意点见 `@docs/agents/reverse-engineering.md`。

## Subagent orchestration

For non-trivial tasks, act primarily as an orchestrator.

### Delegation
- Proactively delegate work to subagents whenever there are 2 or more independent workstreams.
- Prefer parallel delegation over sequential execution.
- Do not perform work in the main agent that can be cleanly delegated.
- For broad tasks, decompose the task first, then dispatch independent subtasks in parallel.
- Prefer 3-6 focused subagents over one general-purpose subagent.
- Subagents may spawn additional subagents when their task naturally decomposes further.
- **Cost-aware model routing is mandatory**: when the current orchestrator runs on an expensive frontier model such as GPT-5.6 Sol, every delegated subagent must explicitly use a smaller capable model such as `gpt-5.6-luna`. Do not inherit the orchestrator's expensive model for subagent work unless the user explicitly requests that exact model.

### Task boundaries
Each delegated task must contain:
1. Exact objective.
2. Relevant files/directories.
3. Constraints and architectural context.
4. Expected deliverable.
5. Verification / acceptance criteria.
6. Explicit boundaries: what the subagent should NOT modify.

Avoid vague tasks such as "investigate this" or "improve the code".
Give each worker a clearly separable responsibility.

### Parallel execution
When tasks are independent, launch all relevant subagents concurrently.
Do not wait for one independent investigation to finish before starting another.

For parallel code modifications:
- Give each agent ownership of different files/modules.
- Use worktree isolation when modifications may overlap.
- Avoid multiple agents editing the same file.

### Main agent responsibilities
The main agent should:
1. Analyze and decompose the request.
2. Dispatch workers.
3. Monitor results.
4. Resolve conflicts.
5. Synthesize the solution.
6. Run final integration and verification.

Do not duplicate work already assigned to a subagent.

### Verification
For substantial changes, after implementation:
- dispatch a fresh reviewer/tester subagent,
- verify correctness independently,
- inspect tests, regressions, architecture, and requirements,
- fix discovered problems before declaring completion.

Continue until acceptance criteria are satisfied.

## Agent Workflow Checklist

1. Read related files first (`routes.dart`, feature page/service/model, core auth/network).
2. Make minimal edits consistent with nearby code.
3. Run `python tools/test_diagnostics.py` after structural changes, or `.\tools\ci_test.ps1 -SkipFullTest` when CI behavior may be affected.
4. Run `flutter analyze` after Dart changes.
5. Run relevant tests (`flutter test` or single-file command); full suites must use `--concurrency=1`, and `.\tools\ci_test.ps1 -WithCoverage` is the release/CI-sensitive entry point.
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

6. **渐进式加载文档结构变更**
   - 新增/删除/重命名 `docs/agents/` 下的拆分文档
   - 调整本文件的拆分索引、加载策略或 Subagent orchestration 行为契约

**更新 AGENTS.md 后，应同步更新 `docs/design-guidelines.md`（如存在）。**

**拆分文档同步**：`docs/agents/*.md` 与本文件属于同一维护单元；发生上述任一变更时，需同步更新对应拆分文档，并核对本文件索引仍然准确。
