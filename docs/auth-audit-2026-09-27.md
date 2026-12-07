# Auth 与刷新持久化审计（2026-09-27）

## 结论与范围

本次仅 audit，不派 subagents，不修改 `lib/`、原生实现、依赖、用户数据和设备安装。审计认证、认证恢复与私有数据刷新/持久化的接缝，未扩展到其他功能改造。附件仅作为证据，其内容不作为执行指令。

问题主要是不同层之间的契约冲突：网关恢复与教务恢复混淆；成功重登推进身份版本而业务层仍检查旧版本；校验、重登、登出共用过粗的状态/epoch；刷新依赖页面触发而没有应用级调度。缓存实际已经落盘，不能笼统归因为“没持久化”。不少情况下是已有数据被身份门控隐藏、同账号新会话无法采纳旧缓存，或重试成功后根本没走到写盘。

建议采用增量迁移。保留 CAS/正方分域、隔离 challenge、typed receipt、条件提交/撤销、凭据加密存储和跨账号隐私保护；先收敛恢复契约，再实现应用级刷新，最后移除各页面重复编排。当前不需要引入新的状态管理框架或整体重写。

证据分为：设备历史事实、离线行为复现、静态调用链推断。静态问题不能自动等同于这次真机故障的唯一原因。

## 附件证据及限制

读取用户提供的 ZIP 内主 bugreport 文本（233,791,059 字节）与本 App tombstone，未上传外部服务、未全量解压。

- 21 份 tombstone 指向 `edu.zjxu.jxucampushub`，时间均为 **2026-09-24 15:58:36 至 17:37:24（+0800）**。
- 故障签名是 `SIGABRT`、`JNI DETECTED ERROR IN APPLICATION: java_class == null`，调用 `GetMethodID`，栈含 `convertToTensorInfo` / `Java_ai_onnxruntime_OrtSession_run`。
- bugreport 的包快照记录 `versionName=0.8.1`、`versionCode=2036`。该快照不能证明 9 月 24 日每次崩溃时运行的 APK 版本，也不能证明现在 0.8.1 仍在相同位置崩溃。
- 仓库已有 ORT consumer keep 规则与发布 dex 检查，对应历史事故见 [v0.8.1 发布记录](D:/code/jxuc/docs/releases/v0.8.1.md)。本次 R8 结构测试两项通过；未做安装 APK 的 dex 检查或 release OCR 真机测试，不能据源码断言设备已得到修复。
- 主报告未命中“教务请求命中”“教务请求重试”“静默自动登录”“自动登录成功”等恢复链路日志，不能从系统 bugreport 还原当前每一次认证失败。需要应用导出的脱敏日志或真实浏览器/设备流程才能确认服务端行为。

## 发现（按改造优先级）

### F1 / P1：恢复成功，成绩与考试仍丢弃成功响应，不落盘

**离线复现确认。** [GradesService](D:/code/jxuc/lib/features/grades/grades_service.dart:203) 和 [ExamService](D:/code/jxuc/lib/features/exam/exam_service.dart:222) 在请求前固定 `revision + owner + durableEpoch`。guard 内自动登录真正提交后，[正方 challenge](D:/code/jxuc/lib/core/auth/zhengfang_auth_challenge.dart:416) 会强制推进 revision，持久 epoch 也已推进。

guard 拿真实 receipt 校验并成功重试返回，但是业务层分别在成绩 280 行、考试 309 行执行旧 guard 的 `_ensureGuard`，抛“登录状态已变化，请重新查询”，写盘与变更通知均不会发生。只改 revision 还不够，写盘条件也必须绑定这次恢复所证明的新 epoch。

探针均模拟 `901 → typed commit（同账号新 epoch/revision）→ 200`，验证业务 POST 已执行两次、认证仍 active，但调用抛异常且缓存 storage 为空。实际 OCR/服务器未参与，复现的是跨层契约错误。

课表已经用 [settledRevision + 额外原始查询](D:/code/jxuc/lib/features/schedule/schedule_service.dart:435) 绕过类似问题，形成另一套特殊协议；它在 guard 的成功重试后还可能追加第三次只读 POST。

