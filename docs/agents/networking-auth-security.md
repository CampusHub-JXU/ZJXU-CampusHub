# Networking, Auth, and Security

> 本文自仓库根目录 AGENTS.md 拆分（渐进式加载，2026-08-29）。同步约束见 AGENTS.md 的「AGENTS.md 维护约束」。

- Use shared `DioClient.instance.dio`; do not instantiate ad-hoc Dio clients.
- Keep HTTP calls in `*_service.dart`, not in widget build methods.
- Preserve cookie/session handling through existing cookie interceptor setup.
- 统一认证 CAS 业务接入统一走 `lib/core/auth/cas_auth_broker.dart`：serviceUrl 必须取自 `CasService` 注册表（禁止在业务层硬编码或另建常量），会话确保用 `CasSession.ensure`（返回 active/inactive/unknown 三态，unknown=网络异常由调用方决定降级），CAS 登录页/跳转判定用 `CasAuthBroker.isCasLoginExchange`；CAS 域过期异常统一为 `CasAuthExpiredException`，业务层不再自定义。教务域（正方）仍走 `ZhengfangAuth + AcademicAuthGuard`，不并入 CAS 中间层。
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
