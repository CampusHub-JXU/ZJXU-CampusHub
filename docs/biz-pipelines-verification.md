# 业务管线认证成功判据（图书馆 / 体测 / 实践通知）

> Workstream B（`ws/biz-pipelines`，基线 `6d3f0dd7`）。本文记录三条原生业务链路的
> 失败根因、成功判据与仍需真机验证的边界。核心认证代码 `lib/core/auth/` 由
> Workstream A 维护，本工作流只调用、不修改；需要的共享接口见文末。

## 1. 图书馆（library）

### 根因

`ProtectedWebEntryPreparer.prepare` 只证明三件事：统一认证主会话有效、
WebVPN 网关选路/换票返回、`CasSession.ensure(librarySso)` 三态为 `active`。
它把「代理后的站点根」直接交给 WebView，**没有验证这个地址实际返回的是图书馆
业务页**。网关票据兑换失败但网关仍返回代理路径时，入口会先被当成成功；
WebView 随后经 `ssoFromDingDing` → CAS `oauth/forward/<token>` 在 SSO 中间页
之间回跳（设备记录见 `docs/archive/0.7.0-plan.md` E3/E4 段）。

### 修复与成功判据

`lib/features/library/library_page.dart`

- `prepareEntry()`（`lib/features/library/library_page.dart:79`）在
  `ProtectedWebEntryPreparer.prepare` 之后调用
  `verifyPreparedLanding(prepared)`（:108），再同步一次 WebView Cookie。
- `verifyPreparedLanding` 用统一认证 CookieJar 对准备后的入口发起一次有界
  GET（10s），`stopAtRedirect` 命中登录页 / SSO 中间页即停，不再消费 ticket。
- `ensureLibraryLanding(...)`（:161）是最终成功判据：
  - 最终地址是 CAS / WebVPN 登录页，或正文是登录表单 → `CasAuthExpiredException`；
  - 最终地址是 `oauth/forward`、`ssoFromDingDing`、`/wengine-vpn/*`，
    或正文含 `errorCode:3` / `wengine-vpn/denied` / `<title>WebVPN` →
    `TimeoutException`（可重试，**不**触发重新认证，避免回跳循环）；
  - 最终地址必须是 `libapp.zjxu.edu.cn` 或其已登记 WebVPN 代理前缀
    （`isLibraryLandingUrl`，:144），否则 `TimeoutException`。
- 只有通过上述校验，`prepareEntry` 才返回 URL；否则停在原生认证/错误视图，
  不让 WebView 进入回跳链路。

### 测试

`test/features/library/library_landing_verification_test.dart`：代理站点根成功、
CAS 登录页、WebVPN 网关登录页、`oauth/forward`、`errorCode:3`、
`/wengine-vpn/denied`、非图书馆 host、`verifyPreparedLanding` 响应校验，
以及 `prepareEntry` 拒绝会回跳的入口。
`test/features/library/library_page_test.dart` 的 prepare 链路测试同步断言：
不再对注册 CAS service 调 `getResource`，但会对站点根做一次落地校验。

## 2. 体测（physical test）

### 根因

`PhysicalTestService` 的响应判定此前只识别 CAS / 网关**登录页 URL 或登录表单**，
并把「非空正文」当作可解析。WebVPN 的 `/wengine-vpn/*` 拒绝页、cookie 检查页
可以 **HTTP 200** 返回；跨 origin 的最终地址也会被当作业务页。解析器随后抛
`StateError`，而 `_loadAvailable` 会把单阶段 `StateError` 当成「本阶段失败」，
存在把错误页面误报成「暂无成绩 / 接口失败」而非认证/网关问题的空间。

### 修复与成功判据

`lib/features/physical_test/physical_test_service.dart`

- `_isWebVpnGatewayPage`（:665）：URL 命中 `webvpn.zjxu.edu.cn/wengine-vpn*`、
  `/login`、`/m/portal`、`/`，或正文含 `/wengine-vpn/`、
  `wengine-vpn-token-login`，一律视为网关页。
- `_checkAuthResponse`（:646）在每次响应（含 POST 逐跳）上：
  401 / 网关页 / 登录目标 / 登录 HTML / 站内会话失效页 →
  `CasAuthExpiredException`（由 `withRecoverOnce` 有界重建会话一次）；
  最终 `realUri` 不在 `jkjy.zjxu.edu.cn` 或其登记 `/http/<hash>/` 代理前缀
  （`_isBusinessResponseUrl`，:683）→ `RouteFailure(unknownRedirect)`。
- `_decodeHtml`（:589）在解析前再次拒绝网关页，避免 200 网关正文进入 parser。
- 业务内容本身仍由既有 parser 正向验证：菜单页 hidden `stuNo`/`schoolid`
  （`parsePhysicalTestIdentity`）、成绩页「体测项目」表格
  （`parsePhysicalTestScorePage`）、历年列表「学年」表头
  （`parsePhysicalTestYearList`）。`healthscore` 只有明确的「未开放」文案
  才允许返回 null，结构损坏仍失败（`tryParsePhysicalTestScorePage`）。

### 测试

