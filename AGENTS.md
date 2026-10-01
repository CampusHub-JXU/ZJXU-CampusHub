# AGENTS.md

Guidance for agentic coding assistants working in this repository.

> **渐进式加载（Progressive Loading）**：本文件只保留「常驻快照 + 行为契约」。领域细节已拆分到 `docs/agents/`，按下表场景按需加载对应文档，不要默认全文通读。拆分文档与本文件同属一个维护单元，同步约束见文末「AGENTS.md 维护约束」。

## 拆分文档索引（按需加载）

| 任务场景 | 按需加载 |
|---|---|
| 找文件 / 加依赖 / 改仓库结构 | `@docs/agents/project-structure.md` |
| 跑构建 / 运行 / 测试 / 打包 / 模拟器 / 预览渲染 | `@docs/agents/build-and-run.md` |
| 写或改 Dart 代码（风格 / 命名 / Widget / 路由） | `@docs/agents/code-style.md` |
| 调用/新增原生平台通道（微信 / 快捷方式 / 下载 / 系统设置 / 验证码 OCR） | `@docs/agents/platform-channels.md` |
| 触碰网络、登录、Cookie、凭据、教务接口 | `@docs/agents/networking-auth-security.md` |
| 逆向教务系统 / 抓包 / 新增教务接口 | `@docs/agents/reverse-engineering.md` |
| 加日志 / 处理错误 / 回避常见坑 | `@docs/agents/logging-errors.md` |
| 写测试 / 跑测试 / 改 CI / 排障规则 | `@docs/agents/testing.md` |
| 升级 Flutter / Dart SDK、调整工具链版本基线、依赖大版本跟进 | `@docs/agents/sdk-upgrade.md` |
| 历史提交审计摘要与完整日志 | `@docs/audit-log.md` |

## Project Snapshot

