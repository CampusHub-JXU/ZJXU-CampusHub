# Stage B 收敛记录 · 原 Phase 3 残余（请求预算、教务适配与异常语义）

- 基线：`65e588936cda2110f0b16e78a56febb1e9a552cb`（Stage A 最终提交，已通过 Neon 第三轮独立审计）
- 分支：本地 `master` 单线演进；未新建分支或 worktree
- 红线遵守：未启动 Phase 4（`TermRepository`/`CampusDataChangeBus` 未动）；未新建
  `CampusRequestExecutor`/`SessionBroker`/`NetworkEpochAuthority` 平级包装；
  `tools/verify.py` 与 `.github/workflows/*.yml` 未改动；`LibraryService`/`FeedbackService`
  Dio 警告、AGP 弃用、视觉预览测试未触碰。

## 1. CampusQueryOperation 嵌套取消与多跳查询预算

**问题**：`CampusQueryOperation.read` 在 `inherited != null` 时直接执行
`action()`，完全忽略调用方传入的 `cancelToken`；嵌套 future 也不受外层操作
取消/deadline 约束，内层失败还可能污染外层状态。

**修复**（`lib/core/network/campus_query_operation.dart`）：嵌套分支建立
`settled` 桥接，对三方竞态——`action()` 完成、内层 `cancelToken` 取消、
外层操作令牌取消（`inherited.token.whenCancel`，覆盖 deadline 到期与内部取消）——
任一先发生即终止嵌套查询；`settleOnce` 保证后到事件被忽略，内层失败不消耗
外层重放预算、不污染外层操作状态。

**多跳链路审计**：

- `fetchSchedule`：主表与实验附表共享同一个 `read` 预算（25s 总窗口），
  附表在 `guarded.networkEpoch.run` 内执行，仍受同一操作约束。
- `_loadLabSchedule` 分页（`lib/features/schedule/schedule_service_lab.dart`）：
  每页迭代前新增 `CampusQueryOperation.current?.check()`，分页循环不再能绕过
  总预算形成孤立长超时。
- `fetchCourseChangeRules`（调课多跳）：已有 `read` 包裹，嵌套调用经新桥接
  同时受内外层约束。
- 非幂等写请求：第二课堂报名网关（`second_classroom_enroll_gateway.dart`）
  不经 `CampusQueryOperation.read`（无切网重放路径），`_inFlight` 按
  （账号、会话修订、活动）去重，429 返回 `retryLater` 交还调用方，无自动
  重发；既有测试 “lost response cannot trigger repeated POSTs”、
  “429 is a retryable refusal without a pending record”、
  “concurrent callers share the same transaction” 已钉住零重发。
  成绩/课表的 POST 为查询语义（`postZhengfangQuery`），重放安全。

**反例测试**（`test/core/network/campus_query_operation_test.dart`，新增 4 例，
修复前全部失败、修复后全部通过）：

1. 嵌套 read 在内层 cancelToken 取消后立即终止，且外层操作仍可继续使用；
2. 嵌套 read 在外层总时限到期时同步终止（fakeAsync 控制 25s deadline）；
3. 嵌套 read 的内层失败不消耗外层重放预算；
4. 已取消的内层令牌让嵌套 read 立即失败并透出取消原因。

## 2. AcademicAuthGuard 异常语义收口

**问题**：`queryDirectFirst` 将三类语义不同的失败统一改写为
`RouteFailure(webVpnGatewayFailed)`：路由重放预算耗尽、CAS 换票的全部失败
种类、WebVPN 重试仍命中登录页。

**修复**（`lib/core/auth/academic_auth_guard.dart`）：

- 路由重放预算耗尽 → `AcademicAuthRecoveryPendingException`（有界恢复语义，
  与认证声明耗尽的既有行为一致），不再是网关故障。
