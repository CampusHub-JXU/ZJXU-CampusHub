# Phase 1 收口与原 Phase 2 合并关闭

2026-12-10 · 集成基线 `b5e646eeacd1e2b157477e3aefa10854f651e58d` · Stage A 实现提交 `be300fbaca5808c974bc94e7afacb77d65587d2d`、`f37f8cb8ad0544fa99b9aad238e3b248c3ab3cd`、`c0e7ba34167c4433333aa1cc4852ac03bc99a812`、`4734a1a37b916ed777abab8b8f2a92f64e9e605d`。

本文是 Gemini Neon 网页端第三轮独立审计和架构决策的交接入口。Stage A 只关闭 Phase 1 P0 阻断项并完成原 Phase 2 的单一物理网络代际收敛。当前为审计候选状态，独立审计和真机验收通过前不能作为发布 Go。

## 当前 Git 与工作树状态

| 项目 | 实际状态 |
|---|---|
| 唯一开发分支 | 本地 `master` |
| 开发工作树 | `F:/Coding/vibecoding/jiaxingdaxue` |
| Stage A 起始 HEAD | `de99f734861dc3bd3c60ffbccfc1c62795f68005` |
| Stage A 最终代码 HEAD | `4734a1a37b916ed777abab8b8f2a92f64e9e605d` |
| 已验证集成父提交 | `b5e646eeacd1e2b157477e3aefa10854f651e58d` |
| 远端跟踪 | `private/master` 为 `de9afe00d87835085613b80d9c2f479721fc3bae` |
| 推送状态 | 未推送，未获得本轮远端推送授权 |
| 新建分支或工作树 | 无 |
| 主分支合并、正式发版、Phase 2、Phase 4 | 均未执行 |

原有工作树全部保留，未删除、重置或改写。

| 原始分支 | 本地 HEAD | 对应私有远端 | 工作树状态 | 与 `master` 的关系 |
|---|---|---|---|---|
| `refactor/phase1-native-transport-and-trace` | `83ab4a49f818ad0ac03bcd9beb3c519b66264170` | `private/refactor/phase1-native-transport-and-trace` 同 SHA | 干净 | Git 未找到共同祖先，不能安全直接合并 |
| `infra/cicd-architecture-refactor` | `a0e9315208883ea857f21f128e42605bae42cb46` | `private/infra/cicd-architecture-refactor` 同 SHA | 干净 | 是 `master` 的祖先，已由线性主线完整继承 |

Phase 1 原始分支与当前主线没有共同提交祖先。主线在集成时按提交内容定向移植了该分支的 4 级网络与原生传输成果，集成点为 `b5e646ee`。直接 merge 会把同一组改动以不同 SHA 再引入并重复冲突，因此本轮继续使用已验证的定向集成结果，不再做第二次跨历史合并。CI/CD 分支本身是 `master` 的祖先，没有待补提交。

保留的原始引用包括 `origin/main`、`private/master`、两个原始开发分支、原始候选提交与 detached baseline `1f480af9`。本轮没有删除或移动这些引用。

## 完整代码变更清单

以下是 `de99f734861dc3bd3c60ffbccfc1c62795f68005..4734a1a37b916ed777abab8b8f2a92f64e9e605d` 的完整 tracked 变更，共 57 个文件。

