# 智能分流（直连 / WebVPN）设计草案

- 状态：草案，待评审；本文不改代码
- 起因：v0.9.3 校外家庭宽带下教务 / WebVPN 报「网络异常」（2026-10-01 夜）
- 相关：`lib/core/auth/connect_mode_resolver.dart`、`academic_auth_guard.dart`、`academic_web_entry_preparer.dart`、`cas_routed_access.dart`、`zhengfang_auth_direct.dart`

## 1. 实测事实（2026-10-01，成都电信家宽，校外）

| 目标 | IPv4 直连结果 | 说明 |
|---|---|---|
| `jwzx.zjxu.edu.cn` 任意路径 | **302 → `webvpn…/https/<jwzx hex>//原路径`** | 学校服务器自己按来源 IP 跳转，走不走本机代理都一样；3 次复测一致 |
| `zhx.zjxu.edu.cn:8443` | 302 → WebVPN | 同上 |
| `newca.zjxu.edu.cn/cas/login` | 200 | 统一认证校外可直连 |
| `webvpn.zjxu.edu.cn/login` | 302 → WebVPN 代理的 CAS → 200 | 网关本身正常 |

- `jwzx` 另有教育网 IPv6 地址 `2001:da8:e00d:200::30`。同一晚 22:41 手机「直连可达」、23:00「不可达（302）」，最可能是手机前后分别走了 IPv6 / IPv4。**能否直连取决于本次连接走的地址族和出口，而不是「在不在学校」**，而且同一网络下也可能变化。
- 修好模拟器 DNS 后，在同一家宽下：直连探测正确判为不可达 → 切 WebVPN → 教务重登 → 教务系统 H5、体测、畅行嘉大全部正常。
- 校园卡余额 `ERR4998「HTTP接口[token]网络不通」` 是一卡通后端夜间故障，与分流无关。

## 2. 现有状态机的问题

1. **启动时全局模式默认直连（`ZhengfangAuth._mode = direct`，不持久化）。** 前台刷新（成绩 / 考试）在选路完成前就用直连发出，得到 `302 → WebVPN`。
2. **「被跳到 WebVPN」不被识别为换路信号。** `AcademicAuthGuard.isAuthExpiredResponse` 只认登录页 / kaptcha / CAS / 网关登录页，`Location` 指向 `webvpn.zjxu.edu.cn/https/<jwzx hex>/…` 不在其中，于是不触发恢复（恢复里本来就会重新选路并 `setMode(webVpn)`），直接报 `DioException [unknown]: null` /「获取考试信息失败：null」。
3. **切路与登录期间请求不排队。** 00:04:11 已切到 WebVPN，但 00:04:12 成绩 / 考试已经发往 WebVPN，此时教务 WebVPN 会话还没建好（00:04:20 才登录成功），两条都 `badResponse`。
4. **WebVPN 失败后不会反向回退。** 教务 H5 入口只有「直连 → WebVPN」一次兜底；选中 WebVPN 后网关换票失败就直接 fail（手机 23:00 那次），即使此时 IPv6 直连其实可用。
5. **选路结论与失败原因不分。** 「302 到未知站点」「网关 4xx」「DNS 失败」「超时」最终都折叠成「网络异常」，用户和日志都分不清。

## 3. 设计目标

- 选路以**服务器实际怎么回应**为准，不靠「在不在校」的猜测。
- 一个目标 origin 在任一时刻只有**一个选路结论**；切路和建会话期间，同 origin 的业务请求**等待**，不抢跑。
- 任何业务请求收到「302 → WebVPN 包装的同一目标」，都视为**换路信号**而不是错误。
- 失败可回退：直连失败试 WebVPN，WebVPN 失败也能再试一次直连，各至多一次。
- 不破坏现有不变量：不改全局 CAS CookieJar、不 `markLoggedOut`、不绕 TLS、资源 URL 不进 `ensure`、身份 owner / epoch / revision 守卫照旧。

## 4. 方案

### 4.1 路由结论：`RouteVerdict`（按 origin）

`ConnectModeResolver` 的探测结果从 `ZhengfangMode?` 扩成：

| 结论 | 判据（`followRedirects: false` 的 GET） |
|---|---|
| `direct` | 2xx / 304 / 4xx / 5xx 来自目标自身；或 3xx 到同 origin、真实 CAS 登录页 |
| `webVpnRedirected` | 3xx 且 `Location` host 为 `webvpn.zjxu.edu.cn` —— 这是**确定的**「请走 WebVPN」，不是「不可达」 |
| `unreachable` | DNS / 连接 / TLS / 超时 |
| `unknownRedirect` | 3xx 到其它站点（运营商劫持、强制门户）—— 不缓存，按 `unreachable` 处理并记日志 |

