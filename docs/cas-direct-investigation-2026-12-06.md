# CampusHub 认证架构调查报告：新版教务双入口与 CAS 直连

- 日期：2026-12-06
- 范围：嘉兴大学教务（jwzx）、统一身份认证（newca CAS）、WebVPN 的真实协议探测；CampusHub 认证代码只读审查；一次真实账号的完整登录链路验证。
- 结论性质：网络与协议结论来自本机与两台异地主机的实测；代码结论来自 `lib/core/auth` 与登录 WebView 的实际实现。
- 脱敏：本报告不含账号、密码、学号、Ticket（ST）、TGC、`verify` 令牌原值，只保留结构与字段名。

---

## 一、结论摘要

1. `jwzx.zjxu.edu.cn` 当前在国内校外宽带可直接访问，IPv4 / IPv6 双栈均返回 200。成都电信、宁波电信两个独立出口结果一致。WebVPN 不再是校外访问的唯一路径，但仍应保留为兼容路径。
2. 新版登录页已变成“原生正方表单 + 统一身份认证按钮”双入口。CAS 按钮的真实服务地址是  
   `https://newca.zjxu.edu.cn/cas/login?service=https://newca.zjxu.edu.cn/casClient/login/jw?xtgl/index_initMenu.html=`
3. 已用真实账号完整走通 CAS → jwzx 直连登录。链路为：CAS 登录 POST → 302 携带 ST → `casClient/login/jw` 消费票据 → 302 → `jwzx .../jwglxt/zfssologin?verify=...&userName=...`（先 HTTP，307 升级 HTTPS）→ 302 → `index_initMenu.html` 200，jwzx 会话建立。
4. CAS 会话可复用：已有 TGC 时再次请求 `/cas/login?service=...` 直接 302 签发新 ST，不再显示登录表单。现有 `UnifiedAuthService` 的登录与 `validateSession` 口径与该行为一致。
4.1 账号口径不同：CAS 登录必须用**校园一卡通号**（实测学号会报“用户名或密码错误”），正方教务原生登录用**学号**；CAS→jwzx 回填教务身份时必须取 `zfssologin` 的 `userName`（学号），不能复用 CAS 账号。
5. 现有 `CasAuthBroker` **不能原样复用**为“教务直连 CAS 登录”：它只使用统一认证 CookieJar，而 jwzx 会话 Cookie 必须进入教务 CookieJar；此外 casClient 的两跳桥接与 broker 的“resource 即最终目标”模型不一致。
6. `jwzx` 的 SSO 落地链接是 **HTTP**（随后 307 升级 HTTPS），令牌与学号在 HTTP 请求行中短暂明文传输。App 的 Android `network_security_config` 清空白名单不含 `jwzx.zjxu.edu.cn`，实现该链路时必须处理这一跳（改为直接 HTTPS 或验证 Dart HttpClient 行为）。
7. 认证误判的真实根因已在 v1.2.3（7a5d77e8）修复：旧逻辑把“HTML 中出现「统一身份认证」”直接判为 CAS 登录页，而新版正方登录页新增了该按钮文案。该误判会连锁触发 WebVPN 网关 Cookie 清理、一卡通重登、退避冷却与界面来回切换。
8. 误判面尚未完全消除：仍存在“文字兜底”“URL 任意位置含 `/cas/login`”“任意 host 的 `/cas/login`”三类判定，违反“不得凭 CAS 字样或链接判定”的要求，建议继续修。
9. 请求风暴防护（single-flight、指数退避、抖动、重试上限、冷却）已具备，本次复核未发现缺失；缺口在“登录页探测”本身没有跨实例 single-flight。

---

## 二、网络可达性实测

本机出口：成都电信家庭宽带，公网 IPv4 / IPv6 双栈。

DNS：

| 域名 | A | AAAA |
|---|---|---|
| jwzx.zjxu.edu.cn | 122.225.6.202 | 2001:da8:e00d:200::30 |
| newca.zjxu.edu.cn | 122.225.6.203 | — |
| webvpn.zjxu.edu.cn | 122.225.72.83 | — |

