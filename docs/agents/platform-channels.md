# Native Platform Channels

> 本文自仓库根目录 AGENTS.md 拆分（渐进式加载，2026-09-09）。同步约束见 AGENTS.md 的「AGENTS.md 维护约束」。

所有通道名统一使用 `edu.zjxu.jxucampushub/` 前缀。当前有两条**不同**的注册路径，不要混为一谈：

- **App 内建原生能力（7 个仍走 MethodChannel + 5 个已迁为 JNIgen 直调）**：
  - **已迁为 JNIgen 直调（5 个）**：`wechat` / `system_settings` / `download` / `app_icon` / `widget`（前台）。已彻底移除 `MethodChannel` 胶水与 `MainActivity` 注册，Android 运行时统一通过 `lib/core/platform/android_jni_bridge.dart`（`AndroidJniBridge.withActivity`）直接调用 `android/app/src/main/kotlin/edu/zjxu/jxucampushub/platform/` 下对应 `@Keep` 服务类（绑定生成在 `lib/core/platform/android_platform_bindings.dart`）；单测通过各自 `Gateway` 接口（`setGatewayForTesting`）注入 Fake 替身，非 Android 直接降级返回。Kotlin 侧签名变更后先编译 `:app:compileDebugKotlin`，再执行 `dart run tool/generate_jni_bindings.dart`。
  - **仍走 MethodChannel（7 个）**：`shortcut` / `deeplink` / `calendar_sync` / `app_update` / `campus_network` / `webview_cookie` 在 `MainActivity.kt` 的 `configureFlutterEngine` 中注册；`shared_auth_store` 由 `CampusHubApplication` 注册到主、后台 Flutter 引擎。
- **本地插件通道（`.../captcha_ocr`、`.../widget_store`）**：属独立 Flutter 插件 `packages/campus_captcha_ocr`、`packages/campus_widget_store`，
  只实现 `FlutterPlugin`、**不依赖 Activity**，由 `GeneratedPluginRegistrant` 自动注册到
  主引擎和 WorkManager 创建的后台引擎。它们**不**在 `MainActivity` 注册。`calendar_sync` 与 `app_update` 仅前台主引擎注册。

`.../shared_auth_store` 由 `CampusHubApplication.attachCampusChannels` 注册到主、WorkManager 引擎。Android Release 在主包私有目录的 AES-GCM 加密 SQLite 中托管认证 secret 和带版本号的 auth image；Debug 通过正式包的受保护 ContentProvider 访问。正式包以 `signature|knownSigner` 仅授权当前本机 Android Debug 证书（SHA-256 `274c5a08972a30dae4c8f67762afedf4259a32b47aa65bc4ac3ba5ff771d7c61`），Provider 还额外校验调用方包名只能是正式包或 `edu.zjxu.jxucampushub.dev`。该证书是公钥指纹，不是签名私钥。Android 12 以下 Debug 保持本地存储；正式包未更新到带 Provider 的版本时也降级为本地存储。Debug 使用同一构建机默认 `debug.keystore` 才能继续被授权；重置或更换该 keystore 需同步更新 Release 的 known signer 指纹。

Dart 侧必须把 `MissingPluginException`（非 Android / 测试环境）与一般 `PlatformException`（如 `shared_auth_failure`）当作可降级失败，禁止把平台异常抛给 UI。`shared_auth_denied` 是 fail-closed 权限错误：普通 secret 读取返回 null、auth image 视为空镜像、写入和会话提交失败，不能回退到另一份私有登录态。正常读取 auth image 先走轻量的 `readImageVersion`，版本未变化时不解密完整镜像；`writeImage` 的 CAS 冲突会重载后重放事务，本地发布失败会回滚共享镜像并清空缓存。统一降级封装见 `lib/core/platform/safe_invoke.dart`（`safeInvoke`，新通道调用优先复用；不适用于需抛类型化异常的 calendar_sync 与带超时 / 隐私日志的 captcha_ocr）；冷启动动作（快捷方式 / 深链）挂起至导航就绪用 `lib/core/actions/pending_action_inbox.dart`（`PendingActionInbox`）。

| Channel | Dart 入口 | Kotlin 方法 | 用途 |
|---|---|---|---|
| `.../wechat` | `lib/core/wechat/wechat_launcher.dart` | `openUrlInWeChat` | 拉起微信打开 URL |
| `.../shared_auth_store` | `lib/core/auth/shared_auth_storage.dart` | `read` / `write` / `delete` / `readImage` / `readImageVersion` / `writeImage` / `sealSessionEnvelope` / `openSessionEnvelope` | Release-owned encrypted auth state for the signed Debug package |
| `.../shortcut` | `lib/core/shortcut/app_shortcut_service.dart` | `consumeInitialShortcutAction` / `requestPinnedShortcut` / `syncDynamicShortcuts` / `openShortcutPermissionSettings` | 桌面快捷方式（固定 + 动态） |
| `.../deeplink` | `lib/core/deep_link/campus_deep_link_service.dart` | `consumeInitialDeepLink` / `onDeepLinkAction` | `jxucampushub://action/<action-id>` Deep Link |
| `.../widget` | `lib/core/system_surface/campus_widget_bridge.dart` | `pushSnapshot` / `requestPin(size)` / `isSupported` / `getStatus` / `getPreview(size, widthPx)` | 桌面组件投影下发与固定（小 / 中 / 大三种固定尺寸）；`getStatus` 只读已放置数量与最近同步时间；`getPreview` 把 launcher 选择器同款 `previewLayout` 按传入物理宽离屏渲染成 PNG（强调色取 `CampusWidgetTheme` 与真实组件一致），设置页预览用，失败返回 null |
| `.../download` | `lib/shared/widgets/system_downloader.dart` | `enqueueDownload` | WebView 附件交给系统 `DownloadManager` |
| `.../system_settings` | `lib/core/system_surface/system_settings_launcher.dart` | `open` / `getStatus` | 跳转通知 / 单个通知渠道 / 应用详情 / 精确闹钟 / 电池优化 / 自启动设置页（不代表授权）；`getStatus` 只读这些项的真实状态 |
| `.../calendar_sync` | `lib/core/calendar/` | `checkPermissions` / `requestPermissions` / `createOrGetLocalCalendar` / `listWritableCalendars` / `listOwnedEventCalendars` / `scanOwnedEvents` / `queryOwnedEvents` / `upsertEventBatch` / `deleteOwnedEventsByIds` | 课表事件写入系统日历（仅前台、仅本 App 独占事件） |
| `.../app_update` | `lib/core/update/apk_update_controller.dart` | `isSupported` / `startDownload` / `queryActiveUpdate` / `cancelActiveUpdate` / `switchSource` / `requestInstall` / `openInstallPermissionSettings` | 应用内一键更新：受管下载（DownloadManager）+ 校验后调起系统安装器（平台调用 / UI 仅前台；OS DownloadManager 下载与 manifest 完成广播可在后台） |
| `.../app_icon` | `lib/core/system_surface/app_icon_switcher.dart` | `setIconAlias` / `getIconAlias` | 按 `<activity-alias>` 切换 Android 桌面自适应图标（青瓷·黛瓦 / 嘉大红 / 红黑 / 8 套预设主题色） |
| `.../campus_network` | `lib/core/network/campus_network_controller.dart`、`android_direct_http_adapter.dart`、`campus_network_diagnostics.dart` | `getSnapshot` / `send` / `cancel` / `runDiagnostics` / `onNetworkChanged` | 仅对校园 `*.zjxu.edu.cn` 走原生物理网络直连（OkHttp + `Network.getAllByName` + `socketFactory`，`Proxy.NO_PROXY`，不调用 `bindProcessToNetwork`）；详见 `docs/network-architecture.md` |
| `.../webview_cookie` | `lib/core/auth/webview_cookie_bridge.dart` | `flush` | 后台 TaskQueue 触发 Android `CookieManager.flush()` 及 `hasCookies` / `getCookie` 线程屏障，确保写入/删除在加载 WebView 前已完成 |
| `.../captcha_ocr` | `lib/core/captcha/captcha_recognizer.dart` | `recognize` | 本地离线验证码 OCR（Android / iOS 插件，自动注册） |