```text
M android/app/src/main/AndroidManifest.xml
A android/app/src/main/kotlin/edu/zjxu/jxucampushub/CampusHubApplication.kt
M android/app/src/main/kotlin/edu/zjxu/jxucampushub/MainActivity.kt
M android/app/src/main/kotlin/edu/zjxu/jxucampushub/platform/network/CampusDirectTransportChannelHandler.kt
M android/app/src/main/kotlin/edu/zjxu/jxucampushub/platform/webview/WebViewCookieChannelHandler.kt
A android/app/src/test/kotlin/edu/zjxu/jxucampushub/platform/CampusEngineChannelsPluginTest.kt
A android/app/src/test/kotlin/edu/zjxu/jxucampushub/platform/network/SessionImagePublicationTest.kt
M docs/recovery/phase1-neon-rework.md
M lib/app/background_task_dispatcher.dart
M lib/app/campus_background_maintenance.dart
M lib/app/campus_refresh_coordinator.dart
M lib/core/auth/auth_file_lock.dart
M lib/core/auth/auth_operation_coordinator.dart
M lib/core/auth/auth_session_image.dart
M lib/core/auth/auth_session_persistence.dart
M lib/core/auth/automatic_login.dart
M lib/core/auth/cas_auth_broker.dart
M lib/core/auth/cas_routed_access.dart
M lib/core/auth/credential_store.dart
M lib/core/auth/protected_web_entry_preparer.dart
M lib/core/auth/unified_auth.dart
M lib/core/auth/zhengfang_auth_direct.dart
M lib/core/epay100/epay100_gateway.dart
M lib/core/logging/app_logger.dart
M lib/core/logging/request_trace.dart
M lib/core/network/android_direct_http_adapter.dart
M lib/core/network/campus_network_controller.dart
M lib/core/network/cookie_interceptor.dart
M lib/core/network/dio_client.dart
M lib/core/network/proxy_fallback.dart
M lib/core/network/route_gate.dart
M lib/core/network/shared_persist_cookie_jar.dart
M lib/core/notice/notice_sync_service.dart
M lib/core/notice/notice_sync_store.dart
M lib/features/my/my_page.dart
A packages/campus_engine_channels/android/build.gradle
A packages/campus_engine_channels/android/src/main/AndroidManifest.xml
A packages/campus_engine_channels/android/src/main/java/edu/zjxu/campus_engine_channels/CampusEngineChannelsPlugin.java
A packages/campus_engine_channels/pubspec.yaml
M pubspec.lock
M pubspec.yaml
M test/app/background_task_dispatcher_test.dart
M test/app/campus_background_maintenance_test.dart
M test/app/campus_refresh_coordinator_test.dart
M test/core/auth/auth_file_lock_test.dart
M test/core/auth/auth_operation_coordinator_test.dart
M test/core/auth/cas_routed_access_test.dart
M test/core/auth/credential_store_test.dart
M test/core/auth/protected_web_entry_preparer_test.dart
A test/core/auth/stage_a_session_image_test.dart
M test/core/auth/zhengfang_auth_challenge_test.dart
M test/core/epay100/epay100_gateway_test.dart
A test/core/logging/request_trace_test.dart
M test/core/network/android_direct_http_adapter_test.dart
M test/core/network/route_gate_test.dart
M test/core/notice/notice_sync_store_test.dart
M test/features/physical_test/physical_test_service_test.dart
```

## Stage A 完成状态

| 审计项 | 状态 | 结论 |
|---|---|---|
| WorkManager 跨 Engine 原生通道 | PASS | 本地 Flutter path plugin 为每个 Engine 独立注册通道 |
| 后台状态语义 | PASS | 统一为 `success/degraded/failed/retry/skipped` |
| 缺少原生网络快照时静默成功 | PASS | 已移除，网络任务返回 `retry` |
| `AuthSessionImage` 损坏恢复与登出闭环 | PASS | 损坏 fence、无需 Keystore 的撤销墓碑和重新登录路径均有测试 |
| 分域 Cookie 登出一致性 | PASS | 会话锁与 Cookie 事务锁内按 host/path 清理 |
| 锁恢复与文件竞争 | PASS | 稳定 `.guard` sidecar 加 OS 文件锁，无超龄抢锁 |
| 原生 rename 取消契约 | PASS | rename 前取消生效，rename 开始后返回已提交结果 |
| CAS、一卡通异常分类 | PASS | 取消、代际退休、认证失效、协议异常和网关故障独立 |
| TraceContext 贯通 | PASS | 业务、自动登录、通知、一卡通、回退、原生通道和后台入口有关联字段 |
| 单一物理网络代际真源 | PASS | `CampusRefreshCoordinator` 只消费 `usableEpoch` |
| `RouteGate` 网关证明所有权 | PASS | 只依附当前 `NetworkEpoch`，不再使用独立 TTL |
| 完成全量本地验证 | PASS | 最终代码提交干净树 `full` 全 lane 通过，云端 CI 未触发 |
| 真机 WorkManager、Keystore、WebView 验收 | NOT_RUN | 当前没有连接 Android 真机 |