直连探测（关闭系统代理）：

| 目标 | IPv4 | IPv6 | 说明 |
|---|---|---|---|
| `/jwglxt/xtgl/login_slogin.html` | 200 | 200 | 原生登录页，约 17 KB |
| `/jwglxt/xtgl/index_initMenu.html` 无会话 | 302 | 302 | Location 为同源 `/jwglxt/xtgl/login_slogin.html` |
| `/jwglxt/xtgl/login_getPublicKey.html` | 200 | — | 返回 modulus / exponent JSON |
| `/jwglxt/kaptcha` | 200 | — | JPEG 验证码 |
| HTTP 80 端口 | 200 | — | 不强制跳 HTTPS |
| 站点根 `/` | 404 | — | 正常 JSP 应用行为 |

其他国内出口（SSH 实测）：

- 成都 NAS（电信）：IPv4 200，IPv6 200
- 宁波 NAS（浙江电信）：IPv4 200，IPv6 200

境外/代理：

- 本机 7890 代理实际落地仍是“成都电信”，不构成境外出口证据。
- 境外抓取服务 `r.jina.ai` 能取到 jwzx 登录页与 newca CAS 页，说明页面级未做地域封锁；登录 POST、业务接口是否限制无法由页面抓取证明。
- 17890 未提供可用境外出口。
- 结论：**“境外/代理出口受限”目前未证实**，需真正境外节点复测。

未覆盖：移动蜂窝网络、不同时段（早晚高峰）策略。本次无 SIM、无 Android 设备/模拟器。

响应特征：`Server: none`、`X-Powered-By: Servlet/3.0 JSP/2.2 (ZFSOFT-SERVER)`，未见 WAF/CDN 挑战页，属于直连源站。

---

## 三、新版正方登录页

真实抓取（HTTPS，`?language=zh_CN`）：

- 标题：教学管理信息服务平台
- 表单：`<form action="/jwglxt/xtgl/login_slogin.html" method="post">`
- 字段：`csrftoken`、`language`、`yhm`、`mm`（页面里有一个同名隐藏框，防自动填充）、`yzm`
- 脚本：`/jwglxt/js/globalweb/login/login.js`；提交前把表单 action 追加 `?time=<毫秒>`
- 密码：前端 RSA（`modulus` / `exponent` 来自 `login_getPublicKey.html`）
- 新增按钮：
  ```html
  <a href="https://newca.zjxu.edu.cn/cas/login?service=https://newca.zjxu.edu.cn/casClient/login/jw?xtgl/index_initMenu.html=">统一身份认证登录</a>
  ```

`login_getPublicKey.html` 当前仍正常返回 `{"modulus":"...","exponent":"..."}`，说明原生正方登录协议没有变化，现有 `zhengfang_auth_challenge.dart` 的字段（`csrftoken` / `yhm` / `mm` / `yzm`，POST 到 `login_slogin.html?time=`）与线上一致。

---

## 四、CAS 协议实测

登录页 `https://newca.zjxu.edu.cn/cas/login?service=...`：

- 经典 Apereo 结构：`<form id="fm1" action="/cas/login?service=...">`
- 字段：`username`、`password`（隐藏，提交前 AES 加密）、`veriyCode`（4 位验证码）、`lt`、`execution`、`_eventId=submit`
- 浏览器运行时确认：`aes1 = key_value_123456`，`akey = 0987654321123456`
- 用 App 的 `AuthCrypto.encryptPassword('test')` 与页面 `Encrypt('test')` 对比，结果完全一致：`3115B94F7773D00772888680AB89A702`。**现有 CAS 密码加密实现仍然有效。**

票据客户端：

- `/casClient/login/jw?...` 不带 ticket → 302 到 CAS 登录页。
- 带伪造 ticket → 500 JSON：“未能够识别出目标 'ST-...'票根”，确认是 CAS Client 票据校验。

