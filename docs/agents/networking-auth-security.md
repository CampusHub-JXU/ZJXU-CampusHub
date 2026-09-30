# Networking, Auth, and Security

> 本文自仓库根目录 AGENTS.md 拆分（渐进式加载，2026-08-29）。同步约束见 AGENTS.md 的「AGENTS.md 维护约束」。

- Use shared `DioClient.instance.dio`; do not instantiate ad-hoc Dio clients.
- Keep HTTP calls in `*_service.dart`, not in widget build methods.
- Preserve cookie/session handling through existing cookie interceptor setup.
- 统一认证 CAS 业务接入统一走 `lib/core/auth/cas_auth_broker.dart`：serviceUrl 必须取自 `CasService` 注册表（禁止在业务层硬编码或另建常量），会话确保用 `CasSession.ensure`（返回 active/inactive/unknown 三态，unknown=网络异常由调用方决定降级），CAS 登录页/跳转判定用 `CasAuthBroker.isCasLoginExchange`；CAS 域过期异常统一为 `CasAuthExpiredException`，业务层不再自定义。教务域（正方）仍走 `ZhengfangAuth + AcademicAuthGuard`，不并入 CAS 中间层。
- 认证与自动恢复（`lib/core/auth/`）：`captcha_challenge.dart` 的 challenge 单次消费 / TTL / revision 失效与真实提交点不变；`auth_failure.dart` 未知/OCR 错误不得计为明确身份错误；`auth_recovery_state_store.dart` 按域持久 opt-in、退避、三次明确身份错误后的人工暂停、ticket、人工租约（不含明文凭据）。前台暖启动与教务 `AcademicAuthGuard` 可触发 `AutomaticLoginService`：CAS 本地 OCR 固定 4 位、正方 6 位，每次 challenge 只识别一次；只有协调器确认唯一 challenge 提交的 typed receipt（account+epoch）才能当作 `committed`。教务 guard 先无副作用探测、至多一轮自动恢复与有界重试；失效撤销绑定**请求发起时** owner + `sessionRevision` + 持久 epoch，走 `AuthSessionPersistence.revokeIfCurrent` 的同域锁内 CAS，读失败最多条件清本地，不退化为无条件撤销。成功同账号重登也推进 revision。课表只有已验证正方 owner 才读缓存（含首页投影），主 POST 有 guard；学期 GET/调课 POST 不额外触发 OCR，上一学期回退不重复 guard；单 key 快照写入只保证同 isolate 顺序。
- 边界（不得越界声明）：自动登录以前台为主；唯一后台例外见文末「后台 CAS 恢复」；模拟器 CAS opt-in 与受保护服务的端到端验收需逐目标验证。JSON 交换锁和持久 epoch CAS 只能**收敛**主 isolate 与后台 isolate 的 `PersistCookieJar` 内存镜像陈旧竞争，**没有消除**它；不能把「有验证码/离线测试通过」宣称为真实校园网、CookieJar 跨 isolate 或服务端 POST 幂等性验收完成。
- epay100（一卡通电费/付款码）必须经 `lib/core/epay100/epay100_gateway.dart` 共享网关在隐藏 WebView 页面上下文发 RPC，禁止原生 dio 直连（token + client_uuid + 注册环境绑成一组校验）。网关会话绑定统一认证账号 + auth-epoch：登出/切账号/同账号重登即销毁会话并定向清 epay token/client_uuid（不清全局 Cookie）；RPC 入队即固定身份与 epoch，启动与每个 await 边界（origin 等待/发送/响应/重试）复核，旧 epoch 迟到结果一律拒绝。付款码二维码与响应原文不写日志、不缓存、不持久化；`getSetting` 配置缺失或 `pay_select_enabled` 非显式 `false` 时安全失败并指向官方页，不得默选扣款渠道。`C900901` 是门户绑定缺失（`EpayBindingRequiredException`，不重建、不与登录过期混淆）；`C900903` 才清指纹重建。协议见 `docs/dorm-electricity-epay100-api.md`；`features/dorm_electricity/epay_electricity_gateway.dart` 仅薄兼容 export。
- 教务业务接口必须使用 `ZhengfangAuth.instance.academicDio` 并通过 `buildPortalUrl(...)` 生成绝对地址，确保直连与 WebVPN 模式使用各自正确的 CookieJar；不要直接使用固定的 `DioClient.instance.dio` 请求教务接口。
- Store credentials only via `CredentialStore` (`flutter_secure_storage`).
- 统一认证 `isLoggedIn` 必须同时满足会话 active 且账号非空；空白账号、仅有 CAS Cookie 而无可信 session metadata 都不算已登录。`prepareLogin` 未登录时先 `restoreSession(syncWebViewCookies: false)` 恢复可信身份，不得从保存的输入凭据猜 Cookie 身份。仍无可信账号时仅定向清 Dart CAS host Cookie（`CookieJar.delete(newca)`，不过 `withDomainSharedCookie: true`——那会按 parent domain 删掉 `.zjxu.edu.cn` 共享业务 Cookie），不全局删 jar、不服务端 logout、不清用户密码/房间。未知身份若仍返回已登录重定向，不得写 `active true` 或缓存空成功上下文，应安全报可重试失败。login 空上下文仅允许已知身份同账号短路成功。
- 校外教务登录是明确的两阶段流程：先用 `UnifiedAuthService` 为 `ZhengfangAuth.webVpnGatewayServiceUrl` 建立 CAS/WebVPN 网关会话，再由 `ZhengfangAuth` 获取正方教务验证码并提交教务账号；CAS 成功不得直接标记为教务登录成功。
- 一卡通统一认证凭据与正方教务凭据必须分别使用 `saveUnifiedAuthCredentials` 和 `saveCredentials` 存储，不得复用同一输入或互相覆盖。
- `jwzx.zjxu.edu.cn` 当前通过 WebVPN 的 HTTPS 代理路径访问；构造代理 URL 时必须保留源站协议，不要回退到旧 `/http/` 教务前缀。
- 校园卡余额经共享 `Epay100Gateway` 在 epay100 页面上下文发 `app.yktservice.getBalance` RPC（与电费、付款码同一隐藏会话，无 data 参数，响应 `data.balance`），不再渲染 FineReport 页面；并发刷新必须合并调用，避免重复建会话。
- 账单等交互页面仍走 `mobilehall.zjxu.edu.cn` FineReport：校外必须先建立 WebVPN 网关会话，再完成目标服务 CAS，并使用对应 HTTPS WebVPN 代理地址；受保护 WebView 通过 `prepareAuthenticatedUrl` 在进入、登录后及 CAS 回跳重试时重新准备，不能重试时退回原始直连地址。直连和 WebVPN 都不可达属于 unknown，不代表登录过期。余额侧：网关会话明确失效（`EpaySessionUnavailableException`）才清余额；网络失败或门户未绑定（C900901）保留旧余额但不报告刷新成功。
- 受保护 WebView（`UnifiedAuthProtectedWebViewPage`）不得把 CAS 登录 H5 交给用户：`prepareAuthenticatedUrl` 返回登录页、预热结果或导航命中 `/cas/login`（含 WebVPN 代理形态 `webvpn.zjxu.edu.cn/.../cas/login`）时取消导航并切原生 `AuthRequiredView`/登录弹窗。该路径不得启用 WebView 快速填充——快速填充只保留教务（正方），禁止识别、加载或注入统一认证（一卡通）凭据；资源型页面连续 bounce 必须停在原生登录引导（本地会话仍在时不得自动弹窗重试成环），且不得因此清全局 CAS 会话。
- 统一认证验证码的登录上下文与图片获取共享 20 秒 UI 预算，关闭页面或超时取消 Dio 传输，加载时禁止重复刷新；不要恢复独立直连探测。单次 CAS 请求的 12 秒超时必须同时取消底层请求，再决定是否尝试系统代理。
- 系统代理语义：`ignoreSystemProxy=true` 仅让 Dart `HttpClient` 强制 `DIRECT`，不绕过手机 VPN/TUN，也不作用于 WebView；`false` 才允许按请求 URI 匹配 `HTTP_PROXY`/`NO_PROXY`。CAS/教务的代理回退必须先确认真实请求 URI 命中代理规则（`resolveHttpProxyForUri`），无匹配就按原错误抛出，不得无条件重试；开关变化经 `DioClient.applyProxyMode()` 即时重建两个共享 Dio 的 adapter。
- 直连/WebVPN 选路按目标 origin 判定：`ConnectModeResolver.resolve(targetUrl:)` 对目标独立探测（不持久化、可取消、origin 缓存 + inflight 去重 + generation 丢弃旧结果），校园卡 `prepareStatusPage` 使用本次 `selectedMode` 构造代理 URL，不读全局 `ZhengfangAuth.mode`。公告正文走 `warmUpAsResource`：`CasAuthBroker.getResource` 默认 20 秒总预算并在到期时取消 Dio，受保护 WebView 不得把资源 URL 当 CAS service 传给 `CasSession.ensure`。
- 体测成绩是原生数据链路（`lib/features/physical_test/`，不挂 WebView）：CAS service 用注册的 `CasService.physicalTest`（`http://jkjy.zjxu.edu.cn/weixin/login.jsp`）；菜单页 `/weixin/main.jsp` 与历年明细 GET 按资源经 `CasAuthBroker.getResource` 访问（资源 URL 不得传给 `CasSession.ensure`），`/spQuery` POST（`healthscore` / `scoreTotal`）用统一认证 Dio 直接发送到同一资源 URL，WebVPN 模式经 `jkjy.zjxu.edu.cn` host 映射重建代理地址；两路都以 `CasAuthBroker.isCasLoginExchange` 判定登录 bounce。身份（hidden `stuNo` / `schoolid`）只从菜单页读取，校验后才用于查询 body；历年明细只接受同 origin、`/spQuery`、`scoreDetails` 且身份一致的链接，并用可信 year/term 重建 URL。bounce 仅恢复会话后重试一次，再次命中判 `CasAuthExpiredException` 且不得 `markLoggedOut`；会话绑定账号 + auth-epoch，登出/换号清缓存并拒绝迟到结果。
- Never log plaintext credentials, tokens, or cookies.
- 日志中已对学号、密码、手机号、JSESSIONID 做正则脱敏（见 `AppLogger._scrub`）。
- release 包没有常规日志：`AppLogger` 另有**始终开启的内存认证轨迹**（auth 类 info+，经 `_scrub` 脱敏、无堆栈、容量 300、不落盘，进程被杀即丢），「设置 → 关于与诊断 → 复制登录诊断日志」导出。auth 日志消息不得包含密码、验证码答案或 OCR 结果。

