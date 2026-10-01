# Native Platform Channels

> 本文自仓库根目录 AGENTS.md 拆分（渐进式加载，2026-09-09）。同步约束见 AGENTS.md 的「AGENTS.md 维护约束」。

所有通道名统一使用 `edu.zjxu.jxucampushub/` 前缀。当前有两条**不同**的注册路径，不要混为一谈：

- **App 内建通道（7 个）**：`wechat` / `shortcut` / `deeplink` / `widget` / `download` / `system_settings` / `calendar_sync`，Kotlin 侧在
  `android/app/src/main/kotlin/edu/zjxu/jxucampushub/MainActivity.kt` 的
  `configureFlutterEngine` 中注册。实现已从 `MainActivity` 拆分到
  `android/app/src/main/kotlin/edu/zjxu/jxucampushub/platform/`（PRD §9）：
  `MainActivity` 只构造并注册 handler，协议常量与 intent 解析在 `PlatformSupport.kt`，
  具体实现在 `wechat/`、`shortcut/`、`download/`、`widget/`、`deeplink/`、
  `system_settings/`、`calendar/` 子包。
  新增这类通道时把实现放进对应子包并在 `MainActivity` 注册，不要回填到 `MainActivity`。
- **本地插件通道（`.../captcha_ocr`）**：属独立 Flutter 插件 `packages/campus_captcha_ocr`，
  只实现 `FlutterPlugin`、**不依赖 Activity**，由 `GeneratedPluginRegistrant` 自动注册到
  主引擎和 WorkManager 创建的后台引擎。它**不**在 `MainActivity` 注册；因此「所有通道都在
  `MainActivity` 注册」的说法不再成立。`calendar_sync` 也**不**在后台引擎注册（仅前台）。

Dart 侧必须把 `MissingPluginException`
（非 Android / 测试环境）与 `PlatformException` 当作可降级失败，禁止把平台异常抛给 UI。统一降级封装见 `lib/core/platform/safe_invoke.dart`（`safeInvoke`，新通道调用优先复用；不适用于需抛类型化异常的 calendar_sync 与带超时 / 隐私日志的 captcha_ocr）；冷启动动作（快捷方式 / 深链）挂起至导航就绪用 `lib/core/actions/pending_action_inbox.dart`（`PendingActionInbox`）。

| Channel | Dart 入口 | Kotlin 方法 | 用途 |
|---|---|---|---|
| `.../wechat` | `lib/core/wechat/wechat_launcher.dart` | `openUrlInWeChat` | 拉起微信打开 URL |
| `.../shortcut` | `lib/core/shortcut/app_shortcut_service.dart` | `consumeInitialShortcutAction` / `requestPinnedShortcut` / `syncDynamicShortcuts` / `openShortcutPermissionSettings` | 桌面快捷方式（固定 + 动态） |
| `.../deeplink` | `lib/core/deep_link/campus_deep_link_service.dart` | `consumeInitialDeepLink` / `onDeepLinkAction` | `jxucampushub://action/<action-id>` Deep Link |
| `.../widget` | `lib/core/system_surface/campus_widget_bridge.dart` | `pushSnapshot` / `requestPin` / `isSupported` | 桌面组件投影下发与固定 |
| `.../download` | `lib/shared/widgets/system_downloader.dart` | `enqueueDownload` | WebView 附件交给系统 `DownloadManager` |
| `.../system_settings` | `lib/core/system_surface/system_settings_launcher.dart` | `open` | 跳转通知 / 应用详情 / 精确闹钟 / 电池优化 / 自启动设置页（不代表授权） |
| `.../calendar_sync` | `lib/core/calendar/` | `checkPermissions` / `requestPermissions` / `createOrGetLocalCalendar` / `listWritableCalendars` / `queryOwnedEvents` / `upsertEventBatch` / `deleteOwnedEventsByIds` | 课表事件写入系统日历（仅前台、仅本 App 独占事件） |
| `.../captcha_ocr` | `lib/core/captcha/captcha_recognizer.dart` | `recognize` | 本地离线验证码 OCR（Android 插件，自动注册） |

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
- 分发经 `AppActionDispatcher.dispatch(actionId)` → `CampusActionRegistry`：`RouteActionTarget` 用 `appRouter.pushNamed(routeName, extra: target.extra)`（快捷方式冷启动挂起分支同样透传 extra），其余交 `CampusActionExecutor`。

## Widget (`.../widget`)