`test/features/physical_test/physical_test_service_test.dart` 新增
「WebVPN 网关页与业务正文校验」组：200 wengine 拒绝页、最终地址落到网关页、
最终地址跨 origin、查询返回 200 网关页、200 但正文不是成绩页。

## 3. 实践教学通知（sjjx）

### 根因

`_getDirect` 只在 `response.realUri.host == 'webvpn.zjxu.edu.cn'` 时重试代理地址；
`/wengine-vpn/denied` 的 **200** 页面、`307/308` 到 CAS 的跳转、跨 origin 的
同名列表 HTML 都没有被单独归类。更关键的是 `fetchAllNotices` 对任意异常都
回退 `_cachedNotices`，导致「HTTP 200 非列表 / 网关页 / 解析失败」也能显示旧
缓存，旧缓存被误当成一次成功的认证/加载结果。

### 修复与成功判据

`lib/features/sjjx_notice/sjjx_notice_service.dart`

- `isSjjxWebVpnGatewayResponse`（:58）：识别 `webvpn.zjxu.edu.cn` 的
  `/wengine-vpn*`、`/login`、`/m/portal`、`/` 以及 `location` 指向这些路径的
  3xx；正文含 `/wengine-vpn/`、`wengine-vpn-token-login` 也算。
- `looksLikeSjjxResponseNeedsUnifiedAuth`（:22）现在同时检查任意 3xx 的
  `Location` 是否指向 CAS（含 307/308），不再只依赖 `isCasLoginExchange`
  的 302/303 分支。
- `_getDirect`（:237）：
  1. 先判 CAS 登录 → `CasAuthExpiredException`；
  2. 正文是列表 → 校验最终地址（`_ensureBusinessUrl`，:303）后返回；
  3. 网关页 → `CasRoutedAccess.ensureGateway` 补建网关，按登记代理地址重试
     **一次**；仍失败 → `RouteFailure(webVpnGatewayFailed)`；
  4. 其他非列表 → `StateError`，不再把任意响应交给上层。
- `_isSjjxBusinessUrl`（:308）：只接受 `sjjx.zjxu.edu.cn/sjjx/...` 或
  `webvpn.zjxu.edu.cn/http/<hash>/sjjx/...`（`WebVpnCompat` 登记前缀）。
- `fetchAllNotices` 只有 `DioException` 的连接/超时或 `TimeoutException`
  才回退缓存（`_isTransientNetworkFailure`，:251）；CAS 失效、网关失败、
  `StateError`（含非列表/跨 origin）一律抛出，旧缓存不再冒充成功。

### 测试

`test/features/sjjx_notice/sjjx_notice_webvpn_routing_test.dart`：
200 非列表不读缓存、跨 origin 列表拒绝、CAS 登录（200 / 307）、
`/wengine-vpn` 拒绝页后补网关重试一次、网关持续失败、
纯网络失败才回退缓存。

## 验证结果（本轮）

```text
dart format  lib/features/library/library_page.dart \
             lib/features/physical_test/physical_test_service.dart \
             lib/features/sjjx_notice/sjjx_notice_service.dart \
             test/features/...                       # 已格式化
flutter analyze <changed lib + test files>            # No issues found!
flutter test test/features/library \
             test/features/physical_test/physical_test_service_test.dart \
             test/features/sjjx_notice                # All tests passed!
```

## 需要 Workstream A 提供的 `lib/core/auth/` 接口

本工作流**未修改** `lib/core/auth/`。为消除三处重复的网关页判定，建议 A 提供：

1. `login_page_detection.dart`：
   - `bool isWebVpnGatewayPageUrl(String url)`：识别
     `webvpn.zjxu.edu.cn` 上的 `/wengine-vpn/*`、`/login`、`/m/portal`、`/`、
     `wengine-vpn-token-login`；
   - `bool isWebVpnGatewayPageHtml(String html)`：识别 wengine cookie/denied
     页（当前以 `/wengine-vpn/`、`wengine-vpn-token-login` 为保守签名）；
   - `isWebVpnPortalUrl` 目前只认 `/`、`/m/portal`、`/login`，建议扩展
     `/wengine-vpn/*`，供体测/图书馆/sjjx 共用。
2. `CasAuthBroker.getResource`：默认 `needsLogin` 是
   `isCasLoginExchange`（只含 `unifiedAuth`）。网关 200 页不会触发
   `CasAuthExpiredException`。建议新增 `needsGatewayFailure` 回调或
   `isCasLoginExchange(includeGateway: true)`，让业务无需各自检测。
3. `ProtectedWebEntryPreparer.prepare`：可增加可选 `verifyLanding` 回调
   （入参为准备后的 URL，返回 `Future<void>`），把「准备 + 落地校验」收敛到
   共享层；当前图书馆在 feature 层完成，行为一致但仍有重复。

## 尚未完成（不得宣称已验收）

- 真机 / 真实校园网下图书馆 WebView 的完整登录（含图书馆自身一卡通表单）；
- 体测 `/spQuery` 在 WebVPN 下返回真实成绩页（`healthscore` 季节性开关）；
- 实践通知在真实 `sjjx` + WebVPN 网关失效/恢复场景的端到端表现；
- Android 校园直连通道与 WebVPN 代理在弱网、切网、代理开关下的组合。