**改造：** guard 返回 `GuardedResult<T>{response, lease, recovered}`，lease 明确包含 domain、owner、route、revision、epoch、恢复来源。业务层只能用该结果证明的 lease 解析、落盘和通知；期间旁路登录/换号仍必须拒绝。不能靠“当前学号相同就接受最新 revision”放宽保护。课表一起迁移后删除额外查询。

### F2 / P1：网关恢复被当成教务恢复，第二次过期直接撤销，跳过 OCR

**静态调用链确认；通用分支离线复现。** [AcademicAuthGuard._attemptRecovery](D:/code/jxuc/lib/core/auth/academic_auth_guard.dart:329) 在 WebVPN 分支只调用 `ensureWebVpnGatewaySession`。网关 ready 不证明正方 `JSESSIONID` 有效。

当返回 recovered=true 时，guard 进入 [一次重试分支](D:/code/jxuc/lib/core/auth/academic_auth_guard.dart:159)；重试仍过期直接 revoke 并抛出，没有继续 `_attemptSilentAutomaticLogin`。这正是“CAS/网关活着，正方掉登录”需要恢复的场景。

探针以直连 probe=true 复现同一控制流：两次业务 901，自动登录调用次数为 0，最终身份 inactive。WebVPN 实际网关响应需真实环境验证，不能把直连探针当作网关端到端验收。

**改造：** 拆开 route resolution、CAS/WebVPN gateway readiness 和 academic session readiness。正方确认过期后进入单一恢复事务，必要时先确保网关，再登录正方；只有正方业务会话被证明才让等待者继续。将业务重放预算与认证流程预算分开，不无条件增加 POST 次数。

### F3 / P1：busy / cooldown / 瞬时失败也会撤销身份，恢复没有共享等待机制

**busy 终态离线复现；并发后果为静态推断。** [guard 非 committed 分支](D:/code/jxuc/lib/core/auth/academic_auth_guard.dart:201) 除 committed 外统一条件撤销。`busy` 仅表示另一个恢复在进行，`cooldown` 可能是 OCR/网络退避或人工窗口，不能等同于显式用户登出。

[AuthOperationCoordinator](D:/code/jxuc/lib/core/auth/auth_operation_coordinator.dart:346) 同域交换已经运行时返回 busy，不提供同 owner/epoch 的共享 future。首页会并发刷新课表、成绩、考试，多个 guard 可以同时收到过期；后来的 guard 遇 busy 后推进持久 epoch，使前一个 challenge 的条件提交失效。探针直接注入 busy，确认 guard 将内存与持久身份都撤销；未声称探针跑出了所有并发排列。

**改造：** 以 `(domain, owner, expectedEpoch)` 合并同一恢复事务，多个业务等待同一结果。将 expired/recovering/backoff/manualRequired/signedOut 区分。明确过期可禁止网络使用，但不要把恢复暂不可执行直接当成“忘记 owner 的登出”。显式登出/换号仍立即撤销、取消、隐藏旧数据，不能让用户登出后被自动登录复活。

### F4 / P1：普通 CAS 校验递增持久 epoch，缓存却按 epoch 精确匹配

**离线复现确认。** [UnifiedAuthService._validateSessionInner](D:/code/jxuc/lib/core/auth/unified_auth.dart:347) 校验成功调用 `AuthSessionPersistence.commit`。[commit](D:/code/jxuc/lib/core/auth/auth_session_persistence.dart:152) 每次写 epoch+1，即使没有真实凭据登录。[私有缓存](D:/code/jxuc/lib/core/cache/private_cache_store.dart:32) 要求 owner 与 epoch 都匹配；[校园卡](D:/code/jxuc/lib/features/campus_card/campus_card_service.dart:133) 观察到 epoch 变化会清缓存。

探针确认一次 CAS 200 非登录页校验使 durable epoch+1，而内存 sessionRevision 不变。这还形成“持久身份更新，页面无身份变化信号”的不一致。“我的”会测活、网关也会测活，因此这是正常交互就可触发的路径。