- `CampusWidgetBridge.instance.pushSnapshot(projection)` 下发无凭据投影；`requestPin()` / `isSupported()` 处理固定与能力探测。
- 数据链：`CampusSnapshot` → `WidgetProjection`（`lib/features/home/widget/campus_widget_projection.dart`）→ `CampusWidgetBridge` → 原生 `CampusWidgetProvider`/`CampusWidgetStore`（RemoteViews）。投影**不含任何凭据**（Cookie / Token / 密码）。
- 刷新由 `CampusWidgetSync`（800ms debounce）统一触发（缓存恢复 / 前台 / 课表 / 成绩考试 / 校园卡 / 电费 / 通知）：课表 / 成绩 / 考试 / 校园卡 / 电费写入点经 `CampusDataChangeBus` ping，另监听通知未读 / 学期 / 个性化；快照写入 `generatedAt`，超过 6h 由原生显示「数据可能已过期，打开 App 更新」。
- 尺寸适配（原生侧，Dart 不感知 resize）：渲染尺寸解析优先级为 `onAppWidgetOptionsChanged` 回调携带的 `newOptions`（API 31+ 先取 `OPTION_APPWIDGET_SIZES` 精确尺寸）→ 上次可信尺寸持久化（`campus_widget` prefs `size_w_/size_h_<id>`，`onDeleted` 清理）→ manager options（部分 OEM 桌面该值滞后于 resize 手势，仅在尚无持久化时首次播种，不覆盖已有可信尺寸）→ 默认 180/220dp。紧凑高度阈值 165dp（低于它的实例只渲染主课程区）。
- 交互统一走 `jxucampushub://action/<action-id>` PendingIntent，不再新增独立入口。

## Download (`.../download`)

- `SystemDownloader.enqueue({url, fileName, mimeType, userAgent, referer})` 返回是否成功入队。
- 系统下载进程不共享 WebView CookieJar：Dart 侧先用 `CookieManager.getCookies(url:)` 取 Cookie，拼成 `name=value; ` 作为 `Cookie` 请求头；`referer` 传当前 WebView 页面 URL。
- 文件名在原生侧清洗 `[\\/:*?"<>|]` → `_`，空则回退 `attachment`；通知可见并在完成时提醒。
- 目标目录：API ≥ 29 用公共 `Downloads/`；API 24–28 退回应用外部私有目录，避免申请 `WRITE_EXTERNAL_STORAGE`。
- 仅支持 GET 类附件下载；POST / blob 生成的下载无法复现，明确不支持。
- 日志只记录脱敏 URL，不记录 Cookie。

## System Settings (`.../system_settings`)

- Dart 契约固定为 `SystemSettingsLauncher.instance.open(SystemSettingsTarget)`，目标枚举 `notifications` / `appDetails` / `exactAlarms` / `batteryOptimization` / `autostart`；方法 `open`，参数 `{'target': target.name}`，原生返回小写字符串 `target` / `appDetails` / `settings` / `unavailable`，映射为 `SystemSettingsOpenResult`（未知 / `null` 值降级 `unavailable`）。
- **开始跳转不代表权限已授予**：本通道只打开设置页，不修改权限、不申请危险权限、不发起电池优化直接授权弹窗（`ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS` 只打开列表页）。
- 原生 API 守卫：`notifications` 需 API 26+，用 `ACTION_APP_NOTIFICATION_SETTINGS` + `EXTRA_APP_PACKAGE`；`appDetails` 用 `ACTION_APPLICATION_DETAILS_SETTINGS`（`package:<pkg>`）；`exactAlarms` 需 API 31+，用 `ACTION_REQUEST_SCHEDULE_EXACT_ALARM`（`package:<pkg>`），API < 31 无独立页面，降级到应用详情页；`batteryOptimization` 用 `ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS`。
- `autostart` 仅对小米 / Redmi / POCO ROM 尽力尝试私有组件 `com.miui.securitycenter/com.miui.permcenter.autostart.AutoStartManagementActivity`（无官方保证），其他设备 / 组件不存在 / 被拒时降级到应用详情页。
- 逐级降级：目标页失败 → 应用详情页 → `ACTION_SETTINGS`；`SecurityException` / `ActivityNotFoundException` 及其他运行时异常一律按该级失败处理，全部失败返回 `unavailable`。Dart 侧 `MissingPluginException` / `PlatformException` 同样降级 `unavailable`，不向 UI 抛平台异常。
- 相关测试：`test/core/system_surface/system_settings_launcher_test.dart`（原生侧无独立单测，改动后在真机 / 模拟器验证各 ROM 降级路径）。

## Calendar Sync (`.../calendar_sync`)

