# CampusHub Network & Transport Architecture

更新：2026-12-10。Phase 1 切网复审后的实施范围和验收记录见 [NetworkEpoch 决策记录](recovery/phase1-network-epoch-adr.md)。

## 一、校内与外部传输层隔离

CampusHub 将网络传输显式拆分为两类域，不共享进程级代理切换（禁止调用 `ConnectivityManager.bindProcessToNetwork`）：

| 传输域 | 目标范围 | Dart 客户端 | Android 原生直连 | 代理语义 |
|---|---|---|---|---|
| 校园业务域 | `*.zjxu.edu.cn`（CAS、正方教务、一卡通、`WebVpnCompat`） | `DioClient.instance.dio`（正方）与 `unifiedAuthDio`（CAS） | 启用 `AndroidDirectHttpAdapter` → `CampusDirectHttpClient` | 绕过应用层代理，绑定可用非 VPN 物理网络 |
| 外部业务域 | 图书馆外部接口（`LibraryService`）、AI 模型 API、GitHub/R2 APK 更新下载、外部网页 | 独立 `Dio`（如 `LibraryService`）/ 默认 `IOHttpClientAdapter` | 不走校园原生直连 | 遵循系统网络与用户代理/VPN 配置 |

---

## 二、Android Native Direct Transport

### 2.1 模块分工

1. **`CampusNetworkSelector`**（`android/app/src/main/kotlin/edu/zjxu/jxucampushub/platform/network/CampusNetworkSelector.kt`）
   - 基于 `ConnectivityManager` 探测当前满足 `NET_CAPABILITY_INTERNET` 且携带 `NET_CAPABILITY_NOT_VPN` 的物理网络。
   - 优先级：已验证 Wi-Fi > Ethernet > 蜂窝网络。
   - 在 Android 进程内发布单调递增的 `generation`。进程随机标识仅用于区分持久化的短网络退避，诊断导出不包含它。快照还包含 IPv4/IPv6 能力、Private DNS 状态，以及系统/VPN 策略受限状态（如 `vpn_policy_blocked`）。
   - **严禁调用 `bindProcessToNetwork`**，确保外部 AI 请求、更新下载与其他插件不受影响。

2. **`CampusDirectHttpClient`**（`android/app/src/main/kotlin/edu/zjxu/jxucampushub/platform/network/CampusDirectHttpClient.kt`）
   - 使用 OkHttp按 `(networkHandle, generation)` 绑定独立传输客户端：
     - `.proxy(Proxy.NO_PROXY)` 显式禁用应用层代理；
     - `Dns` 委托目标 `Network.getAllByName`，并检测 Proxy Fake-IP（`198.18.0.0/15`、`fc00::/7`），命中则抛出类型化 `fake_ip_detected`。原生显式报告 `requestHeadersStarted=false` 且当前代际、取消状态和强更门禁允许时，Dart 才用原请求体走一次系统 VPN/代理路径；
     - `socketFactory(network.socketFactory)` 将实际 TCP/TLS Socket 绑定到所选物理网卡；
     - **保持完整 TLS、SNI 与系统证书链校验**（不降低安全等级）；
     - `followRedirects(false)` 与 `CookieJar.NO_COOKIES`，由 Dart 侧 `AcademicCasSsoAdapter` / `PersistCookieJar` 显式控制重定向跳数与双 Jar 隔离；
     - 物理网络或 `generation` 变化时驱逐旧连接池（connection pool），并支持按 `requestId` 取消在途请求；
     - 提供脱敏对照诊断 `runDiagnostics()`，不记录账号、Cookie、TGC、ST、`verify` 或 query 参数。

3. **`CampusDirectTransportChannelHandler`**（`CampusDirectTransportChannelHandler.kt`）
   - MethodChannel `edu.zjxu.jxucampushub/campus_network` 运行在 `messenger.makeBackgroundTaskQueue()` 上，采用单例 + 引用安全注册，兼容 `MainActivity` 与 `ForegroundMonitorService` 复用引擎，不阻塞 UI 主线程。