- CAS 换票失败按 `AuthFailureKind` 分派：
  - 背压 / 服务端限流 / 熔断 → `AcademicAuthRecoveryPendingException`，
    保留服务端 `Retry-After` 与熔断节奏；
  - CAS / 教务会话过期 → 清除路由粘性后抛出调用方传入的过期异常；
  - `staleOperation`（代际/身份退休）→ 抛出过期异常；
  - 协议解析 / 登录页误分类 / 会话未保持 → `CasProtocolException`；
  - 其余真实网络层/网关错误 → 保留 `webVpnGatewayFailed`。
- WebVPN 重试仍命中登录页 → 抛出过期异常，不再是网关故障。
- 用户取消（`CancelToken`）与代际退休（`NetworkEpochChanged`）经由既有
  `epoch.check()` / `allowFailureTranslation` 路径原样传播，未新增改写。
- 切网不清除有效 TGC、不清除服务端退避：`AuthRateLimiter.observeNetworkAuthority`
  仅重置“可重试网络失败”桶，429/503 退避与熔断跨代际保留（由
  `campus_network_controller_test.dart` 既有用例持续覆盖）。

**反例测试**（`test/core/auth/academic_auth_guard_test.dart` 新增
“queryDirectFirst gateway-path failure semantics” 组，共 11 例）：

- 路由重放预算耗尽 → pending，而非 webVpnGatewayFailed；
- `serverRateLimited` / `autoRecoveryCircuitOpen` / `localBackpressure` → pending；
- `dnsOrConnectionFailed` / `serverError` → 仍为 webVpnGatewayFailed（真实网关语义）；
- `casSessionExpired` / `academicSessionExpired` / `staleOperation` → 透出过期异常；
- `protocolParseError` → `CasProtocolException`；
- 换票成功后 WebVPN 重试仍 901 → 透出过期异常，而非网关故障。

## 3. AcademicCasSsoAdapter 残余状态与影子代际收口

**问题**：适配器经 `networkGenerationProvider()` 维护第二套物理代际计数，
与 `NetworkEpoch` 并存形成影子真源；`_hopTimeout`（10s）不受外层操作预算
封顶。

**修复**：

- `lib/core/network/network_epoch.dart`：新增稳定观测代际
  `NetworkEpoch.observation` 与 `observeGeneration()`；仅当控制器观测到
  更新的原生代际时推进，跨 epoch 替换保持身份比较有效。
- `lib/core/network/campus_network_controller.dart`：`observeNativeGeneration`、
  `_publishEpoch`、`debugReset` 三处同步观测代际，单一真源。
- `lib/core/auth/academic_cas_sso_adapter.dart`：
  - `networkGenerationProvider` 改为可选测试注入点（保留兼容），默认走
    `NetworkEpoch.observation`；
  - `_currentProxyIdentity` 与 `isCasCurrent` 比较改用观测代际与
    `CasAuthBroker.networkGeneration.id`，切网、登出或身份修订变化后
    过期代理会话状态立即失效，绝不复用；
  - 新增 `_cappedHopTimeout`：嵌套于外层操作时单跳超时取
    `min(10s, 操作剩余预算)`；`defaultBudget`（20s）原有
    `limitDeadline` 封顶保持。

**反例/回归测试**：

- `test/core/network/campus_network_controller_test.dart`：断言共享观测代际
  随原生快照 0→1→2 演进（替代旧 `networkGenerationProvider()` 断言）。
- `test/core/auth/academic_cas_sso_adapter_test.dart`：provider 注入兼容用例
  全数保留；single-flight 合并测试从 2 并发加强到 **100 并发**：100 个并发
  教务会话请求仅产生 1 次底层换票，且全部共享同一 receipt。

## 4. 卫生项与验证

- `packages/campus_engine_channels/.../CampusEngineChannelsPlugin.java`：
  `onDetachedFromEngine` 判空防御——局部变量先接管再执行，避免重复 detach
  或空引用。
- “Temporary test directory still busy”：Stage A 已在
  `auth_operation_coordinator` 补上可等待持久化屏障，本轮广域回归
  （1072 项）未再出现。