- 定位：由**系统日历负责课程提醒**，设计上仅在 App 前台、已有已验证课表刷新/进入时同步；不在后台 WorkManager 引擎注册。Dart facade / DTO / 多账号预持久化 ledger 在 `lib/core/calendar/`，控制层 `CalendarSyncControl` / `CalendarSyncControlStore`（`calendar_sync_control.dart`：默认 `off` 零写入、仅显式开启才绑定已验证 owner + 目标日历、`pauseIfOwnerMismatch` 暂停/恢复、`reconcilePending` 只补记回原批次、`disableAndCleanup` 对残留如实报告）同样在 core；`lib/app/calendar_event_projector.dart` 是 fail-closed 纯投影；协调器 `lib/app/calendar_sync_coordinator.dart` 已由 `lib/main.dart` 在主引擎前台启动（监听身份 / 数据变化 / 学期 / 生命周期，不注册 WorkManager），`features/settings/` 的「课表日历」开关仅 Android 展示；协调器只差量删除当前学期本 App 陈旧事件，换学期/历史学期课程保留至用户明确关闭时统一清理。设备 provider 端到端安全 gate 仍未完成，不得宣称已上线。原生实现 `platform/calendar/`（`CalendarSyncChannelHandler` + `CalendarProviderStore` + `CalendarSyncContract`）。
- 权限：Manifest 新增 `READ_CALENDAR` + `WRITE_CALENDAR`（运行时申请）。`checkPermissions` / `requestPermissions` 只有 READ+WRITE **都满足**才返回 `true`；拒绝 / 平台缺失返回 `false`。`requestPermissions` 依赖 `MainActivity.onRequestPermissionsResult` 转发（**先**让通道回填挂起结果，**再** `super` 保留其他插件回调），同一时刻只允许一个进行中的请求。所有写操作在 native 再查一次许可，无授权抛安全失败。
- `createOrGetLocalCalendar` → `{id:int, displayName:String}`：只按 `ACCOUNT_TYPE=LOCAL` + 由 `packageName` 派生的 accountName/NAME 三元组严格匹配，重复 / 不可写安全失败，不存在才新建，**绝不**误认或写入其他 App/其他账号的日历（debug 的 `.dev` 包名自成一套）。
- `listWritableCalendars` → `[{id:int, displayName:String, accountName:String?}]`：只列出 `CALENDAR_ACCESS_LEVEL >= CONTRIBUTOR` 的日历供用户**选择**；选其他可写日历只 query/list，不自动写入。
- `queryOwnedEvents({calendarId:int, opaqueIds:List<String>?})` → `[{opaqueId:String, eventId:int}]`：selection 固定 `calendar_id = 目标 + CUSTOM_APP_PACKAGE = 当前真实 packageName + CUSTOM_APP_URI LIKE 'jxucampushub://calendar-event/%'`；`opaqueIds=null` 查该日历全部自有事件，显式列表按其过滤（空列表返回空）。无授权抛安全失败。
- `upsertEventBatch({calendarId:int, events:List<Map>})`：事件 DTO 固定 `{opaqueId, title, location, startMillis, endMillis, reminderMinutes, timeZone}`，仅绝对非重复事件。native 对每个 opaqueId 先跨全部日历按 `CUSTOM_APP_PACKAGE + CUSTOM_APP_URI` 查重：命中其他 calendar → `ownership_conflict` 拒绝插入；命中目标 calendar → UPDATE（selection 带 owner/calendar/URI）；不存在 → INSERT。事件写入 + 10 分钟提醒放在**同一个不 yield 的 `applyBatch`**，用 back-reference 关联 event id；任一步失败整体抛 `batch_failed`，不伪造成功。单批 native 硬限 `MAX_BATCH_EVENTS = 100`（调用方约定约 40）。
- `deleteOwnedEventsByIds({calendarId:int, events:List<{opaqueId,eventId}>})` → `{deletedIds:List<int>, notDeletedIds:List<int>}`：每条 DELETE 的**执行 selection** 同时限定 `_id + calendar_id + CUSTOM_APP_PACKAGE + CUSTOM_APP_URI`（不做先查后裸 id 操作）；0 行按 notDeleted 返回，不谎称成功；不支持删除日历行或无条件删除。事件被用户移到别的日历时按 0 行返回，留待下一次复核。
- 隐私与归属：`CUSTOM_APP_PACKAGE = activity.packageName`；`CUSTOM_APP_URI` 仅 `jxucampushub://calendar-event/<随机 opaqueId>`，native 只接受严检 opaqueId（规范 UUID，或纯 hex 16–64 位），**不允许**任意 URI / 学号 / 业务键进入 provider；Dart 不向 native 发送 studentId / businessKey。日志只记录异常类型，不打印账号 / 课名 / 事件 URI。
- 失败语义：业务方法返回 `PlatformException`，错误类别 `permission_denied` / `invalid_args` / `provider_unavailable` / `calendar_unavailable` / `ownership_conflict` / `batch_failed` / `requests_in_flight`，均不含 PII；Dart 侧 `MissingPluginException` / `PlatformException` 统一按可降级失败处理。
- 验证现状：Dart 侧已有 facade / DTO / ledger / 控制状态机 / 纯投影 / 协调器 / 设置开关的离线单测（协调器与开关已接线），native 侧仅协议边界与源码自查；**未做设备端到端验收**，端到端安全 gate 未完成，不得声称已上线。本地日历在部分 OEM 日历 App 中可能不可见、`ACCOUNT_TYPE_LOCAL` 直插在个别 ROM 上行为差异，均未在设备上确认。
- 相关测试：Dart 侧 `test/core/calendar/`（facade / DTO / ledger 与控制状态机）、`test/app/calendar_event_projector_test.dart`（纯投影 fail-closed）、`test/app/calendar_sync_coordinator_test.dart`（前台协调器：默认关闭零 native 写 / 可信投影 / 身份切换 / pending 崩溃恢复 / 只删当前学期）、`test/features/settings/calendar_sync_settings_test.dart`（Android-only 开关与清理 UI）；原生侧无独立单测，改动后需在真机 / 模拟器验证权限、日历可见性与删除路径。