## 1. WorkManager 跨 Engine 与后台状态

### 设计决策

原生通道注册从 `MainActivity.configureFlutterEngine` 的 Activity 专属路径移到本地 Flutter plugin。`CampusHubApplication` 调用 `GeneratedPluginRegistrant`，因此 Activity Engine、WorkManager 独立 Engine 和后续新增 Engine 都按各自 `BinaryMessenger` 获取独立的网络与 WebView Cookie 通道。

每个 Engine attach 时创建自己的 handler，detach 时只释放自己的 handler，不共享 Activity 的 method channel 生命周期。后台纯本地任务仍可无网络执行。网络任务只有在拿到原生快照和通道能力后才能执行，缺快照时明确返回 `retry`。

后台状态契约如下。

| 状态 | 语义 |
|---|---|
| `success` | 当前计划内工作全部完成 |
| `degraded` | 关键本地工作完成，但依赖网络或平台能力的一部分未完成 |
| `failed` | 当前轮发生不可恢复失败 |
| `retry` | 缺少网络快照、通道暂不可用或仍有到期工作 |
| `skipped` | 前台持有网络，或本轮没有到期工作 |

### 改动文件

- `android/app/src/main/AndroidManifest.xml`
- `android/app/src/main/kotlin/edu/zjxu/jxucampushub/CampusHubApplication.kt`
- `android/app/src/main/kotlin/edu/zjxu/jxucampushub/MainActivity.kt`
- `android/app/src/main/kotlin/edu/zjxu/jxucampushub/platform/network/CampusDirectTransportChannelHandler.kt`
- `android/app/src/main/kotlin/edu/zjxu/jxucampushub/platform/webview/WebViewCookieChannelHandler.kt`
- `packages/campus_engine_channels/pubspec.yaml`
- `packages/campus_engine_channels/android/build.gradle`
- `packages/campus_engine_channels/android/src/main/AndroidManifest.xml`
- `packages/campus_engine_channels/android/src/main/java/edu/zjxu/campus_engine_channels/CampusEngineChannelsPlugin.java`
- `lib/app/background_task_dispatcher.dart`
- `lib/app/campus_background_maintenance.dart`
- `pubspec.yaml`
- `pubspec.lock`

### 反例测试

- `test/app/background_task_dispatcher_test.dart` · `headless network callback retries absent channel while local alert completes`
- `test/app/background_task_dispatcher_test.dart` · `注册项 $failing 抛错后其余项仍执行`
- `test/app/campus_background_maintenance_test.dart` · `partial wakeup reports degraded and leaves missing network work due`
- `test/app/campus_background_maintenance_test.dart` · `offline cache alerts do not defer online jobs until another hour`
- `test/app/campus_background_maintenance_test.dart` · `failed sibling retries without repeating successful jobs`
- `test/app/campus_background_maintenance_test.dart` · `host resume mid-wakeup leaves remaining network jobs due`
- `test/app/campus_background_maintenance_test.dart` · `simultaneous triggers share a single maintenance run`
- `android/app/src/test/kotlin/edu/zjxu/jxucampushub/platform/CampusEngineChannelsPluginTest.kt` · `each engine attaches and detaches its own channel set`

## 2. AuthSessionImage 生命周期与异常恢复

### 设计决策

会话镜像以一个受 OS 文件锁保护的稳定 `.guard` sidecar 串行化跨 isolate 和跨进程访问。锁文件不再靠年龄判断是否可抢，崩溃后由内核释放锁。Windows 对 `ERROR_SHARING_VIOLATION` 和 `ERROR_LOCK_VIOLATION` 做有界等待，POSIX 使用 `flock`。

镜像 JSON 损坏时写入稳定的 `@invalid-image` fence。后续读取会拒绝旧 safe-storage 身份复活，显式登出仍可写 `revoked:<epoch>` 墓碑。墓碑不依赖能被解密，因此 Keystore 删除失败、密钥失效或损坏 JSON 都不会造成登出死锁。

