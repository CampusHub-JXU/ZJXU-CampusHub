# CampusHub Roadmap

更新：2026-11-30 · 当前正式版：[v1.0.0](https://github.com/CampusHub-JXU/ZJXU-CampusHub/releases/tag/v1.0.0)

## 下一轮目标

集中完成现有稳定性问题、核心架构债务、后台能力和高价值用户需求，形成一个完整的可发布版本。开发与发布解耦：Agent 可以持续并行开发、验证、合并，用户无需跟随每次 PR 更新。

下一次正式发布暂定 **v1.1.0**（若最终仅包含小功能及修复，则使用 v1.0.1）。不为每项功能预设版本，不提前承诺发布日期。紧急故障可以例外发布热修复；普通小修复随下一次集中发布交付。

## 并行工作池

P0 优先解决影响核心体验与架构正确性的问题，P1 可在不冲突时同时推进。表内为截至更新日的状态；执行前读取最新 Issue、PR 与 CI，不以本文件代替实时状态。

| 优先级 | 工作流 | Issue / PR | 当前状态 | 完成标准 |
| --- | --- | --- | --- | --- |
| P0 | 发布源码对账 | 待核实 | v1.0.0 Tag 指向 affbd407，pubspec 仍为 0.13.6+2067 | 确认正式 APK 的源码、版本覆盖、构建号及签名来源，恢复可复现发布 |
| P0 | 教务登录 | [PR #9](https://github.com/CampusHub-JXU/ZJXU-CampusHub/pull/9) | CI 通过，待评审 | 登录错误分类、HTTPS 导航及日志脱敏；直连与 WebVPN 实测 |
| P0 | 寝室用电 | [#12](https://github.com/CampusHub-JXU/ZJXU-CampusHub/issues/12)、[#13](https://github.com/CampusHub-JXU/ZJXU-CampusHub/issues/13) / [PR #14](https://github.com/CampusHub-JXU/ZJXU-CampusHub/pull/14) | 初步实现，格式检查失败，测试分片通过 | 开关稳定、同账号重登保留设置，真机采样有效，定位持续为 0 与 JobScheduler 丢失任务问题 |
| P0 | 认证边界 | [#15](https://github.com/CampusHub-JXU/ZJXU-CampusHub/issues/15) / [PR #21](https://github.com/CampusHub-JXU/ZJXU-CampusHub/pull/21) | 设计 Draft | 认证恢复和请求提交收敛；保留双认证域、跨账号隔离、验证码及必要的并发保护 |
| P0 | 私有缓存 | [#16](https://github.com/CampusHub-JXU/ZJXU-CampusHub/issues/16) / [PR #22](https://github.com/CampusHub-JXU/ZJXU-CampusHub/pull/22) | 设计 Draft | 按稳定账号、资源及 TTL 管理缓存；同账号重登可恢复；旧请求不可跨 epoch 写入 |
| P1 | 页面状态 | [#17](https://github.com/CampusHub-JXU/ZJXU-CampusHub/issues/17) / [PR #23](https://github.com/CampusHub-JXU/ZJXU-CampusHub/pull/23) | 首批代码 CI 通过 | 消除成绩与考试重复请求状态逻辑，不增加通用框架 |
| P1 | 课表领域 | [#18](https://github.com/CampusHub-JXU/ZJXU-CampusHub/issues/18) / [PR #24](https://github.com/CampusHub-JXU/ZJXU-CampusHub/pull/24) | 设计 Draft | 分离远端快照、本地调课、持久化与投影；不丢用户修改 |
| P1 | 刷新策略 | [#19](https://github.com/CampusHub-JXU/ZJXU-CampusHub/issues/19) / [PR #25](https://github.com/CampusHub-JXU/ZJXU-CampusHub/pull/25) | 初步实现，格式检查失败，测试分片通过 | 独立资源刷新周期、失败退避、去重与前后台触发 |
| P1 | 本地提醒与日历 | [#20](https://github.com/CampusHub-JXU/ZJXU-CampusHub/issues/20) / [PR #26](https://github.com/CampusHub-JXU/ZJXU-CampusHub/pull/26) | 设计 Draft | 原生本地通知，日历可选导出，无双提醒、误删或常驻 Flutter 依赖 |
| P1 | 第二课堂 | [PR #11](https://github.com/CampusHub-JXU/ZJXU-CampusHub/pull/11) | CI 通过，待专项验收 | ARM64 真机、功耗、授权与停止、学校规则、限流与报名结果核验 |
| P1 | 匿名 DAU | 待建 Issue | 规划 | 仅统计每日活跃安装实例数，授权可关闭，重复上报不增加计数 |
| P1 | 课表视图 | [#27](https://github.com/CampusHub-JXU/ZJXU-CampusHub/issues/27) | 用户反馈 | 可隐藏非本周课程，不改变原始课表、日历与桌面组件数据 |
| P2 | 洗澡与接水 | [#10](https://github.com/CampusHub-JXU/ZJXU-CampusHub/issues/10) | 用户反馈 | 调查入口及授权方式；简单跳转优先，认证/支付集成另评估 |

## Agent 执行方式

由一个 Orchestrator 读取仓库实时状态并分配独立工作区，Agent 直接在现有 PR 分支继续实现，避免重复开题和重复写方案。设计型 Draft 的下一步是落地代码；已有实现的下一步是补全、检查和验收。

- 并行启动：发布对账、#9、#14、#11 专项评审、#27、#10 调查、匿名 DAU 原型；#23、#25 的小改动可以独立评审。原生提醒原型也可并行开发，先以现有课表投影为输入。
- 认证与缓存共享契约：先确定 #15/#16 的最小边界，以 #9 的已验收修复为基线；#22 与 #21 可以并行设计和编写不重叠的实现，涉及同一核心文件由一个 Agent 负责集成。先验证成绩/考试，再迁移其他业务。
- 课表、提醒与刷新：#24 输出稳定课表投影与本地覆盖语义；#26 完成最终接线时复用该投影；#25 的调度改造与 #14、#11 对账，避免重复任务或会话争用。
- 持续合并：通过必要测试的独立改动及时进入 main。每次合并同步最新基线，检查冲突和集成回归；不为了等待全部任务而冻结 main，也不把未验证的业务代码合并成已完成。
- 人工验收集中进行：Agent 完成代码、CI、构建和可执行的回归后，只将真实学校接口、设备生命周期、签名安装及必要产品决策交给维护者。无需逐项确认普通实现细节。

## 统一技术决策

### 业务与认证

数据按真实业务主体归属；采集设置、认证会话与调度状态分开。寝室历史按房间管理，访问权限独立校验；同账号重登不会抹掉合法缓存或用户设置。保留 epoch 对在途请求提交的保护。#14 真机复测须考虑已合并 #6 记录的 JobScheduler 周期任务消失现象，区分真实零用电、缺少样本和采集失败。

### Android 后台

WorkManager 负责可延迟的网络同步；AlarmManager + 原生 BroadcastReceiver 负责定时通知，读取本地课表投影，无需实时登录或启动 Flutter Engine。Foreground Service 仅用于用户主动开启且确需持续运行的任务（如 #11，专项验证后决定是否交付）。不建设通用保活框架。

课前提醒复用默认提前 20 分钟设置。处理通知/精确闹钟权限、拒绝降级、重启、时间/时区变化、调课及关闭提醒；系统日历作为可选导出，默认仅一个提醒来源，迁移不得误删用户事件。保留旧提醒直到新方案验收。普通进程回收、Doze 及重启需真机验证，不承诺强停或 OEM 限制下必达。

### 匿名活跃统计

仅统计 DAU（每日活跃安装实例）。用户明确授权后，在前台启动/恢复时按 Asia/Shanghai 日期每天最多成功上报一次；安装随机密钥派生每日变化的匿名标识，服务端按日期和标识去重。可复用 Cloudflare Workers + D1，遥测与反馈接口隔离，不携带学校 Cookie。

不收集学号、账号、硬件标识、位置、页面行为、诊断日志；不持久化 IP，最小化基础设施日志。关闭授权停止上报；短期去重明细过期后仅保留每日汇总。网络失败不影响 App，不做后台遥测任务。多设备、重装及未授权会影响统计，不宣称精确人数。

## 集中发布

开发结束时根据实际通过验收的改动确定版本，不追逐预设里程碑：

- +0.0.1（Patch）：小功能、小修复、局部 UI / 性能优化。
- +0.1.0（Minor）：较大功能、跨模块架构或后台能力变更。
- +1.0.0（Major）：重大产品方向或破坏性兼容变更。
- 多个完成的 PR 集中进入一次正式版本；CI 构建、内部测试包和 main 合并不触发用户更新。只有紧急线上问题才考虑额外热修复。

发布候选包含所有已验收且可安全集成的任务。未完成的独立功能可以顺延或保持关闭，不阻塞整体交付。统一执行格式/静态分析、必要回归、签名 ARM64 APK 构建与覆盖安装，以及受影响的真实登录、后台提醒、采样和报名场景验证。核对 Tag、源码、版本号、构建号和 APK 后发布一次完整更新日志。

## 约束

最小正确性：优先消除重复状态、无意义的抽象和防御性代码；测试保护真实业务与已知回归。保留必要的凭据、跨账号数据、支付/报名、APK 完整性和日历所有权保护。不要为了低概率假设引入大型框架或冗余测试，不将 Mock 成功当作真机成功。Issue 在实际验收后关闭，Roadmap 仅维护目标、依赖与交付原则。
