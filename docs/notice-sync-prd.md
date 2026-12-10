# 教务处通知同步与提醒（第一版）实施方案

> 状态：评审修订版（v3，已吸收 2×P1 + 5×P2 评审意见）→ 实施基线
> 范围：教务处（jwc）通知「校园公告」的本地轮询同步、聚合系统提醒、未读体验。
> 非目标（后续版本）：FCM 服务端推送、iOS 平台、关键词订阅过滤、sjjx 实践通知的后台同步。
> 实施约定：按第 6 节步骤顺序执行，每步通过编译/测试后再进入下一步。

## 1. 背景与目标

教务处通知是学生最高频的信息需求，但当前 App 只有两个网页列表（`/notice-list`、
`/notification-center` 的「校园公告」Tab），没有新通知感知能力：无推送、无未读、
通知发出后无记录。本方案补齐「检测新增 → 聚合提醒 → 未读收件箱 → 首页露出」的闭环。

**第一版定位：允许延迟、依赖环境的更新提醒。** 不承诺准点（WorkManager 受系统
省电策略影响），校外环境依赖 CAS 会话存活。若未来要求「长期不开 App 也能及时
收到」，再评估服务端与推送通道。

## 2. 事实基础

已验证（curl 实测 + 代码核对，2026-09-05）：

1. **校外网络下列表页不存在匿名访问**：`list.jsp?wbtreeid=1046` 返回 302 → 博达
   CMS 站点认证页 `clogin.jsp` → 302 → `newca CAS` 登录页。校内是否放行匿名待实测
   （不阻塞实施）。因此 CAS 链路是校外后台抓取的**唯一通路**，不是兜底。
2. **`CasSession.ensure` 是纯 HTTP 三态校验**（`cas_auth_broker.dart:73-92`）：
   `restoreSession → isLoggedIn → validateSession`，返回 `active/inactive/unknown`，
   不弹框、不提交凭据；WebView 仅在 `syncWebViewCookies: true` 分支出现，通知路径
   传 `false`。后台 isolate 可复用整条链路（直连 → ensure → `unifiedAuthDio`）。
3. **`CachePolicy.daily` 实为 8h TTL + 3 天宽限**（`cache_policy.dart:41-44`），
   新鲜期内 `CachedResource` 直接命中不触网。后台同步**不得**经过缓存层，必须
   强制网络。
4. **`fetchNotices()` 失败语义**（`notice_service.dart:87-117`）：异常回退内存
   缓存、空解析仅 warn 返回空列表。后台不能把「返回了列表」当作「抓取成功」。
5. `JsonCacheStore` 基于 `getTemporaryDirectory()`，**会被系统清理**，不能承载
   未读/已播报/快照等必须长存的状态。
6. `CasSession.ensure` 未包裹整个调用过程：secure storage 恢复、DioClient 初始化
   等异常仍可能外抛。原始抓取入口必须自行兜底。
7. **isolate 间无共享内存**：主 isolate 与 WorkManager isolate 各持有一份内存
   状态，`ValueListenable` 等通知机制不跨 isolate；一致性只能靠磁盘 + 锁。

## 3. 方案总览与模块位置

复用现有 CAS 访问链路，新增工作集中在三处：抓取结果协议、同步状态与状态机、
调度与展示接线。

**分层合规的模块位置**（评审 P2：避免 `notification_center` / `home` 直接
import `features/notice/` 形成跨 feature 依赖，且禁止扩大分层白名单）：

```text
lib/core/notice/                  ← 新增 core 模块（features → core 合法）
  notice_model.dart               ← 自 features/notice/ 迁移：Notice + 稳定 id + 序列化
  notice_fetch_service.dart       ← 自 features/notice/notice_service.dart 迁移：
                                     抓取 + 三态协议（类名保留 NoticeService）
  notice_sync_store.dart          ← 状态存储（文件锁 + 合并提交 + reload）
  notice_sync_service.dart        ← 同步状态机
lib/features/notice/              ← 仅剩 UI：notice_list_page.dart
lib/features/notification_center/ ← UI，import core/notice（不再依赖 features/notice）
lib/features/home/                ← UI，import core/notice
```

前后台共用同一个同步入口 `NoticeSyncService.sync(trigger)`，触发时机与节流策略
见 4.5。

## 4. 详细设计

