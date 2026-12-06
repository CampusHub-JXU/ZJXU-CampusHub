# Core Auth & Network：CAS-first 与校园原生直连（Draft）

日期：2026-12-06。依据维护者提供的脱敏实测报告；本 PR 未独立复现线上登录。

## 已知事实与未决项

- 成都、宁波电信校外 IPv4/IPv6 直连教务成功；不能外推为所有网络或全天可用。蜂窝、分时段、真正境外出口未验证。
- 教务原生正方表单仍存在，新增 CAS 官方入口。真实账号验证已完成 CAS → casClient → 教务 SSO 回调 → 已登录首页；已有 CAS TGC 可以换取新的 service ticket。
- CAS 使用一卡通号，教务使用学号。回调中的学号仅为候选，必须通过已登录业务身份正向验证；禁止把一卡通号直接当学号。
- 浏览器 HSTS 的 307 Internal Redirect 不证明 HTTP 请求已经出网。客户端必须在发送已知回调前升级 HTTPS，禁止携带令牌明文请求，禁止关闭 TLS 校验。

## P0：认证分类与恢复稳定性

- 本 PR 第一阶段：CAS URL 按可信 host/path 和 WebVPN 包装路径判定；不匹配 query、fragment 或未知域。HTML 采用同一表单结构组合，删除纯文字和孤立标记判定。
- 待完成：审计所有调用方与独立关键字判定；对同源相对跳转正确解析；分离网关、CAS、教务失效证据，业务 bounce 不得直接清空全局 CAS 或网关 Cookie。
- 待完成：直连可达性统一至 ConnectModeResolver；登录入口类型独立于网络可达性；探测按目标 origin 和网络代次 single-flight，短缓存与强制重探也须合并。
- 与现有 #122 协调，复用已有退避、抖动、熔断、账号/epoch 隔离，不引入第二套重试。只读查询有限重放，写操作不自动重放。

## P1：教务 CAS 适配器（本 PR 尚未实现）

1. 优先复用 UnifiedAuthService 已验证的 CAS 会话。通过官方 service 入口兑换一次性 ticket，不拼接或伪造票据。
2. 使用受限逐跳状态机处理 CAS client 桥接、教务回调与首页；仅允许已知可信 HTTPS origin/path，限制跳数，未知重定向失败关闭；已知教务 HTTP 回调在发送前升级 HTTPS。
3. 保持 unifiedAuthCookieJar 和 zhengfangCookieJar 独立，按目标域分发 Cookie；不复制整库，不跨域发送 TGC。临时教务会话经验证后在账号 revision/epoch 未变化的前提下原子提交。
4. 教务首页与可信个人信息接口正向验证身份；回调 userName 只作候选；账号不一致或未知身份时拒绝提交，不覆盖缓存。
5. 教务静默恢复优先 CAS 换票；同账号并发调用共享 flight，限制重试；CAS 本身过期才进入统一认证，原生正方仅作为明确兼容入口，教务默认不再自动切换 WebVPN。
6. 本次 Core 重构内完成 Starting Wizard 一卡通优先及旧路径收敛，完成真机验收后统一发布；不拆成多个用户侧迁移版本。
7. 所有日志、遥测、测试 fixture 不记录密码、票据、Cookie、学号或回调 query 值。

## 验收门槛

- [ ] 全仓 Flutter tests / analyze；现有 CAS broker、通知、第二课堂、正方和受保护 WebView 回归。
- [ ] 结构化双入口、文案-only、query 中 CAS、未知 host、相对跳转、真实 CAS 与 WebVPN 正例。
- [ ] 双 Jar 隔离、身份映射、换号/退出/epoch 变化、并发换票及失效分类。
- [ ] 回调 HTTPS 升级、未知重定向拒绝、ticket 不重放、日志脱敏。
- [ ] 真机国内宽带、移动网络、校园网、IPv4/IPv6、网络切换、晚间测试；确认原生正方和 WebVPN 兼容链路。
- [ ] 不以未证实的境外封锁假设删除兼容逻辑。

当前提交仍未实现新登录流程或原生传输，不宣称真机验收完成。

## 2026-12-06 范围更新：原生网络与 WebVPN 退出教务默认路径

以下为当前有效的新增要求；若与上文旧兼容策略冲突，以本节及 Issue #124 为准。

## 背景与目标
维护者反馈 v1.2.2 在校外教务无法登录，即使 mihomo/Clash 客户端已将 CampusHub 排除仍失败。2026-12-06 实测国内电信校外 IPv4/IPv6 直连及官方 CAS→教务 SSO 成功。WebVPN 体系缺乏维护；本次直接进行 Core Auth & Network 重构，不再把 WebVPN 作为教务默认路径，也不将核心迁移拆成多次对用户发布。实际境外限制、移动网络及具体故障归因尚未证实。