## 教务 H5 入口（`AcademicWebEntryPreparer` / `AcademicWebEntryPage`）

- **受信入口白名单**：只接受 `https://jwzx.zjxu.edu.cn/jwglxt/xtgl/index_initMenu.html` 且 `jsdm` ∈ {xs, query}；拒绝非 https、非精确 origin/host、非精确 path、带 userInfo / fragment / ticket、`jsdm` 缺失或越权、其它 query、非 443 端口的 URL（`AcademicWebEntryPreparer.trustedEntryUrl` / `isTrustedEntryUrl`）。入口是固定常量，不接受任意 URL。
- **结果类型**（sealed `AcademicWebEntryResult`）：`Ready(url, headers, selectedMode)`、`NeedsAcademicLogin`、`NeedsUnifiedLogin`、`Unavailable`、`Denied`、`Stale(cancelled | identityChanged)`。全程 fail closed：无法证明一律 `Unavailable` / `Stale`，绝不判就绪。
- **身份 / epoch 守卫**：入口时同时捕获正方与统一认证的账号 + `sessionRevision`，每个 await 后复核；任一域变化即 `Stale(identityChanged)` 并真实取消在途传输。不 `restoreSession` / `markLoggedOut` / `validateSession`，不自动提交凭据、不 OCR、不登录，只用当前内存中的已验证 owner。
- **选路**：用 `ConnectModeResolver.resolve(targetUrl:)` 按目标 origin 判定直连 / WebVPN，不读 / 不写全局 `ZhengfangAuth.mode`；`forceWebVpn: true` 跳过直连偏好（供已证实直连失败的兜底）。WebVPN 网关会话复用 `CasAuthBroker.getResource(CasService.webVpnGateway.serviceUrl)` 的真实逐跳 CAS 回调链，不伪造 ticket，也不调用会切换全局 mode 的 `ensureWebVpnGatewaySessionResult`。网关就绪不等于教务业务会话就绪，必须再用 `probeTrustedEntrySession` 单独验证。
- **预算 / 取消**：20 秒总预算贯穿所有网络跳转，到期或被调用方取消时通过 `CancelToken` 真实取消底层传输，而不是只丢弃 Future（`_EntryBudget`）。
- **Strict vs best-effort Cookie 同步**：入口准备使用 `syncCookiesToWebViewForMode(mode, strict: true)` —— 读 / 清 / 写 / 校验任一步失败、身份在校验期间变化，或已认证会话读不到任何可同步 Cookie，都抛 `AcademicCookieSyncException`，调用方不得据此判定 Ready；旧调用方保持默认 best-effort（吞单个 URI 失败并记日志）。请求头由 `buildWebViewHeadersForMode(mode, resolvedUrl)` 按同一显式 mode 构造，不读全局 mode。直连与 WebVPN 各用独立 CookieJar，绝不跨库复制 JSESSIONID。
- **兜底触发矩阵**（`AcademicWebEntryPage`，一次性）：仅当同时满足「`isForMainFrame == true` + `method` 非空且大写为 `GET` + 失败 URL 精确等于本次入口 URL + 当前 generation + 未被本页取消（`_entryCancelled`）+ 未观察到交互式导航（`_entryNavigationObserved`）+ 非证书 / TLS / bad-url 错误类型」才自动执行一次直连 → `forceWebVpn: true` 的 WebVPN 兜底（`fallbackBudget` 20 秒）。每页生命周期最多自动兜底一次，仅由用户显式重试（`_onManualRetry`）重新武装。绝不重放 POST 或任意失败 URL，不修改全局 mode、不登出 / `markLoggedOut`、不清统一认证 CookieJar、不绕过 TLS。
- **`WebViewPage.onMainFrameLoadFailure` 契约**：可选回调，只在连接层 `onReceivedError` 且 `isForMainFrame == true` 时触发，**不**由 `onReceivedHttpError` 触发；返回 `true` 抑制默认错误页，省略回调行为不变；回调异常视为未接管（保留默认错误页，脱敏日志）。暴露的 `WebViewMainFrameLoadFailure{url, method, isForMainFrame, type}` 只含判定所需事实，原始 `description` 不进对象。Android 把 `net::ERR_CONNECTION_CLOSED` 与连接中断同归 `CANNOT_CONNECT_TO_HOST(-6)`，错误类型无法单独区分真实失败与应用取消——判定必须依赖入口 URL / generation / 取消状态。
- **OPEN / NOT VERIFIED（不得声称已验收）**：以上均无设备或真实校园网端到端验收。「已认证教务页面」正向标记沿用既有 `isLoginSuccess` 启发式（`/xtgl/index_initMenu.html` / `/xtgl/index_cxYhxxIndex.html` 或受信 origin 上已知已认证跳转），仍需设备 / 浏览器验证；不匹配时探测返回 unknown，入口 fail closed 为 `Unavailable`。严格 Cookie 校验用 WebView CookieManager 值相等，真机可能假阴性（失败即关闭，绝不谎报 Ready）。WebVPN 网关会话经 `CasAuthBroker.getResource(gateway serviceUrl)` 功能上合理但未对真实网关验证。