## WeChat (`.../wechat`)

- `WechatLauncher.instance.openUrl(url)` 返回值只表示「是否成功发出 URL intent」，**不代表网页加载完成**；只拉起微信首页不算成功。结构化拉起用 `openUrlDetailed(url)` → `WechatLaunchResult`（`status`：`launched` / `not_installed` / `unsupported_url` / `no_handler` / `launch_failed` / `channel_unavailable`，附 `sanitizedUrl` / `route` / `detail`）；`openUrl` 保留为 `isLaunchRequested` 兼容封装。
- 原生 `WeChatChannelHandler` + `WeChatLaunchPlanner`：`openUrlInWeChat` 对 `weixin://scanqrcode` 走 `LauncherUI` + `LauncherUI.From.Scaner.Shortcut=true` 扫一扫快捷方式，其余仅尝试公开的 `ACTION_VIEW`（`setPackage("com.tencent.mm")`，http/https 附加 `CATEGORY_BROWSABLE`）；**已淘汰**非导出的 `SDKWebViewUI` / `WebViewUI` 内部 Activity 路径。`resolveHandler` 用 `resolveActivity` 命中后校验 `activityInfo.exported == true`，非导出或无匹配一律归为 `no_handler`；URL scheme 白名单（http/https/weixin）、`com.tencent.mm` 安装探测、`startActivity` 异常分类见 `WeChatLaunchPlanner.kt`。
- `openOfficialAccount(username)`（JNIgen 直调，`WechatLauncher.openOfficialAccountDetailed`）：用微信官方桌面快捷方式形态 `com.tencent.mm.action.BIZSHORTCUT`（显式组件 `LauncherUI` + extras `LauncherUI.Shortcut.Username` / `LauncherUI.From.Biz.Shortcut=true`，flags 带 `NEW_TASK | CLEAR_TOP | SINGLE_TOP`）直达**已关注**公众号会话页（route=`biz_shortcut`）；原始 ID 校验 `gh_` 白名单。已关注直达会话页，未关注由微信回退到消息列表（不报错）；Dart 侧 `WechatActionTarget.officialAccountUsername` / `executeWechat(officialAccountUsername:)` 非空时优先尝试该路径，未发出 intent 时回退原 `searchKeyword` 复制关键词降级。当前绑定：嘉兴大学校园卡 `gh_e3a27e5de853`（一卡通充值）、嘉大微生活 `gh_8f1b1cd49ee8`（嘉大微生活、电费充值）、兰德力自助洗 `gh_46e8dd4169d6`（功能区「兰德力自助洗」）。
- `sanitizeWechatShareUrl` 在传原生 / 供复制前剥离一次性认证参数（`ticket` / `code` / `state` / `oauth_token` / `auth_code`），覆盖主 URL query 与 `#/...` 路由内 query；`hdId` / `schoolCode` / `platform` / `thirdAppid` / `_WXFTL` 等业务参数原样保留。
- `CampusActionExecutor.executeWechat` 以 `openUrlDetailed` 分状态处理：`launched` 文案只断言「已请求打开微信」而非已打开页面；`noHandler` / `launchFailed` / `notInstalled` 走剪贴板降级（`noHandler` 无论开关与否自动复制一次）；复制内容恒为 `sanitizedUrl`。
- 所有调用方必须提供「复制链接」兜底（`copyTextWithFeedback`）；充值类失败自动复制并反馈剪贴板错误。

## Shortcut (`.../shortcut`)

- 快捷方式一律引用 CampusAction ID（`campus-card-payment` / `shuati-practice` 等旧 ID 仅作兼容映射）。
- 启动动作经 `consumeInitialShortcutAction`（冷启动）与 `onShortcutAction`（`onNewIntent`）送达；导航就绪前先挂起，`initialize(navigationReady:)` 注入的就绪信号触发后补发跳转（就绪信号由 app 层注入，core 不反向依赖 app）。
- `requestPinnedShortcut(actionId, title:)` 固定单个快捷方式；`syncDynamicShortcuts(List<(String,String)>)` 同步动态快捷方式，默认四项 `schedule.today` / `campus-card.payment` / `electricity.open` / `notice.inbox`（见 `AppShortcutService.defaultDynamicShortcuts`）。
- 创建结果三态 `requested` / `unsupported` / `rejected`，Dart 映射为 `AppShortcutRequestResult`；`unsupported` / `rejected` / `failed` 允许引导 `openShortcutPermissionSettings`。
- Deep Link：`jxucampushub://action/<action-id>`（主格式）；旧 `jxucampushub://shortcut/<action>` 至少兼容一个大版本，两者都带 `shortcut_action` extra。
- MIUI/HyperOS：读 app-op `10017`（桌面快捷方式权限）仅作**预检 / 诊断**：快捷方式被拒时返回 `rejected` 并指向权限设置；组件固定路径不再据此提前拦截（见下）。