- App: **嘉兴大学 (JXU-CampusHub)**, a Flutter campus hub for 嘉兴大学.
- Version: `0.8.3+38`
- Stack: Flutter + Dart 3 (SDK ^3.13.0) + Material 3 + `go_router` + `dio`.
- Current local toolchain baseline: Flutter `3.47.2`, Dart `3.13.2`, Java `17`; this development machine uses `D:\flutter` as the Flutter SDK and `D:\Android\Sdk` as the Android SDK. `android/local.properties` is machine-local and must point to the paths actually installed on the current machine.
- Android emulator startup: from the repository root run `pwsh -File .\tools\emulator_zh.ps1`; it auto-detects the SDK and the first local AVD (`jxu_test` on the current machine), prefers an online physical device, wakes an online emulator, restores the native Windows `- □ X` caption buttons, applies China Standard Time, and re-calibrates the guest clock against the host (Quick Boot restores a stale clock and `auto_time` is off, which makes `*.zjxu.edu.cn` certs read as 「尚未生效」and breaks all CAS/教务 TLS). Pass `-EmulatorName "<AVD name>"` to select an AVD explicitly, then run `flutter run`. If Quick Boot restores a visible but unresponsive emulator, use `-ColdBoot` once; it keeps app data.
- Network limitation (updated): 用户本次已在本机模拟器实测可连校园网并取到 CAS 与正方（教务）验证码，此前「本机完全不适合校园验证」的绝对说法已过期。但「验证码可获取」不等于全部校园服务可用：CAS/教务业务、校园卡、电费与后台同步等受保护流程仍须**逐目标确认连通性**，不得从验证码可得推断整体校园网可用；设备/后台端到端验收仍建议在校园网或 VPN 机器复核。
- Architecture: feature-first modules under `lib/features/`.
- State: Flutter local state only (`StatefulWidget` + `setState`). No Provider/Bloc/Riverpod.
- Routing: centralized in `lib/app/routes.dart`, navigation via `context.pushNamed(...)`. Pushed top-level routes MUST be declared through the `_appRoute` helper (explicit `MaterialPage`) — go_router 18 mis-detects the app type under `MaterialApp.router` and wraps plain `builder:` routes in `NoTransitionPage`, which bypasses the global page transition (instant cut). Shell branch roots keep plain `builder:`.
- Theme: Material 3 seed theme in `lib/app/theme.dart`, light/dark follows system. Visual language (design-guidelines §1): Apple shell + Swiss-style content — no decoration or looping motion in the content layer, three number tiers (readout 76 / overview 48 / row value 24, tabular figures). Global `fontFamily: 'Inter'` is bundled as a Latin + digits subset (`assets/fonts/inter/`, Inter 4.1, SIL OFL 1.1, weights 400–700, ~336KB); CJK falls back to the system font — never bundle a CJK font or license-restricted system fonts such as `DIN Alternate`. Content-layer text roles live in `lib/core/theme/app_typography.dart` (`AppTypography` ThemeExtension registered in both themes, read via `context.appText`: `label` 13 w600 / `listTitle` 16 / `rowTitle` 15 w600 / `secondary` 13 / `meta` 12 / `tag` 11 w600 / `readout` 76 / `overview` 48 / `rowValue` 24 / `unit` 22; falls back to the current ColorScheme when the extension is absent) — use it instead of `TextStyle(fontSize: …)`. Toasts, confirm dialogs and bottom sheets go through `lib/shared/widgets/app_feedback.dart` (`AppFeedback.toast` / `toastOn` / `confirm` / `sheet`, acrylic routes underneath) instead of raw `showSnackBar` / `showDialog` / `showModalBottomSheet`. `test/structure/design_ratchet_test.dart` (baseline regenerated with `dart run tools/architecture/check_design_ratchet.dart --write`) ratchets hard-coded font sizes / hex colors / raw feedback calls / raw `Card(` per file — counts may only go down.
- Shell: `AppShellPage` uses a `StatefulShellRoute` whose `navigatorContainerBuilder` is `AppShellBranchContainer` (IndexedStack-equivalent keep-alive; on branch switch the new branch fades/slides in **over** the still-visible old one — never fade the whole shell, it flashes the scaffold colour).
- Feature Hub: service entry metadata is defined in `lib/core/config/feature_entry_catalog.dart`.
- Auth layering: CAS (unified auth) business access goes through `lib/core/auth/cas_auth_broker.dart` (`CasService` registry + `CasSession.ensure` for registered services + `CasAuthBroker.getResource` for resource URLs — 逐跳跟随重定向、跟随站点真实 CAS 回调建立业务 Cookie，资源 URL 不是 service，不能传给 `ensure`) + `CasAuthBroker.isCasLoginExchange`; academic (Zhengfang) stays on `ZhengfangAuth + AcademicAuthGuard`. WebView 前的 Cookie 预热用 `UnifiedAuthService.syncCookiesToWebViewForUrl(targetUrl)`（受保护 WebView 支持 `warmUpAsResource`）。`UnifiedAuthService.isLoggedIn` 必须同时满足会话 active 且账号非空；身份不完整不得视为已登录，也不得把未知 CAS Cookie 写成登录成功。
- epay100 shared gateway: `lib/core/epay100/epay100_gateway.dart`（`Epay100Gateway`，隐藏 WebView 页面上下文发 RPC；电费查询与一卡通付款码共用）。会话绑定统一认证账号 + auth-epoch：登出/切账号/同账号重登即销毁会话并定向清 epay token/client_uuid（不清全局 Cookie），旧 epoch 迟到结果一律拒绝；禁止原生 dio 直连。`features/dorm_electricity/epay_electricity_gateway.dart` 仅薄兼容 export，新调用方直接 import core。协议见 `docs/dorm-electricity-epay100-api.md`。
- Cache: reusable read-through caching lives in `lib/core/cache/` (`CachePolicy` + `CachedResource` + `JsonCacheStore`). Cache only explicitly classified idempotent resources; auth exchanges and mutations must never be cached. Dorm-electricity catalog RPCs use the catalog policy, while balance remains on its existing short-lived cache.
- Private-cache identity & TTL: 成绩/考试 TTL 15 分钟、校园卡余额 TTL 5 分钟。私有缓存落盘用**固定 storage key + owner 元数据**（另有 `updatedAt` 时间戳），读取与展示时按当前账号归属校验；内存 inflight 由 `sessionRevision` 守卫，登出/换号后旧 revision 的迟到结果丢弃。暖启动（`AppBootstrapController`）先恢复正方/统一认证身份，再恢复按账号隔离的私有缓存；`background_task_dispatcher` 逐项隔离注册/前台检查失败，通知磁盘 `reload` 先于网络检查。
- Auth automation (前台为主): `lib/core/auth/` 的 challenge、失败分类、恢复状态与协调器已接入前台暖启动和教务业务过期恢复；CAS 验证码固定 4 位、正方固定 6 位，本地 OCR 每次 challenge 只试一次，明确身份错误累计 3 次才暂停自动恢复，OCR/瞬时网络错误只退避。教务验证码人工/自动**分通道**、事务显式绑定模式（`setMode` 不再失效 challenge，成功后全局模式收敛到事务模式），人工登录开始即取消在途自动交换（不计失败）。`AcademicAuthGuard` 仅在真实 typed ticket commit 的 account+epoch receipt 可证时重试；旧请求登出只按发起时身份 revision+持久 epoch 条件撤销，同账号重登也推进 revision。**后台有限例外（仅 CAS、仅教务处通知任务）**：`NoticeBackground` 遇 `authRequired` 时经 `lib/core/auth/background_cas_recovery.dart` 申领 `background_session_gate.dart`（app support 目录 JSON + `AuthFileLock`）——前台心跳（30s 写、90s 内视为新鲜）新鲜则让位不登录，申领 TTL 2 分钟且每 2 秒复查让位并取消；资格仍由 `automaticEligibility` 裁决，仅在确认可自动恢复时才因探测到过期持久登出身份，无法恢复的用户只收到一条本地「需要重新登录」提醒（12 小时限频）；前台回来时按门里的变更记录 `reloadPersistedCookies()` / 对账身份。教务（正方）后台仍不登录。跨 isolate `PersistCookieJar` 竞争被收窄、未被消除，不得宣称已安全；2026-09-30 已在本机模拟器（`.dev`，校园网可达）验证一次：清除 CAS Cookie 模拟过期 → 强制运行 WorkManager 通知任务 → 后台 isolate 经本地 OCR 自动重登、CAS Cookie 落盘、门记录 `committed`、回前台正常复用；仅此一次，未覆盖真机、多次与竞争场景，「无法恢复 → 本地提醒」路径亦未设备实测。 除该例外外，**后台 WorkManager 不发起自动登录**；跨 isolate `PersistCookieJar` 竞争只被收敛、未被消除，不得宣称已安全。细节见 `@docs/agents/networking-auth-security.md`。
- Foreground refresh: `lib/app/campus_refresh_coordinator.dart` 在主引擎暖启动就绪、登录提交、恢复前台、网络恢复与每分钟检查时刷新到期资源；成绩/考试与课表 15 分钟、校园卡 5 分钟、电费沿用 30 分钟缓存策略。各资源失败隔离，成功由 service 条件落盘；后台暂停轮询并取消自动登录，不注册后台登录。教务恢复按 owner+revision+epoch 单飞，`guardWithSession` 返回原会话或真实 receipt 证明的身份版本，成绩/考试落盘与课表重试不得重读“同 owner 最新版本”推断归属。busy/cooldown/瞬时失败不撤销身份，未知响应不覆盖最后成功数据；CAS 探测不推进 epoch，教务探测只认正向成功标记。
- Schedule privacy/recovery: `ScheduleService` 只对主课表 POST 使用 `AcademicAuthGuard`，学期 GET 与调课 POST 不追加 OCR；自动回退上学期不会取得第二轮 guard/OCR。课表缓存（含首页投影）必须有当前已验证的正方 owner 才可展示，不从 `_lastStudentId` 或旧 prefs 复活；同账号重登、登出和换号的迟到结果不得覆盖新会话。单 storage key 整 map 的写入仅保证同 isolate 串行，不宣称跨 isolate 原子性；只读课表 POST 的有界再查询尚未做服务端幂等性设备验证。
- Course calendar sync: `lib/core/calendar/` 持有 MethodChannel facade（`MethodChannel('edu.zjxu.jxucampushub/calendar_sync')`）、纯 DTO 与按账号/授权批次预持久化的私有 ledger（单 JSON storage key、同 isolate 串行）；原生实现 `android/.../platform/calendar/`。默认关闭、**仅前台**（不在 WorkManager 后台引擎注册、不后台自动登录），只投影当前已确认学期且开学日与 `snapshot.termContext` 同属该学期的事件；事件按每次课独立（非 RRULE）以便调课重算，默认课前 10 分钟提醒。provider 只见 `CUSTOM_APP_PACKAGE=packageName` 与 `CUSTOM_APP_URI=jxucampushub://calendar-event/<随机 opaqueId>`，**不写**学号/课名/业务键；事务顺序为 `persist pending(random opaqueId+businessKey+generation+calendarId) → native batch → persist committed eventIds`，重启按 `CUSTOM_APP_URI` 查询恢复未完成批次，pending 在失败/拒绝时保留。登出或换账号**暂停同步并保留原账号已写入事件**，旧账本保留至用户明确关闭同步时才遍历清理并报告删不掉的项目；同账号重登不暂停但旧批次结果不得写新批次账本。控制层 `CalendarSyncControl` / `CalendarSyncControlStore`（`lib/core/calendar/calendar_sync_control.dart`）默认 `off` 零写入，仅用户显式 `enable` 后绑定已验证正方 owner + 目标日历（单 JSON key；读盘损坏失败关闭为 off）；`pauseIfOwnerMismatch` 只暂停并保留全部旧账本（同账号重登恢复；任何身份/操作代际变化都推进 generation，跨 await 旧结果不落账本）；`reconcilePending` 用 `queryOwnedEvents` 把核验到的 eventId 只补记回**原批次**（不晋升 active）；`disableAndCleanup` 先阻断新写入再遍历全部 owner/批次，只对确认删除项 `removeEntries`，残留按 notDeleted / 权限拒绝 / 日历不可用 / pending 未复核如实报告，绝不 `clearAll` 假装清干净。`lib/app/calendar_event_projector.dart` 是纯投影 `projectCurrentTermCalendarEvents`：只读已验证当前学期课表快照 + 已确认学期/开学日/now，经 `buildEffectiveWeekCourses` 展开 20 周为每次课事件（Asia/Shanghai 固定墙钟，businessKey 只留私有账本，不触 provider/网络/凭据，不生成 opaqueId），任何不可证明情况抛 `CalendarProjectionException` fail closed、调用方据此不做差量删除。清理只删 `calendar_id + owner + URI` 三元组命中的自有事件，返回 `deleted/notDeleted`，用户把事件移到别的日历时按未删返回、不谎称清干净，绝不删除日历行或其他事件。`lib/app/calendar_sync_coordinator.dart` 已由 `lib/main.dart` 在**主引擎前台**启动（`runApp` 后 `start()`；监听正方身份 / `CampusDataChangeBus.revision` / 学期开学日 / 控制态 / 生命周期，不注册 WorkManager、不后台自动登录），只读 `CurrentTermResolver.knownCurrentTerm`（无网络解析、不日期 fallback）与当前已验证 owner 的 `ScheduleService.preferredSnapshot`；每个 await 后复核 token+前台+身份+`canWriteFor`，先 `reconcilePending`（仍有 pending 不差量），新增走 `beginPendingBatch → upsertEventBatch → commitBatch`；**只差量删除当前学期**本 App 陈旧事件，换学期/历史学期课程保留至用户明确关闭时由 `disableAndCleanup` 全 owner 清理。`features/settings/` 的「课表日历」开关仅在 Android 展示（开关 / 目标日历选择 / 残留展示与重试，只调 core 控制门面）。设备 provider 端到端安全 gate 仍未完成，不得宣称已上线；设备 fixture `integration_test/calendar_sync_provider_test.dart` 只是合成 provider 契约自检（仅 `.dev`、合成课程 + 随机 opaqueId），不是真实账号/真实课表端到端验收。平台通道契约见 `docs/agents/platform-channels.md`；阶段进度见 `.slim/deepwork/calendar-course-sync-2026-09-23.md`。
- 新增认证与 OCR 测试、以及本地 OCR 插件的独立检查入口，见 `@docs/agents/testing.md`。
- 设备集成测试纪律（破坏性）：`flutter test integration_test/<file>_test.dart` 默认结束时**卸载被测应用**（test finalizer 的 `uninstall` flag 默认 true），该包私有数据随之清空；`--no-uninstall` 只阻止该 finalizer，**不覆盖**安装失败回退（旧包存在时先卸载再重装），且可能把**测试入口 APK**留在设备上（实测 `.dev` 启动黑屏：Dart VM `getIsolate` 的 `rootLib` 为 `flutter_test_listener/listener.dart`、无 `lib/main.dart`）；`flutter drive` 默认也停止并卸载。只在**专用可丢弃 AVD** 上运行，绝不在需要保数据的设备上跑；`.dev` 与 release 并存不代表 `.dev` 私有数据安全（同签名重装只得到全新安装，不能恢复旧私有状态）。`build/app/outputs/flutter-apk/app-debug.apk` 可能已被集成测试覆盖为测试入口，手动验收前须显式重建正常包（`flutter build apk --debug --target lib/main.dart`）并在专用可丢弃 AVD 验证启动；保数据设备不要用 `flutter run` 修复（安装回退可能卸载），用 `adb -s <device> install -r -t`（签名一致时失败即停、无回退）。细节见 `@docs/agents/testing.md`。
- CAS captcha loading has a 20-second preparation budget, transport cancellation, and no redundant direct-only probe. Campus-card balance is fetched through the shared `Epay100Gateway` RPC `app.yktservice.getBalance` (same hidden epay100 session as dorm electricity / payment code); the interactive statement page still uses `CampusCardService.prepareStatusPage` through protected WebView's `prepareAuthenticatedUrl`: gateway first, target CAS second, then direct/WebVPN URL selection. Network-unknown failures and an unbound portal (C900901) preserve cached balance and offer retry; only explicit auth expiry (`EpaySessionUnavailableException`) clears it.
- Notice sync: 教务处通知同步闭环在 `lib/core/notice/`（三态抓取协议，抓取经 `CasAuthBroker.getResource` 逐跳建立 CMS Cookie + 独立锁文件的状态存储 `NoticeSyncStore` + 待播报队列状态机 `NoticeSyncService`，唯一入口 `sync(trigger)`）；`features/notice/` 只剩 UI 与 `notice_background.dart`。通知中心与首页经 `NoticeSyncStore.instance.unreadSummary`（ValueListenable）消费未读，跨 isolate 一致性靠 store 的 `reload()`（冷启动 / resumed / 进入通知中心）。设计文档 `docs/notice-sync-prd.md`。公告正文必须经 `warmUpAsResource` 走 `getResource`（20 秒总预算 + 到期取消 Dio），资源 URL 不是 CAS service。 jwc.zjxu.edu.cn 无移动版（`/m/`、`/wap/` 404，页面无 viewport），`isJwcNoticeDetailUrl` 命中的详情默认进原生阅读页 `/notice-detail`（`features/notice/notice_detail_page.dart`）：`core/notice/notice_detail_service.dart` 经 `getResource` 抓取（20 秒预算，不落盘缓存），`notice_detail.dart` 纯解析标题/发表时间/段落（缩进、加粗、红字强调、链接）/图片/表格/附件；结构不认识 fail closed 为「查看原网页」（旧受保护 WebView extras），含合并单元格的表格不硬画、给原网页入口；附件 `DownloadAttachUrl` 需 jwc JSESSIONID，经 `SystemDownloader.enqueue(cookieHeader:)` 注入统一认证 CookieJar 的 Cookie。仅离线 fixture 与 12 篇真实页面本地解析验证，未做设备端到端验收。 通知中心搜索：本地收件箱匹配（「最近通知」）之外，`core/notice/notice_search_service.dart` 调教务处站内全文检索 `sousuo.jsp`（GET，`newskeycode2`=Base64(UTF-8 关键词)、`range=0` 精确、`order=1` 时间倒序、`currentnum` 翻页，每页 10 条，覆盖标题+正文全部年份；同样经 `getResource`，20 秒预算，不缓存、不记录关键词），`features/notification_center/campus_notice_site_search.dart` 500ms 防抖 + generation/CancelToken 丢弃旧结果，未登录给统一认证登录入口；模板标识 `table.listFrame`+`#orderSelect` 缺失 fail closed。仅离线 fixture + 模拟器校园网实测。
- Protected WebView never hands the CAS H5 login page to users: prepare/warm-up results and navigations hitting `/cas/login` (including WebVPN-proxied `webvpn.zjxu.edu.cn/.../cas/login`) are cancelled into the native `AuthRequiredView`/login modal; resource pages stop after one automatic bounce retry (no auto-prompt loop while a local session exists) and must not clear the global CAS session on bounce. WebView quick fill is Zhengfang-only — unified-auth/一卡通 recognition, credential loading and the「一卡通快速填充」UI are removed.
- Academic H5 entry (教务 H5 入口): the `external-webview` route extra `{'title': String?, 'academicEntry': true}` dispatches to `AcademicWebEntryPage` (`lib/shared/widgets/zhengfang_protected_webview_page.dart`), which does a headless preparation via `AcademicWebEntryPreparer.instance.prepare(...)` (`lib/core/auth/academic_web_entry_preparer.dart`) and returns a sealed `AcademicWebEntryResult`: `Ready(url, headers, selectedMode)` / `NeedsAcademicLogin` / `NeedsUnifiedLogin` / `Unavailable` / `Denied` / `Stale`. The trusted entry is hard-restricted to `https://jwzx.zjxu.edu.cn/jwglxt/xtgl/index_initMenu.html` with `jsdm` ∈ {xs, query}; per-origin direct/WebVPN choice goes through `ConnectModeResolver.resolve(targetUrl:)`; the WebVPN gateway reuses the real `CasAuthBroker` CAS-callback chain (NOT `ensureWebVpnGatewaySessionResult`, which mutates global mode); a 20s total budget cancels transport on expiry/cancel; cookie sync uses the strict per-mode path and headers are built per explicit mode; both auth domains' account + `sessionRevision` are re-verified after every await. `WebViewPage.onMainFrameLoadFailure` (optional; fired ONLY from the main-frame connection-layer `onReceivedError`, never `onReceivedHttpError`; returning true suppresses the default error UI; omitted = unchanged) exposes `WebViewMainFrameLoadFailure{url, method, isForMainFrame, type}`. The automatic direct→WebVPN fallback is fail closed: main-frame + explicit `GET` + exact entry-URL match + current generation + not app-cancelled + no interactive navigation observed + not a cert/TLS/bad-url error type, at most ONCE per page lifetime (re-armed only by explicit user retry); it never replays POST or arbitrary failed URLs. Entry points: the Feature Hub card 教务系统 (catalog id `academic-web`, CampusAction `academic-web.open` → `RouteActionTarget('external-webview', extra: {...academicEntry: true})`); the old `/academic-service` route and `academic_service_page.dart` are removed. Invariants: never mutate global `ZhengfangAuth.mode`, never `markLoggedOut` / log out, never clear the unified CAS CookieJar, never bypass TLS. 我的页 logout is the logout icon at the end of the title row (`Key('my_logout')`, shown only when logged in; confirm dialog); on confirm it records an explicit user logout for BOTH domains then revokes each domain session, deliberately NOT calling `logoutWebVpn()` (it would `deleteAll()` the whole unified CAS CookieJar); `markLoggedOut()` does not clear CAS cookies. After a successful login on either row the page STAYS on 我的 (no auto-navigation into the portal). OPEN / NOT VERIFIED: no device or real-campus end-to-end acceptance; the "authenticated academic page" positive marker: besides the inherited `isLoginSuccess` absolute-path signatures, the probe also accepts page-level `sessionUserKey` + a student menu link (`/kbcx/xskbcx_cxXskbcxIndex.html` or `/xsxxxggl/xsgrxxwh_cxXsgrxx.html`) — verified once on the emulator over direct campus network (2026-09-30; the real 200 menu page has neither absolute path, which made the entry fail as 「无法确认教务会话状态」); WebVPN mode not yet device-verified (on mismatch the probe returns unknown and the entry fails closed to `Unavailable`); the strict cookie check uses WebView CookieManager value equality and may false-negative on real Android (it fails closed, never claims Ready); the WebVPN gateway session via `CasAuthBroker.getResource(gateway serviceUrl)` is plausible but unproven against a real gateway; Android `onReceivedError` reports `net::ERR_CONNECTION_CLOSED` in the same `CANNOT_CONNECT_TO_HOST(-6)` bucket as connection-aborted, so error type alone can never distinguish a real failure from an app cancellation — the fallback relies on entry-URL / generation / cancel state instead.
- Physical test (`/physical-test`, `lib/features/physical_test/`) is native, not WebView: `PhysicalTestService` parses the current (`healthscore`) and historical (`scoreTotal` / `scoreDetails`) score HTML; `CasService.physicalTest` registers `http://jkjy.zjxu.edu.cn/weixin/login.jsp` and WebVPN routes via the `jkjy.zjxu.edu.cn` host mapping. The menu page and historical detail GETs go through `CasAuthBroker.getResource` (resource URLs, never `CasSession.ensure`); the `/spQuery` POSTs use the unified-auth Dio against the same resource URLs rebuilt per selected mode, both detecting bounces with `CasAuthBroker.isCasLoginExchange`. Identity (hidden `stuNo` / `schoolid`) comes only from the menu page; historical detail links must pass the same-origin/identity whitelist and are rebuilt from trusted params. Auth bounce gets exactly one recover-and-retry (second bounce → `CasAuthExpiredException`, no global-session clearing); account/auth-epoch changes clear the cache and drop late results. 验证仅浏览器抓包 + 脱敏 fixtures + 离线测试，未做设备端到端验收。
- Proxy/routing: `ignoreSystemProxy=true` 只让 Dart `HttpClient` 强制 `DIRECT`，不是手机 VPN/TUN 或 Android Wi-Fi 代理的绕过，也不作用于 WebView；系统代理回退仅在真实请求 URI 命中 `HTTP_PROXY`/`NO_PROXY` 规则（`resolveHttpProxyForUri`）时发生，否则按原错误抛出；唯一实现是 `lib/core/network/proxy_fallback.dart`（`sendWithSystemProxyFallback` / `createSystemProxyFallbackDio`），统一认证、教务与隔离验证码会话都调用它，不要再复制一份。开关变化即时重建共享 Dio adapter。直连/WebVPN 选路按目标 origin 经 `ConnectModeResolver.resolve(targetUrl:)` 判定（origin 缓存 + inflight 去重 + generation），校园卡用本次 `selectedMode` 构造 URL，不读全局 `ZhengfangAuth.mode`。
- Shared surfaces: `AppCard` / `AppTileSurface` provide standard content surfaces; list pages (我的 / 设置 / 关于) use grouped cards from `lib/shared/widgets/plain_list.dart` (`PlainSectionHeader` + `PlainListGroup` + `PlainListRow` (optional `titleBadge`), plus `PlainSwitchRow` / `PlainSliderRow` used by 个性化, gutter `kPlainListGutter`=24; `PlainListGroup` reuses the `AppTileSurface` recipe (`appSurfaceColor` + glass tint + squircle `AppRadius.tile`) so lists and Feature Hub tiles share one material; no in-group dividers; tab page 我的 uses the 0.8.2-style simplified layout (headlineMedium title + identity line, a 「账号 · 点按进入对应服务」 header in the 功能 section-header style, 统一认证 / 教务系统 as two equal-height square `AppTileSurface` tiles side by side (medium `AppIconBadge` on top, title + status; logged-in shows a primary dot, logged-out tints 「去登录」 primary), then one wide 设置 tile (badge + title/subtitle + faint chevron), and a version footer just above the dock linking to 关于) and sits on the same `AppWallpaperBackdrop` as 主页 (`lib/core/theme/widgets/app_wallpaper_backdrop.dart`: wallpaper + shader fade scrim, falling back to `HomeAmbientBackground`), pushed pages (设置 / 关于) stay text-only; value on the right, subtitle only for exceptions); the home page stays frameless; `ShipCard` has been removed. Data pages follow the cache-first async contract (`docs/page-redesign-async-plan.md`, design-guidelines §4.5): first frame renders the service cache, network refresh is non-blocking, refresh state lives in the shared `RefreshStatusLine` (`lib/shared/widgets/refresh_status_line.dart`, 「HH:mm 更新 · 正在刷新」) with `SkeletonBox` (`skeleton_box.dart`, static on purpose so `pumpAndSettle` terminates) for no-cache first loads; no full-width refresh buttons. Single-value detail pages (校园卡余额 / 寝室电费) share the frameless skeleton in `lib/shared/widgets/detail_readout.dart` (design-guidelines §4.7): `DetailReadout` (44-high label row + 76sp tabular number with the unit AFTER it — 「128.50 元」, never 「¥」 in front — directly on the page background, no card), `RefreshStatusLine` below it (optional `prefix`, e.g. 「67% · 满电 100 度」), then `DetailActionGrid` (three equal tiles; the page's main action is `primary` solid, the rest are `AppTileSurface`), AppBar keeps only a ⋮ menu. `DetailLevelBar` (6dp solid bar, one 600ms ease-out transition, no looping animation) is only for bounded values — 电费 uses it, 校园卡 does not. The old dot-matrix battery header (`dorm_electricity/widgets/electricity_battery_header.dart`) is removed; do not reintroduce 点阵 / 矩阵 / 流光 level animations. `GlassContainer` and glass routes are reserved for floating surfaces (dock/nav bar, overlays), not ordinary brand actions. Surface material is acrylic-only: `GlassStyleController` exposes a single user toggle 「亚克力材质」 (`enabled`, default on → `SurfaceMaterialStyle.acrylic`, off → solid); `AppTileSurface` renders real acrylic (ClipRSuperellipse > BackdropFilter blur (NOT `bounded` — bounded blur + saturation draws a violet/cyan band near the tile bottom on Impeller OpenGLES) + saturation > translucent fill + hairline + grain) so Feature Hub tiles, 我的, `PlainListGroup` all blur the wallpaper (the home today/asset/notice sections stay frameless), while `AppCard` stays blur-free tint; the glass/acrylic selector and blur/opacity sliders were removed and their retired prefs keys are purged on `restore()` (setters for style/blur/tint remain `@visibleForTesting` only).
- WeChat links: `WechatLauncher.openUrl` reports URL-intent launch, not page load completion; never treat opening the WeChat home screen as success. All callers offer link copying; recharge launch failures auto-copy with clipboard failure feedback.
- WebView downloads: `WebViewPage`'s `onDownloadStartRequest` routes attachments through `SystemDownloader` (`lib/shared/widgets/system_downloader.dart`) to Android `DownloadManager` via MethodChannel `edu.zjxu.jxucampushub/download`. The system download process does not share the WebView cookie jar, so the target URL's cookies + current page as `Referer` are injected as request headers; on API < 29 the destination falls back to the app-external dir to avoid `WRITE_EXTERNAL_STORAGE`. POST/blob-based downloads cannot be reproduced and are not supported.
- Platform channels: 7 个原生通道（`.../wechat`、`.../shortcut`、`.../deeplink`、`.../widget`、`.../download`、`.../system_settings`、`.../calendar_sync`）仍由 `MainActivity.kt` 的 `configureFlutterEngine` 注册（实现拆到 `platform/` 子包）。另有第 8 个 `.../captcha_ocr`：它是本地 Flutter 插件 `packages/campus_captcha_ocr`（pubspec path 依赖），只依赖 `FlutterPlugin`、不依赖 Activity，由 `GeneratedPluginRegistrant` 在**主引擎与 WorkManager 后台引擎**自动注册，**不在** `MainActivity` 里。不要再声称「所有通道都在 MainActivity 注册」。已有 7 通道：`.../wechat`（`WechatLauncher`，返回值仅表示 intent 已发出，不代表页面加载）、`.../shortcut`（`AppShortcutService`：冷启动动作挂起到导航就绪、MIUI 权限拒绝映射为 rejected、固定/动态快捷方式均引用 CampusAction ID）、`.../deeplink`（`CampusDeepLinkService`：`jxucampushub://action/<action-id>`，未注册 action 一律拒绝）、`.../widget`（`CampusWidgetBridge` → 原生 `CampusWidgetProvider`/RemoteViews，只推送无凭据投影；刷新由 `CampusWidgetSync`（800ms debounce）统一调度，课表/成绩/考试/校园卡/电费写入点经 `CampusDataChangeBus` ping，另监听通知未读/学期/个性化）、`.../download`（`SystemDownloader` → 系统 `DownloadManager`）、`.../system_settings`（`SystemSettingsLauncher` → 通知/应用详情/精确闹钟/电池优化/自启动设置页，逐级降级 appDetails → 系统设置首页；仅打开设置页，不代表权限已授予，不修改权限）、`.../calendar_sync`（`CalendarSyncChannelHandler` + `CalendarProviderStore`：7 方法写系统日历，仅前台主 Activity 注册、不在后台引擎；`READ_CALENDAR`+`WRITE_CALENDAR` 运行时申请，`onRequestPermissionsResult` 先回填本通道再 `super`；只写本 App 独占本地日历与 `CUSTOM_APP_PACKAGE/CUSTOM_APP_URI` 归属事件，UPDATE/DELETE 执行时 selection 同时限定 `_id/calendar_id/CUSTOM_APP_PACKAGE/CUSTOM_APP_URI`，`CUSTOM_APP_URI` 仅随机 opaqueId，不落学号/课名）。Dart 侧必须把 `MissingPluginException`/`PlatformException` 降级处理，契约见 `docs/agents/platform-channels.md`。
- Local CAPTCHA OCR: `packages/campus_captcha_ocr` 暴露通道 `.../captcha_ocr`（方法 `recognize`，参数 `bytes` + 4/6 位 `expectedLength`），唯一引擎为 bundled ddddocr `common_old.onnx`（13,606,051 B，MIT，见 `packages/campus_captcha_ocr/THIRD_PARTY_NOTICES.md`）+ ONNX Runtime Android `1.30.0`（CPU、离线、不触网、无 Activity 依赖）；模型与字符集（8209 + blank）随插件 `android/src/main/assets/captcha_ocr/` 分发，主引擎与 WorkManager 后台引擎均经 `GeneratedPluginRegistrant` 自动注册。相较旧 MLKit 包，profile 分包 arm64 约 +31.46MiB、armeabi-v7a 约 +29.11MiB。原生侧内存位图解码，不落盘、不记录图片或识别答案；Dart 门面 `lib/core/captcha/captcha_recognizer.dart` 只接受 4/6 位 ASCII 候选，候选歧义 / 超时 / 平台缺失一律返回 `null`（调用方按需重试或人工兜底，不得猜测）。该能力不代表验证码识别准确率。**release 构建必须保留 ORT 的 R8 keep 规则**：Flutter Gradle 插件在 release 默认开启 R8（`FlutterPlugin.kt` 的 `isMinifyEnabled = true`），而 ONNX Runtime 的 JNI 用字面类名 `FindClass("ai/onnxruntime/TensorInfo")` 查找类，R8 会裁掉没有 Java 引用的 `TensorInfo`（以及 `MapInfo`/`SequenceInfo`/`OnnxJavaType`/`OrtException`）→ `GetMethodID(null)` → ART `abort()`，而 `OrtSession`/`OnnxTensor` 因带 native 方法被默认规则保名，所以只看「类还在不在」会误判；ORT 的 AAR 自带 `proguard.txt` **只保留 telemetry 类，不足以覆盖 JNI 按名查找的类**。v0.8.0 因此真实炸过：教务掉登录后重新登录 / 冷启动约 1.5 秒内闪退，18 次 tombstone，已发布 dex 实测缺 `ai/onnxruntime/TensorInfo;`。规则落在 `packages/campus_captcha_ocr/android/consumer-rules.pro`（`-keep class ai.onnxruntime.** { *; }`，与官方文档一致）并由插件 `consumerProguardFiles` 分发，另有 release workflow 的 dex 门禁与 `test/structure/ocr_r8_keep_rules_test.dart` 双重把关，不得删除；事故记录见 `docs/releases/v0.8.1.md`。
- Android toolchain: Gradle `9.3.1` / AGP `9.1.0` / Kotlin `2.4.0`（Flutter 3.47.2 模板组合；`android/settings.gradle.kts` 固定，`packages/campus_captcha_ocr/android/build.gradle` lockstep，升级同步），minSdk `24`。仍走 AGP 9 的 KGP 兼容路线（`android.builtInKotlin=false` / `android.newDsl=false`），App 与本地 OCR 插件不再显式 apply `kotlin-android`（由 Flutter Gradle 插件代为 apply）；`android/gradle.properties` 与 `android/build.gradle.kts` 里为未迁移的第三方插件留有三处临时兼容（见 `@docs/agents/sdk-upgrade.md` §7），升级这些插件后应移除；理由与验证命令见 `@docs/agents/build-and-run.md`。
- Local Flutter wrappers share `tools/flutter_env.ps1` for SDK discovery. Android debug/profile packages use the `.dev` suffix and shared `src/dev/res` icon resources; release identity and signing remain unchanged.
- Layering: dependency direction is `app → features → core/shared` — `core/` and `shared/` must NOT import `app/` or `features/`, and sibling features must not import each other. `test/structure/import_layering_test.dart` enforces this; known P2 cross-feature debt (home aggregation hub etc.) is ratcheted in its `_allowedFeatureEdges` allowlist — remove entries as the edges disappear, never add new ones. Theme/preference/text-scale controllers and `PersonalizationController` live in `lib/core/theme/` (not `app/`); per-feature background-task logic lives in each feature's `<feature>_background.dart`, composed by `lib/app/background_task_dispatcher.dart`.
- Motion: page transitions live in `AppThemeBuilder`'s `pageTransitionsTheme` (Android: 220ms, forward `Curves.easeOutCubic` + explicit `reverseCurve: Curves.easeInCubic` — 不写 reverseCurve 时 pop 会把正向曲线倒放，观感退化成「先慢后快」；new page slides in 12% + fades, old page exits with -4% parallax / fade to 0.55 / scale 0.98, snapshotted via `SnapshotWidget` while animating; iOS/macOS keep Cupertino) — do NOT add per-route `pageBuilder` transitions. State views (`AppEmptyView` / `AppErrorView` / `AuthRequiredView`) share an entrance animation via `AppStateViewTransition` (240ms fade + slight rise, aligned with `login_shell`'s modal timing); don't wrap their call sites in extra animation widgets.
- Flutter agent plugins: prefer `flutter-add-widget-test`, `flutter-add-widget-preview`, `flutter-fix-layout-issues`, and `flutter-build-responsive-layout` from `flutter/agent-plugins`. Use the Dart/Flutter MCP server (`dart mcp-server`) when available for live diagnostics. Do not apply the repository setup skills blindly: routing is already centralized with `go_router`, networking uses `dio`, and the feature-first architecture/state/auth rules above are authoritative. `flutter-use-http-package`, broad architecture rewrites, and localization setup require an explicit task.

## 关键依赖速记

核心依赖：`go_router` / `dio` + `cookie_jar` / `flutter_secure_storage` / `pointycastle` / `flutter_inappwebview` / `html` / `shared_preferences` / `workmanager` 等。本地验证码 OCR 插件 `campus_captcha_ocr`（`packages/`，path 依赖，仅 Android、bundled ddddocr `common_old.onnx` + ONNX Runtime Android `1.30.0`，许可见 `packages/campus_captcha_ocr/THIRD_PARTY_NOTICES.md`）。完整依赖表见 `@docs/agents/project-structure.md`。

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
  - Claude (Claude Code) orchestrators: dispatch every subagent on **Sonnet 5.5 (`claude-sonnet-5-5`) with high reasoning effort**. Do NOT use the Agent tool alias `model: "sonnet"` — it resolves to Sonnet 5 (verified 2026-09-30 in subagent transcripts). Use an agent definition pinned to the exact ID (e.g. user-level `sonnet55-worker` with `model: claude-sonnet-5-5`, `effort: high`); if none is loaded in the session, do the work in the main agent rather than falling back to Sonnet 5.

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
