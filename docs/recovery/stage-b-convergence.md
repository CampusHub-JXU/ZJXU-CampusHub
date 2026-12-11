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

## 收口修复回归与反例覆盖（`28d7acbf` / `1a138250`，本提交）

上节「NOT_RUN」记录的是 `990006dc` 时点状态；本节记录本提交时点。
四项收口修复各对应确定性反例（缺陷行为驱动的回归测试，随 `28d7acbf`
落地）；本提交工作区对全部承载测试复跑通过，确认 `1a138250` 无回归：

| 收口修复 | 确定性反例（驱动被修复的缺陷路径） | 承载测试 |
| --- | --- | --- |
| 嵌套查询子 Zone：共享 deadline/trace/重放集合、取消转发、完成后断开 | 内层 CancelToken 取消 → Dio 请求被取消、迟到响应被围栏、父 Zone 不受影响；无 token 读命中外层 25s deadline 且子 token 被取消 | `campus_query_operation_test.dart` 新增 2 例 |
| 删除物理代际镜像，适配器直读控制器代际 | 代际推进后 `hasVerifiedProxySession` 变 false 且 `networkGeneration` 递增；控制器 epoch 断言取代 observation 镜像 | `academic_cas_sso_adapter_test.dart`、`campus_network_controller_test.dart` |
| SSO 预算覆盖网关/跳转/身份，耗尽禁止回退 10s | 网关耗掉 26s 预算 → TimeoutException，且 CAS/academic 请求日志均为空（零请求） | `academic_cas_sso_adapter_test.dart` 新增 1 例 |
| pending 异常携带 kind/rateLimit/reason/retryAfter；真实 HTTP 限流放真实桶 | `route_replay_budget_exhausted` 原因、rateLimit 同实例、45s retryAfter；429 路径断言 `rateLimit.retryAfter` | `academic_auth_guard_test.dart` |

本地复跑（本提交工作区）：上述四个测试文件共 **70 项全部通过**
（`flutter test`；原始日志 `build/stage-b-targeted-tests.log`，构建目录不入库）。
修复前代码上的反例必挂性由缺陷语义与上节评审记录确立，本提交未另行回溯
执行，特此注明以免高估证据边界。

全量验证闭环另检出并修复一处 Stage B 收口提交（`28d7acbf`）引入的静态
分析告警：`academic_cas_sso_adapter_test.dart` 的 429 用例对同一 `result`
连续两次 `as AcademicCasSsoFailure`，第二处触发 `unnecessary_cast`，导致
`flutter analyze` 退出码 1（首轮 full 验证 checks lane 的唯一失败项，其余
lane 全绿）。已改为单次 cast 断言；修复后四个定向测试文件复跑仍 70/70
通过。

## 公私仓 LICENSE 污染根因与防护（本提交）

**根因**：`5273c864`（v1.2.2+2072 发版）将私有历史压缩落入公开仓时，用私有仓
"All Rights Reserved" 版 `LICENSE`（blob `b887ba7f`）覆盖了公开仓 GPL-3.0 文本，
该状态一直延续到公开仓 `38a681f3`。仓库中不存在自动化 private→public 树同步
脚本，污染经人工发版提交进入；`tools/sync_update_policy.sh` 仅写 R2 更新策略，
与本向量无关。

**防护层**（全部由契约/静态测试钉死，不依赖人工记忆）：

1. `tools/release_contract.py` 新增 `public-license` 校验：公开树根 `LICENSE`
   必须含 `GNU GENERAL PUBLIC LICENSE` 与 `Version 3, 29 June 2007` 标记，且不得
   含 `All Rights Reserved` 或 `proprietary and confidential`；全树 proprietary
   标记扫描精确豁免门禁自身与测试（`tools/release_contract.py`、
   `tools/test_release_contract.py`）、历史审计与复盘记录（`docs/audit-log.md`、
   `docs/recovery/`）及三个第三方署名文件（`NOTICE.txt`、
   `packages/campus_captcha_ocr/THIRD_PARTY_NOTICES.md` 及其 ONNX Runtime 告知
   书；根 `LICENSE` 由专用强校验覆盖，不参与扫描），其余 README、源码与配置
   一旦混入私有声明仍被拦截；失败仅报告路径、不输出文件内容。
2. `release-promote.yml` 的 "Verify exact-commit CI and baseline policy" 在
   `public-tree` 之后、任何公开仓写操作之前强制运行 `public-license`；
   `tools/check_release_workflow.py` 将该调用钉入强制门元组（删除或绕过即
   挂），并新增 FORBIDDEN 规则：工作流不得出现任何涉及 LICENSE 的拷贝操作。
3. `stage_source`（candidate-build / sign-candidate 共用的唯一跨仓公开树消费
   入口）在 `verify_public_tree()` 后追加 `verify_public_license()`：被污染
   的公开树无法进入候选管线。
4. 公开仓自身 CI 运行 `tools/verify.py` checks（`GITHUB_REPOSITORY` 为
   `CampusHub-JXU/ZJXU-CampusHub`）时自动执行 `public-license`。
5. 反例验证（确定性，本机已执行）：对本私有仓（LICENSE 为 All Rights
   Reserved）运行 `public-license` 必以退出码 1 失败并报 "Public LICENSE lost
   its GPL-3.0 header marker"，同树 `public-tree` 不受影响仍通过；单元测试
   覆盖 GPL/私有文本正反例、缺 LICENSE、越界标记、扫描失败与豁免名单边界。

**公开仓恢复**：`218d9733`（基于 `38a681f3`）将 `LICENSE` 恢复为 GPL-3.0 原文
blob `f288702d`（自 `5273c864^` 历史核实，35149 字节、首尾完整），仅改动该
文件，已推送 `public/main`；补丁存档 `build/public-license-restore.patch`
（构建目录，不入库）。私有仓 LICENSE 保留 All Rights Reserved，不受影响。

## 最终验证（本提交）

- 本地：`python tools/verify.py --profile full --expected-sha <本提交>
  --report build/verification/stage-b-final-<本提交>.json`；机器可读报告
  为准，本文不誊写计数。
- 云端 Exact-SHA Verify Gate：本提交推送私有远端后手动 dispatch `ci.yml`
  （`expected_sha=<本提交>`）；run ID 与结论以交付汇报为准。
- 真机验收（校园网 / VPN / WebView / WorkManager）：保持 `NOT_RUN`。