## CAPTCHA OCR (`.../captcha_ocr`)

- 实现：本地 Flutter 插件 `packages/campus_captcha_ocr`（`pubspec.yaml` 里为 path 依赖），原生类 `CampusCaptchaOcrPlugin` 只实现 `FlutterPlugin`，不依赖 Activity；`GeneratedPluginRegistrant` 会在主引擎与 WorkManager 后台引擎都自动注册，因此**后台 isolate 也能识别验证码**，不需要在 `MainActivity` 自建通道。识别引擎为 bundled（离线）ddddocr `common_old.onnx`（13,606,051 B，MIT）+ ONNX Runtime Android `1.30.0`（CPU）；模型与字符集（8209 + blank）随 `android/src/main/assets/captcha_ocr/` 分发，不触网、不下载。许可与来源见 `packages/campus_captcha_ocr/THIRD_PARTY_NOTICES.md`；`android/build.gradle` 的 AGP/Kotlin classpath 与根工程 lockstep（当前 AGP `9.1.0` / Kotlin `2.4.0`），minSdk `24`。相较旧 MLKit 包，profile 分包 arm64 约 +31.46MiB、armeabi-v7a 约 +29.11MiB。release 构建必须保留 ORT 的 R8 keep 规则（`consumer-rules.pro`，v0.8.0 事故详情见 `@docs/agents/build-and-run.md`「Android Release Safety」与 `docs/releases/v0.8.1.md`），不得删除。该能力不代表验证码识别准确率。
- 通道契约：方法 `recognize`，参数 `bytes`(PNG/JPEG 图片字节) + `expectedLength`(仅 4 或 6)，原生返回候选列表（每项 `text` / `confidence`）；其中 `confidence` 是 ddddocr 全帧 mean-max-softmax 的序列统计量，**不是**逐字符置信度，也不代表识别准确率；无可信值时返回 `null` 而非伪造数值。
- 识别全程内存：`BitmapFactory` 解码，输入体积/像素上限有界，**不落任何临时文件**，也不记录图片或识别答案（答案不得写日志、不缓存、不持久化）。
- Dart 门面 `lib/core/captcha/captcha_recognizer.dart` 只接受去空白后长度与字符集（`[A-Za-z0-9]`）合法的候选；多候选歧义（大小写不敏感比较后文本不同）、超时、`MissingPluginException`（非 Android / 测试环境）、`PlatformException` 一律返回 `null`，调用方按「需重试 / 人工兜底」处理，**不得猜测**。
- 该通道是「新增通道」重大变更，已同步 AGENTS.md；插件有独立 `dart analyze` 与 Gradle 检查，Dart 侧测试见 `test/core/captcha/captcha_recognizer_test.dart`。

## 共享约定

- 新增/删除通道属于 AGENTS.md「重大变更」，必须同步 AGENTS.md 与本文档。
- 所有失败路径用 `AppLogger` 记录后降级返回。
- 相关测试：`test/core/wechat/wechat_launcher_test.dart`、`test/core/shortcut/app_shortcut_service_test.dart`、`test/core/system_surface/system_settings_launcher_test.dart`、`test/features/home/campus_widget_projection_test.dart`；下载通道、系统设置通道、Deep Link 与桌面组件原生侧无独立单测，改动后在真机/模拟器验证。

## 相关文档

- WebView 与共享组件：`@docs/agents/code-style.md`
- 网络/认证/安全（Cookie 语义）：`@docs/agents/networking-auth-security.md`
