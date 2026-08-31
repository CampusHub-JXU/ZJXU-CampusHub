# Networking, Auth, and Security

> 本文自仓库根目录 AGENTS.md 拆分（渐进式加载，2026-08-29）。同步约束见 AGENTS.md 的「AGENTS.md 维护约束」。

- Use shared `DioClient.instance.dio`; do not instantiate ad-hoc Dio clients.
- Keep HTTP calls in `*_service.dart`, not in widget build methods.
- Preserve cookie/session handling through existing cookie interceptor setup.
- 统一认证 CAS 业务接入统一走 `lib/core/auth/cas_auth_broker.dart`：serviceUrl 必须取自 `CasService` 注册表（禁止在业务层硬编码或另建常量），会话确保用 `CasSession.ensure`（返回 active/inactive/unknown 三态，unknown=网络异常由调用方决定降级），CAS 登录页/跳转判定用 `CasAuthBroker.isCasLoginExchange`；CAS 域过期异常统一为 `CasAuthExpiredException`，业务层不再自定义。教务域（正方）仍走 `ZhengfangAuth + AcademicAuthGuard`，不并入 CAS 中间层。
- 教务业务接口必须使用 `ZhengfangAuth.instance.academicDio` 并通过 `buildPortalUrl(...)` 生成绝对地址，确保直连与 WebVPN 模式使用各自正确的 CookieJar；不要直接使用固定的 `DioClient.instance.dio` 请求教务接口。
- Store credentials only via `CredentialStore` (`flutter_secure_storage`).
- 校外教务登录是明确的两阶段流程：先用 `UnifiedAuthService` 为 `ZhengfangAuth.webVpnGatewayServiceUrl` 建立 CAS/WebVPN 网关会话，再由 `ZhengfangAuth` 获取正方教务验证码并提交教务账号；CAS 成功不得直接标记为教务登录成功。
- 一卡通统一认证凭据与正方教务凭据必须分别使用 `saveUnifiedAuthCredentials` 和 `saveCredentials` 存储，不得复用同一输入或互相覆盖。
- `jwzx.zjxu.edu.cn` 当前通过 WebVPN 的 HTTPS 代理路径访问；构造代理 URL 时必须保留源站协议，不要回退到旧 `/http/` 教务前缀。
- 校园卡 FineReport 页面 `mobilehall.zjxu.edu.cn` 在校外必须先建立 WebVPN 网关会话，再完成目标服务 CAS，并使用对应 HTTPS WebVPN 代理地址；余额刷新请求需合并并发调用，避免重复签发 CAS ticket。
- Never log plaintext credentials, tokens, or cookies.
- 日志中已对学号、密码、手机号、JSESSIONID 做正则脱敏（见 `AppLogger._scrub`）。
