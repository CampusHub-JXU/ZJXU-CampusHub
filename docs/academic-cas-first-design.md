# 教务直连 CAS 优先认证：分阶段实施设计（Draft）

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
5. 教务静默恢复优先 CAS 换票；同账号并发调用共享 flight，限制重试；CAS 本身过期才进入统一认证，保留原生正方及 WebVPN 兼容路径。
6. 通过本地 feature flag 灰度，默认保持既有登录 UX 直到真机验收；然后 Starting Wizard 一卡通优先，评估逐步退休教务独立密码、OCR 与旧分流逻辑。
7. 所有日志、遥测、测试 fixture 不记录密码、票据、Cookie、学号或回调 query 值。

## 验收门槛

- [ ] 全仓 Flutter tests / analyze；现有 CAS broker、通知、第二课堂、正方和受保护 WebView 回归。
- [ ] 结构化双入口、文案-only、query 中 CAS、未知 host、相对跳转、真实 CAS 与 WebVPN 正例。
- [ ] 双 Jar 隔离、身份映射、换号/退出/epoch 变化、并发换票及失效分类。
- [ ] 回调 HTTPS 升级、未知重定向拒绝、ticket 不重放、日志脱敏。
- [ ] 真机国内宽带、移动网络、校园网、IPv4/IPv6、网络切换、晚间测试；确认原生正方和 WebVPN 兼容链路。
- [ ] 不以未证实的境外封锁假设删除兼容逻辑。

当前 Draft 不启用新登录流程，不删除旧凭据或兼容链路，不宣称真机验收完成。