### 4.1 抓取结果协议（core/notice/notice_fetch_service.dart）

```dart
enum NoticeFetchStatus { ok, authRequired, unavailable }

class NoticeFetchResult {
  final NoticeFetchStatus status;
  final List<Notice> notices; // ok 时为本页列表（可能合法为空：有 #ul1 但 0 条）
  final int? totalPages;
}
```

`Future<NoticeFetchResult> fetchNoticesRaw({int page = 1})`：

- 抓取统一走 `CasAuthBroker.getResource(url)`（2026-09 CAS 中间层修复后的
  共享资源入口）：**资源 URL 不是 CAS service**——jwc 的博达 CMS 要求
  `clogin.jsp` 回调链路建立业务 Cookie，直接把列表 URL 传给
  `CasSession.ensure` 会陷入「CAS 签发 ticket → CMS 不认 → 弹回 CAS」
  的死循环（真机日志实证）。`getResource` 逐跳手动跟随重定向、跟随站点
  提供的真实回调、CMS 回调 200 后有界重取原资源，收到登录表单才抛
  `CasAuthExpiredException` → `authRequired`；重定向超限 / 网络失败 /
  结构缺失 → `unavailable`。旧「ensure 列表 URL」回退链路已删除。
- **整个方法体 try-catch**：任何逃逸异常（secure storage、DioClient 初始化、
  解析等）记日志后映射为 `unavailable`。三态返回值只是正常路径。
- `ok` 的判据：HTTP 成功 **且** 页面含 `#ul1` 节点。解析为空但结构存在仍算 ok
  （合法空列表）；结构缺失（如登录页、改版）不算 ok。

#### 4.1.1 前台展示适配（`fetchNotices`）

```dart
class NoticeListResult {
  final List<Notice> notices;
  final bool fromCache;    // 本次列表是否来自缓存回退
  final bool authRequired; // 刷新时认证失效（即使有缓存回退也置位）
}
```

- `fetchNotices()` 返回 `NoticeListResult`：raw 抓取 `ok` → 更新内存缓存返回；
  失败 → 内存缓存回退，`fromCache = true`，`authRequired` 透传。
  **认证失效不得被缓存回退吞掉**——页面据此引导登录（`AuthRequiredView`），
  登录成功回调触发 `sync(trigger: afterLogin)`（见 4.5）。
- 调用点适配：`notice_list_page.dart`、`notification_center_page.dart`。
- 不引入 `CachedResource`：收件箱（4.4）本身就是最近 100 条的磁盘副本，作为
  展示兜底数据源，避免两套持久化体系打架。失败回退保留现有内存缓存行为。

### 4.2 稳定 ID（core/notice/notice_model.dart）

- `Notice` 增加 `String get id`：从详情 URL 的 `wbnewsid` query 提取；提取失败
  回退为 URL 的稳定 hash。去重、快照、未读、待播报全部以 `id` 为准，
  **不依赖日期或列表位置**（抗置顶、重排）。
- 增加 `toJson/fromJson`（收件箱持久化用）。

### 4.3 同步状态机（core/notice/notice_sync_service.dart）

**触发类型**（决定节流与播报资格，见 4.5）：
`background` / `foregroundAuto` / `manualRefresh` / `afterLogin`。