4. **Dart 适配层**
   - `CampusNetworkController`（`lib/core/network/campus_network_controller.dart`）：消费原生世代快照并维护当前代际句柄，在切网时撤销旧 `NetworkEpoch` 的提交资格，再通知认证协调器迁移短网络退避。服务端退避、已触发的自动熔断及身份安全锁跨代保留。
   - `AndroidDirectHttpAdapter`（`lib/core/network/android_direct_http_adapter.dart`）：在 Android 上仅拦截 `*.zjxu.edu.cn`，通过通道转发并映射为 `CampusTransportException`；非 Android 或 `MissingPluginException` 显式降级到 `IOHttpClientAdapter`。

### 2.2 Phase 1 网络切换契约

- Android 的物理代际由原生选择器发布。Dart 控制器只接纳更新的快照，Dio、路由租约、认证、缓存和诊断使用同一个句柄。Android 前台刷新也使用该快照判断物理网络变化。
- 原生发现 `expectedGeneration` 不一致时拒绝发送，返回结构化 `generation_changed`。应用根据快照确认后续代际，旧请求、回调和诊断结果均失去提交资格。
- 只有显式声明只读的业务入口可等待可用快照并重放一次。网络等待及业务发送共用同一总时限，认证恢复和路由改道分别受限。普通 POST、一次性票据兑换和验证码不会因切网重放。
- 校园路由状态依赖本次物理代际和 origin。会话有效性仍依据账号、身份修订、持久会话版本以及实际服务证据。`generation_changed`、本地背压和服务器状态码各自保持原义。

---

## 三、mihomo / Clash 专项排查与 4 组对照诊断矩阵

即使代理软件排除了 CampusHub 包名，仍可能因 Android VpnService/TUN 接管默认路由、Fake-IP DNS 或 Private DNS 与直连 Socket 不一致而失败。`CampusNetworkDiagnostics`（入口：**关于 → 校园直连诊断**）按脱敏方式输出下列 4 组对照所需的网络快照与可达性结论：

| 对照组 | 预期现象与定位信号 |
|---|---|
| 1. 完全关闭代理客户端 | 基准对照：`vpnActive=false`，确认当前宽带/蜂窝对 `newca` 与 `jwzx` 的公网直连基线与 IPv4/IPv6 通畅度。 |
| 2. 开启代理且排除 CampusHub | 检查 `vpnActive=true` 时的物理网选择、Private DNS 是否生效、以及系统默认路由是否仍把 UDP/53 或 TCP 导向 TUN/Fake-IP。 |
| 3. 开启代理且学校域名设为 `DIRECT` | 对比应用层默认路由（遵循环境代理/分流规则）与 Fake-IP 检测结果，验证是分流 DNS 污染还是服务端限流/认证误判。 |
| 4. Android 原生非 VPN 物理网络绑定 | 直接通过 `CampusDirectHttpClient` 在物理 `Network` 上执行 `network.getAllByName` + `socketFactory` 请求；若遇 `always-on` / `lockdown` 限制导致无法拿到可用非 VPN 网络或连接被拒，明确上报 `vpnPolicyBlocked` 原因与系统策略边界，**绝不尝试突破系统 VPN 限制**。 |

---

## 四、WebView 网络一致性边界

- Android 系统 WebView 拥有独立的 Chromium 网络进程，**无法共用 OkHttp 的 `Network.socketFactory` 物理网卡绑定**，不能宣称原生 Socket 绑定可覆盖 WebView。
- `WebViewDirectRoute` 通过 `ProxyController.setProxyOverride(direct://)` 覆盖的是**应用层代理**；当 `vpnActive == true`（VpnService/TUN 生效）或系统 WebView 不支持 `PROXY_OVERRIDE` 时，`AcademicWebEntryPage`、`UnifiedAuthProtectedWebViewPage` 与 `WebViewPage` 展示非阻塞一致性提示，提醒 WebView 与原生直连网络出口可能存在差异。
- `AcademicWebEntryPage` 额外监听 `CampusNetworkController.instance.snapshot` 世代号变化，提醒用户在切网后刷新或重新准备会话；`WebViewPage` 在初始化即先将已知可信 `http://jwzx.zjxu.edu.cn` 地址升级为 HTTPS。

---

## 五、历史 APK 强制更新审计

经排查仓库发布标签与更新模块实现，结论如下：