显式登出和条件撤销在会话文件锁与 Cookie 事务锁中执行。Cookie 按认证域、host 和 path 过滤，只撤销目标镜像对应范围，不误删其他域。旧版 safe-storage key 的删除失败被记录为降级，但撤销墓碑仍提交。

Android 发布契约以同目录 `rename` 为线性化点。rename 前取消会拒绝暂存镜像。rename 已开始后，取消不能把已经提交的文件报告成撤销，结果返回 `SessionImagePublication` 的已提交状态。Keystore 和文件 I/O 不占用 Flutter 主线程。

人工登录持有窗口的持久化写入按域串行跟踪。释放最后一个持有时先取消续租 Timer，再等待已启动的写入排空，最后写结束状态。若排空期间出现新的持有者，旧释放不得清除新持有窗口。这样既避免快速 acquire/release 的迟到写入复活旧 TTL，也让测试和进程退出在真实 I/O 完成后再清场。

### 改动文件

- `lib/core/auth/auth_file_lock.dart`
- `lib/core/auth/auth_operation_coordinator.dart`
- `lib/core/auth/auth_session_image.dart`
- `lib/core/auth/auth_session_persistence.dart`
- `lib/core/auth/credential_store.dart`
- `lib/core/auth/unified_auth.dart`
- `lib/core/auth/zhengfang_auth_direct.dart`
- `lib/core/network/shared_persist_cookie_jar.dart`
- `lib/core/network/cookie_interceptor.dart`
- `lib/core/network/dio_client.dart`
- `lib/features/my/my_page.dart`

### 反例测试

- `test/core/auth/auth_file_lock_test.dart` · `legacy crash marker cannot block the OS-owned lock`
- `test/core/auth/auth_file_lock_test.dart` · `a second isolate cannot evict a live holder or open a separate inode`
- `test/core/auth/auth_operation_coordinator_test.dart` · `manual release drains pending hold persistence before ending`
- `test/core/auth/stage_a_session_image_test.dart` · `native cancellation before rename wins and after rename commits`
- `test/core/auth/stage_a_session_image_test.dart` · `corrupt image blocks legacy identity and supports logout then login`
- `test/core/auth/stage_a_session_image_test.dart` · `cookie revocation is scoped and survives persisted corruption`
- `test/core/auth/credential_store_test.dart` · `corrupt envelope fails closed instead of resurrecting`
- `test/core/auth/credential_store_test.dart` · `legacy retirement continues when Keystore deletion fails`
- `test/core/auth/zhengfang_auth_challenge_test.dart` · `logout during submit must not write success metadata`
- `test/core/auth/zhengfang_auth_challenge_test.dart` · `a winning newer session is not revoked by a stale submit`
- `test/core/auth/zhengfang_auth_challenge_test.dart` · `同账号重登推进 epoch：旧撤销 no-op，内存与 disk envelope 保留`
- `test/core/auth/zhengfang_auth_challenge_test.dart` · `跨 isolate 换号 B：旧撤销 no-op，B 的 disk envelope 保留`
- `test/core/network/shared_persist_cookie_jar_test.dart` · `two isolates share cookie files with $change during HTTP`
- `android/app/src/test/kotlin/edu/zjxu/jxucampushub/platform/network/SessionImagePublicationTest.kt` · `cancel before replacement rejects the staged image`
- `android/app/src/test/kotlin/edu/zjxu/jxucampushub/platform/network/SessionImagePublicationTest.kt` · `cancel after replacement admits the committed result`

## 3. CAS、一卡通、追踪与 NetworkEpoch

### 设计决策

`CasAuthExpiredException` 只表示有正向证据的认证失效。`CasProtocolException` 表示重定向环、缺 Location、错误票据回调、跨 origin 签票等协议异常。`RouteFailure(webVpnGatewayFailed)` 只表示 WebVPN 网关连接故障或网关登录 bounce。取消、`NetworkEpochChanged`、认证失效、协议异常和网关故障不再互相吞并或改写。

