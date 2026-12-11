# Stage C（原 RFC Phase 4）收敛记录

- 基线：`5e706b8e85eb6caed75e6e867ddbd3bcf0852967`（Stage B 最终全绿提交）。
- 范围：分域事件总线、四态学期仓库、前后台刷新契约三项最小必要架构收敛。
- 红线遵守：未修改 `tools/verify.py` 与 `.github/workflows/*.yml`；未回退
  Stage A/B 的 `NetworkEpoch`、`CampusQueryOperation`、`AuthSessionImage`
  契约；未新建分支 / worktree；未启动其它阶段。

## 1. 分域 `DomainEventBus`（退役全局单计数器）

**根因**：旧 `CampusDataChangeBus` 只有一个全局 `ValueNotifier<int>`，校园卡余额
或寝室电费变更会误唤醒 `CalendarSyncCoordinator` 与 `CourseReminderCoordinator`
做全量投影重算。

**实现**：`lib/core/system_surface/domain_event_bus.dart`

- 域划分：`schedule`、`exam`、`grades`、`campusCard`、`dormElectricity`、
  `notice`、`auth`；每域独立版本号，`publish(domain)` 只自增该域。
- 事件只表达「该域数据已变更或失效」，不携带业务模型、凭据或命令；
  禁止作为隐式业务控制流（文件注释与测试双重钉死）。
- 生产方迁移：`schedule_service` → schedule；`campus_card_service` →
  campusCard；`dorm_electricity_service` → dormElectricity；`PrivateOwnerCache`
  新增 `domain` 必填参数（成绩 / 学业进度 → grades，考试 → exam），成功提交
  只发布对应域；身份边界清空 owner 作用域数据时发布 `auth` 域失效事件。
- 消费方迁移：
  - `calendar_sync_coordinator` 仅订阅 schedule（不再被成绩 / 电费 / 校园卡唤醒）；
  - `course_reminder_coordinator` 仅订阅 schedule；
  - `campus_widget_sync` / `home_page` 聚合订阅全部域；
  - `dorm_electricity_page` 仅订阅 dormElectricity。
- 旧 `lib/core/system_surface/campus_data_change_bus.dart` **删除**，无兼容层。

## 2. 四态 `TermRepository`（退役分散学期推导）

**根因**：`calendar_sync_coordinator`、`course_reminder_coordinator`、
`profile_overview_loader`、`ai_export/export_document`、`exam_service`、
`schedule_service`、`settings_page` 分散调用 `CurrentTermResolver.knownCurrentTerm`
并在缺失时各自做日期兜底。

**实现**：`lib/core/semester/term_repository.dart`

- 四态生命周期（`TermState`）：
  - `unloaded`：当前身份在本进程内尚未完成任何解析尝试；
  - `confirmed`：持有教务核实（在线解析或 owner 绑定的持久缓存）且在
    有效期内的当前学期；
  - `degraded`：解析尝试未取得核实学期（未登录 / 网络 / 页面结构异常），
    按日期推算使用；
  - `invalid`：解析明确判定教务登录态失效，且没有仍有效的已确认学期可保留
    （需重新认证后再解析）。
- 吸收旧解析器的持久化 envelope（owner 归属校验）、12h TTL 内存缓存、
  身份修订（`sessionRevision`）隔离、同身份在途合并、await 边界迟到响应
  丢弃与不落盘。
- **刷新失败保留有效旧学期**：失败 / 认证过期时若仍有有效已确认学期，
  状态保持 `confirmed` 并返回旧值；绝不因一次刷新失败清空可用学期。
- 统一出口：`snapshot`（四态）、`confirmedTerm`（仅已确认）、
  `currentTerm([now])`（已确认优先，否则日期推算）。
- 全部业务与协调器改为消费本仓库；`settings_page` 使用
  `resolve().context`，导出文档使用四态决定「教务系统识别 / 按日期推算」
  标注；`GradesTermResolver` 保持纯成绩列表排序 / 过滤工具边界，不参与
  全局当前学期推导。
- 旧 `lib/core/semester/current_term_resolver.dart` **删除**，无兼容层。