验证码：

- CAS 页的 `veriyCode` 为 4 位；正方教务的 `yzm` 为另一位数的图形验证码（页面存在 `kaptcha` 图片）。
- 两个验证码都是独立图片，必须与各自的会话绑定。

会话复用：

- 已登录状态下再次请求 `/cas/login?service=...` → 直接 302，Location 指向 casClient 并携带新的 ST，不再返回登录表单。这与 `UnifiedAuthService.validateSession` 的判定一致。

---

## 五、完整登录链路（真实账号，已脱敏）

以下为浏览器实测的逐跳结果（时间来自浏览器网络记录，单位 ms）：

| 步 | 方法 | 主机 / 路径 | 状态 | 说明 |
|---|---|---|---|---|
| 1 | POST | `newca.zjxu.edu.cn/cas/login?service=...` | 302 | 表单字段：username / password(AES) / veriyCode / lt / execution |
| 2 | GET | `newca.zjxu.edu.cn/casClient/login/jw?xtgl/index_initMenu.html=&ticket=<ST>` | 302 | casClient 消费票据，Location 去掉 ticket |
| 3 | GET | `newca.zjxu.edu.cn/casClient/login/jw?xtgl%2Findex_initMenu.html=` | 302 | 生成 jwzx SSO 跳转 |
| 4 | GET | `http://jwzx.zjxu.edu.cn/jwglxt/zfssologin?verify=<32hex>&userName=<学号>&strSysDatetime=...&jsName=student&openType=_self&url=xtgl%2Findex_initMenu.html` | 307 | HSTS 升级到 HTTPS；令牌与学号在 HTTP 请求行中短暂明文 |
| 5 | GET | `https://jwzx.zjxu.edu.cn/jwglxt/zfssologin?...` | 302 | Location: `xtgl/index_initMenu.html` |
| 6 | GET | `https://jwzx.zjxu.edu.cn/jwglxt/xtgl/index_initMenu.html` | 200 | 已登录首页 |

耗时（浏览器记录）：POST 约 257 ms，casClient 两跳 63 / 77 ms，HTTP→HTTPS 2 ms，HTTPS 落地 650 ms，首页 416 ms。

登录后的页面证据：

- `sessionUserKey` 存在
- 学生菜单链接存在（`/kbcx/xskbcx_cxxskbcxindex.html`、`/xsxxxggl/xsgrxxwh_cxxsgrxx.html`）
- 页面不是 `login_slogin.html`
- 首页后续业务请求（`index_cxYhxxIndex.html`、`index_cxNews.html` 等）均 200

登录后的 Cookie（只列名称与作用域，不含值）：

| 名称 | 域 | Path | HttpOnly | Secure | SameSite |
|---|---|---|---|---|---|
| JSESSIONID | jwzx.zjxu.edu.cn | /jwglxt | true | false | Lax |
| JSESSIONID | newca.zjxu.edu.cn | /cas | true | false | Lax |
| JSESSIONID | newca.zjxu.edu.cn | / | true | false | Lax |
| TGC | newca.zjxu.edu.cn | /cas | **false** | **false** | Lax |
| CASPRIVACY | newca.zjxu.edu.cn | /cas/ | true | false | Lax |

关键发现（账号口径不同）：

- CAS 登录用户名是**校园一卡通号**（页面 placeholder 即“校园一卡通号”），本次实测用一卡通号登录成功、用学号失败（提示“用户名或密码错误”）。
- 正方教务的原生登录使用**学号**；登录后所有业务请求的 `su=` 参数是学号。
- 因此两套凭据不能互相替代：现有 `UnifiedAuthService` 存的是 CAS 账号（一卡通号），`ZhengfangAuth` 存的是学号。若走 CAS→jwzx 直连，回填 `ZhengfangAuth` 时必须从 `zfssologin` 的 `userName` 参数（学号）取值，**不能**直接复用 CAS 账号，否则 `verifiedStudentId` 会写错人。