## Deep Link (`.../deeplink`)

- `CampusDeepLinkService.instance.initialize(navigationReady:, dispatch:)`；`consumeInitialDeepLink` 处理冷启动，`onDeepLinkAction` 处理 `onNewIntent`。
- 外部 Deep Link 只允许已注册 Action 及其明确允许的参数：先经 `CampusDeepLink.parse` 白名单校验，未注册一律丢弃并记日志；禁止直接携带任意 URL / Route / Intent / Android Component。
- 分发经 `AppActionDispatcher.dispatch(actionId)` → `CampusActionRegistry`：`RouteActionTarget` 用 `appRouter.pushNamed(routeName, extra: target.extra)`（快捷方式冷启动挂起分支同样透传 extra），其余交 `CampusActionExecutor`。
- **Flutter 深链接拦截（2026-11 修复）**：`flutter_deeplinking_enabled=false` 的 meta-data 只挂在 `.MainActivity` 上，但 launcher 入口是 `activity-alias`（LauncherCeladon…Theme7Auto 约 28 个），**alias 不继承 meta-data**，Flutter 3.x 又默认 `shouldHandleDeeplinking()=true`——于是经 alias 启动的 `jxucampushub://...` Intent 被 Flutter 框架直接交给 go_router，报 `GoException: no routes for location`（桌面小组件点击事故的根因）。修复 = `MainActivity.kt` 覆写 `shouldHandleDeeplinking()` 返回 false（对全部 alias 生效），manifest meta-data 保留。**新增 launcher alias 不需要补 meta-data。**

## Widget (`.../widget`)

- 三种**固定尺寸**组件（均 `resizeMode="none"`、`updatePeriodMillis=0`），各有独立 provider / `appwidget-provider` XML / 布局，共用一份渲染 `CampusWidgetRenderer`：

  | 尺寸 | Provider（`widget/`） | XML | 布局 | 内容 |
  |---|---|---|---|---|
  | 小 2×2 | `CampusWidgetSmallProvider` | `campus_widget_small_info` | `campus_widget_small` | 下一节课：课程名、时间、地点 |
  | 中 4×2 | `CampusWidgetProvider`（**沿用旧类名 / receiver**，已放置的旧实例继续存活） | `campus_widget_info` | `campus_widget_medium` | 今日课表：标题 + 周次 + 最多 3 行（进行中行带「●」与强调色；Hero 课程不在今日行时补在最前） |
  | 大 4×4 | `CampusWidgetLargeProvider` | `campus_widget_large_info` | `campus_widget_large` | 校园总览：Hero + 最多 4 行今日课程 + 一卡通 / 电费 + 下一场考试 + 未读通知 + 周次 |

  每个 XML 带 `targetCellWidth/Height`（2×2 / 4×2 / 4×4，API 31+）、`previewLayout`（`*_preview.xml` 示例文案，API 31+，旧系统忽略）与 `minWidth/minHeight`（110/250dp，对应 `70n-30`）。**不再有 dp 阈值 / 尺寸持久化 / `onAppWidgetOptionsChanged` 适配**；旧版遗留的 `campus_widget` prefs `size_w_/size_h_<id>` 键在 `refreshAll` / `onUpdate` / `onDeleted` 时清除。大组件 4 行今日课程是按 250dp 最小高度做的纵向预算（根内边距 12dp + 标题 + Hero + 4 行 + 资产 + 考试 + 通知 ≈ 237dp），加行前先重算，否则底部会被裁。
- 配置页 `CampusWidgetConfigActivity`（一卡通 / 电费 / 通知开关，按 appWidgetId 存 `campus_widget_config`）**只挂在大组件**，`widgetFeatures="reconfigurable|configuration_optional"`：一键添加不强制弹配置页，事后可在桌面重新配置（`reconfigurable` 为 API 28+，`configuration_optional` 为 API 31+；API 31 以下每次添加大组件都会先弹配置页）。小 / 中 XML 不再带 `android:configure`；旧中组件实例的已存开关键无副作用，随 `onDeleted` 清理。
- 数据链：`CampusSnapshot` → `WidgetProjection`（`lib/features/home/widget/campus_widget_projection.dart`，含 `todayTitle`）→ `CampusWidgetBridge.pushSnapshot` → 原生 `CampusWidgetStore`（`campus_widget` prefs）→ `CampusWidgetRenderer`（RemoteViews）。`refreshAll` 逐个刷新三个 provider 的全部实例。投影**不含任何凭据**（Cookie / Token / 密码）。数据仍**只由 App 前台推送**（无后台 WorkManager 刷新），但快照是 v2（`docs/desktop-widget-v2.md` §2：7 天带绝对起止时间的课程 + 考试 / 资产 / 通知 / `theme` 强调色），原生按设备时钟自行判定进行中 / 下一节 / 跨天，并用 `CampusWidgetScheduler` 在下一个课程边界 / 考试边界 / 午夜排一次性闹钟（可精确则精确，否则 `setAndAllowWhileIdle`；上课期间另排 10 分钟非唤醒 `RTC` 刷进度条）→ 不导出的 `CampusWidgetRefreshReceiver` 重渲（也处理 `TIME_SET` / `TIMEZONE_CHANGED` / `DATE_CHANGED` / `BOOT_COMPLETED` / `MY_PACKAGE_REPLACED`）。行数按 `getAppWidgetOptions` 实际高度决定；强调色跟随 App 主题色（快照 `theme`，API 34+ 用 `setColorInt` 双值随桌面深浅色切换，以下渲染时按当时模式取色）。资产 / 通知超过 24h 显示「N 小时前」，课程不再整体标「过期」。纯时间逻辑测试：`python tools/widget_native_tests/run.py`。
- 刷新由 `CampusWidgetSync`（800ms debounce）统一触发（缓存恢复 / 前台 / 课表 / 成绩考试 / 校园卡 / 电费 / 通知）：课表 / 成绩 / 考试 / 校园卡 / 电费写入点经 `CampusDataChangeBus` ping，另监听通知未读 / 学期 / 个性化。
- 小组件固定：`CampusWidgetBridge.requestPin(size)` 经 JNI 调用原生。仅在小米设备、确认默认桌面为 `com.miui.home` 且 10017 明确返回拒绝时，在系统请求前返回 `permission_denied`；欢迎页与设置页均引导用户主动打开相应设置。不确定或非小米桌面走标准路径。系统返回 true 仅表示已提交请求；成功回调会刷新实例，界面不可仅凭该返回值断言已落地。
- 状态：`CampusWidgetBridge.instance.getStatus()` → `CampusWidgetStatus`，经 JNIgen 直调 `WidgetChannelHandler.readStatusSnapshot()` 返回 `WidgetStatusJniSnapshot`（`pinSupported` / `smallCount` / `mediumCount` / `largeCount` / `lastSnapshotAtMs`，`lastSnapshotAtMs` 读 `campus_widget` prefs 的 `generated_at`，0 映射为 `null`）；非 Android / 异常 → `CampusWidgetStatus.unknown`（设置页此时不显示「未放置」）。
- **旧实例兼容**：此前可缩放的 `CampusWidgetProvider` 已放置实例升级后一律渲染固定 4×2 布局，会按其当前占用的格子原样显示，格子更小时可能被裁切；用户可移除后重新添加。
- **落点不可控**：`requested` 只表示请求已交给 launcher，**不代表用户已确认，也不保证放在当前桌面页的空位**。落在哪一页 / 哪个格子完全由 launcher 决定；固定的目标格数（2×2 / 4×2 / 4×4）只是让多数 launcher（含 MIUI/HyperOS）有机会直接放进当前页的空闲位置，页面已满时通常会新开一页——这一行为**未在小米 HyperOS 真机验证**。手动路径始终可用：长按桌面 → 小组件 → 嘉兴大学。
- 交互统一走 `jxucampushub://action/<action-id>` PendingIntent（`schedule.today` / `campus-card.open` / `electricity.open` / `exam.open` / `notice.inbox`），不再新增独立入口。