```
sync(trigger) 流程：
1. 【锁内】资格领取（claim）：
   force = (trigger == manualRefresh || trigger == afterLogin)
   !force 时判定：有成功记录 → granted = (now − lastSuccessfulSyncAt ≥ 2h)；
   从未成功 → granted = (now − lastAttemptAt ≥ 30min)（失败退避，不会
   永久挡住同步）。
   blocked → 直接结束（前台补查与后台周期任务的并发去重在此完成——
   领取即写 lastAttemptAt，锁内原子，两个并发 sync 只有一个通过）
   granted → lastAttemptAt = now 持久化
   失败重试的退避由上述从-未-成功分支承担：失败轮次只推进 lastAttemptAt，
   30 分钟后自动触发可重试；业务数据零改动。
2. 【锁外】抓取首页 fetchNoticesRaw(1)
   非 ok → 结束：快照/收件箱/未读/待播报等业务数据零改动；
            lastAttemptAt 已在步骤 1 记录（退避依据）。
3. 分支：
   a. 未建基线（首次启用）→ 建基线：
      抓取**最多 2 页**，条目进收件箱 + 快照（**可见但不打扰**：无未读、
      无弹窗——初版基线只进快照导致首装后收件箱永远为空，已于 schema
      v2 废弃），置 baselineBuilt；
      第二页失败 → 首页照常完成基线，置 pendingBackfillPage = 2 待下轮补录。
   b. 已建基线：
      - newIds = 首页 ids − snapshotIds
      - 若 pendingBackfillPage != null → 补录该页（见「历史补录规则」），
        成功清除游标，失败保留游标（下轮重试，不依赖首页是否有新增）；
      - 否则若 newIds 数 ≥ 10 或首页全部为新增 → 抓第 2 页并置
        pendingBackfillPage 游标（成功清除；**硬上限 2 页**，仍可能漏，见第 9 节）；
      - newIds 条目：入收件箱 + 未读集合 + 快照 + **待播报队列**。
4. 【锁内】提交：步骤 3 的全部集合变更按 4.4 合并语义一次写盘。
   仅抓取 ok 的分支才推进 lastSuccessfulSyncAt = now。
5. 【锁内】播报资格领取（防止并发双播报的关键）：
   前置（锁外已判定）：canNotify = trigger != manualRefresh
                       && 当前不在静音窗（本地 23:00–07:00）
                       && 系统通知权限开启（锁外调用 platform 接口，不持锁做 IPC）
   canNotify 且 pendingNotifyIds 非空（**不要求本轮有新增**——静音/权限
   恢复后的积压由此补发）：
     batch = pendingNotifyIds；pendingNotifyIds = ∅，写盘（领取）。
   否则 pendingNotifyIds 原样保留。
6. 【锁外】batch 非空 → 聚合通知 show（固定通知 id 覆盖旧聚合）：
   - 文案：标题「教务处通知更新」，正文「新增 N 条：t1、t2、t3」+
     （N>3 时）「等其余 M 条」；标题从 batch ∩ inbox 取，已不在收件箱的
     条目只计入数字。
   - **show 成功** → 【锁内】notifiedIds ∪= batch（此刻起不再重发）。
   - **show 失败/异常** → 【锁内】pendingNotifyIds ∪= batch（回滚，下轮重试）。
   - 领取后、show 前进程被杀的窗口：该批次丢失弹窗但保留未读红点。
     概率极低、后果可接受，记为已知限制。
```

**历史补录规则（page ≥ 2 的抓取一律视为历史）**：第二页及以后的内容按定义
早于首页，正常新增永远出现在首页。补录条目**只入快照**（去重），不进收件箱、
不进未读、不进待播报——从根上消除「基线只覆盖首页、后补的第二页历史被误判
为新增」的错位（评审 P2）。历史旧公告需回看时走 `/notice-list` 在线分页。

**待播报队列的联动规则**：
- 条目被收件箱裁剪（超出 cap 100）→ 同步从 `pendingNotifyIds` / `unreadIds`
  移除：已不在收件箱的条目不再播报、不再计入红点；
- 条目被用户标为已读 → `markRead` 在同一锁内同步从 `pendingNotifyIds` 移除：
  用户已看过内容，不再弹窗；
- 首次基线条目不进队列（基线即历史）。

### 4.4 持久化设计（core/notice/notice_sync_store.dart）

单一状态文件 + 独立锁文件，均在 `getApplicationSupportDirectory()`（应用支持
目录，系统不清理；**不用** JsonCacheStore/临时目录）：

- `notice_sync_state.json` — 状态；提交时写临时文件 + rename 原子替换；
- `notice_sync_state.lock` — **独立锁文件**。锁必须挂在稳定 inode 上：状态
  文件本身会被 rename 替换，对它加锁在替换后即失效，这是经典坑。

**并发模型：跨 isolate 文件锁串行化全部读改写（评审 P1 修订）。**
此前「重读磁盘 → 语义合并 → 原子替换」只保证单次写入不写坏文件，**不保证
RMW 过程不被插队**——两个写者交错仍会互相覆盖（如后台新增被前台的旧快照
减已读覆盖）。修订为：

- `FileLockGuard.withLock(fn)`：`RandomAccessFile.lock(
  FileLock.blockingExclusive)` 持有 `.lock` 文件 → 执行 fn → 释放。
  跨 isolate、跨进程均有效（Android 内核 flock）。
