# Native Platform Channels

> 本文自仓库根目录 AGENTS.md 拆分（渐进式加载，2026-09-09）。同步约束见 AGENTS.md 的「AGENTS.md 维护约束」。

所有通道名统一使用 `edu.zjxu.jxucampushub/` 前缀，Kotlin 侧在
`android/app/src/main/kotlin/edu/zjxu/jxucampushub/MainActivity.kt` 的
`configureFlutterEngine` 中注册。Dart 侧必须把 `MissingPluginException`
（非 Android / 测试环境）与 `PlatformException` 当作可降级失败，禁止把平台异常抛给 UI。

| Channel | Dart 入口 | Kotlin 方法 | 用途 |
|---|---|---|---|
| `.../wechat` | `lib/core/wechat/wechat_launcher.dart` | `openUrlInWeChat` | 拉起微信打开 URL |
| `.../shortcut` | `lib/core/shortcut/app_shortcut_service.dart` | `consumeInitialShortcutAction` / `requestCampusCardPaymentShortcut` / `requestShuatiShortcut` / `openShortcutPermissionSettings` | 桌面快捷方式创建与 Deep Link |
| `.../download` | `lib/shared/widgets/system_downloader.dart` | `enqueueDownload` | WebView 附件交给系统 `DownloadManager` |

## WeChat (`.../wechat`)

- `WechatLauncher.instance.openUrl(url)` 的返回值只表示「是否成功发出 URL intent」，**不代表网页加载完成**；只拉起微信首页不算成功。
- 原生按顺序尝试 `com.tencent.mm` 的 `ACTION_VIEW` + `CATEGORY_BROWSABLE` → `SDKWebViewUI` → `WebViewUI`（带 `rawUrl` extra）；微信未安装或无可用路由返回 `false`。
- 所有调用方必须在失败时提供复制链接兜底（`copyTextWithFeedback`）；充值类失败自动复制并反馈剪贴板错误。

## Shortcut (`.../shortcut`)

- 动作常量：`AppShortcutService.campusCardPaymentAction` = `campus-card-payment`，`shuatiAction` = `shuati-practice`。
- 启动动作经 `consumeInitialShortcutAction`（冷启动）与 `onShortcutAction`（`onNewIntent`）送达；导航就绪前先挂起，`initialize(navigationReady:)` 注入的就绪信号触发后补发跳转（就绪信号由 app 层注入，core 不反向依赖 app）。
- 创建结果三态 `requested` / `unsupported` / `rejected`，Dart 映射为 `AppShortcutRequestResult`；`unsupported` / `rejected` / `failed` 允许引导 `openShortcutPermissionSettings`。
- Deep Link：`jxucampushub://shortcut/<action>`，同时带 `shortcut_action` extra。
- MIUI/HyperOS：创建前读 app-op `10017`，被拒时返回 `rejected` 并指向权限设置，不静默失败。

## Download (`.../download`)

- `SystemDownloader.enqueue({url, fileName, mimeType, userAgent, referer})` 返回是否成功入队。
- 系统下载进程不共享 WebView CookieJar：Dart 侧先用 `CookieManager.getCookies(url:)` 取 Cookie，拼成 `name=value; ` 作为 `Cookie` 请求头；`referer` 传当前 WebView 页面 URL。
- 文件名在原生侧清洗 `[\\/:*?"<>|]` → `_`，空则回退 `attachment`；通知可见并在完成时提醒。
- 目标目录：API ≥ 29 用公共 `Downloads/`；API 24–28 退回应用外部私有目录，避免申请 `WRITE_EXTERNAL_STORAGE`。
- 仅支持 GET 类附件下载；POST / blob 生成的下载无法复现，明确不支持。
- 日志只记录脱敏 URL，不记录 Cookie。

## 共享约定

- 新增/删除通道属于 AGENTS.md「重大变更」，必须同步 AGENTS.md 与本文档。
- 所有失败路径用 `AppLogger` 记录后降级返回。
- 相关测试：`test/core/wechat/wechat_launcher_test.dart`、`test/core/shortcut/app_shortcut_service_test.dart`；下载通道无独立单测，改动后在真机/模拟器验证。

## 相关文档

- WebView 与共享组件：`@docs/agents/code-style.md`
- 网络/认证/安全（Cookie 语义）：`@docs/agents/networking-auth-security.md`