## 前台认证恢复与定时刷新（0.8.2）

- `AcademicAuthGuard.guardWithSession` 将响应与 account/revision/durable epoch 一起返回。恢复单飞键为发起时 owner + revision + epoch；仅本次 typed receipt 的身份可接替旧版本。成绩/考试按返回版本条件落盘；课表使用同一返回版本，不增加第三次 POST。旁路同账号重登仍丢弃旧结果，下一调用方再查。
- 901/401、明确跳向登录入口的 302/303 或严格登录 HTML 才触发恢复。权限 403、未知跳转、5xx/结构异常不得触发撤销，也不得解析为“成功的空数据”覆盖缓存。正方会话探测要求既有已认证 HTML/受信跳转正向标记；WebVPN 网关就绪后仍须验证正方业务会话。
- 教务验证码事务分**人工 / 自动两条通道**（`ZhengfangAuth` 两个 `CaptchaChallengeStore`，提交按 challenge id 定位通道），互不顶替；身份变化/登出同时失效两条。每个事务在 prepare 时**显式绑定连接模式**（独立会话 + 目标 jar），`setMode` 不再失效 challenge，全局模式变化也不算过期；提交成功后全局模式收敛到该事务模式。自动恢复不得为 prepare 修改全局模式。`AuthOperationCoordinator.acquireManualAttempt` 会**立即取消**同域在途自动交换，无 receipt 时按 `aborted` 只清 ticket，不计失败、不冷却。曾经的症状：验证码正常显示、提交却失败，过一阵又好（后台恢复在人工登录期间 arm/切模式顶掉了人工 challenge）。
- `AutomaticLoginService` 按域、账号与身份版本共享在途交换；每个调用方独立取消等待，只有最后一个等待者退出或离开前台才取消共享交换。教务自动登录先按教务 origin 选路，必要时等待 CAS 自动恢复和 WebVPN 网关，之后才准备独立正方 challenge；显式登出与未 opt-in 仍拒绝自动登录。
- 自动交换直接保留可靠的 `LoginFailure.kind`。`runAutomatic` 在本 ticket 的条件完成中记录失败一次：密码/账号明确错误计身份失败；OCR/网络/未知只按 1/2/5 分钟退避。调用方或生命周期主动取消只条件清本 ticket，不记冷却；硬 deadline 超时仍按瞬时失败退避。取消/超时不能用无条件状态写清掉新 ticket。
- 人工登录组件持有协调器的前台引用计数租约；打开即阻止新自动交换/提交，持久人工窗口异步续租，不阻塞验证码页面；最后一个组件关闭才释放。存储失败保留本 isolate 互斥，持久窗口靠 TTL 失效。跨 isolate CookieJar 竞争仍未消除。
- CAS `validateSession` 只探测和跟随真实回调，不提交新身份 epoch；HTTP 500 与未知状态返回 null、保留身份。正方冷恢复也复核读存储前的 revision，避免晚到恢复复活已登出身份。
- `CampusRefreshCoordinator` 仅在主引擎前台启动：每分钟检查业务 TTL，登录完成/网络恢复/resumed 立即补查，暖启动缓存恢复完成前不拉取。成绩/考试/课表 15 分钟，校园卡 5 分钟，电费沿用 30 分钟；每项失败隔离、成功才由服务持久化与通知 UI。后台停 timer 并取消自动登录，WorkManager 不发起自动登录。本次离线回归不代表真实校园协议或设备端到端验收完成。

