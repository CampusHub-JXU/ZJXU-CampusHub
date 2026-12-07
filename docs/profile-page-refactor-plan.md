# 「我的」页重构方案（Phase 2 前置盘点与设计）

> 状态：工作流 D（Issue #35 + Profile 审计）产出。数据层与「学习概览」区块已落地；
> **Phase 2 页面重构已实施（2026-12）**：身份摘要、本地会话判定、测活降级为弹层
> 手动诊断、「从一卡通同步教务会话」移入教务子系统弹层、账号与子系统 / 通用分组。
> 本文 §5/§6 保留为设计依据；当前实现见 `lib/features/my/my_page.dart`。
>
> 不做：移除任何独立登录入口、改动统一认证 / 教务会话、新增校园网请求。

## 1. 结论先行

1. 现状「我的」页只展示**登录状态**，不展示任何业务数据；两块账号磁贴 +
   设置 / 反馈 / 版本号，共 917 行（`lib/features/my/my_page.dart`）。
2. 仓库里**没有**可离线（登出态）展示的业务快照：成绩、学业进度、一卡通余额
   的缓存访问器全部以「当前已验证身份 owner」做 fail-closed 校验，登出即返回
   null。因此 Profile 的数据只可能在**已登录**时出现，这是既有隐私设计的正确
   结果，不应为了「看起来有数据」而绕过。
3. 缓存 TTL 很短（成绩 / 学业进度 15 分钟、一卡通余额 5 分钟），且
   `PrivateOwnerCache.cached` 只返回 TTL 内的值。要长期展示「上次同步值」需要
   给缓存内核加**只读的过期值访问**（Phase 2，见 §6）。
4. **第二课堂学分根本没有缓存**：`SecondClassroomService.fetchMySummary()`
   每次都联网，活动列表缓存里不含「我的学时分」。本次不引入该请求。
5. 现有页面进入时会调用 `validateSession()` 做**网络测活**（`my_page.dart:137`
   `_refreshStatus`），与「Profile 页零业务请求」的定位冲突，Phase 2 需要降级为
   本地会话判定 + 按需测活。

## 2. 现状结构（`lib/features/my/my_page.dart`）

| 区块 | 位置 | 说明 |
|---|---|---|
| 页面骨架 | `:517` `build` | `CustomScrollView` + `SliverFillRemaining`，`Spacer` 把版本号压到底部 |
| 标题 + 登出图标 | `:721` `_MyHeader` | 仅登录时出现登出按钮 |
| 一卡通磁贴 | `:548` `_MyAccountTile` | 已登录显示「已登录」，否则「去登录」；点按弹统一认证登录或进一卡通 |
| 教务磁贴 | `:561` `_MyAccountTile` | 同上，走教务登录弹窗 / 教务 H5 |
| 从一卡通同步教务 | `:574` `_MyTile` | 仅「一卡通已登录 + 教务未登录」时出现 |
| 设置 / 意见反馈 | `:584` / `:593` `_MyTile` | 纯导航 |
| 底栏版本号 | `:611` `_buildFooter` | 点按进「关于」 |
| 登出四步流程 | `:352` `_performLogout` | 记录两域显式登出 → 撤销两域会话；指纹复核防误杀新登录，**不要动** |

**不存在**：学号 / 姓名 / 学院 / 专业展示、GPA、学分、余额、任一业务数据。

## 3. 数据源盘点（已逐项核对代码）

| 数据 | 读取 API（file:line） | 存储 / TTL | 登出可读 | 备注 |
|---|---|---|---|---|
| 当前学期 | `CurrentTermResolver.instance.knownCurrentTerm`（`lib/core/semester/current_term_resolver.dart:66`） | 内存 + SharedPreferences `zjxu_current_term_context_v1`，TTL 12h（`:49`） | ❌ 需已验证学号（`:166`） | 真实教务值；离线只有 `ScheduleTermContext.current()` 的日期推断，**不采用**（假期会误判） |
| 成绩（GPA / 均分 / 学分） | `GradesService.instance.cachedGrades`（`lib/features/grades/grades_service.dart:75`）、`updatedAt`（`:68`） | `grades_private_cache_v1`，TTL 15min（`:23`） | ❌ owner 校验 | 派生：`computeGradesSummary`（`grades_summary.dart:27`） |
| 学业进度（计划门数 / 已获学分） | `AcademicProgressService.instance.cachedReport`（`.../progress/academic_progress_service.dart:47`） | `academic_progress_private_cache_v1`，TTL 15min（`:31`） | ❌ owner 校验 | `summary.planTotal/planPassed` 是**门数**；已获学分需遍历末节点 `earnedCredits`（`academic_progress_model.dart:208`），无现成聚合 getter |
| 一卡通余额 | `CampusCardService.instance.cachedBalance`（`lib/features/campus_card/campus_card_service.dart:311`）、`lastUpdated`（`:320`）、`isStale`（`:330`） | `zjxu_campus_card_private_v1`，TTL 5min（`:135`） | ❌ 需 CAS 账号 | 0 元是有效值 |
| 第二课堂学分 | `SecondClassroomService.fetchMySummary`（`second_classroom_service.dart:143`） | **无缓存** | ❌ | 只在活动列表缓存（`second_classroom_cache_store.dart:102`），不含学分 |
| 身份（姓名/学院/专业） | — | **无持久模型** | ❌ | `UserProfileController` 只有入学年级（`user_profile_controller.dart:39`）；姓名 / 学院只出现在未缓存的二课 `my` 摘要（`second_classroom_model.dart:594`） |

`PrivateOwnerCache` 的可见性判定见 `lib/core/cache/private_owner_cache.dart:78`
（owner + scope + TTL 三者同时匹配才可见）。

