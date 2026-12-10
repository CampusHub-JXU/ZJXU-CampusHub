# Phase 1 NetworkEpoch 架构决策与复审验收

2026 年 12 月 10 日。此记录按维护者授权扩展 RFC v2.0 的 Phase 1，涵盖原生传输、选路、认证、会话、业务恢复、缓存和诊断。Phase 1 保持待独立复审与人工真机复测状态。

- RFC Git 基线 `38a681f33834dd1644ae7fe7ed39b0bf55430cbf`
- 独立首审提交 `655447c0f6cc0dcec5d3deedc73d16bc4ac864e4`
- 本轮实现前分支提交 `1a1954cc7391c02b1f02f3244b00a7c1c81776f9`
- 手工复审包 `1.4.1+4078`，APK SHA-256 `102f2a42a054d2a52c3c3e11add39fc69965095cc522c6585676cd7d1b9dbac3`

## 根因与证据

| 现象 | 源码和真机证据 | 处理 |
|---|---|---|
| 考试刷新在蜂窝切 Wi-Fi 时失败 | 13:33:18 原生取消 Gen 3 的考试 POST。原 Dart 映射为 `connectionError`，`AcademicAuthGuard` 和考试入口无法辨别切网与断线 | 保留已尝试/已观测代际与发送证据，由显式只读入口接管恢复 |
| 日间出现“学校 WebVPN 暂时异常” | Gen 3 和 Gen 5 各观测到原生物理绑定的 `jwzx` 请求先收到实际 302，然后才进入 WebVPN。记录没有解释校方重定向策略，也无法保证所有日间请求走同一路径 | 区分物理路由、服务器 Location、客户端 route 决策。旧代际路由和失败结果不得写回 |
| Gen 2 五条 901 | OkHttp `Response.code`，四次 GET、一次 POST。教务端点仍有既定领域语义，证据不足以推出全局 CAS 失效 | 保持原 HTTP 状态及领域处理，不进行全局撤销 |
| 诊断切网失败 | 截图保留 PlatformException 类型，现场导出缺少底层 code/details | 原生错误信封带真实执行代际，Dart 的独立及完整报告共用脱敏结构 |
| 账单初始化被取代 | `_start` 与若干可变字段共享 WebView 所有权，迟到任务可经全局 `invalidate` 清掉另一会话 | 一个所有者持有初始化、WebView、RPC 和清理资格 |
| 公告分页重复 | 生产入口为前台/后台通知同步、通知中心翻页、AI 导出。同步正常最多抓首页和一页补录，通知中心与导出均可发出 2 至 5 页请求。历史日志缺少调用源，无法追溯该轮重复归属 | 记录静态 source、页码、代际和是否加入在途请求。同账号修订与同代际的兼容调用共享同页请求 |

## 新旧路径

| 路径 | 此前 | 本轮 |
|---|---|---|
| 切网入站 | 原生变化、Dart 路由/Connectivity 各自失效 | 原生 `CampusNetworkSelector` → 快照 → `CampusNetworkController` 发布新句柄并退休旧句柄 |
| 传输与路由 | 原生返回控制错误，少数入口按连接错误处理 | Dio 标记代际 → 原生 admission/reply 拒绝旧请求 → 结构化错误 → 路由按 origin/代际/会话修订隔离 |
| 认证 | 身份版本和离散网络通知控制不同步骤 | 自动交换、CAS 服务交换与隔离挑战共享代际，通过现有 SingleFlight 并在会话锁前检查失效 |
| 教务数据 | 缓存提供恢复后的账号回执，切网通常结束本次刷新 | 考试、成绩及主课表显式只读，允许一次等待并恢复。成绩分页共享同一逻辑预算，缓存只采纳实际成功代际 |
| 账单/公告 | WebView 初始化之间可互相覆盖，同页请求由不同入口发出 | 账单同身份/代际共享初始化及 RPC，旧任务只能释放自己的资源。公告按身份修订/代际/页号共享请求及提交 |
| 日志与诊断 | Trace 传输耗时分开，诊断平台异常可能只展示类型 | 诊断保留允许导出的 code、固定安全文案、数值/布尔详情、应用栈帧和实际代际。Trace 固定端点模板加入考试查询 |

## 状态机与预算

```mermaid
stateDiagram-v2
  [*] --> Active: Android snapshot published
  Active --> Retired: newer native generation
  Retired --> Waiting: declared read and replay budget available
  Waiting --> Active: usable replacement within original deadline
  Waiting --> Done: deadline or cancellation
  Retired --> Done: other request or budget used
  Active --> Done: response and commit checks passed
```