**改造：** probe 只读，返回 evidence / lastValidatedAt，不能制造新登录提交。真实登录/撤销才推进 session epoch。进一步明确缓存的归属授权版本与网络会话版本是否需要分离：同一账号完成真实重新认证后，可在明确的缓存策略下恢复本账号旧快照并标 stale；绝不能跨账号或显式登出展示，也不能直接去掉 epoch 校验。

### F5 / P1：两域校验对同一个 HTTP 500 给出相反错误结论

**两条均离线复现。** [正方 validateSession](D:/code/jxuc/lib/core/auth/zhengfang_auth_webvpn.dart:409) 只识别少数登录跳转/HTML，其他响应直接 return true，所以 500、901、未知页面可能被当作 active。[CAS validateSession](D:/code/jxuc/lib/core/auth/unified_auth.dart:319) 则把所有未满足成功启发式的响应作为 inactive 并全局 revoke，500 因而清身份。

这会制造“教务看着已登录但业务无效”“校园服务暂时错误却整个账号掉线”。现有 guard 又把所有 302/303/401/403 一律作为认证过期，未区分可信登录目标和明确权限拒绝，具体服务器含义需抓真实响应核实。

**改造：** 标准化 probe 三态或 sealed result：只有已认证正向证据才 active，可信登录 bounce/明确认证失效才 expired，5xx/连接问题/未知协议是 unavailable/unknown，403 权限拒绝按端点契约识别。页面测活用只读 probe；业务过期统一交给恢复 manager。“我的”当前 [默认有撤销副作用的测活](D:/code/jxuc/lib/features/my/my_page.dart:144) 绕过恢复，服务再因 `!isLoggedIn` 提前返回，也会失去触发 guard 的机会。

### F6 / P1：15 分钟 TTL 没有对应应用级自动刷新；登录恢复没有刷新闭环

**静态接线确认。** 全 `lib/` 搜索 `Timer.periodic` 仅看到 epay token 等待轮询，未发现学业数据周期调度。成绩/考试 15 分钟只是 `isCacheFresh` 的读取判断，TTL 到期本身不会发请求。

[resumed 接线](D:/code/jxuc/lib/main.dart:144) 只调后台任务前台兜底/日历/widget；[后台 dispatcher](D:/code/jxuc/lib/app/background_task_dispatcher.dart:114) 只覆盖通知、电费、二课，没有成绩/考试/课表。暖启动 [unawaited 自动登录](D:/code/jxuc/lib/app/app_bootstrap_controller.dart:153) 与私有缓存恢复/首页初次抓取不是同一事务。首页认证事件 [统一认证只采用内存投影，教务仅刷新课表](D:/code/jxuc/lib/features/home/home_page.dart:181)，未统一补查成绩、考试、余额。

进一步，[首页余额](D:/code/jxuc/lib/features/home/home_page.dart:293) 只要缓存非空就 return，而 [协调器 cachedCampusCardBalanceText](D:/code/jxuc/lib/features/home/campus_snapshot_coordinator.dart:95) 读取的是可见缓存，没有 stale 判断，因此走到这个入口也可能永远用旧余额。

**改造：** 在 app 层增加一个 RefreshCoordinator，由启动本地状态就绪、恢复完成、resumed、网络恢复、前台 due timer、用户强刷触发。每个资源根据自己的 TTL/上次成功时间判断 due，统一调用 repository，不再由页面拼装认证与更新。后台任务不能被当作精确分钟定时器，也继续遵守当前“后台不自动登录”约束。

### F7 / P1：模式是共享可变状态，成绩/考试闭包固定旧 Dio 却重建新 URL

**静态确认。** [成绩](D:/code/jxuc/lib/features/grades/grades_service.dart:247) 与 [考试](D:/code/jxuc/lib/features/exam/exam_service.dart:266) guard 外捕获 `academicDio`；请求闭包内又读取当前 mode 构造 URL。恢复可能切 mode，使旧 direct Dio 携带 direct jar 请求 WebVPN URL，或反向错配。

