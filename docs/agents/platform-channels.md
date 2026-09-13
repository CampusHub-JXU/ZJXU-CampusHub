# Native Platform Channels

> 本文自仓库根目录 AGENTS.md 拆分（渐进式加载，2026-09-09）。同步约束见 AGENTS.md 的「AGENTS.md 维护约束」。

所有通道名统一使用 `edu.zjxu.jxucampushub/` 前缀，Kotlin 侧在
`android/app/src/main/kotlin/edu/zjxu/jxucampushub/MainActivity.kt` 的
`configureFlutterEngine` 中注册。通道实现已从 `MainActivity` 拆分到
`android/app/src/main/kotlin/edu/zjxu/jxucampushub/platform/`（PRD §9）：
`MainActivity` 只构造并注册 handler，协议常量与 intent 解析在 `PlatformSupport.kt`，
具体实现在 `wechat/`、`shortcut/`、`download/`、`widget/`、`deeplink/` 子包。
新增通道时把实现放进对应子包并在 `MainActivity` 注册，不要回填到 `MainActivity`。
Dart 侧必须把 `MissingPluginException`
（非 Android / 测试环境）与 `PlatformException` 当作可降级失败，禁止把平台异常抛给 UI。

| Channel | Dart 入口 | Kotlin 方法 | 用途 |
|---|---|---|---|
| `.../wechat` | `lib/core/wechat/wechat_launcher.dart` | `openUrlInWeChat` | 拉起微信打开 URL |
| `.../shortcut` | `lib/core/shortcut/app_shortcut_service.dart` | `consumeInitialShortcutAction` / `requestPinnedShortcut` / `syncDynamicShortcuts` / `openShortcutPermissionSettings` | 桌面快捷方式（固定 + 动态） |
| `.../deeplink` | `lib/core/deep_link/campus_deep_link_service.dart` | `consumeInitialDeepLink` / `onDeepLinkAction` | `jxucampushub://action/<action-id>` Deep Link |
| `.../widget` | `lib/core/system_surface/campus_widget_bridge.dart` | `pushSnapshot` / `requestPin` / `isSupported` | 桌面组件投影下发与固定 |
| `.../download` | `lib/shared/widgets/system_downloader.dart` | `enqueueDownload` | WebView 附件交给系统 `DownloadManager` |

## WeChat (`.../wechat`)

- `WechatLauncher.instance.openUrl(url)` 的返回值只表示「是否成功发出 URL intent」，**不代表网页加载完成**；只拉起微信首页不算成功。
- 原生按顺序尝试 `com.tencent.mm` 的 `ACTION_VIEW` + `CATEGORY_BROWSABLE` → `SDKWebViewUI` → `WebViewUI`（带 `rawUrl` extra）；微信未安装或无可用路由返回 `false`。
- 所有调用方必须在失败时提供复制链接兜底（`copyTextWithFeedback`）；充值类失败自动复制并反馈剪贴板错误。

## Shortcut (`.../shortcut`)

- 快捷方式一律引用 CampusAction ID（`campus-card-payment` / `shuati-practice` 等旧 ID 仅作兼容映射）。
- 启动动作经 `consumeInitialShortcutAction`（冷启动）与 `onShortcutAction`（`onNewIntent`）送达；导航就绪前先挂起，`initialize(navigationReady:)` 注入的就绪信号触发后补发跳转（就绪信号由 app 层注入，core 不反向依赖 app）。
- `requestPinnedShortcut(actionId, title:)` 固定单个快捷方式；`syncDynamicShortcuts(List<(String,String)>)` 同步动态快捷方式，默认四项 `schedule.today` / `campus-card.payment` / `electricity.open` / `notice.inbox`（见 `AppShortcutService.defaultDynamicShortcuts`）。
- 创建结果三态 `requested` / `unsupported` / `rejected`，Dart 映射为 `AppShortcutRequestResult`；`unsupported` / `rejected` / `failed` 允许引导 `openShortcutPermissionSettings`。
- Deep Link：`jxucampushub://action/<action-id>`（主格式）；旧 `jxucampushub://shortcut/<action>` 至少兼容一个大版本，两者都带 `shortcut_action` extra。
- MIUI/HyperOS：创建前读 app-op `10017`，被拒时返回 `rejected` 并指向权限设置，不静默失败。

## Deep Link (`.../deeplink`)

- `CampusDeepLinkService.instance.initialize(navigationReady:, dispatch:)`；`consumeInitialDeepLink` 处理冷启动，`onDeepLinkAction` 处理 `onNewIntent`。
- 外部 Deep Link 只允许已注册 Action 及其明确允许的参数：先经 `CampusDeepLink.parse` 白名单校验，未注册一律丢弃并记日志；禁止直接携带任意 URL / Route / Intent / Android Component。
- 分发经 `AppActionDispatcher.dispatch(actionId)` → `CampusActionRegistry`：`RouteActionTarget` 用 `appRouter.pushNamed`，其余交 `CampusActionExecutor`。

## Widget (`.../widget`)

- `CampusWidgetBridge.instance.pushSnapshot(projection)` 下发无凭据投影；`requestPin()` / `isSupported()` 处理固定与能力探测。
- 数据链：`CampusSnapshot` → `WidgetProjection`（`lib/features/home/widget/campus_widget_projection.dart`）→ `CampusWidgetBridge` → 原生 `CampusWidgetProvider`/`CampusWidgetStore`（RemoteViews）。投影**不含任何凭据**（Cookie / Token / 密码）。
- 刷新由 `CampusWidgetSync` 去抖统一触发（缓存恢复 / 前台 / 课表 / 成绩考试 / 校园卡 / 电费 / 通知）；快照写入 `generatedAt`，超过 6h 由原生显示「数据可能已过期，打开 App 更新」。
- 尺寸适配（原生侧，Dart 不感知 resize）：渲染尺寸解析优先级为 `onAppWidgetOptionsChanged` 回调携带的 `newOptions`（API 31+ 先取 `OPTION_APPWIDGET_SIZES` 精确尺寸）→ 上次可信尺寸持久化（`campus_widget` prefs `size_w_/size_h_<id>`，`onDeleted` 清理）→ manager options（部分 OEM 桌面该值滞后于 resize 手势，仅在尚无持久化时首次播种，不覆盖已有可信尺寸）→ 默认 180/220dp。紧凑高度阈值 165dp（低于它的实例只渲染主课程区）。
- 交互统一走 `jxucampushub://action/<action-id>` PendingIntent，不再新增独立入口。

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
- 相关测试：`test/core/wechat/wechat_launcher_test.dart`、`test/core/shortcut/app_shortcut_service_test.dart`、`test/features/home/campus_widget_projection_test.dart`；下载通道、Deep Link 与桌面组件原生侧无独立单测，改动后在真机/模拟器验证。

## 相关文档

- WebView 与共享组件：`@docs/agents/code-style.md`
- 网络/认证/安全（Cookie 语义）：`@docs/agents/networking-auth-security.md`