- **所有**状态读改写（claim、提交、播报领取/回滚、markRead、裁剪）必须在
  锁内完成，锁内先重读磁盘（不信任本 isolate 内存镜像），改完原子替换再
  更新内存镜像。锁内只做内存与文件操作（毫秒级），网络与 platform 调用
  （抓取、权限查询、通知发送）一律在锁外。
- 正确性论证随之修正：锁串行化后不再存在「丢失更新」窗口；~~最坏只是未读
  闪烁~~ 的说法作废。残余风险仅剩 4.3 步骤 6 注明的「领取后 show 前被杀」。

状态字段（v3）：

| 字段 | 容量 | 语义 |
|---|---|---|
| `snapshotIds`（id → 收录时间） | cap 2000，超限按收录时间裁最旧 | 已知公告全集，去重基准。**独立持久化，绝不随收件箱裁剪**。去重保证为窗口化承诺，见第 9 节 |
| `inbox`（List<Notice>） | cap 100，超限裁最旧 | 收件箱条目；裁剪联动清理 pending/unread |
| `unreadIds` | 随 inbox 裁剪 | 未读集合 |
| `pendingNotifyIds` | 随 inbox/markRead 联动 | **待播报队列**（补发的状态载体） |
| `notifiedIds` | cap 500 | 已成功播报集合 |
| `pendingBackfillPage` | — | 待补录页游标（第二页失败后可重试） |
| `baselineBuilt` | — | 首启基线是否已建立 |
| `lastAttemptAt` / `lastSuccessfulSyncAt` | — | 节流 / 退避与调度判定 |

写 API（全部锁内）：`claimSync`、`commitSyncResult`（合并快照/收件箱/未读/
待播报）、`claimNotifyBatch` / `rollbackNotifyBatch` / `confirmNotified`、
`markRead(ids)` / `markAllRead()`。合并语义幂等（重复 merge、重复 markRead
结果一致），幂等测试之外**另建双写者交错测试**（见第 7 节），两者不可互替。

**跨 isolate 可见性（reload 机制，评审 P2 修订）**：后台 isolate 写盘不会
自动通知主 isolate，`ValueListenable` 不跨 isolate。主 isolate 的内存镜像
在三个时机**无条件从磁盘重载**（纯本地操作，**不受任何网络节流影响**）：

1. **冷启动**：`main.dart` warm-up 阶段显式 `reload()`——首次启动不依赖
   `resumed` 事件（当前 main.dart 的前台检查只挂在后续 resumed 上）；
2. **回前台**：`resumed` 先 `reload()` 再尝试 sync（sync 可能被节流跳过，
   红点依然正确）；
3. **进入通知中心**：页面 initState 先 `reload()` 再渲染。

reload 后统一通知未读摘要监听者。

### 4.5 调度与触发

| 触发 | 时机 | 节流 | 播报资格 |
|---|---|---|---|
| `background` | WorkManager 周期 **2h** + `NetworkType.connected`（不用 alarmClock） | 双条件 claim | 有 |
| `foregroundAuto` | App resumed；冷启动 warm-up 发起一次 | 双条件 claim | 有 |
| `manualRefresh` | 通知中心收件箱 Tab 下拉刷新 | **绕过时间节流**（force），不绕过锁 | 无（页面刷新不弹，积压留给后续自动触发） |
| `afterLogin` | 统一认证登录成功回调（authRequired 引导的登录完成后） | **绕过时间节流**（force），不绕过锁 | 有 |

自动触发 claim：有成功记录时按「距上次成功 ≥ 2h」判定调度节奏；从未成功
时按「距上次尝试 ≥ 30min」退避重试。`lastSuccessfulSyncAt` 由此实质参与
调度。**手动刷新与登录后重试永不因节流被挡**（评审 P2：认证失败后
用户登录完成，立即刷新必须能恢复更新）。

### 4.6 通知渠道与路由

- `AppNotificationService` 新增渠道 `jwc_notice`（名称「教务处通知」，high）+
  `showNoticeUpdateNotification(...)`（现有 `showNotification` 绑定电费渠道，
  不可复用）。
- payload 固定 `notice-center`；`main.dart` 的 `_handleNotificationPayload`
  增加分支 → `goNamed('notification-center')`。

### 4.7 UI 与未读体验