`HeadlessEpay100Gateway` 的启动、RPC 排队和轮询使用同一代际与绝对 deadline 竞速。代际退休后释放当前 WebView、轮询定时器和未发送 RPC。RPC 业务错误、会话身份变化和 WebView 启动失败不再共用一个模糊异常。

`TraceContext` 用 Zone 绑定父关联 ID，跨异步阶段和嵌套 scope 保持同一个父 ID。允许持久化的事件字段只含 stage、status、generation 和 correlation ID。自动登录、CAS 交换、通知同步、一卡通、代理回退、Fake-IP 回退、Android 原生通道和 WorkManager 入口都进入同一关联链。

`CampusNetworkController.usableEpoch` 汇聚原生快照和平台连接事件。`CampusRefreshCoordinator` 已删除独立的 `Connectivity().onConnectivityChanged` 监听，只消费 `usableEpoch`。`RouteGate` 只缓存当前 `NetworkEpoch` 的网关准备证明，epoch 退休即失效，没有独立 TTL 或网络权威状态。

最小诊断日志只有在最小诊断目录已经就绪时才启动批量写盘定时器。日志设施未初始化时事件仍进入有界队列，由后续 `init` 或显式 flush 排空，从而避免测试和早期启动阶段遗留写盘 Timer。

### 改动文件

- `lib/app/campus_refresh_coordinator.dart`
- `lib/core/auth/automatic_login.dart`
- `lib/core/auth/cas_auth_broker.dart`
- `lib/core/auth/cas_routed_access.dart`
- `lib/core/auth/protected_web_entry_preparer.dart`
- `lib/core/epay100/epay100_gateway.dart`
- `lib/core/logging/app_logger.dart`
- `lib/core/logging/request_trace.dart`
- `lib/core/network/android_direct_http_adapter.dart`
- `lib/core/network/campus_network_controller.dart`
- `lib/core/network/proxy_fallback.dart`
- `lib/core/network/route_gate.dart`
- `lib/core/notice/notice_sync_service.dart`
- `lib/core/notice/notice_sync_store.dart`

### 反例测试

- `test/core/auth/cas_routed_access_test.dart` · `CAS protocol failure is preserved and cannot trigger direct fallback`
- `test/core/auth/cas_routed_access_test.dart` · `WebVPN login bounce is a gateway failure without expiring CAS`
- `test/core/auth/cas_routed_access_test.dart` · `gateway preparation preserves an explicit CAS expiry`
- `test/core/auth/cas_routed_access_test.dart` · `网关兑换拒绝 CAS 把网关票据重定向到其他 origin`
- `test/core/auth/cas_routed_access_test.dart` · `持久 epoch 或网络代次变化后拒绝旧兑换并开启新 flight`
- `test/core/auth/protected_web_entry_preparer_test.dart` · `ensureGateway 透传原始 CasAuthExpiredException`
- `test/features/physical_test/physical_test_service_test.dart` · `网关回登录页时按网关失败处理，不发业务请求且保留统一认证`
- `test/features/physical_test/physical_test_service_test.dart` · `网关准备明确认证失效时不改写为网关故障`
- `test/core/epay100/epay100_gateway_test.dart` · `A 在执行且 B 已排队时 logout/invalidate 不死锁，旧 RPC 零发送`
- `test/core/epay100/epay100_gateway_test.dart` · `C900901：绑定缺失，直接失败，不重建，日志不含 msg/body`
- `test/core/epay100/epay100_gateway_test.dart` · `C900903：重建重试，giveUp 才是会话不可用`
- `test/core/epay100/epay100_gateway_test.dart` · `未登录时 call 立即抛会话不可用，不启动 WebView 会话`
- `test/core/logging/request_trace_test.dart` · `async stages and nested scopes keep one parent trace id`
- `test/core/logging/request_trace_test.dart` · `events persist only allowlisted correlation fields`
- `test/core/network/android_direct_http_adapter_test.dart` · `native channel inherits the enclosing trace parent`
- `test/core/network/android_direct_http_adapter_test.dart` · `Fake-IP replay requires explicit pre-send evidence for POST`
- `test/core/network/route_gate_test.dart` · `gateway proof survives elapsed time and is retired with physical epoch`
- `test/core/network/route_gate_test.dart` · `late gateway completion cannot replace an invalidated route`
- `test/app/campus_refresh_coordinator_test.dart` · `foreground reacts once per usable epoch on a non-Android host`
- `test/app/campus_refresh_coordinator_test.dart` · `resume invalidates both the resolver cache and the active route lease`
- `test/core/notice/notice_sync_store_test.dart` · `live OS lock blocks until released`
- `test/app/external_webview_route_test.dart` · `registered service extra stays on CasSession path`
- `test/shared/widgets/unified_auth_protected_webview_resource_test.dart` · `registered service extra does not use getResource`