## Download（JNIgen 直调 `DownloadChannelHandler`）

- `SystemDownloader.enqueue({url, fileName, mimeType, userAgent, referer})` 经 `DownloadGateway` / JNIgen 直调 `DownloadChannelHandler.enqueueDownload`，返回是否成功入队。
- 系统下载进程不共享 WebView CookieJar：Dart 侧先用 `CookieManager.getCookies(url:)` 取 Cookie，拼成 `name=value; ` 作为 `Cookie` 请求头；`referer` 传当前 WebView 页面 URL。
- 文件名在原生侧清洗 `[\\/:*?"<>|]` → `_`，空则回退 `attachment`；通知可见并在完成时提醒。
- 目标目录：API ≥ 29 用公共 `Downloads/`；API 24–28 退回应用外部私有目录，避免申请 `WRITE_EXTERNAL_STORAGE`。
- 仅支持 GET 类附件下载；POST / blob 生成的下载无法复现，明确不支持。
- 日志只记录脱敏 URL，不记录 Cookie。

## App Icon（JNIgen 直调 `AppIconChannelHandler`）

- `AppIconSwitcher` 经 `AppIconGateway` / JNIgen 直调 `AppIconChannelHandler.setIconAlias` / `getIconAlias`。
- 白名单内的 `<activity-alias>` 切换只通过 `companion object` 的 `@Volatile pendingAlias` 排队，并立即同步 `TaskDescription`（多任务卡片图标）；真正的组件启停延迟到 `MainActivity.onStop` 调用 `appIconHandler.onActivityStopped()` 时执行，避免前台禁用当前 launcher 组件导致 HyperOS 直接把任务退回桌面。

## System Settings (`.../system_settings`)

- Dart 契约固定为 `SystemSettingsLauncher.instance.open(SystemSettingsTarget, {String? channelId})`，目标枚举 `notifications` / `notificationChannel` / `appDetails` / `exactAlarms` / `batteryOptimization` / `autostart`；方法 `open`，参数 `{'target': target.name}`，[SystemSettingsTarget.notificationChannel] 额外带非空 `channelId`（渠道 ID，如 `AppNotificationService.secondClassroomChannelId`）；原生返回小写字符串 `target` / `appDetails` / `settings` / `unavailable`，映射为 `SystemSettingsOpenResult`（未知 / `null` 值降级 `unavailable`）。
- **开始跳转不代表权限已授予**：本通道只打开设置页，不修改权限、不申请危险权限、不发起电池优化直接授权弹窗（`ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS` 只打开列表页）。打开单个渠道设置页**也不代表用户已开启横幅 / 悬浮通知**，App 读不到这些厂商开关、不得据此断言状态。
- 原生 API 守卫：`notifications` 需 API 26+，用 `ACTION_APP_NOTIFICATION_SETTINGS` + `EXTRA_APP_PACKAGE`；`notificationChannel` 需 API 26+，用 `ACTION_CHANNEL_NOTIFICATION_SETTINGS` + `EXTRA_APP_PACKAGE` + `EXTRA_CHANNEL_ID`，`channelId` 缺失 / 页面不可用时返回 false 降级到应用详情页；不检测渠道是否存在，传入不存在的渠道 ID 时页面落点由系统决定；`appDetails` 用 `ACTION_APPLICATION_DETAILS_SETTINGS`（`package:<pkg>`）；`exactAlarms` 需 API 31+，用 `ACTION_REQUEST_SCHEDULE_EXACT_ALARM`（`package:<pkg>`），API < 31 无独立页面，降级到应用详情页；`batteryOptimization` 用 `ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS`。
- `autostart` 仅对小米 / Redmi / POCO ROM 尽力尝试私有组件 `com.miui.securitycenter/com.miui.permcenter.autostart.AutoStartManagementActivity`（无官方保证），其他设备 / 组件不存在 / 被拒时降级到应用详情页。
- 逐级降级：目标页失败 → 应用详情页 → `ACTION_SETTINGS`；`SecurityException` / `ActivityNotFoundException` 及其他运行时异常一律按该级失败处理，全部失败返回 `unavailable`。Dart 侧 `MissingPluginException` / `PlatformException` 同样降级 `unavailable`，不向 UI 抛平台异常。
- 只读状态 `getStatus`（「桌面与后台」设置页用）：返回 `{notificationsEnabled: bool?, exactAlarmsAllowed: bool?, ignoringBatteryOptimizations: bool?, isXiaomiFamily: bool}`，分别读 `NotificationManager.areNotificationsEnabled`、`AlarmManager.canScheduleExactAlarms`（API < 31 返回 null = 无需设置）、`PowerManager.isIgnoringBatteryOptimizations`（API < 23 返回 null）与小米系厂商判断；每项单独兜底为 null。Dart `SystemSettingsLauncher.getStatus()` → `SystemBackgroundStatus`（通道缺失 / 异常 → `available=false` 整体未知）。**只读，不改变也不代表任何授权**；自启动无公开 API，读不到。
- 相关测试：`test/core/system_surface/system_settings_launcher_test.dart`（Dart 契约 / 值映射 / `channelId` 透传与缺失降级 / `MissingPluginException` 与 `PlatformException` 降级 / `getStatus` 解析）；原生侧无独立单测，改动后在真机 / 模拟器验证各 ROM 降级路径。