| 版本区间 | 强更能力现状 | 说明与收敛结果 |
|---|---|---|
| `<= v1.2.1+2071` | **无远程强更闸门** | 该时期 `lib/core/update/` 仅有被动更新提示（`UpdateChecker`），不含 `MandatoryUpdateController` 与 `update-policy.json` 校验，因此远端配置无法对 `<= v1.2.1` 实施强制阻断。 |
| `v1.2.2+2072`（commit `e50e2ed2`） | **已接入但存在生命周期缺口** | 首次引入 `MandatoryUpdateController` 与 `update-policy.json`，但存在 4 处缺口：(1) 冷启动被拦截时提前 `return` 未安装 `AppLifecycleListener`；(2) 热恢复 `_onAppResumed` 先执行 `BackgroundSessionGate.enterForeground()`、Cookie 重载与会话恢复，后评估强更；(3) `shouldBlockBackgroundWork()` 仅读本地缓存、不刷新过期超过 6 小时的远端策略；(4) 命中强更后未取消已注册的 WorkManager 周期任务。 |
| **本次重构后** | **全生命周期闸门闭环** | 新增 `MandatoryUpdateLifecycleGate`：冷启动被阻断后若策略撤回，监听 `blocked` 翻为 `false` 会幂等补齐一次正常服务启动；回前台先完成 `ensureEvaluatedBeforeNetwork()` 再允许会话对账与刷新；命中强更时取消 `campusBackgroundMaintenanceTask`；`shouldBlockBackgroundWork()` 在缓存过期（>= 6h `policyRefreshTtl`）时执行有界远端检查（离线未阻断版本仍保持 fail-open）。`update-policy.json` 当前仍未激活。 |

---

## 六、验证矩阵边界

| 验证项 | 当前状态 | 边界说明 |
|---|---|---|
| Dart 单测 / Widget 测试 / 结构守卫 / Format / Analyze | **已通过** | 含 Fake `MethodChannel`、`AuthRateLimiter` 12 类错误、CAS-first 适配器与 UI、`MandatoryUpdateLifecycleGate`、Starting Wizard |
| Kotlin JVM 单元测试（`MockWebServer`）与原生测试套件 | **已通过** | `:app:testDebugUnitTest` + `update` / `calendar` / `widget` 原生测试脚本；覆盖选网、`Proxy.NO_PROXY`、Fake-IP 检测、切网清池与取消 |
| Debug APK 构建与 CI 静态校验 | **已通过** | `flutter build apk --debug`、`check_release_workflow.py`、`test_diagnostics.py` |
| 真机物理网络 / 运营商 / mihomo TUN / 蜂窝与切网 / WebView 一致性实测 | **未验证（待设备验收）** | 必须在无真机特权改造前提下由维护者在校园网、国内运营商、mihomo（排除与分流对照）及 lockdown VPN 环境下实机验证，不得在离线测试通过后宣称已真机验收 |

---

## 七、明文 HTTP 回调白名单（v1.3.0 回归修复）

Android `targetSdk 36` 默认禁止明文 HTTP。学校仍有两条 CAS 回调只能走 HTTP：

| 业务 | 明文回调 URL | 处理 |
|---|---|---|
| 教务处公告 | `http://jwc.zjxu.edu.cn/system/resource/code/auth/clogin.jsp?owner=…&ticket=…` | main/debug 两个 `network_security_config` 放行 `jwc.zjxu.edu.cn`；原生层仅允许 `/system/resource/code/auth/` 前缀 |
| 畅行嘉大 | `http://zhx.zjxu.edu.cn:8443/api/wap/cas_login_back?ticket=…` | 放行 `zhx.zjxu.edu.cn`；原生层仅允许 `/api/wap/cas_login_back` |

- 不修改 CAS `service` 参数，票据签发与校验保持同一 service URL；
- 其他 `*.zjxu.edu.cn` 的明文请求在原生层直接拒绝（`cleartext_blocked`），不会退化为全局 `usesCleartextTraffic`；
- 该错误属于永久策略错误，映射为 `AuthFailureKind.transportPolicyBlocked`，不触发网络重试、不撤销登录态；
- `debug` 变体有独立的 `network_security_config.xml`，修改 main 时必须同步 debug，否则调试包与发布包行为不一致（v1.3.0 回归即由此放大）；
- 诊断面板新增 `jwc` / `mobilehall` 探针并输出最多 4 跳的脱敏重定向链（`hop1 …`），可直接区分“策略拒绝 / DNS / TLS / 连接失败 / HTTP 状态”。