## 4. 本次已落地的部分（可独立验收）

### 4.1 只读数据聚合器 `lib/features/my/profile_overview.dart`

- `ProfileOverview.fromCaches()`：只读三个服务的**内存缓存**，零网络、零 restore。
- `ProfileOverview.restore()`：先做一次纯本地 restore（`restoreCache()` /
  `restoreBalance()`，只读磁盘、不发网络），再构建；三个 restore 各自失败互不影响。
- 字段全部可空；缺失即 `null`，不补零、不推算。已获学分只累加培养方案
  **末节点**的 `earnedCredits`（中间层是类别容器，计入会重复）；全部末节点都
  没给学分时返回 `null` 而不是 0。
- 单测：`test/features/my/profile_overview_test.dart`（10 例，覆盖空态、加权
  GPA、等级制课程、末节点汇总 / 缺值、0 元余额）。

### 4.2「学习概览」区块

`lib/features/my/widgets/profile_overview_section.dart` + 插入
`my_page.dart`（两账号磁贴之后、同步磁贴之前）。未登录（两域均未登录）不渲染、
不读缓存；有数据时一行紧凑展示 GPA / 均分 / 已获学分 / 余额 + 一行「更新于…」；
无数据时一句诚实空态，不摆一排 `--`。

**刻意不做**：不替换两块账号磁贴、不动登出、不加嵌套卡片。

区块以「当前已验证身份」（统一认证账号 + 教务学号）为 widget key：换号 / 登出
时整块重建，旧账号的 GPA、余额不会残留在新账号视图里；`_onAuthChanged` 在
登录标记未变（A 号换 B 号）时也强制重建，保证 key 被重新求值。

## 5. Phase 2 目标信息架构（Workstream A 合并后执行）

```
[页头] 我的                                    [登出图标]
────────────────────────────────────────────
身份摘要（仅已验证身份时）
  学号 2023xxxx · 2023 级          ← 只读，不可编辑
────────────────────────────────────────────
学习概览（已落地，可微调排版）
  GPA 3.82   均分 86.4
  已获学分 42/60          一卡通 ￥128.50
  更新于 12 分钟前
────────────────────────────────────────────
账号与子系统
  一卡通     已登录 · 余额 ￥128.50      >   ← Workstream A 后：主认证入口
  教务系统   已登录                      >   ← 保留为子系统会话状态/诊断入口
  （未同步时）从一卡通同步教务会话
────────────────────────────────────────────
通用
  设置 >
  意见反馈 >
────────────────────────────────────────────
              嘉兴大学 v1.3.x
```

设计约束（沿用现状，不新造视觉语言）：

1. **层级**：页头 → 数据 → 账号 → 通用 → 版本号；区块之间用 `AppSpacing`
   间隔，**不**给每个区块套独立圆角卡片（现状已是「磁贴 + 平列表行」的混合，
   重构目标是收敛为一种表面）。
2. **圆角 / 阴影**：沿用 `AppRadius.control`、`AppTileSurface`（实底不模糊）；
   禁止渐变、禁止叠加阴影、禁止玻璃拟态堆叠。
3. **数据诚实**：所有数值来自 §4 聚合器；缺失显示 `--`，空态给一句解释，不
   伪造 0、「暂无」与「不适用」要区分开（例如教务未公开分项 ≠ 0 分）。
4. **次级入口**：子系统登录 / 会话诊断放进「账号与子系统」组，不与主概览
   争夺视觉层级。
5. **退出登录**：保持在页头图标（现状），确认框文案改为「退出后…」并保留四步
   登出语义；账号切换 = 先登出再登录，不新增「切换账号」按钮。

## 6. Phase 2 待办（依赖 Workstream A / 需单独决策）

| # | 事项 | 状态 | 说明 |
|---|---|---|---|
| 1 | 合并两块账号磁贴为「一卡通主认证 + 教务子系统」 | ✅ 已实施 | 已登录点按开该域证据/操作弹层；教务弹层兼作子系统入口（磁贴不再直弹登录——否则同步入口不可达）；一卡通磁贴未登录仍直弹统一认证登录（主认证） |
| 2 | 过期缓存只读展示（`PrivateOwnerCache` 增加 stale 读取） | 未做 | 当前 TTL 15min，过期后概览变空；加 `cachedStale`（仍校验 owner/scope，只放宽 TTL）+ 明确「上次更新」文案 |
| 3 | 第二课堂学分纳入概览 | 未做 | 现在每次 `my` 都联网，**不在概览里加该请求**；若要展示需单独做缓存 + TTL 设计 |
| 4 | 身份摘要（学号 / 年级） | ✅ 已实施 | 学号取 `verifiedAccount` / `verifiedStudentId`；年级复用 `UserProfileController.effectiveEnrollmentYear`；姓名 / 学院**无来源**，不展示 |
| 5 | 进入页面不测活 | ✅ 已实施 | `_refreshStatus` 网络测活与静默重试已删除；本地会话判定 + 弹层内手动「检测会话状态」 |
| 6 | 子系统诊断入口 | ✅ 已实施 | 弹层证据分行（会话 / 账号或学号 / 凭据存在性）+ 手动诊断，结果只表达「有效 / 已失效 / 网络异常无法确认」 |

## 7. 验收

- 本次：`flutter test test/features/my/ test/features/grades/` 全绿；
  `flutter analyze` 对改动文件无告警。
- Phase 2：在真机 .dev 包走查「未登录 / 仅一卡通 / 双登录 / 换号 / 登出」五态，
  确认概览不会跨账号残留、空态不出现伪造数字；`my_page_test.dart` 的登出
  用例保持全绿。