## 实施与验收清单（2026-12 重构更新）
- [x] CAS-first：一卡通统一登录、教务独立会话、`AcademicCasSsoAdapter` 官方 ticket 交换、HTTPS 回调、学号正向验证、双 CookieJar 隔离、revision/epoch 守卫、静默恢复、Starting Wizard 单入口与主题/日历 opt-in（代码与离线单测完成）。
- [x] 教务默认直接走公网，不主动探测或回退 WebVPN；删除死代码与教务 UI WebVPN 状态机，剩余 WebVPN 兼容隔离至 `WebVpnCompat`；原生正方保留为兼容入口，不自动循环切换；迁移保留既有账号、凭据、Cookie 与缓存（代码与离线测试完成）。
- [x] Android Native Direct Transport：Kotlin + OkHttp 原生直连（`CampusNetworkSelector` + `CampusDirectHttpClient` + `CampusDirectTransportChannelHandler` + `AndroidDirectHttpAdapter`），物理非 VPN 网络选择、`Network.getAllByName`（含 Fake-IP 检测）与 `network.socketFactory`、显式 `Proxy.NO_PROXY`、完整 TLS/SNI/证书校验、校内外传输分离，不调用 `bindProcessToNetwork`（Kotlin JVM / `MockWebServer` / Dart 通道单测完成）。
- [x] 尊重系统 VPN 策略：`always-on` / `lockdown` / `vpn_policy_blocked` 明确映射并提示原因，不尝试突破系统限制；非 Android 平台保持安全降级（单测完成）。
- [x] 网络切换与风暴防护：`generation` 单调更新、连接池驱逐与请求取消、`AuthFailureKind` 12 类细分、`AuthRateLimiter` 人工旁路与退避熔断、`AuthOperationCoordinator` single-flight 与抢占（单测完成）。
- [x] WebView 边界一致性：`ProxyController` 仅覆盖应用层代理；补充非阻塞 VPN/不支持覆盖提醒及网络世代变更横幅；已验证边界写明于 `docs/network-architecture.md`。
- [x] 脱敏直连诊断：关于页「校园直连诊断」支持按物理直连与默认路由对比、脱敏报告与 4 组排查矩阵（单测 + Kotlin 诊断单测完成）。
- [ ] 真机验收：校园网、校外宽带、蜂窝、IPv4/IPv6、切网、mihomo/Clash 4 组对照分流、VPN 拒绝绕行、外部 AI/更新不受影响及 WebView 真实行为（受限于无真机物理代理环境，待维护者真机实测）。
- [x] 本次重构已收口至 `refactor/core-auth-network`，未修改 `pubspec.yaml` 版本、未合入 `master`、未推送远端及未激活 `update-policy.json`。

关联 Draft PR #123、认证风暴 Issue #121 / PR #122、Starting Wizard #111；详细网络与强更审计见 `docs/network-architecture.md`。

## 业务管线与个人页如何使用认证证据

| 需要回答的问题 | 证据与有效范围 |
|---|---|
| 本机能否发起一卡通凭据登录？ | `CredentialStore.loadUnifiedAuthCredentials()` 取得的是已保存的一卡通凭据。个人页可显示“已保存凭据”，无需展示或传递密码。 |
| CAS 会话现在是否有效？ | `UnifiedAuthService.isLoggedIn` 表示本机持有会话记录。需要在线确认时使用 `validateSession`，保留 `null`（未能确认）与 `false`（无有效会话）的区别。 |
| 原生教务 HTTP 会话属于谁？ | 用教务已登录业务响应验证学号。`currentAcademicIdentity` 与 `captureAcademicSession` 提供本机已验证身份的 revision 和持久化 epoch，供异步请求检查换号、登出。 |
| 内嵌网页是否已登录？ | 以当前 WebView 的可信教务主文档及其业务证据为准。Cookie 准备完毕仅表示可以导航，页面回到登录表单或明确提示过期时，应在网页入口处理。 |
| 某业务 API 是否可用？ | 由调用方验证目标端点的响应结构、业务结果和身份。用 `AcademicGuardedResponse.session` 关联身份，用 `withCurrentAcademicSession` 接受本地结果。单个端点超时、异常内容或权限不足只影响该端点的结论。 |

个人页分别展示已有的证据，缺少在线结果时显示“未验证”。避免为了绘制页面同时发起各业务系统的探测。业务模块取得一次会话后，仍需在每个端点按业务协议判断成功。