- **通知中心「校园公告」Tab 改为收件箱**：数据源 `NoticeSyncStore.inbox`，
  initState 先 reload；条目带未读圆点；下拉刷新 = `sync(manualRefresh)`；
  点击条目 → 打开 WebView 并 `markRead`；AppBar 增加「全部已读」。
- **首页「校园公告」区块**（`HomeCampusNoticeSection`，2026-09 二次迭代：
  原未读横幅方案废弃——常驻内容块与未读横幅语义重叠，合并为一个组件）：
  store 暴露 `inboxHead` ValueListenable（最新 3 条完整条目 + 未读 id
  子集 + 全部未读数），与 Hero 角标同源。
  - **常驻内容块**：资产行之后、功能区之前；数据源为磁盘收件箱（首页
    零触网），收件箱为空时整块消失；固定 3 条 + 「查看全部 ›」尾行，
    不做展开/收起（展开即通知中心，避免重复建设）。
  - 未读信号并入块内：行首圆点 + 标题行「N 条未读」徽标；公告行点击
    → 标已读 + 详情 WebView（jwc 走 warmUpAsResource 预热）；标题/尾行
    → `/notification-center`（与聚合通知 payload 落点一致）。
  - 不用 Toast：瞬时控件与「可回看、可清零」的持久通知语义相反。
- **通知列表页**（`/notice-list`）适配 `NoticeListResult`：`authRequired` 且
  无数据时展示 `AuthRequiredView`，登录成功回调触发 `sync(afterLogin)`。

## 5. 边界行为表

| 情况 | 应有行为 |
|---|---|
| 首次启用 | 建基线（最多 2 页）：条目进收件箱（可见），不弹通知、不算未读 |
| 抓取失败 / 登录页 / 解析异常 / 任何异常 | 三态或 unavailable；业务数据零改动；尝试时间已记录（退避） |
| 公告置顶、重新排序 | 以 `wbnewsid` 稳定 ID 去重，不靠日期或位置 |
| 两次检查间新增超过两页 | 补抓上限 2 页，可能遗漏（已知限制，见第 9 节） |
| 第二页补抓/补录失败 | 首页结果照常提交；`pendingBackfillPage` 游标保留，下轮重试（不依赖首页新增） |
| 历史公告经第二页补录 | 只入快照，不进收件箱/未读/待播报——不误报 |
| 前台与后台同时检查 | 锁内 claim 原子领取，落选方直接结束；不重复抓取、不重复播报 |
| 并发写状态 | 文件锁串行全部 RMW，无丢失更新 |
| 用户拒绝系统通知权限 | 不弹通知；快照/收件箱/未读/待播报照常更新；权限恢复后**即使无新增**也补发 |
| 静音窗（23:00–07:00）内新增 | 照常入库与未读；窗口后第一次自动触发**即使无新增**也补发聚合 |
| 通知发送失败 | 批次回滚进待播报队列，下轮重试 |
| 待播报条目被收件箱裁剪 | 联动移出待播报队列与未读，不再弹窗 |
| 待播报条目被用户标为已读 | markRead 联动移出待播报队列，不再弹窗 |
| 认证失效 | 后台：结束本次检查；前台：显式传递 authRequired 引导登录，成功后 force 重试 |
| 手动下拉刷新 | 绕过时间节流（不绕过锁），不弹系统通知 |
| 旧公告重现（撤销重发等） | 快照窗口内不误报；超出快照容量（cap 2000）的极旧公告会判为新增（窗口化承诺，见第 9 节） |
| 后台写入后回前台 | reload 先行，红点/收件箱立即正确；sync 被节流跳过也不影响 |

## 6. 实施步骤

1. **core 下沉与协议**：迁移 `notice_model.dart` / `notice_service.dart` →
   `lib/core/notice/`（协议改造见 4.1）；适配两处 UI import；**移除**
   `import_layering_test.dart` 白名单中 notification_center → notice_service
   的例外条目（edge 消失即删，禁止扩大白名单）；跑分层测试确认。
2. **状态存储**：`notice_sync_store.dart`（文件锁 + 合并提交 + reload）+ 单测。
3. **状态机**：`notice_sync_service.dart`（4.3 全部分支）+ 单测。
4. **渠道与路由**：`app_notification_service.dart` 加渠道与 show 方法；
   `main.dart` payload 分支 + 冷启动 reload 与 warm-up 首次 sync。
