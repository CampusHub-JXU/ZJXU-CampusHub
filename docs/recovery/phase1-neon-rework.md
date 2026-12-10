# Phase 1 Neon 独立审计返工

2026-12-10 · 审计基线 `1f480af9bd85ad4f80720356131c459acf1635d6`。本次提交是复审候选。独立架构审计和人工真机复测均通过前，Phase 1 为 **No-Go**。

## 审计裁决

| 编号 | 基线裁决 | 源码依据与处理 | 验证证据与限制 |
|---|---|---|---|
| P0-1 | CONFIRMED | 原生拒绝经 `AndroidDirectHttpAdapter` 先退休 Dart 句柄。`CampusNetworkController` 分离已观测代际与可用快照。`NetworkEpoch.allowFailureTranslation` 保护认证和路由异常转换边界。 | 同一个考试入口用真实 Guard、换票、选路、原生 adapter，基线失败，候选仅重查一次并保留两域会话。另测先 push、迟到快照、快速切网。 |
| P0-2 | PARTIALLY_CONFIRMED | `AuthSessionPersistence._commitLocked` 原有前后检查，`commitWithIsolatedSession` 原有 `session.networkEpoch`。确认 Cookie 落盘与安全存储信封提交分离，以及 preserveSession 写入分叉。`AuthSessionImage` 统一提交。CAS 换票同时校验依赖的统一认证持久修订。 | 基线磁盘异常残留新 Cookie。候选磁盘故障、切网、取消、子进程在暂存后退出均保留旧镜像。共享 Jar 的跨 isolate 响应竞争有实跑测试。仍须真机验证 Keystore、原生提交边界及登出。 |
| P0-3 | CONFIRMED | `ConnectModeResolver._probeDirect` 与 `WebVpnCompat.probeGatewayFailure` 原各自创建系统 Dio。现在复用 `DioClient.createCampusProbe` 的适配器和代际拦截器，探测不挂认证或 Cookie。原始 302 保留，jwzx 的真实 HTTP 901 证明可达。 | 系统路径被故障注入拒绝时，候选走 campus channel，保留 302 到 WebVPN。901 分类的同一断言基线失败、候选通过。实际物理出口仍需设备复测。 |
| P1-1 | CONFIRMED | `ConnectModeResolver` 负责持久于进程的 origin 路由观察，Guard 迁移业务路由提示至该观察。`RouteGate` 仍持有网关准备证明，证明按身份和路由版本校验，切网时清理。生产限流器从控制器读代际。 | 旧代际路由写回、反向 fallback、跨代际限流单测。网关准备证明仍有独立 TTL，CAS adapter 仍有旧测试注入接口，需复审状态所有权收敛程度。 |
| P1-2 | CONFIRMED | 查询闸门绑定原预算与取消令牌，Android 缺通道及其他平台无替代快照时迅速结束。实验附表与主课表同一只读操作。调课规则、成绩明细进入同一闸门。 | 虚拟时间、双向切网、快速切网、外部取消、缺通道。实验课表和成绩详情同断言红绿。调课多跳和所有嵌套调用的取消预算仍需加强覆盖。 |
| P1-3 | CONFIRMED | 原生在同代际推送 VPN 阻断，并回传尝试代际。Dart 的系统传输回退仍检查取消和代际。Fake-IP 回退仍要求发送前证据。 | `CampusNetworkSelectorTest`、原生通道与 adapter 回归。真实 VPN lockdown 与通道重新注册待设备验证。 |
| P1-4 | CONFIRMED | WorkManager 0.9.3 自建 Engine 缺少 Activity 注册的校园通道。回调先检查原生快照，缺快照即让位，避免读写共享会话。保留 Activity detach 与 Engine destroy 区分。HeadlessEpay 启动及 RPC 绑定 epoch，只作废本代资源。 | 原生多 Engine JVM 和既有 Headless 用例通过。WorkManager 实际调度、没有前台协助时的周期刷新降级、Chromium 重建仍为真机验收项。 |
| P1-5 | CONFIRMED | `CampusQueryOperation` 贯穿查询开始、路由、部分认证、重放与终态，原生 `TraceContext` 继承相关 ID。耗时分别为平台信道与原生网络实测。 | 诊断结构化异常、脱敏和代际单测。后台输出关联、多个独立进程的日志归并、部分降级路径业务归因仍缺实测。 |
| P2-1 | CONFIRMED | 基线无取消或 deadline 的三类实际调用可共享。候选按 epoch、身份修订及页共享底层请求，每个订阅者有自己的等待预算，最后一名离开才取消。 | 通知同步、翻页和导出调用点保留 source 标记。历史现场缺调用源，无法反推当时由哪两个入口重复抓取。 |
| P2-2 | PARTIALLY_CONFIRMED | 重复代际判断和异常改写确有证据。当前复用 epoch handle、查询上下文和统一失败转换方法，收口关键链路。 | 旧认证类仍保留会话修订与不同动作的预算逻辑。尚未证明所有子动作共享统一 Deadline 或所有旧状态已删除。 |

## 操作生命周期与归属