观察：

- CAS 的 TGC（票据授予 Cookie）**不是 HttpOnly、不是 Secure**，属于校方侧配置问题；任何 XSS 都能读取长期 SSO 凭据。
- jwzx 与 newca 的 JSESSIONID 也都没有 Secure 标记。
- 本链路没有 `.zjxu.edu.cn` 跨域 Cookie；jwzx 会话由 `zfssologin` 在 jwzx 域内建立。

---

## 六、CasAuthBroker 复用评估

可以复用的部分：

- `UnifiedAuthService` 的 CAS 凭证登录（AES、lt/execution、4 位验证码）与线上页面完全一致。
- CAS 已登录后的 SSO Cookie → ticket 兑换链路，`CasAuthBroker.getResource` 的逐跳跟随思路可复用。

不能直接复用的原因：

1. **双 CookieJar**：`DioClient` 把教务 Cookie 放 `zhengfangCookieJar`，统一认证/WebVPN 放 `unifiedAuthCookieJar`。`CasAuthBroker.getResource` 只用 unified jar，jwzx 的 `JSESSIONID` 会落错库，`ZhengfangAuth.validateSession` 读不到。
2. **重定向模型不匹配**：`getResource` 假设 resource 就是最终目标，兑换完 ticket 后重取原资源；而 `casClient/jw` 在无 ticket 时会回到 CAS 登录，容易在 16 跳上限内来回。
3. **不提交凭据**：broker 依赖已有 CAS 会话；“从零用账号密码登录 jwzx”必须走 `UnifiedAuthService`，再由适配层消费 ticket。
4. **cleartext 跳**：第 4 跳是 `http://jwzx.../zfssologin`；Android `network_security_config.xml` 的 cleartext 白名单不含 `jwzx.zjxu.edu.cn`（当前只含 `jdhq.wap`、`ecard`、`job`、`jdxljk`、`lxxt`、`sjjx`、`jkjy`）。Dart `HttpClient` 通常不检查 Android 的 NetworkSecurityPolicy，但不能依赖这一行为；WebView 一定会拦。

可行适配（未实施）：

- 用 `UnifiedAuthService` 以 `service = https://newca.zjxu.edu.cn/casClient/login/jw?xtgl/index_initMenu.html=` 登录，跟随到 jwzx，拿到 jwzx 域 Cookie。
- 把 jwzx 域 Cookie 条件复制/合并到 `zhengfangCookieJar`（并按账号 revision 校验），或让直连教务请求临时使用含 TGC 的会话。
- 对第 4 跳直接改写为 HTTPS，避免明文令牌；同时避免依赖 Android cleartext 白名单。
- 建立后用 `index_initMenu` 做正向校验（`sessionUserKey` / 学生菜单），再写入 `ZhengfangAuth` 会话。

---

## 七、认证误判：真实根因

### 7.1 已修复的根因（7a5d77e8 之前）

旧实现：

```dart
return 含 fm1 || 含 execution || 含 lt || 含 /cas/captcha.html || 含「统一身份认证」;
```

新版正方登录页不含前四项，但含“统一身份认证登录”按钮文案，因此整页被判为 CAS 登录页；而 `classifyLoginHtml` 又是统一认证优先。

连锁后果（均可在代码中定位）：

- `zhengfang_auth_challenge.dart:_detectExpiredAuthRedirect` 对教务登录页返回 `unifiedAuth` → `_buildChallengeContext` 抛 `CaptchaException('统一认证会话已过期')`，用户看不到原生登录表单。
- WebVPN 模式下，`login_widget.dart` 的 `on CaptchaException` 分支（约 599–613 行）命中“已过期/认证” → `markWebVpnLoggedOut()` 清网关会话 → 自动切到统一认证阶段；重登后再次进入教务阶段又命中同一误判，第二次进入失败/冷却。
- `zhengfang_auth_webvpn.dart:_looksLikeWebVpnAuthResponse` 对 WebVPN 代理后的教务登录页也会判 CAS bounce → `clearWebVpnGatewayCookies()` + 记失败 + 抛 `CasAuthExpiredException`，进一步放大网关会话丢失。
- `classifyAcademicEntryResponse` 会把 200 的正方登录页误判为 `unifiedLoginRequired`，影响登录后会话校验的分支。
- `unified_auth.dart:isLoginSuccess` 用同一函数判断“是否不是登录页”，CAS 成功中间页若含该文案可能被误判为未成功。