## Calendar Sync (`.../calendar_sync`)

- 线程契约：通道使用 Flutter 串行后台 TaskQueue 执行 Provider 查询 / 批量写入，避免阻塞 Android 主线程的 vsync；仍仅主 Activity 前台注册。权限弹窗与 pending permission result 状态经 `runOnUiThread` 留在主线程，每个调用仅回复一次。`python tools/calendar_native_tests/run.py` 编译生产 handler 做主机回归（非真实 Provider 验收）。

- 定位：由**系统日历负责课程提醒**，设计上仅在 App 前台、已有已验证课表刷新/进入时同步；不在后台 WorkManager 引擎注册。Dart facade / DTO / 多账号预持久化 ledger 在 `lib/core/calendar/`，控制层 `CalendarSyncControl` / `CalendarSyncControlStore`（`calendar_sync_control.dart`：默认 `off` 零写入、仅显式开启才绑定已验证 owner + 目标日历、`pauseIfOwnerMismatch` 暂停/恢复、`reconcilePending` 只补记回原批次、`disableAndCleanup` 对残留如实报告、Issue #48 遗留清理 `scanLegacyOwnedEvents` / `cleanupLegacyOwnedEvents` / `dismissLegacyCleanupPreview` + 清理前 drain 钩子 `setBeforeCleanupDrain`）同样在 core；`lib/app/calendar_event_projector.dart` 是 fail-closed 纯投影；协调器 `lib/app/calendar_sync_coordinator.dart` 已由 `lib/main.dart` 在主引擎前台启动（监听身份 / 数据变化 / 学期 / 生命周期，不注册 WorkManager），`features/settings/` 的「课表日历」开关仅 Android 展示；协调器只差量删除当前学期本 App 陈旧事件，换学期/历史学期课程保留至用户明确关闭时统一清理。设备 provider 端到端安全 gate 仍未完成，不得宣称已上线。原生实现 `platform/calendar/`（`CalendarSyncChannelHandler` + `CalendarProviderStore` + `CalendarSyncContract`）。
- 权限：Manifest 新增 `READ_CALENDAR` + `WRITE_CALENDAR`（运行时申请）。`checkPermissions` / `requestPermissions` 只有 READ+WRITE **都满足**才返回 `true`；拒绝 / 平台缺失返回 `false`。`requestPermissions` 依赖 `MainActivity.onRequestPermissionsResult` 转发（**先**让通道回填挂起结果，**再** `super` 保留其他插件回调），同一时刻只允许一个进行中的请求。所有写操作在 native 再查一次许可，无授权抛安全失败。
- `createOrGetLocalCalendar` → `{id:int, displayName:String}`：只按 `ACCOUNT_TYPE=LOCAL` + 由 `packageName` 派生的 accountName/NAME 三元组严格匹配，重复 / 不可写安全失败，不存在才新建，**绝不**误认或写入其他 App/其他账号的日历（debug 的 `.dev` 包名自成一套）。
- `listWritableCalendars` → `[{id:int, displayName:String, accountName:String?}]`：只列出 `CALENDAR_ACCESS_LEVEL >= CONTRIBUTOR` 的日历供用户**选择**；选其他可写日历只 query/list，不自动写入。
- `listOwnedEventCalendars` → `{calendars:[{calendarId:int, displayName:String?, writable:bool?}], complete:bool, reason:String?}`（Issue #48 遗留清理**只读**）：跨全部日历按 `CUSTOM_APP_PACKAGE + CUSTOM_APP_URI LIKE 'jxucampushub://calendar-event/%'` 找出含本 App 自有事件的日历，`writable` 取该日历真实 `CALENDAR_ACCESS_LEVEL >= CONTRIBUTOR`（无法判定为 `null`，**不是**默认 `true`；`isDeletable == (writable == true)`，`false` / `null` / 缺失一律**不可删**）；`reason ∈ {unavailable, permissionDenied, scanLimit, calendarUnavailable}`，不完整时 `complete=false`（空列表 + `complete=false` **绝不**等于「已清干净」）。不改任何行、不写 provider。无授权抛安全失败。
- `scanOwnedEvents({calendarId:int})` → `{events:[{opaqueId:String, eventId:int}], complete:bool, reason:String?}`（Issue #48 遗留清理**只读单日历**）：只读遍历该日历自有事件供 Dart 侧与私有 ledger 比对（找孤儿）；**允许**同一 opaqueId 对应多个 eventId（历史重复），调用方须按 `(calendarId, opaqueId, eventId)` 三元组处理、不得按 opaqueId 去重后只删一条；`complete=false` + `reason` 表示只读到部分范围。绝不插入 / 更新 / 删除。无授权抛安全失败。
- `queryOwnedEvents({calendarId:int, opaqueIds:List<String>?})` → `[{opaqueId:String, eventId:int}]`：selection 固定 `calendar_id = 目标 + CUSTOM_APP_PACKAGE = 当前真实 packageName + CUSTOM_APP_URI LIKE 'jxucampushub://calendar-event/%'`；`opaqueIds=null` 查该日历全部自有事件，显式列表按其过滤（空列表返回空）。无授权抛安全失败。
- `upsertEventBatch({calendarId:int, events:List<Map>})`：事件 DTO 固定 `{opaqueId, title, location, startMillis, endMillis, reminderMinutes, timeZone}`，仅绝对非重复事件。native 对每个 opaqueId 先跨全部日历按 `CUSTOM_APP_PACKAGE + CUSTOM_APP_URI` 查重：命中其他 calendar → `ownership_conflict` 拒绝插入；命中目标 calendar → UPDATE（selection 带 owner/calendar/URI）；不存在 → INSERT。事件写入 + 提醒（`reminderMinutes`，App 侧默认 20、设置页可调）放在**同一个不 yield 的 `applyBatch`**，用 back-reference 关联 event id；任一步失败整体抛 `batch_failed`，不伪造成功。单批 native 硬限 `MAX_BATCH_EVENTS = 100`（调用方约定约 40）。
- `deleteOwnedEventsByIds({calendarId:int, events:List<{opaqueId,eventId}>})` → `{deletedIds:List<int>, notDeletedIds:List<int>}`：每条 DELETE 的**执行 selection** 同时限定 `_id + calendar_id + CUSTOM_APP_PACKAGE + CUSTOM_APP_URI`（不做先查后裸 id 操作）；0 行按 notDeleted 返回，不谎称成功；不支持删除日历行或无条件删除。事件被用户移到别的日历时按 0 行返回，留待下一次复核。
- 隐私与归属：`CUSTOM_APP_PACKAGE = activity.packageName`；`CUSTOM_APP_URI` 仅 `jxucampushub://calendar-event/<随机 opaqueId>`，native 只接受严检 opaqueId（规范 UUID，或纯 hex 16–64 位），归属标记（CUSTOM_APP_URI）只含随机 opaqueId，不含学号/课名/业务键，**不允许**任意 URI；事件标题 / 地点可包含课程名；Dart 不向 native 发送 studentId / businessKey。日志只记录异常类型，不打印账号 / 课名 / 事件 URI。
- 失败语义：业务方法返回 `PlatformException`，错误类别 `permission_denied` / `invalid_args` / `provider_unavailable` / `calendar_unavailable` / `ownership_conflict` / `batch_failed` / `requests_in_flight`，均不含 PII；Dart 侧 `MissingPluginException` / `PlatformException` 统一按可降级失败处理。
- 验证现状：Dart 侧已有 facade / DTO / ledger / 控制状态机 / 纯投影 / 协调器 / 设置开关的离线单测（协调器与开关已接线）；native handler 有主机线程 / 权限回调 / 错误映射回归，设置页有模拟器性能对照（`../perf-cold-start-settings-results.md`）。**未做完整设备端到端安全验收**，gate 未完成，不得声称已上线。本地日历在部分 OEM 日历 App 中可能不可见、`ACCOUNT_TYPE_LOCAL` 直插在个别 ROM 上行为差异，均未在设备上确认。
- 相关测试：Dart 侧 `test/core/calendar/`（facade / DTO / ledger 与控制状态机）、`test/app/calendar_event_projector_test.dart`（纯投影 fail-closed）、`test/app/calendar_sync_coordinator_test.dart`（前台协调器：默认关闭零 native 写 / 可信投影 / 身份切换 / pending 崩溃恢复 / 只删当前学期）、`test/features/settings/calendar_sync_settings_test.dart`（Android-only 开关与清理 UI）、`test/features/settings/calendar_legacy_cleanup_ui_test.dart`（Issue #48 扫描 → 预览 → 确认全流程 / 只读与未知日历不给删除 / 不完整结果文案）；原生 handler 主机回归见上文，改动后仍需在真机 / 模拟器验证权限、日历可见性与删除路径。