```mermaid
stateDiagram-v2
  [*] --> Bound
  Bound --> Retired: native refusal or newer pushed snapshot
  Retired --> Waiting: explicit read and replay budget
  Waiting --> Bound: complete usable snapshot
  Waiting --> Finished: cancel, deadline or channel unavailable
  Bound --> Finished: checked result or typed error
```

Android `CampusNetworkSelector` 持有物理代际。控制器将可信拒绝中的新编号视为对旧句柄的撤销证据。完整新快照到达后才允许新代际请求取得入场资格。消费方保存同一个句柄，异步返回后复核。Android 以外仍沿用系统网络能力边界。

`CampusQueryOperation` 为声明过的只读操作持有固定 25 秒预算、外部取消、逻辑追踪 ID、路线及认证重放预算。网络重放最多一次，另有进程内短窗口限额。多次切网可结束为 `NetworkEpochChanged`。独立 CAS 任务、网关和路由探测仍保有自己的局部截止时间，通过边界协议继承查询约束。具有副作用的 POST 无网络重放授权。网络异常保留既有账号、Cookie、服务端退避及安全锁。

生产流程由 `Dio` 的请求/响应闸门进入受管 adapter。路由探测与业务共用相同的原生物理网络准入策略。网关准备证明随 route version 和会话修订失效。CAS 与教务的持久修订用于身份一致性，不代表物理代际。前台服务沿用自己持有的 Engine，Activity 销毁不等同于 Engine 销毁。Chromium 的 `direct://` 只控制 HTTP 代理，TUN 下的出口由 Android 和 Chromium 决定。

## 会话提交与重启

- 此前成功登录先把隔离 Jar 合并到共享文件，再写身份信封。现在取得恢复状态锁（自动恢复时）、会话域锁、共享 Cookie/镜像锁后，读取和比对持久会话修订。事务内部把需要写入的 Cookie 索引、记录和加密信封合并到同一镜像。普通 CAS、正方挑战、自动恢复、preserveSession 和 WebVPN 网关发布使用同一提交件。Cookie 的条件持久化也持有共享事务锁。
- 临时文件写完并 flush 后，再复核 Dart cancellation、deadline 和代际。Android 已知代际走 native selector 锁内最终 generation 校验和同目录单次 rename。rename 是镜像发布的线性化点。没有该原生围栏的平台使用同步同目录 replace。进程在替换前退出时，重启只读取已提交文件。孤立临时文件不参与恢复。旧版 Cookie/信封作为未迁移键的读取来源，已清除键用 tombstone 避免回读。
- 身份信封由原生 Keystore 或平台安全存储保护的本地密钥加密。Cookie 的敏感属性沿用既有 app sandbox。进程终止测试覆盖临时文件写好至发布前的一处屏障。磁盘写故障测试覆盖发布前。Android 在 Dart 门闩检查通过后、原生实际 rename 前尚有取消窗口。`AuthFileLock` 仍靠超龄清理崩溃锁，假设临界区短小。设备突然断电的目录持久化、Keystore 重置、显式登出时独立 Cookie 清理及并发安全须再审计。

## 被删除或替代的路径

- 直连和 WebVPN 两处无原生绑定的专用探测 Dio。
- Guard 自己维护的 route hint 及对应过期流程。
- 生产 `AuthRateLimiter` 自己推进物理 generation 的路径。
- 隔离登录先写 Cookie 再独立写身份信封的入口，及 preserveSession 独立合并。
- 通知有调用方 deadline 或取消令牌时绕开共享抓取的分流。
- Android WorkManager 无快照时继续校园认证和会话写入的机会。

## 测试证据与复测准入

以 `git diff 1f480af9bd85ad4f80720356131c459acf1635d6 HEAD` 获取完整差异。实际命令与计数见随提交的 [验证记录](phase1-neon-verification.md)，包括机器可计数 Flutter JSON、Android JUnit XML、红绿对照及 APK 摘要。测试只用虚拟账号、Mock Transport 或 OS IO 故障注入。

基线全量 Flutter 有两项失败。旧 CAS 跳转的测试断言比较 caller 与内部 token 实例，候选断言比较始终使用同一跳链令牌，并验证实际取消原因传播和第三跳零发送。旧 CAS 第二项用 resolver 失效模拟切网，候选注入真实 Epoch 替换并断言旧结果结构化退出。两项均保留原意并扩大可验证行为。预览渲染历来默认关闭，单独开启的结果单独保留。历史 Windows 锁文件 `CREATE_NEW` 可在待删除期间返回 errno 5，竞争时采用现有有界重试。

设备复测遵循 Neon D1–D8，包括真实网络出口、VPN、服务端 302/教务 901、会话提交、WebView、公告、诊断和 WorkManager。既有报告中的日间 302 是物理绑定请求所收到的服务器响应，成因仍待设备证据。901 不作为内部控制码，也不触发全局 CAS 登出。

## 回滚

私有分支上的代码回滚可用 `git revert <返工提交>` 创建前向提交。安装过候选并已写入 `auth_session_v3.json` 的设备，直接覆盖旧 APK 会读回旧版会话存储。回装前先用当前版本正常退出账号并保留需要的诊断。无法确认旧会话已撤销时，使用单独测试设备或由维护者在备份后清理 `.dev` 数据，再重新登录；禁止为回滚删除正式包数据。