## 3. 前后台刷新契约收口（不新建 RefreshScheduler）

在现有 `CampusRefreshCoordinator` + `CampusBackgroundMaintenance` 上统一：

- 触发来源显式化：`RefreshTrigger.manual` / `lifecycle` / `periodic`。
- 单飞与优先级：所有触发共享同一在途轮次；manual / lifecycle 在途时恰好
  排一轮追加（多次合并为一次），periodic 只合并、不排追加，避免慢轮次
  无限追跑；并发页面刷新与周期触发只发一次网络。
- 取消语义：退到后台立即取消周期计时器；追加轮次在 `_canRefresh` 处丢弃，
  下次前台恢复重新排一轮。
- 失败不变量：任何刷新失败、超时、切网或退避只影响本轮状态；业务服务
  缓存层保留仍可用的旧快照与上次成功时间（新增「a failed refresh keeps
  the usable snapshot and timestamp」契约测试钉死）。
- 后台维护保持既有语义：前台活跃时让出网络（`foreground_owns_network`），
  各资源独立期限与失败冷却，成功任务不随兄弟失败重跑。

## 4. 确定性反例测试（修复前失败、修复后通过）

| 门禁 | 反例 | 承载测试 |
| --- | --- | --- |
| T6 分域事件隔离 | 校园卡 / 电费域发布时，日历同步与上课提醒监听计数严格为 0；课表域只唤醒课表 / 日历 / 提醒 / 组件订阅方，考试等无关域版本不变 | `test/core/system_surface/domain_event_bus_test.dart`；首页测试新增「电费广播不推进 schedule 域」断言 |
| T9 四态 `TermRepository` | 未加载 → 降级推算 → 已确认 → 失效/异常恢复迁移；并发三模块同时解析仅 1 次远端请求；刷新失败保留有效旧学期与持久 envelope；切账号 / 登出隔离且迟到响应不落盘 | `test/core/semester/term_repository_test.dart` |
| T10 前后台刷新不变量 | 并发页面 + 周期触发合并单轮；手动在途恰好一轮追加；失败轮次不破坏调度器；失败刷新保留快照与时间戳 | `test/app/campus_refresh_coordinator_test.dart`、`test/core/cache/private_owner_cache_contract_test.dart` |

测试未写入任何真实账号、密码、Cookie 或 CAS Ticket；未使用 `runAsync` +
真实延时赌磁盘 IO（均为注入 adapter / 注入刷新回调）。

## 5. 旧机制退役清单

| 退役项 | 替代 |
| --- | --- |
| `lib/core/system_surface/campus_data_change_bus.dart`（全局单计数器） | `lib/core/system_surface/domain_event_bus.dart` |
| `lib/core/semester/current_term_resolver.dart`（`knownCurrentTerm` + 分散兜底） | `lib/core/semester/term_repository.dart` |
| 各业务模块自有的 `knownCurrentTerm ?? ScheduleTermContext.current()` 兜底 | `TermRepository.snapshot / currentTerm()` |
| 全局总线对成绩 / 电费 / 校园卡变更的跨域广播 | 各域独立版本号 + 仅相关域订阅 |

`GradesTermResolver` 保留（纯成绩列表排序 / 过滤，不推导全局学期）。

## 6. 验证与报告

- 本提交工作区定向复跑：域总线 5 项、四态仓库 40 项、刷新契约 9 项、
  私有缓存契约 81 项、首页 / 电费 / 课表服务与页面 132 项、导出 98 项、
  日历同步 / 上课提醒 / 设置 / 概览等 230 项全部通过。
- `flutter analyze --no-pub`：`No issues found`。
- 全量报告：`python tools/verify.py --profile full --expected-sha <本提交>
  --report build/verification/stage-c-final-<本提交>.json`，机器可读报告为准。
- 云端 Exact-SHA Verify Gate：推送私有远端后手动 dispatch `ci.yml`；
  run ID 与结论以交付汇报为准。
- 真机 Android D1–D8 与 L3 验收：保持 `NOT_RUN`。