- CAS 会话、教务 Cookie 与账号保留。切网清路由证据和该代际尚未完成的交易资格，已验证 Cookie 仍可用于新路线实际探测。新登录只由对应业务有效的认证证据触发。
- 探测缓存使用 origin 和本地缓存修订，同一 origin 的准备队列以 `NetworkEpoch` 分隔。教务业务短粘性提示还绑定教务/统一认证身份；正向响应或指向同一目标 origin 的 WebVPN 重定向才形成提示。旧代际的失败缓存不参与新代际判定。
- 短网络退避使用 `(native process id, generation)`。相同代际号重启后不会误继承短 DNS 退避。已打开的自动熔断、身份安全状态及服务器 `Retry-After` 保留。
- 单次声明式查询的总预算为 25 秒。网络重放最多一次，全局每 Dart isolate 十秒内最多六次。经验证的改道每代际至多一次，认证恢复占用一个跨代际预算。连续切网或无可用快照时终止，页面保留已有数据。
- 对原生 Fake-IP，只在原生明确报告 `requestHeadersStarted=false` 时复用请求体走既有系统路径。通用系统代理回退仍要求代理规则命中。非 GET/HEAD 仅在明确 TLS 握手失败时允许该发送前回退；通用 socket 故障和响应超时不能作为 POST 重放证据。
- OkHttp 普通连接恢复按现有 `canRetry` 配置控制；可能产生写入的原生请求关闭连接自动重试及状态跟随重发。诊断探针使用独立执行资源，由原生退休和通道回包两处检查旧代际。Activity detach 不注销 ForegroundMonitorService 持有的 Engine，Engine destroy 只关闭其会话。
- `t_channel_ms` 包含通道等待与传输；`t_native_net_ms` 为原生实测。路由意图、expectedEpoch、原生观察和真实 HTTP status 分开记录。平台异常的原始 message/details 属不可信输入，诊断只留已定义字段和安全文案。账号、凭据、动态路径、URL 参数及原生进程标识不导出。

## 验收条件

- 用虚拟时间、可控响应和 Native MethodChannel 入口分别注入双向切网、连续切换、无网络、认证发送、CAS 重定向、教务请求和诊断切换。必须验证真实入口请求次数、旧结果的 Cookie/缓存边界、认证次数和最终代际。
- 重新运行原 54 项。测试账号与响应均为本地夹具。原基线以 `phase1-device-review-baseline.log` 为对照，全量套件债务单列。
- 复审核对独立提交及完整 diff。人工在相同测试 APK 上复测蜂窝和 Wi-Fi 双向切换、稳定后考试刷新、Cookie 是否继续有效、账单同会话竞争与公告入口重叠，以及诊断重新运行。当天公网是否仍主动 302 需记录探测时间、实际绑定路由、HTTP 状态和重定向方向。
- WorkManager 独立 FlutterEngine 若没有注册校园通道，仍走既有宿主降级语义。系统 WebView 使用 Chromium 网络路径，无法声明与 OkHttp 共用物理 Socket。两者均需按各自设备场景验收。设备仍需验证 VPN 规则、系统代理、前后台 Engine 复用及旧 DNS 阻塞时同 host 分发能力。

## 实施验证记录

| 证据 | 结果 |
|---|---|
| 实施前同一基线清单 | Flutter 54 项通过 |
| 实施前故障注入 | 3 项按预期失败，分别是代际折叠、诊断 code 缺失、迟到快照 |
| 实施后基线清单 | Flutter 54 项通过 |
| 实施后相关测试 | Flutter 317 项通过，包含考试生产入口、隔离认证、公告抓取、账单 WebView 所有权、退避持久化和 UI 回归 |
| 原生网络 | Kotlin JVM 32 项通过，诊断切网测试校验 attempted/observed 代际与新业务请求独立完成 |
| 本轮真机与全量 Flutter | `NOT_RUN`。前轮完整 Flutter 留有一项失败及 108 项跳过，本轮不以局部结果关闭全量债务 |

## 回滚

在独立分支上回退本轮变更提交，或从 `1a1954cc7391c02b1f02f3244b00a7c1c81776f9` 重新构建 `.dev` 调试 APK。原有缓存、Cookie 和认证文件格式可继续使用。短网络退避新增的可选归属字段可被旧版本忽略。保留真机手工证据，根据测试包签名验证覆盖安装条件；回退后的切网缺陷仍按原复审结论处理。

## Neon 独立复审后的修订

审计基线 `1f480af9` 的代码裁决、修订后的所有权表和剩余准入条件见 [Phase 1 Neon 独立审计返工](phase1-neon-rework.md)。该记录以实际验证更新本篇状态机及验收边界。