## In-App Update (`.../app_update`)

- 生命周期：manager 必须在 `super.onCreate` 前初始化（Flutter 会同步回调 engine
  注册）。回前台重新读取安装权限；安装器返回后保留 APK、恢复手动安装，不反复
  自动打开。JVM 回归入口为 `python tools/update_native_tests/run.py`（CI 作业 `update-native-tests` 每次都跑），
  模拟器端到端入口 `tools/update_e2e/run_e2e.ps1`；真机 gate 仍未完成。
- **2026-10-16 起原生是显式状态机**（`AppUpdateMachine.reduce` 纯函数 + `AppUpdateManager` 执行 effect，
  Store v2 `app_update_managed_v2`，首次读取自动迁移 v1）。状态 / 转移 / 线协议唯一契约：
  `docs/in-app-update-state-machine.md`；下文与之冲突处以契约为准（尤其：requestKey 不含线路、
  换线计划与「已安装即过期」都在原生、新增 `switchSource` 方法与 `reconcileRequired` / `cleanupPending` 两个 phase）。

- 定位：应用内一键更新。**只做完整 APK 更新**（正式签名），不实现增量热更新；Shorebird 路线未接入（见 `docs/shorebird-compatibility-assessment.md`）。平台调用 / UI **仅前台注册**（`MainActivity`）；不注册 WorkManager 后台引擎、不后台自动登录——但系统 `DownloadManager` 的下载与 manifest 完成广播（`AppUpdateDownloadReceiver`）可在后台继续 / 触发（只发完成通知，绝不后台拉起 Activity）。
- Dart 契约（冻结，`lib/core/update/apk_update_controller.dart`）：`ApkUpdateController`（`ValueListenable<ApkUpdateState> state` + `isSupported` / `startDownload(AppRelease)` / `refreshActiveUpdate` / `cancelActiveUpdate` / `requestInstall` / `openInstallPermissionSettings`）；phase 枚举 `idle/enqueued/downloading/paused/verifying/readyToInstall/permissionRequired/installerOpened/failed/canceled/unavailable`，reason 为安全枚举（不含异常字符串）。Dart 只投影原生权威状态，**不**下载、不计时、不合成进度；状态携带 `releaseTag`，弹窗按 tag 绑定展示与安装，`requestInstall` 传 `expectedReleaseTag` 由原生复核。设置页先查原生记录以支持冷启动离线恢复。
- 通道参数（`startDownload`）：`version` / `url`（规范资产 URL）/ `fileName` / `requestKey` + 可选 `assetId` / `sizeBytes` / `sha256` / `abi`。原生**再次**校验 URL：只接受 `https://github.com/CampusHub-JXU/ZJXU-CampusHub/releases/download/<tag>/<apk>`，拒绝 userinfo / 端口 / query / fragment / 编码路径穿越 / 非可信主机或仓库；`fileName` 必须等于 URL 解码后最后一段且为安全 `.apk` 名。**绝不**接受任意镜像 / 本地路径 / 下载 id / URI。Dart 侧先对**原始字符串** fail-closed（字面 `\`、控制字符、authority 字面端口含 `:443`、编码 `.` / `/` / `\`）再做 `Uri` 结构校验，与原生（不做归一）结论一致。
- 下载：经系统 `DownloadManager` 写入应用外部私有目录 `Download/updates/`（`Environment.DIRECTORY_DOWNLOADS` 的值是单数 `Download`，**不是**公共 `Downloads/`；无 Cookie / 认证头），原生持久化受管 id 为唯一权威；单活动请求 + 稳定 `requestKey` 幂等去重；尝试代际独立持久化且清除请求不重置，关键 `commit()` 失败中止操作、入队前日志未落盘不启动下载。**归属判定精确**（`AppUpdateOwnership`）：只认 **URL 精确 + 本地目标 URI 解析出的规范文件与记录的受管文件完全一致** 的 DM 行（`file://` 且无 authority；`content://` / 带 host / 编码穿越 fail closed），绝不按 URL 单独认领（避免误伤通用 WebView 附件下载）。替换旧请求前先**权威退役**旧的自己行（确认归属 → `remove` → 确认已移除），退役失败 / 归属不明时绝不丢弃旧记录或盲目入队。入队前写 pending 日志，`queryActiveUpdate` 对账时唯一匹配才认领；多行匹配 / 达到 500 行扫描上限 / 查询失败 → **绝不重新入队**（保守失败可重试）；有界扫描完整且无匹配时，仅当自有目标文件也不存在才重新入队。
- 校验（安装前强制，后台线程）：归档 sha256（仅来源提供摘要时）、`archive.packageName` **精确等于** `context.packageName`（release 与 `.dev` debug 天然互斥）、签名集合与已安装一致（签名轮换不确定 fail closed）、`versionCode` **严格大于**已安装（绝不从 semver 推导）、ABI 与本机 `SUPPORTED_ABIS` 兼容、`minSdk` 不高于当前 SDK。未提供摘要时如实标注「非摘要校验」，包名 / 签名 / 版本 / ABI 仍强制。
- 安装：`requestInstall` 仅在安装器 intent 实际发出时返回 `true`（phase `installerOpened`，**不代表已安装**）；缺「未知来源」权限时返回 `false` 且原生状态为 `permissionRequired`，UI 引导 `openInstallPermissionSettings` 后回前台重试；通知中转页也会打开设置，返回后重新校验续装，拒绝授权不循环跳转。安装经非导出 `AppUpdateInstallActivity` + 窄路径 FileProvider（`${applicationId}.app_update_files`，仅 `Download/updates/`，必须与 `AppUpdateManager.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)` 逐字一致；写成 `Downloads/updates/` 会让 `getUriForFile` 抛 `IllegalArgumentException` 并被吞掉，安装器永不拉起）+ 系统安装确认，**绝不静默安装**。原生返回 `false` 且状态仍是 `readyToInstall` 时，Dart 弹窗如实提示「无法打开系统安装程序」，不让按钮看起来点了没反应。
- 完成 / 后台：manifest 注册**导出且受签名权限 `android.permission.SEND_DOWNLOAD_COMPLETED_INTENTS` 保护**的 `AppUpdateDownloadReceiver`（只处理 `DOWNLOAD_COMPLETE` 且只认自己的受管 id；仅 DM 成功后校验，失败保留 DM 原因；`goAsync` 直到实际校验结束后完成，在途校验后补最新请求）；前台且用户此前点过「更新」时自动打开一次安装器（`userWantsInstall` 在发起前消费，取消后仍可手动重试）；后台只发显式不可变 PendingIntent 的完成通知（直达 `AppUpdateInstallActivity`，只带不透明 `requestKey`），**绝不后台拉起 Activity / trampoline**。
- 相关测试：Dart 侧 `test/core/update/apk_update_controller_test.dart`（契约 / URL 策略含原始字符串回归 / 解码 / 幂等 / epoch / 权限保留）、`test/core/update/update_model_test.dart`、`test/core/update/update_service_test.dart`（资产元数据）；原生归属纯逻辑 `AppUpdateOwnership` 有**可执行**桌面 JVM 用例（`output/issue42/followup-ownership/native-harness/`，编译生产源码 + 断言，非结构性正则）；结构性安全断言 `test/structure/app_update_security_test.dart`（manifest / FileProvider / 非导出组件 / 无 Cookie 注入 / 安装校验存在性 / 归属判定与单活动请求退役存在性）与 `test/structure/update_file_provider_paths_test.dart`（`update_file_paths.xml` 白名单路径 == `Environment.DIRECTORY_DOWNLOADS` + `MANAGED_SUBDIR`，且原生仍从 `Environment` 派生该目录、manifest 仍把白名单接到更新 FileProvider authority）。**可执行纯逻辑与结构性测试都不等于设备运行时安全证明**。**模拟器安装链路已端到端验收**（2026-10-15，x86_64 `jxu_test` 保数据 AVD，A/B 对照）：修复前构建点「安装更新」得到 `E AppUpdate: launchInstaller failed: IllegalArgumentException`、原生 `installer_opened=false`、无任何安装器界面（静默失败复现）；修复后同一坐标得到 `content://<pkg>.app_update_files/...` → `com.google.android.packageinstaller/InstallStart` → `PackageInstallerActivity` → `InstallSuccess`，原生 `installer_opened=true`，应用随后升级为 `0.11.2`（`versionCode=48`）且数据保留。真机 / OEM（MIUI 未知来源拦截）/ arm64 ABI / 通知点击 / 未知来源拒授 / 进程死亡恢复 / 真实联网下载**仍未做设备端到端验收**，不得声称「release-ready」。