- 缓存仍按 origin 60 秒，网络变化即失效；新增：**业务请求观察到的 `webVpnRedirected` 直接写回缓存**（见 4.3），不用再探一次。
- 不持久化到磁盘：家宽 / 流量 / 校园网切换频繁，冷启动重新探测更可靠。
- Clash 切节点、改规则、IPv6 开关都**不会**触发 `onConnectivityChanged`，缓存可能悄悄过期。因此除网络变化外，App 回到前台时也失效缓存；处于 WebVPN 时在冷启动和回前台各重探一次直连，可用就切回。

### 4.2 路由闸门：`RouteGate`（按 origin 串行）

- 新增 `core/network/route_gate.dart`（或放进 `ConnectModeResolver`）：`Future<RouteLease> acquire(origin)`。
- 选路 + 建会话（WebVPN 网关换票、教务 WebVPN 登录）期间，闸门处于 `switching`，同 origin 的 `acquire` 都 await 同一个 future；完成后放行并带上 `mode` 与会话 revision。
- `postZhengfangQuery`、课表 POST、教务 H5 入口准备、`CasRoutedAccess.prepare` 都先 `acquire`，**用 lease 里的 mode 构造 URL**，不再读启动时的全局默认值。
- 冷启动：`CampusRefreshCoordinator` 首次前台刷新前先 `acquire(jwzx)`，解决问题 1、3。

### 4.3 换路信号

- `AcademicAuthGuard.isAuthExpiredResponse` 之外新增 `isRouteMovedResponse`：3xx 且 `Location` 解析后 host 为 WebVPN、路径前缀是当前目标的 `/https/<hex>` 或 `/http/<hex>`。
- 命中时：把该 origin 写成 `webVpnRedirected` → 走 4.2 的切路流程（网关会话 + 必要时教务 WebVPN 重登）→ **重试原请求一次**。只读查询可安全重试；mutation（畅行提交等）不自动重放，提示用户重试。
- 解决问题 2。

### 4.4 双向一次兜底

```
探测 ─┬─ direct ──────────► 直连请求 ──失败(连接/超时)──► WebVPN（一次）
      ├─ webVpnRedirected ─► WebVPN ───网关换票失败────► 再探直连（一次，含 IPv6）
      └─ unreachable ──────► WebVPN（一次）
```

- 「WebVPN → 直连」回退只在直连重新探测为 `direct` 时进行，避免在纯 IPv4 校外网络里白跑。
- 每次进入页面至多一次跨模式回退，沿用教务 H5 入口「只重放 GET」规则。
- 解决问题 4（手机 23:00 那次：WebVPN 网关失败后若 IPv6 直连可用，即可自动落到直连）。

### 4.5 错误分类与文案

| 内部原因 | 用户文案 | 日志（已在本分支加） |
|---|---|---|
| DNS / 连接失败 | 网络连接失败，请检查网络 | 异常类型 + host |
| WebVPN 网关 4xx/5xx | 学校 WebVPN 暂时异常 | `status=… at host/path`（去 query） |
| `unknownRedirect` | 当前网络被重定向，可能需要先登录 Wi-Fi | 跳转目标 host |
| 学校后端业务错误（如 ERR4998） | 学校服务暂时不可用 | 原始 code |

### 4.6 分阶段落地

| PR | 内容 | 风险 |
|---|---|---|
| A（小，先修） | `isRouteMovedResponse` + guard 里触发恢复重试；冷启动前台刷新先选路 | 低，只读查询 |
| B | `RouteGate` 按 origin 串行切路，教务 / CasRoutedAccess / H5 入口接入 | 中，涉及多个调用方 |
| C | `RouteVerdict` 四态 + WebVPN → 直连回退 + 错误分类文案 | 中 |

每个 PR 都需在**校园网、家宽 IPv4、手机流量（IPv6）**三种网络下设备验证。

## 5. 待确认

- 手机 23:00 那次 WebVPN 网关换票 4xx 的具体是哪一跳：模拟器上未复现，需要在手机上装带诊断日志的包再试一次。
- 手机常开 Clash（已确认）。Clash for Android 以 VPN/TUN 接管流量，`ignoreSystemProxy` 绕不过；`zjxu.edu.cn` 各子域若被规则分到不同出口（直连 / 代理节点），WebVPN 网关可能拒绝境外或不一致的出口 IP，这是手机上网关换票 4xx 的首要嫌疑。App 侧可做：用 `connectivity_plus` 的 `ConnectivityResult.vpn` 检测到 VPN 时，在 WebVPN / 直连失败的提示里加一句「检测到 VPN，请把本应用加入 Clash 绕行或为 zjxu.edu.cn 设直连规则」，并写进日志。
- 一卡通 mobilehall SSO 约每 10 秒经 WebVPN 跑一次，疑似重复触发，需单独排查。