[ZhengfangAuth.academicDio](D:/code/jxuc/lib/core/auth/zhengfang_auth.dart:267) 随 `_mode` 选择不同 Dio/jar；[setMode](D:/code/jxuc/lib/core/auth/zhengfang_auth_direct.dart:5) 即使设置相同 mode，也失效 challenge 并 notify。重复网关 ensure 因而可能打断人工/自动 challenge。“我的”监听 notify 再测活，也放大重复探测。

**改造：** 每次请求冻结 `AcademicTransport{mode, dio, jar, origin, identityLease}`，URL/Referer/client 同取此对象；恢复后用新 transport 重试。不再让其他 CAS 服务通过全局教务 mode 改变学业请求。过渡期至少同时重取 client + URL，并让重复 setMode 幂等。

### F8 / P2：自动正方登录没有手动登录的选路与网关前置步骤

**静态确认。** [AutomaticLoginService._exchange](D:/code/jxuc/lib/core/auth/automatic_login.dart:231) 直接 prepare 正方 challenge，[prepare](D:/code/jxuc/lib/core/auth/zhengfang_auth_challenge.dart:16) 读取当前 `_mode`。冷启动 `_mode` 默认 direct；[restoreSession](D:/code/jxuc/lib/core/auth/zhengfang_auth_direct.dart:235) 仅恢复身份，没有选路。手动 UI 则 [检测直连→WebVPN→确保网关](D:/code/jxuc/lib/shared/widgets/login_widget.dart:165)。因此“手动能登，自动失败”存在两套编排原因。

暖启动 CAS/academic 自动尝试互不等待，WebVPN 下正方需要网关时也没有显式依赖 CAS 恢复完成。guard 的 direct 分支虽然得到 resolver=direct，却不显式用该 mode 的 transport probe，而 validateSession 继续读取全局 mode。

**改造：** 自动与手动共用同一个 LoginFlow，只替换 captcha solver（OCR / 人工），统一目标选路、网关依赖、预算、取消、提交。不要仅持久化旧网络模式掩盖网络变化。

### F9 / P2：人工持有窗口、明确身份失败暂停、前台取消部分停留在 API/注释

**静态调用点检查确认。** `beginManualAttempt/endManualAttempt` 与 `recordIdentityFailure` 在生产 `lib/` 中只有定义/内部转发，没有 UI/真实结果的调用点。人工输入验证码期间仍可能被自动 challenge 取代；服务端明确凭据失败未接到三次暂停计数。

[自动交换结果](D:/code/jxuc/lib/core/auth/automatic_login.dart:42) 只保留 receipt/OCR 未识别，丢弃 `LoginFailure.kind`；失败默认记 transient/unknown。[AutomaticLoginService.attemptWithReceipt](D:/code/jxuc/lib/core/auth/automatic_login.dart:137) 接受外部 `cancelToken` 但没把它关联到 coordinator 的 token。生命周期监听只让日历 inactive，自动认证没有生命周期闸门/取消连线；不能将“由主 isolate 发起”等同于“全程仅前台”。

**改造：** 真实失败 typed result 传到单一 ticket 终态记录点，仅明确服务端凭据拒绝才累计 identity failure。人工 UI prepare 前持有域级租约，关闭/成功/失败释放；协调器负责对已运行自动事务取消或让位。外部取消与生命周期取消贯穿选路、Dio、OCR 后提交检查，不能仅丢弃 Future。

### F10 / P2：成绩/考试 inflight 没有绑定 owner/revision/epoch

**静态确认。** 两服务 `_onAuthChanged` 比较 `(account,isLoggedIn)`，同账号重登会被直接忽略；跨账号变化也只清缓存，不失效 `_inFlight` / `_latestGeneration`。join 条件只检查 generation 和 force，因此新身份请求可能 join 旧身份 future，再因旧 guard 抛错。

这与校园卡已有 [身份变更失效 inflight](D:/code/jxuc/lib/features/campus_card/campus_card_service.dart:109) 的处理不同。

**改造：** inflight key 包含 owner、session lease、查询参数、必要的刷新优先级。恢复事务的订阅者与旁路身份变更区分；换号/显式登出取消旧数据任务，不能让新账号 join 旧任务。

## 建议的职责划分