## CAPTCHA OCR (`.../captcha_ocr`)

- 实现：本地 Flutter 插件 `packages/campus_captcha_ocr`（`pubspec.yaml` 里为 path 依赖），原生类 `CampusCaptchaOcrPlugin` 只实现 `FlutterPlugin`，不依赖 Activity；`GeneratedPluginRegistrant` 会在主引擎与 WorkManager 后台引擎都自动注册，因此**后台 isolate 也能识别验证码**，不需要在 `MainActivity` 自建通道。识别引擎为 bundled（离线）ddddocr `common_old` 的字母数字裁剪版 `common_old_alnum.ort`（5,324,080 B，MIT 派生物；分类层只留 blank + 62 个 ASCII 字母数字类，保留类 logits 与原模型逐位一致）+ 自编精简 ONNX Runtime `1.30.0`（CPU，minimal build，只含该模型算子、只能加载 `.ort`、`--no_telemetry`，本地 AAR `android/maven-repo/（edu.zjxu.campus_captcha_ocr:onnxruntime-android-minimal:1.30.0）`，ABI arm64-v8a / armeabi-v7a / x86_64；重编见 `tools/ocr_slim/`）；模型与字符集（62 + blank）随 `android/src/main/assets/captcha_ocr/` 分发，不触网、不下载。许可与来源见 `packages/campus_captcha_ocr/THIRD_PARTY_NOTICES.md`；`android/build.gradle` 的 AGP/Kotlin classpath 与根工程 lockstep（当前 AGP `9.3.1` / Kotlin `2.4.20`），minSdk `24`。v0.8.0 引入官方全量 ORT 后 release 分包 arm64 为 72.9MB；精简 ORT + `.ort` 后的体积对比与离线评估结果见 `tools/ocr_slim/README.md`「结果」。release 构建必须保留 ORT 的 R8 keep 规则（`consumer-rules.pro`，精简 AAR 的 Java 包名仍是 `ai.onnxruntime`，规则照常生效；release workflow dex 门禁检查全部 JNI `FindClass` 类、精简 `.so` / `.ort` 已打包与 `libonnxruntime.so` 体积上限；v0.8.0 事故详情见 `@docs/agents/build-and-run.md`「Android Release Safety」与 `docs/releases/v0.8.1.md`），不得删除。该能力不代表验证码识别准确率。验证现状：精简 AAR 与 `.ort` 已本地构建（debug / release split，release dex 门禁通过），x86_64 模拟器上 debug 与 release(R8) 经真实插件识别 400 张样本与 Python 参考一致、0 次 `inference_failed`；**arm64 / armeabi-v7a 真机与在线 CAS / 正方端到端自动登录未验证**。Dart 门面 `MethodChannelCaptchaRecognizer` 在同一 isolate 内串行化识别：原生单槽位遇到并发请求会立即回 `busy`，冷启动两域同时自动登录时必须排队而不是判失败；排队只串行通道调用，单次超时语义不变。
- 通道契约：方法 `recognize`，参数 `bytes`(PNG/JPEG 图片字节) + `expectedLength`(仅 4 或 6)，原生返回候选列表（每项 `text` / `confidence`）；其中 `confidence` 是 ddddocr 全帧 mean-max-softmax 的序列统计量，**不是**逐字符置信度，也不代表识别准确率；无可信值时返回 `null` 而非伪造数值。
- 识别全程内存：`BitmapFactory` 解码，输入体积/像素上限有界，**不落任何临时文件**，也不记录图片或识别答案（答案不得写日志、不缓存、不持久化）。
- Dart 门面 `lib/core/captcha/captcha_recognizer.dart` 只接受去空白后长度与字符集（`[A-Za-z0-9]`）合法的候选；多候选歧义（大小写不敏感比较后文本不同）、超时、`MissingPluginException`（非 Android / 测试环境）、`PlatformException` 一律返回 `null`，调用方按「需重试 / 人工兜底」处理，**不得猜测**。
- iOS（2026-12 起）：同一通道、同一份模型与字符集、同一套解码，Dart 门面与 `AutomaticLoginService` 无需分支即可在 iOS 走静默自动登录。原生实现改为 **Swift Package**（`ios/campus_captcha_ocr/Package.swift`）而不是 podspec：Flutter 3.50 默认开启 Swift Package Manager，会自动把它加进 `FlutterGeneratedPluginSwiftPackage`；CocoaPods 路线目前不可用（微软 `download.onnxruntime.ai` 自 2026-11-20 起证书错误 + 全量 404，`onnxruntime-c` / `onnxruntime-objc` 装不上）。因此 iOS 的 ORT 用 masicai 镜像包 `onnxruntime-swift-package-manager` `1.28.1`（ORT 1.28.0，library-format xcframework，GitHub Release），模型 `.ort` 仍是 1.30.0 导出、但 1.28.0 可正常加载且 logits 与 1.30.0 逐位一致（CI 的 `ios-darwin-checks` 用 ORT 1.28.0 实测加载 + 形状断言守住这条）。Swift 侧结构：`Sources/campus_captcha_ocr/`（通道 / 引擎 / 解码 / 预处理 / CTC）+ `Resources/`（与 Android asset 逐字节一致的模型副本）。纯 Swift 内核对固定向量自检（`tool/captcha_ocr_selftest/`），资源一致性与模型可加载性在 `ios-darwin-checks` 里比对。**iOS 尚未在真机验收**：通道契约由结构性测试与 CI 编译守住，端到端自动登录需要装 `feat/ios-mvp` 的 IPA 实测。
- 该通道是「新增通道」重大变更，已同步 AGENTS.md；插件有独立 `dart analyze` 与 Gradle 检查，Dart 侧测试见 `test/core/captcha/captcha_recognizer_test.dart`。