这就是“反复自动登录、会话失效、WebVPN 切换、UI 抽搐”的完整链路。本次用真实抓取的 HTML 验证：修复后正方页 → `zhengfang`，CAS 页 → `unifiedAuth`，分类正确。

### 7.2 仍然存在的误判面（本次实测复现）

- `looksLikeUnifiedAuthLoginHtml('<html><body>统一身份认证</body></html>')` → **true**（第 147 行文字兜底）。
- `isCasLoginUrl('https://jwzx.zjxu.edu.cn/jwglxt/x?next=/cas/login')` → **true**（整串 URL `contains`，查询参数也命中）。
- `isCasLoginUrl('https://example.com/cas/login')` → **true**（未限制 host）。
- `classifyLoginUrl` 对上述 URL 会返回 `unifiedAuth`，可能被 guard 的 302/303 分支、WebView bounce、notice/sjjx 判定消费。

这三条正是“凭文字 / 凭 CAS 链接”判定，属于本次应继续修的范围。

### 7.3 其它一致性缺陷

- `ZhengfangAuth.checkDirectReachable`（`zhengfang_auth.dart` 约 581–623 行）把 302/303 一律判为不可达；而 `ConnectModeResolver.classifyDirectReachable` 认为“同源跳转或跳真实 CAS 登录”仍可达。当前登录入口返回 200，尚未触发；一旦学校把入口改成 302 到 CAS，登录页会被错误判为不可达并切 WebVPN。
- `LoginWidget._detectLoginPath` 在直连可达时无条件进入原生教务阶段，不判断“登录入口到底是不是 CAS 页”。当前入口仍是原生表单，所以可用；若入口切换，验证码加载会在教务阶段报错，不会自动进入统一认证阶段。
- `_detectLoginPath` 每次执行最多 3 个探测请求（直连、WebVPN、网关），没有跨实例 single-flight；`ConnectModeResolver` 自身有 60 秒缓存与并发合并，但 UI 手动“重新检测”仍可并发发起多轮探测（结果会被 generation 丢弃，但请求已发出）。属于 P2。

### 7.4 请求风暴防护现状

已具备，且比较完整：

- `AuthRateLimiter`：1s→2s→4s→… 指数退避，封顶 60s；0–25% 正向抖动；连续 5 次失败进入 5 分钟熔断；遵循 429/503 `Retry-After`；single-flight 合并；按域+账号隔离；跨 isolate 文件持久化。
- `AutomaticLoginService`：每域同时只有一个 flight；单个事务最多 4 张验证码；每张图只 OCR 一次、只提交一次；失败分类不重试密码错误。
- `LoginWidget`：WebVPN ↔ 一卡通自动回退最多 1 次；有冷却计时与 generation 丢弃过期结果。

不足：登录页探测本身没有纳入 single-flight（见 7.3）。

---

## 八、网络策略结论

- 国内校外宽带（成都电信住宅、宁波电信）IPv4/IPv6 均可直连，说明“校外必须 WebVPN”的前提已不成立。
- 直连是当前最优路径；WebVPN 应保留为兼容/降级路径，不应在直连可达时主动探测或切换。
- 境外/代理受限未证实；移动网络与分时段未测。现有“境外受限”的假设不足以支撑删除任何兼容逻辑。
- 建议后续把“直连入口类型”纳入选路：直连入口是原生表单 → 原生登录；直连入口是 CAS 跳转 → 统一认证阶段；只有直连不可达才探 WebVPN。

---