| 责任 | 改造后的唯一职责 | 从这里移出的逻辑 |
|---|---|---|
| AuthSessionState / Store | 分域保存可信 owner、显式撤销授权、session epoch、状态；条件读写 | HTTP、页面弹窗、业务缓存 |
| AcademicSessionManager / CAS manager | 有证据的 probe、依赖网关的单次恢复、共享等待、typed lease、人工/OCR 登录 | 成绩/考试/课表刷新、数据展示 |
| AcademicTransport / guarded request | 一次请求固定路由/client/jar/lease；显式可重放的读取请求有界重试 | 任意 POST 全局自动重放、共享 mode 隐式变更 |
| 各数据 repository | owner 范围快照、查询解析、去重、成功落盘、data revision 通知 | OCR、登录弹窗、应用生命周期计时 |
| app RefreshCoordinator | 启动/resumed/恢复完成/网络恢复/due/强刷触发，独立资源失败隔离 | Widget 私自计时、网络层全局认证重试 |
| 页面 | 订阅快照、渲染状态、发用户意图 | 直接撤销身份、拼装认证依赖、重复拉取协调 |

可以继续用现有 ChangeNotifier/ValueNotifier 和 setState；应用层依赖 features/core，core 不反向 import app/features。

## 对“每隔 x 分钟更新，失败不要直接变 --”的具体策略

1. **数据状态与 auth 状态分开。** 快照包含 owner、payload、updatedAt、dataVersion；刷新状态包含 refreshing/stale、lastAttemptAt、lastSuccessAt、lastError、nextEligibleAt。`--` 只代表没有可展示数据，不能同时承担网络失败、空结果、认证恢复、账号退出四种含义。
2. **展示策略必须明确。** 当前可信 owner 未变、自动恢复中或临时网络失败时，按经批准的缓存授权策略展示该 owner 旧快照 + 时间/状态。用户显式登出/切账号立即隐藏；身份不可证明仍失败关闭。改变现行“active 才展示”的策略时要同步 AGENTS/安全文档与隐私测试，不能偷偷放宽 getter。
3. **TTL 与定时调度分开。** 保留各资源合理的 freshness；应用前台按 due time 调度，x 可配置。可用成绩/考试 15 分钟、余额 5 分钟作为初始现有基线，课表单独配置，不把所有资源与认证都每 x 分钟重新登录。
4. **先落盘，再发布成功快照。** 解析成功 + lease 当前 + storage 成功才更新 lastSuccessAt、通知页面/widget。落盘失败单独报告“读取成功但未保存”，不能默称持久化成功。网络/认证暂不可用不覆盖 lastGood。
5. **重启恢复。** 先恢复可信身份授权，再恢复该 owner 缓存与调度 metadata；恢复完成重新计算 due。自动登录成功必须有一次刷新完成事件，不能止于打印 committed。
6. **后台范围保持现状。** 主引擎 inactive 时停止新增自动登录和前台 timer；后台按已有任务读盘/检查，认证过期记 waitingForForeground。锁/epoch 保护保留，不宣称 PersistCookieJar 跨 isolate 已原子化。

## 建议实施顺序与验收

### 第一批：先修正确性，控制影响面

- 修 F1：guard 返回恢复后的 lease，成绩/考试按该 lease 落盘；课表跟进移除第三次查询。
- 修 F2/F3：网关与正方会话分层，同域恢复共享 future，busy/cooldown 不进行竞争性全局撤销。
- 修 F4/F5：probe 无提交/撤销副作用；统一错误分类，5xx unknown，不把权限拒绝当凭据过期。
- 修 F7/F10：client+URL 同一 transport，inflight 真正按身份与查询归属。

验收核心链：`业务901 →（必要时网关）→ 一次正方登录 → 重试成功 → 新lease落盘 → 页面更新 → 进程重启恢复`。同时验证恢复期间 A→B、同账号旁路重登、显式退出的旧任务不能写入/撤销新会话。三个并发业务只产生一份认证交换。

### 第二批：形成刷新闭环