## 后台 CAS 恢复（教务处通知，有限例外）

**后台有限例外（仅 CAS、仅教务处通知任务）**：`NoticeBackground` 遇 `authRequired` 时经 `lib/core/auth/background_cas_recovery.dart` 申领 `background_session_gate.dart`（app support 目录 JSON + `AuthFileLock`）——前台心跳（30s 写、90s 内视为新鲜）新鲜则让位不登录，申领 TTL 2 分钟且每 2 秒复查让位并取消；资格仍由 `automaticEligibility` 裁决，仅在确认可自动恢复时才因探测到过期持久登出身份，无法恢复的用户只收到一条本地「需要重新登录」提醒（12 小时限频）；前台回来时按门里的变更记录 `reloadPersistedCookies()` / 对账身份。教务（正方）后台仍不登录。跨 isolate `PersistCookieJar` 竞争被收窄、未被消除，不得宣称已安全；2026-09-30 已在本机模拟器（`.dev`，校园网可达）验证一次：清除 CAS Cookie 模拟过期 → 强制运行 WorkManager 通知任务 → 后台 isolate 经本地 OCR 自动重登、CAS Cookie 落盘、门记录 `committed`、回前台正常复用；仅此一次，未覆盖真机、多次与竞争场景，「无法恢复 → 本地提醒」路径亦未设备实测。

- 代码：`lib/core/auth/background_session_gate.dart`（交接门：`enterForeground` / `leaveForeground` / `tryClaim` / `shouldYield` / `release` / `claimExpiredPrompt`）、`background_cas_recovery.dart`（`BackgroundCasRecovery.recover`，结果 `recovered/foregroundActive/notEligible/undetermined/failed`）、`features/notice/notice_background.dart`（`_recoverAndRetry`）、`NoticeSyncService.notifyAuthExpired`；`lib/main.dart` 冷启动 / resumed / paused 接线。
- 测试：`test/core/auth/background_session_gate_test.dart`、`background_cas_recovery_test.dart`、`test/core/notice/notice_sync_service_test.dart`。