5. **后台接线**：`features/notice/notice_background.dart` +
   `background_task_dispatcher.dart`（executeTask 分支 / 注册 / resumed 补查）。
6. **通知中心收件箱化**：reload → 收件箱渲染 + 未读圆点 + 逐条/全部已读 +
   下拉刷新（manualRefresh）。
7. **首页红点与新通知块**：未读摘要 ValueListenable + bento tile 角标 +
   EventBanner 下方新通知轻量行。
8. **全量验证**：`flutter analyze`；相关单测；完整套件 `--concurrency=1`
   （`python tools/verify.py --profile affected` / `tools/test_diagnostics.py`）；
   `import_layering_test.dart` 作为验收项。
9. **文档同步**：AGENTS.md 与 `docs/agents/project-structure.md` 登记
   `core/notice/` 新模块、notice feature 缩减、分层白名单条目移除。

## 7. 测试计划

**协议层**：ok / authRequired / unavailable 映射；逃逸异常兜底为
unavailable；空列表但结构存在算 ok；登录页不算 ok；直连网络异常仍走 CAS
回退分支。

**存储层（并发为重点，幂等测试不能替代并发测试）**：
- 锁互斥：并发 `withLock` 严格串行执行；
- **双写者交错**：写者 A 提交后，持有旧镜像的写者 B 在锁内 RMW，
  A 的变更不丢失（合并基于锁内重读的最新磁盘态）；
- mergeFetched 与 markRead 交错后：新条目在、已读生效，两者并存；
- 重复 merge / 重复 markRead 幂等；
- 快照 cap 裁剪生效（最旧被裁）；被裁旧 id 重现按窗口承诺处理；
- inbox 裁剪联动 pending/unread 移除；
- markRead 联动 pending 移除；
- 状态文件损坏时重建，不毒化。

**状态机**：
- 首次基线（2 页）：全部历史、不进待播报/未读；
- 基线第二页失败：首页照常入库，游标保留，下轮补录成功后清除；
- 历史补录不误报（不入 pending/未读）；
- 稳定 ID 去重；置顶重排不误报；
- 静音窗：pending 保留；**静音结束且本轮无新增仍补发**；
- 权限拒绝：pending 保留；**权限恢复且本轮无新增仍补发**；
- **show 失败：批次回滚 pending，下轮重试成功**；
- show 成功才写 notifiedIds；首次基线永不进入补发；
- manualRefresh 不领取播报；
- claim：自动触发双条件判定；force 绕过节流不绕过锁；并发 claim 仅一方通过；
- 非 ok：业务数据零改动、lastAttemptAt 已推进。

**可见性（红点）**：
- **后台写盘 → 主 isolate reload → 红点正确（网络 sync 被 skipped 亦然）**；
- 冷启动 reload 生效（不依赖 resumed）。

## 8. 交付前真机验证清单（必须）

1. 后台 isolate：secure storage 恢复、`CasSession.ensure` + `unifiedAuthDio`
   请求、通知发送各一次成功（WorkManager 触发）。
2. 聚合通知点击 → 冷启动与热启动均正确跳转 `/notification-center`。
3. 冷启动首帧红点正确（此前后台曾写入未读）。
4. 厂商 ROM（小米/华为等）WorkManager 实际触发频率与省电白名单影响。
5. 校内网络下匿名直连命中率（决定直连一级的实效）。
6. 权限被拒 → 开启权限后的积压补发。

## 9. 已知限制

- **去重保证是窗口化的**：快照 cap 2000（按 jwc 公告频率约等于多年存量），
  超出窗口的极旧公告重现会被判为新增。不承诺跨窗口永久去重。
- 补抓上限 2 页：两次检查间隔内新增超过两页会漏（2h 间隔下概率极低，保留
  上限作为防失控措施）。
- 校外且 CAS 会话失效期间，后台无法更新，退化为「打开 App 时补查 + 红点」。
- WorkManager 受 Doze 与厂商省电影响，2h 是调度目标不是承诺。
- 播报批次领取后、show 前进程被杀：该批丢弹窗、保留未读红点（概率极低）。
- 聚合通知点击直达通知中心列表，不直达单条详情（详情 URL 需认证保护，避免
  后台深链直开 WebView 的边界）。