## 九、建议修复方案（本次只读，未改代码）

P0（判定正确性）：

1. `looksLikeUnifiedAuthLoginHtml` 删除“统一身份认证”文字兜底，改为结构判定：`form#fm1` 且 action 含 `/cas/login`，或 `name=execution` + `name=lt`，或 `/cas/captcha.html` + 密码输入框。
2. `isCasLoginUrl` 改为解析 URI：host 为 `newca.zjxu.edu.cn` 时 path 命中 `/cas/login`；host 为 `webvpn.zjxu.edu.cn` 时 path 含 `/cas/login`；无 host 的相对路径才允许 path 命中。查询参数中的 `/cas/login` 不再命中。
3. `checkDirectReachable` 复用 `ConnectModeResolver.classifyDirectReachable`，消除两套可达性口径。
4. WebVPN bounce 清理前加结构门槛：只有“确为 CAS/网关登录页”才清网关 Cookie，避免代理教务页误清。

P1（架构收敛）：

5. 新增 jwzx 直连 CAS 适配器：`UnifiedAuthService` 建立 CAS 会话 → 请求 `casClient/jw` 消费 ticket → 把 jwzx Cookie 条件写入 `zhengfangCookieJar` → 用 `index_initMenu` 做正向校验。带开关与灰度，验证通过后再评估删除原生路径。
6. 第 4 跳强制 HTTPS，避免 `verify` 令牌与学号走明文；同时消除 Android cleartext 白名单依赖。
7. `_detectLoginPath` 增加“登录入口类型”探测，直连入口为 CAS 时直接进统一认证阶段。

P2（防抖与测试）：

8. 登录页探测 single-flight + 短缓存；手动重新检测复用 `ConnectModeResolver` 的并发合并。
9. 脱敏 fixtures：本次抓取的正方双入口页、CAS 页、WebVPN 302 头；补充“文字-only CAS”“查询参数含 /cas/login”“未知 host”“CAS 302 直连”“zfssologin HTTP→HTTPS”回归用例。

---

## 十、验证清单与局限

已完成：

- 国内三出口 IPv4 / IPv6 可达性
- 新版正方登录页字段与公钥接口
- CAS 页结构、AES 参数与 App 加密一致性
- 真实账号 CAS → jwzx 全链路（含逐跳 URL、状态码、Cookie 名称）
- CAS 会话复用（TGC 直接换票）
- 现有认证代码的误判路径与请求风暴防护审查

未完成 / 需补测：

- 移动蜂窝网络、不同时段的直连策略
- 真正境外出口
- 在 Android 真机上验证 `zfssologin` 的 HTTP 跳（Dart HttpClient 与 network security config 的实际行为）
- 原生正方登录在本次会话中的重新验证（协议字段已比对一致，未重复登录）
- 线上用户日志中误判实际发生率（本次未连设备，结论是代码路径 + 页面实测）

---

## 附录：关键常量与字段（脱敏）

- 正方登录页：`https://jwzx.zjxu.edu.cn/jwglxt/xtgl/login_slogin.html`
- 正方会话入口：`https://jwzx.zjxu.edu.cn/jwglxt/xtgl/index_initMenu.html?jsdm=xs`
- 正方公钥：`/jwglxt/xtgl/login_getPublicKey.html`
- 正方验证码：`/jwglxt/kaptcha`
- CAS 登录：`https://newca.zjxu.edu.cn/cas/login?service=<encoded>`
- 教务 CAS 服务：`https://newca.zjxu.edu.cn/casClient/login/jw?xtgl/index_initMenu.html=`
- SSO 落地：`/jwglxt/zfssologin?verify=<32hex>&userName=<学号>&strSysDatetime=<时间>&jsName=student&openType=_self&url=<目标>`
- CAS 表单字段：`username` / `password`（AES-128-CBC，hex 大写）/ `veriyCode` / `lt` / `execution` / `_eventId=submit`
- App AES：key `key_value_123456`，iv `0987654321123456`（与线上页面一致）