- 本地验证：`python tools/verify.py --profile full --expected-sha <本提交>
  --report build/verification/stage-b-final-<本提交>.json`。本提交即被验证
  提交；机器可读报告与原始日志以该路径为准，本文不重复誊写计数。

## 验证汇总（本提交）

- 广域定向回归：`test/core/auth`、`test/core/network`、`test/features/schedule`、
  `test/features/grades`、`test/features/my` 共 **1072 项全部通过**（串行）。
- 静态分析：改动文件 `flutter analyze` 零问题。
- 完整 full profile 结果：见 `build/verification/stage-b-final-<SHA>.json`。

## 剩余缺口

- 真实校园网 / VPN / WebView / WorkManager 真机验收仍为 `NOT_RUN`（无设备）。
- Phase 1/2 联合 Go 与后续架构决策待 Neon 网页端复核。

## 后续修复：登出快照用例在 CI 的确定性失败（`705d65cd`）

本提交（`c1b490d7`）的云端 Verify Gate 在 shard 4 失败，且 `65e58893` 上
重跑两次同样败于同一条既有用例
`my_page_test` · 「a failed logout step is reported honestly with retry while
later steps still run」（889/1、918/1，其余 10 个 job 全绿）。异常正文在
CI 日志管线上不可达（verify.py 只转发 `error` 事件，pub get 与
“Test failed” 之间无任何输出），因此按项目既有规则定位并修复：

- 根因一：`initLogoutStage` 用真实 `Directory.systemTemp` 临时目录驱动
  `AuthRecoveryStateStore` 落盘，`_settleLogout` 再用 `runAsync` + 真实
  20ms 延时去赌磁盘 IO 在预算内完成——正是 `docs/agents/testing.md` 明文
  禁止的负载敏感模式（本地 Windows 全过、Linux CI 必挂）。
- 根因二：登出重试路径经 `WebViewCookieBridge.flush` 挂 5s 超时定时器，
  `pumpAndSettle` 不推进纯定时器，收尾时报「A Timer is still pending」。

修复：`AuthRecoveryStateStore` 增加 `debugDisableFileLock` 测试缝（与
`AuthSessionPersistence` 同款，生产恒 false）；测试改用
`InMemoryFileIo` + `debugDisableFileLock`，`_settleLogout` 去掉
`runAsync` 改纯假时钟 `pump`；`InMemoryFileIo` 补齐
`File.rename/renameSync` 以支持 `AtomicJsonFile` 的临时文件 + rename
发布；注入 `WebViewCookieBridge.debugBackendOverride` 替身消除残留定时器。
`my_page_test.dart` 45 项由 17s 降至 7s，且不再依赖机器负载。

验证（`705d65cd`，full profile）：checks / flutter 4420 / android 53 /
native / feedback / telemetry / network-fault 1041 / apk-smoke 全 PASS，
报告 `build/verification/stage-b-final-705d65cd5614e3492320ea655bbd157e71ed68ea.json`。

## Stage B Closure Review · 候选修复

基于 `990006dc`，单线 master 候选，未启动 Stage C。

- 嵌套查询在共享 deadline、trace、重放集合的子 Zone 中执行，独立 token
  转发父级及调用者取消；完成时断开转发并取消子 token。
- 删除物理代际镜像；适配器直接读取控制器，删除 CAS broker 同源比对。
- SSO 预算检查覆盖网关、跳转及身份验证；耗尽时禁止回退 10 秒。
- pending 异常携带类型、限流对象和预算/恢复原因；真实 HTTP 限流路径
  通过限流器已有 buildException 返回真实桶状态，另保留本次 Retry-After。
- 新增或强化 Dio 取消、无显式 token 的 deadline、网络代际、SSO 零请求、
  限流异常语义回归测试。

验证状态：本地 Full Verify、修复前反例复跑与真机验收均 NOT_RUN；
远端 Exact-SHA Verify Gate 待手动 dispatch。未取得全绿前不得关闭 Stage B
或进入 Stage C。当前记录不构成发布授权。