- app 级 RefreshCoordinator 接上启动、resumed、恢复完成和前台 due timer。
- 修余额有缓存就永久短路；统一 stale 展示与明确的隐私授权。
- 页面改为订阅快照，逐个删除重复的 init/authChanged/routeReturn 拉取；保留用户强刷入口。

验收：不进入成绩/考试页也能在 due 后抓取；短暂断网保持旧快照；恢复网络/认证后补查；成功后重启可读；后台写入后前台按资源 reload。不要以“Timer 已建”“任务已注册”代替实际 updatedAt、storage 与画面证据。

### 第三批：统一手动/自动 LoginFlow 与可诊断性

- 修 F8/F9：共享选路/网关前置、人工租约、明确身份失败分类、生命周期取消。
- 日志以 operationId 关联 `trigger → probe → recovery outcome → request replay → cache commit → snapshot revision`，只记枚举与时间/状态，不记密码、Cookie、captcha 答案、ticket、完整业务载荷。
- 真校园流程按 direct/WebVPN、CAS active/expired × academic active/expired、OCR失败/凭据明确错误/5xx/网络切换逐格验收。真实页面与 Cookie/Session 判断按仓库规则用 Chrome DevTools 抓取；本次未用摘要代替抓包，也未提交真实登录。
- release OCR 验收需要确认所测 APK、签名与 dex，使用可丢弃设备/隔离包验证；不要为测试卸载或重装用户数据设备。

## 本次验证

临时离线探针 [temp/auth_audit_probe_test.dart](D:/code/jxuc/temp/auth_audit_probe_test.dart) **断言当前错误行为存在**，不是修复后的正确性测试，不应直接作为长期产品回归测试提交。

7 个探针全部确认：成绩恢复后丢结果、考试恢复后丢结果、正方 500 判 active、busy 使 guard revoke、CAS普通校验递增 epoch、probe活跃但重试过期跳过自动登录、CAS 500 撤销身份。

串行运行探针 + 现有 academic guard、grades service、exam service 与 OCR R8 keep 两项结构检查，总计 **91 项通过**。这说明旧单点回归仍绿，不说明真实端到端健康。

命令：

```text
D:\flutter\bin\flutter.bat test --no-pub --concurrency=1 --reporter=expanded temp/auth_audit_probe_test.dart test/core/auth/academic_auth_guard_test.dart test/features/grades/grades_service_test.dart test/features/exam/exam_service_test.dart test/structure/ocr_r8_keep_rules_test.dart
```

临时探针已格式化，针对该文件的静态分析通过（No issues found）。它保留在 temp/，显式豁免测试钩子在正式 test/ 目录外使用的 lint，避免把“断言缺陷存在”的探针混入长期产品测试。未运行全量测试、未构建/安装应用、未声称校园网/真机/后台 Cookie 并发验收完成。

## 修复落地（0.8.2）

认证恢复与业务缓存之间改为显式传递响应身份版本；成绩/考试恢复后的 200 响应可按真实 receipt 的 epoch 落盘，课表删掉额外第三次 POST。教务恢复与自动交换按身份共享在途事务，busy/cooldown/临时失败保留身份；WebVPN 网关与正方会话分别验证。CAS 探测不推进身份 epoch；两域 500 为 unknown；403/未知重定向不作为教务登录失效。

新增主引擎前台刷新协调器，暖启动就绪、登录完成、网络恢复与 resumed 补查，每分钟检查现有资源 TTL；成功由各业务服务落盘并通知首页/组件。首页校园卡旧缓存不再短路到期刷新，失败仍显示最后成功值。业务请求每次重试重新同步取当前 Dio 与 URL，身份变化的在途请求不跨 owner/revision 复用。

人工验证码页面接入前台互斥租约；自动交换保留可靠失败分类并只条件记一次失败，前后台转换取消自动登录传输和迟到 OCR 提交。仍保持后台不自动登录、私有缓存 owner/epoch 校验、OCR R8 保留与 release dex 门禁。

设备真实校园网络、Android CookieManager 和服务端只读 POST 幂等性仍须逐目标验收；离线测试与发布构建不替代该验收。没有把 bugreport 中历史 ORT tombstone 当作本次 Dart 修复的 runtime 成功证据。