## 验证与红绿记录

Stage A 使用真实生产组件、Mock Transport、虚拟时间、可控 `MethodChannel`、OS 文件锁、同步屏障、并发竞争和确定性故障注入。测试数据只使用合成账号、Fixture Token、Fixture Cookie 和假票据，没有写入真实账号、密码、Cookie 或 CAS Ticket。

首个实现提交 `be300fbaca5808c974bc94e7afacb77d65587d2d` 的完整本地验证为 **FAIL**。`checks/android/native/feedback/telemetry/network-fault/apk-smoke` 通过，Flutter lane 为 `4398 PASS / 4 FAIL`。失败暴露了旧物理测试把网关 bounce 模拟成 `CasAuthExpiredException`，以及一次 Windows 临时目录清理竞争。

提交 `f37f8cb8ad0544fa99b9aad238e3b248c3ab3cd` 把网关 bounce 和认证失效拆成两条反例测试。第二次完整验证将 Flutter lane 收敛到 `4401 PASS / 3 FAIL`。剩余失败来自 TraceContext 在日志目录未就绪时仍启动 200ms 批量写盘 Timer，两个已注册服务 WebView 测试报 pending timer，另一个计数来自失败测试后的 Windows 临时目录删除竞争。

提交 `c0e7ba34167c4433333aa1cc4852ac03bc99a812` 只在最小诊断目录就绪后启动写盘 Timer。对应 Flutter lane 定向复跑为 **PASS**，计数 `4404 PASS / 0 FAIL / 0 SKIP / 0 NOT_RUN`。

交接提交 `279d71ee56f2ae7eb5d0ffd610d1418749edfea4` 的两次完整本地验证均在 `network-fault` 得到 `1024 PASS / 1 FAIL`，其余 lane 通过。失败输出定位到 `auth_operation_coordinator_test.dart` 的 Windows 临时目录删除竞争。定向重复运行进一步确认，人工登录窗口的 `beginManualHold` 持久化是 fire-and-forget，测试清场可能先删除目录，生产路径也会允许旧 acquire 写入迟到。

提交 `4734a1a37b916ed777abab8b8f2a92f64e9e605d` 增加按域人工持有持久化屏障和确定性反例测试。协调器测试连续 5 次进程级复跑均为 `21 PASS / 0 FAIL`，`network-fault` lane 为 `1026 PASS / 0 FAIL / 0 SKIP / 0 NOT_RUN`。

最终代码提交以精确 SHA 和干净树复跑以下命令。代码提交的机器可读报告保存到 `build/verification/stage-a-final-code-4734a1a37b916ed777abab8b8f2a92f64e9e605d.json`。最终交接提交的调用端使用 `Tee-Object` 将完整原始输出保存到 `build/verification/stage-a-final-<FINAL_SHA>.log`。报告记录的 `sha` 为 `4734a1a37b916ed777abab8b8f2a92f64e9e605d`，`clean` 为 `true`。

```powershell
python tools/verify.py --profile full --expected-sha <FINAL_SHA> --report build/verification/stage-a-final-<FINAL_SHA>.json
```