## 共享约定

- 新增/删除通道属于 AGENTS.md「重大变更」，必须同步 AGENTS.md 与本文档。
- 所有失败路径用 `AppLogger` 记录后降级返回。
- 相关测试：`test/core/wechat/wechat_launcher_test.dart`、`test/core/shortcut/app_shortcut_service_test.dart`、`test/core/system_surface/system_settings_launcher_test.dart`、`test/core/notification/app_notification_service_test.dart`（冷启动通知 payload 补发）、`test/features/second_classroom/second_classroom_page_test.dart`（订阅弹层的通知渠道入口与降级文案）、`test/features/home/campus_widget_projection_test.dart`、`test/core/system_surface/campus_widget_bridge_test.dart`、`test/features/settings/desktop_background_page_test.dart`（三行固定入口 / 结果码提示）；下载通道、系统设置通道、Deep Link 与桌面组件原生侧无独立单测，改动后在真机/模拟器验证。

## 相关文档

- WebView 与共享组件：`@docs/agents/code-style.md`
- 网络/认证/安全（Cookie 语义）：`@docs/agents/networking-auth-security.md`

## Widget 后台存储（`.../widget_store`）

- 本地插件 `packages/campus_widget_store`，仅 FlutterPlugin、无 Activity，主/后台引擎自动注册。
- `push({snapshot: map})` 提交同一 `campus_widget` SharedPreferences（snapshot / generated_at），成功返回 true 并显式广播给不导出的刷新 receiver。失败返回平台错误，Dart 降级 false，后台不记成功。
- 仅展示投影，不含凭据 / Cookie / 身份数字；不增加 MainActivity 通道。契约 `docs/desktop-widget-v2.md` §5。