| Lane | 状态 | 实测汇总 |
|---|---|---|
| checks | PASS | release contract、workflow contract、诊断、格式化、Analyzer 与包 Analyzer 全部通过 |
| flutter | PASS | 4405 PASS / 0 FAIL / 0 SKIP / 0 NOT_RUN |
| android | PASS | 53 PASS / 0 FAIL / 0 SKIP / 0 NOT_RUN |
| native | PASS | AppUpdate、Calendar、Widget 原生测试通过 |
| feedback | PASS | 10 PASS |
| telemetry | PASS | 8 PASS |
| network-fault | PASS | 1026 PASS / 0 FAIL / 0 SKIP / 0 NOT_RUN |
| apk-smoke | PASS | Debug APK 构建成功 |
| fast | NOT_RUN | full profile 不执行 fast lane |

首次、第二次及网络 lane 复验报告均保留在 `build/verification/`，没有被最终 PASS 报告覆盖。最终 `full` 退出码为 `0`。整轮云端 CI 未触发。

## 架构状态供 Neon 接管

```text
物理网络事件
  -> CampusNetworkController.usableEpoch
  -> CampusQueryOperation / CampusRequest 边界
  -> RouteGate（只持有当前 epoch 的网关证明）
  -> CampusDirectTransport 或 WebVPN
  -> TraceContext + 最小诊断事件
```

`NetworkEpoch` 是校园网络代际的唯一传递句柄。`usableEpoch` 是依赖物理快照是否可用的控制器状态。`RouteGate` 的网关证明只是当前 epoch 下的准备缓存，不是网络在线状态。任何新实现不得再引入平级的网络权威、请求执行器或会话代理。

`AuthSessionImage` 的线性化点是原子 rename。登出墓碑由持久 epoch 生成，可以脱离 Keystore 提交。源码中的身份信封和 Cookie 镜像共享同一文件锁与事务边界。条件撤销只能阻止过期结果复活，不能阻止用户显式登出。

后台 Engine 通过 GeneratedPluginRegistrant 获取通道。后台结果必须保留五态语义，缺少快照或通道时必须返回可重试结果。前台与后台共享网络工作时不重复消费 deadline。

## 剩余缺陷与真机缺口

以下项目没有在真机执行，状态为 **NOT_RUN**。

| 场景 | 原因 | 最低验收证据 |
|---|---|---|
| WorkManager 独立 Engine 实际调度 | 当前 `adb devices -l` 无设备 | 后台 Engine attach/detach 日志、通道注册日志和真实网络快照 |
| Activity 销毁后的后台周期刷新 | 无设备 | 锁屏、切后台、进程存活与恢复后的五态结果 |
| Android Keystore 失效或重置 | 只用可控后端和故障注入 | 登出、重新登录、Cookie 分域清理的真实设备日志 |
| Native rename 前后取消窗口 | JVM 测试已通过 | 真实 Android 文件系统、进程终止和重启恢复 |
| Windows 文件锁竞争 | 当前 Windows 单测通过 | 多进程 Office/杀毒软件抢占下的有界重试记录 |
| WebVPN 网关 503 或登录 bounce | Mock Transport 已通过 | 真实 CAS、真实 WebVPN、零业务请求和保留主会话 |
| Headless 一卡通 WebView 退休 | Mock WebView 已通过 | 真实 WebView 销毁、轮询停止和迟到 RPC 零发送 |
| 跨 Engine、跨 isolate TraceContext | 日志关联测试已通过 | 同一 trace ID 在后台、原生通道和服务端日志中的归并 |

非阻断既有债务保持原样。`LibraryService` 与 `FeedbackService` 的 2 条 Feature Dio 警告、AGP 弃用警告和历史视觉预览差异没有在本轮扩大处理。

## 回滚与接管约束

原始功能分支、私有远端分支和工作树均保留。回滚可对 Stage A 提交创建前向 `git revert`，不要删除原始分支。回滚已写入新会话镜像的设备时，先正常退出账号并保留诊断，再由维护者决定是否清理测试安装。正式包数据不能为回滚直接删除。

第三轮审计应直接检查 `master` 的最终 SHA、上述反例测试和完整验证报告。若需要网页端立即核对源码，必须先由维护者授权推送到 `private/master`。
