# 页面 / 状态索引 — Screen Inventory

> 交叉核对方式：`lib/app/routes.dart`（33 条 GoRoute 逐条读取）× `lib/features/**/_page.dart`（41 个页面级文件）× 状态组件实际引用（`rg` 统计，见 §1）× 真机实跑截图（`docs/design-baseline/screenshots/`，设备 1156×2510 @3.0x）。
> 「状态」列只记录**代码里真的存在分支**的状态，不记录「应该有」的状态。空格表示该状态没有专门实现。

## 0. 范围声明

页面级文件 41 个，其中：

- 33 个由 GoRoute 直接实例化（含 1 个页面类被两条路由复用：`GradesPage`）。
- 5 个从其他页面在运行时构造、无独立路由：`campus_card_fallback_payment_page`（付款码降级）、`changxing_area_picker_dialog`、`dorm_room_picker_sheet`、`schedule_change_sheet`、`calendar_legacy_cleanup_dialog`、`hsv_color_picker_sheet`、`update_dialog`。
- 3 个是页内子视图：`academic_progress_view`（成绩页分段）、`practice_notice_list_view`（通知中心 tab）、`function_zone_section`（主页 section）。

**不计入本索引**：纯 service、model、coordinator 文件（`home_presentation_resolver`、`campus_snapshot_coordinator`、`campus_widget_projection` 等），它们没有 UI。

## 1. 状态覆盖矩阵

图例：● 有专门实现 ／ ◐ 借用其他状态（如用空态表达失败） ／ ○ 无分支

| 页面 | 路由 | 加载 | 空 | 错误 | 未登录 | 部分 | 备注 |
|---|---|---|---|---|---|---|---|
| Home | `/` | ○ | ○ | ○ | ○ | ◐ | 首页无任何状态组件；公告区靠 `isNotEmpty` 静默消失 |
| My | `/my` | ○ | ○ | ○ | ○ | ◐ | 两行登录态卡片自行渲染已登录/未登录 |
| Schedule | `/schedule` | ● | ● | ● | ○ | ◐ | 教务鉴权由 guard 拦截，页面不自带未登录视图 |
| Grades | `/grades` | ● | ● | ● | ○ | ● | 分段 + 学期 chip + 分布条 |
| 学业进度 | `/academic-progress` | ● | ● | ● | ○ | ● | 与成绩页共用页壳 |
| Exam | `/exam` | ● | ● | ● | ○ | ◐ | |
| AI 导出 | `/ai-export` | ● | ○ | ○ | ○ | ◐ | **无空态、无错误态** |
| 刷题 | `/shuati-practice` | ◐ | ○ | ◐ | ○ | ○ | 线性进度条 + WebView 自身错误页 |
| Campus card | `/campus-card` | ○ | ○ | ○ | ● | ◐ | 无骨架屏，首帧即空 |
| 付款码 | `/campus-card-payment` | ● | ○ | ● | ● | ○ | |
| 付款码降级 | 无路由 | ○ | ○ | ● | ○ | ◐ | 隐藏 WebView 失败时兜底 |
| 服务大厅 | `/service-hall` | ○ | ○ | ○ | ○ | ◐ | 96 行，仅套 WebView |
| 图书馆 | `/library` | ○ | ○ | ○ | ● | ◐ | 129 行外壳 |
| 图书详情 | `/library/book/:bid` | ● | ● | ● | ○ | ◐ | |
| 借阅记录 | `/library/borrows` | ● | ● | ● | ● | ● | 分段 |
| 体测 | `/physical-test` | ● | ● | ● | ● | ● | 状态最完整之一 |
| 第二课堂 | `/second-classroom` | ◐ | ○ | ○ | ○ | ● | **不用 AppEmptyView/AppErrorView**，全部自绘 + snackbar |
| 设置 | `/settings` | ◐ | ○ | ○ | ○ | ◐ | 仅检查更新时 CPI |
| 外观 | `/appearance` | ○ | ○ | ○ | ○ | ○ | 48 行，纯静态 |
| 个性化 | `/personalization` | ○ | ○ | ○ | ○ | ○ | 158 行，无状态 |
| 壁纸编辑器 | `/background-editor` | ○ | ○ | ○ | ○ | ○ | 缺 `extra` 时渲染 `SizedBox.shrink()` |
| 桌面组件背景 | `/desktop-background` | ○ | ○ | ○ | ○ | ○ | |
| 关于 | `/about` | ○ | ○ | ○ | ○ | ○ | |
| 性能诊断 | `/performance-diagnostics` | ○ | ● | ○ | ○ | ○ | 未启用时 fail closed 到空态 |
| 通知中心 | `/notification-center` | ● | ● | ● | ● | ● | 但空态在首拉失败时也出现（真机实证） |
| 通知详情 | `/notice-detail` | ● | ○ | ● | ● | ◐ | |
| 实践通知 | `/sjjx-notice-list` | ● | ● | ● | ● | ◐ | |
| 宿舍电费 | `/dorm-electricity` | ● | ● | ○ | ○ | ● | 无错误态；失败时落到空态 |
| 电费设置 | `/dorm-electricity-settings` | ● | ○ | ● | ● | ◐ | |
| 畅行嘉大 | `/changxing-jiada` | ● | ○ | ● | ● | ◐ | 加载态实测常驻（服务不可达时无超时出口） |
| 请假 / 离校 | `/changxing-jiada/leave-request` `/leave-school` | ● | ○ | ○ | ○ | ○ | 同一页面类 |
| 返校 | `.../back-school` | ● | ○ | ○ | ○ | ○ | |
| 加班 | `.../overtime` | ● | ○ | ○ | ○ | ○ | 122 行 |
| 外部 WebView | `/external-webview` | ◐ | ○ | ◐ | ● | ○ | 三选一分派 |

**读法**：真正做全「加载 / 空 / 错误 / 未登录」四态组合的只有 **体测、借阅记录、通知中心、实践通知、第二课堂（自绘）** 五个。首页、我的、设置、外观、个性化、关于、桌面组件背景 **一个状态分支都没有**。

## 2. 核心页面（进入 OpenDesign 基线的 8 屏）

### 2.1 Home `/`

| 项 | 内容 |
|---|---|
| 所属 | `lib/features/home/`（home_page 823 行 + 7 个 widget + 11 个 model） |
| 进入 | 启动默认；dock「主页」 |
| 任务 | ① 一眼知道下一节课 ② 查余额/电量 ③ 到达任意功能 |
| 信息架构 | 环境行 → Hero（下一节课）→ 资产行（校园卡/电费）→ 校园公告（条件）→ 功能区（搜索 + 常用 + 3 分类）→ dock |
| 复用组件 | `AppTileSurface`、`AppSearchField`、`AppIconBadge`、`GlassNavBar` |
| 专有组件 | `HomePrimaryStatusHero`、`HomeAssetStrip`、`HomeCampusNoticeSection`、`FunctionZoneSection`、`HomeSurfaceScene` |
| 交互 | 纵向单一滚动；无 AppBar；点 Hero 进课表；点资产进对应页；点 tile 进页；长按 tile 置顶 |
| 返回 | 无返回；返回键退出 App |
| 状态 | 无加载/空/错误分支。教务未同步时 Hero 显示占位；公告为空时整段消失；资产未配置显示「未设置」 |
| 视觉问题 | dock 选中态由 ScrollSpy 驱动而非导航栈；功能区与 Hero 在同一滚动流里互相争夺首屏；公告消失无解释；`¥10.9` 与详情页 `10.90` 不一致 |
| 深度 | 0 |

### 2.2 功能区（Function Directory）— **非页面**

| 项 | 内容 |
|---|---|
| 所属 | `lib/features/home/function_zone/function_zone_section.dart`（20.3KB） |
| 进入 | dock「功能」= 滚动锚点；或手动滚动 |
| 任务 | 找到并进入 17 个功能之一 |
| 信息架构 | section 标题「功能」+「长按置顶」→ 搜索框 → 常用（1 大 + 2×2）→ 学习教务 8 → 校园生活 5 → 办事与通知 4 |
| 复用组件 | `AppSearchField`、`AppTileSurface`、`AppIconBadge` |
| 专有组件 | 分类分组网格、置顶拖拽（长按） |
| 交互 | 点 tile 进页；长按进入置顶编辑；搜索就地过滤 |
| 返回 | 无返回（不是路由） |
| 状态 | 搜索无结果时？未截图确认。置顶为空时回退默认顺序 |
| 视觉问题 | 常用组 5 项与分类组重复；17 个 tile 全部主色红，分类无色彩语义；服务大厅副标题是内部说明文案 |
| 深度 | 0（同一滚动容器） |

### 2.3 My `/my`

| 项 | 内容 |
|---|---|
| 所属 | `lib/features/my/my_page.dart`（923 行） |
| 进入 | dock「我的」 |
| 任务 | 确认登录态；进设置；导出数据 |
| 信息架构 | 标题「我的 / 嘉兴大学」+ 登出 → 账号组（点按进入对应服务）→ 统一认证卡 + 教务系统卡（并排）→ 设置行 → 导出给 AI 行 → 版本页脚 → dock |
| 复用组件 | `AppCard`、`AppIconBadge`、`AppListTile` |
| 专有组件 | 登录态双卡（含红点） |
| 交互 | 点卡片进对应服务；点设置/导出 push |
| 返回 | 无返回（shell 根） |
| 状态 | 已登录 / 未登录两态；无加载骨架（首帧空） |
| 视觉问题 | 账号组只有一组却带组标题；两卡并排在窄屏下副标题被压缩；「导出给 AI」与「设置」混在同一视觉层级 |
| 深度 | 0 |

### 2.4 Settings `/settings`

| 项 | 内容 |
|---|---|
| 所属 | `lib/features/settings/settings_page.dart`（986 行，全应用最大） |
| 进入 | 我的 → 设置 |
| 任务 | 改外观、学期、日历同步、后台、更新 |
| 信息架构 | 外观（主题与色彩 / 个性化）→ 学期（当前学期 / 开学日）→ 课表与后台（同步开关 / 课前提醒 / 扫描遗留日程 / 桌面组件与后台）→ 其他（检查更新 / 下载线路） |
| 复用组件 | `PlainListGroup`、`PlainListRow`、`AppDropdown`、`InfoPopoverButton` |
| 专有组件 | 学期行、下载线路 stepper |
| 交互 | 4 种右缘affordance 混排：chevron / switch / ⌃⌄ stpper / 静态值 |
| 返回 | 系统返回 → 我的 |
| 状态 | 无加载/空/错误；检查更新时 CPI |
| 视觉问题 | 一屏四类控件；「开学日」与「当前学期」并列但前者可点后者不可；开关是自绘描边样式，与 Material 不符 |
| 深度 | 1 |

### 2.5 Second classroom `/second-classroom`

| 项 | 内容 |
|---|---|
| 所属 | `lib/features/second_classroom/`（963 行 + widgets 文件） |
| 进入 | 功能区 / 订阅通知 / `?id=` 直入详情 |
| 任务 | 浏览活动、看详情、订阅招募提醒、报名（跳微信） |
| 信息架构 | AppBar（铃 / 外链）→ 搜索 → 筛选 chips → 计数 + 排序 + 筛选 → 活动卡列表 → 已加载全部 |
| 复用组件 | `AppSearchField`、`AppFilterChips`、`AppStatusTag` |
| 专有组件 | 活动卡（海报 + 元信息 + 人数进度）、详情展开态 |
| 交互 | 点卡展开详情（页内状态，非路由）；排序走 `PopupMenuButton` |
| 返回 | 详情展开时返回收起详情？未确认；否则 pop |
| 状态 | 自绘空态与错误态，**未用 AppEmptyView/AppErrorView**；私有 `_showSnackBar` 5 处，但它在 `second_classroom_page.dart:526` 内部转调 `AppFeedback.toast`，属命名夹层而非旁路 |
| 视觉问题 | chips 第 4 项被裁切；海报 72dp 内文字不可读；报名时间被截断；1 条数据时与「几乎空」无法区分 |
| 深度 | 1（详情 0.5） |

### 2.6 Schedule `/schedule`

| 项 | 内容 |
|---|---|
| 所属 | `lib/features/schedule/`（311 行 + course_cell + change_sheet） |
| 进入 | 功能区 / Hero / action |
| 任务 | 看本周/某周课程、点课看详情、切周 |
| 信息架构 | AppBar（3 个 trailing）→ 最近更新横幅 → 周次条（第 N 周 + 7 列）→ 时间轴 + 7 列网格 → 横向滚动条 |
| 复用组件 | `AppBanner` |
| 专有组件 | `ScheduleCourseCell`、`ScheduleChangeSheet`、周次条 |
| 交互 | 纵向滚周、横向滚日；点课程块开 `DraggableScrollableSheet` |
| 返回 | pop → 上一页 |
| 状态 | 加载 CPI、错误、空、线性进度条 |
| 视觉问题 | 课程名 2 字/行后省略；颜色无语义无图例；AppBar 3 个图标无标签；「最近更新」横幅常驻占位 |
| 深度 | 1 |

### 2.7 Grades `/grades`

| 项 | 内容 |
|---|---|
| 所属 | `lib/features/grades/`（816 行 + progress 606 行 + distribution bar） |
| 进入 | 功能区 / action；`/academic-progress` 直入第二段 |
| 任务 | 看绩点、学期、课程成绩；切学业进度 |
| 信息架构 | AppBar（搜索 / 刷新）→ 分段（课程成绩 / 学业进度）→ 学期 chips → 学期绩点（大字 + 3 指标）→ 5 段分布条 + 图例 → 更新时间 → 课程头 + 排序 → 课程卡列表 |
| 复用组件 | `SegmentedButton`（主题）、`AppFilterChips` |
| 专有组件 | 绩点大字块、`GradesDistributionBar` |
| 交互 | 分段切换、学期切换、排序、搜索 |
| 返回 | pop |
| 状态 | 加载/空/错误/骨架齐全 |
| 视觉问题 | 拉丁等级（A/A-/B+）与中文（良好）混排同一值列；分布条 5 段无标签只有图例；「22:04 更新」孤立成行 |
| 深度 | 1 |

### 2.8 Campus card `/campus-card`

见 `_work/observed.md` §Visual observations。要点：余额 76sp 大字 + 3 个动作磁贴 + 一句工程说明；~55% 视口空；无骨架屏；与宿舍电费同模板但标签/时间戳/状态位约定全不一致。

## 3. 其余页面（紧凑记录）

| 页面 | 路由 | 深度 | 进入 | IA 要点 | 状态 | 主要问题 |
|---|---|---|---|---|---|---|
| Exam | `/exam` | 1 | 功能区 | AppBar(刷新) → 空态 / 考试列表 | 全 | 空态用 `help_outline`（语义错误）且无引导动作 |
| AI 导出 | `/ai-export` | 1 | 我的 | 分段 → 勾选模块 → 预览 Markdown → 复制 | 仅加载 | 无空/错误；分段与成绩页同款但用途不同 |
| 刷题 | `/shuati-practice` | 1 | 功能区 | 线性进度 → WebView | 部分 | 外壳与通用 WebView 两套 |
| 付款码 | `/campus-card-payment` | 1 | 卡页/action | 码面 + 切换 + 刷新 | 全 | 与卡页视觉不连续 |
| 付款码降级 | — | — | 自动 | 原生兜底页 556 行 | 错误 | 一个「降级」页比主路径页更重 |
| 服务大厅 | `/service-hall` | 1 | 功能区 | 96 行，纯 WebView 壳 | 无 | 与微生活/校务服务无差别 |
| 图书馆 | `/library` | 1 | 功能区 | 检索框 + 入口 | 未登录 | 外壳仅 129 行，内容都在 WebView |
| 图书详情 | `/library/book/:bid` | 2 | 检索结果 | 书目 + 馆藏 | 全 | — |
| 借阅记录 | `/library/borrows` | 2 | 图书馆 | 分段 + 列表 | 全 | 状态最完整，可作为其他页模板 |
| 体测 | `/physical-test` | 1 | 功能区 | 成绩 + 预约 | 全 | 五项状态齐全，密度高 |
| 外观 | `/appearance` | 2 | 设置 | 手机预览 + 主题模式 + 9 色板 | 无 | 预览文字不可读；占位文案压住预览内容 |
| 个性化 | `/personalization` | 2 | 设置 | 同预览 + 壁纸 + 效果 | 无 | 说明文字被折叠裁切 |
| 壁纸编辑器 | `/background-editor` | 3 | 个性化 | 裁剪/缩放 | 无 | 缺 extra 时空页 |
| 桌面组件背景 | `/desktop-background` | 2 | 设置 | 组件背景预览 | 无 | — |
| 关于 | `/about` | 2 | 设置 | 版本/许可/致谢 | 无 | — |
| 性能诊断 | `/performance-diagnostics` | 2+ | 无入口 | 帧数据 | 空态 | 默认 fail closed |
| 通知中心 | `/notification-center` | 1 | 铃铛/action | 2 chips → 分组 → 裸文本行 | 全 | 空态表达失败（真机实证）；行无任何元信息 |
| 通知详情 | `/notice-detail` | 2 | 公告卡/通知中心 | 标题 + 时间 + 正文 | 加载/错误/未登录 | 章节标题与正文同字号 |
| 实践通知 | `/sjjx-notice-list` | 1 | 功能区 | 原生列表 | 全 | 与通知中心是两套模型 |
| 宿舍电费 | `/dorm-electricity` | 1 | 功能区/资产行 | 大字 + 进度 + 3 磁贴 | 加载/空/部分 | 101.73 与「100 度 / 100%」自相矛盾；无错误态 |
| 电费设置 | `/dorm-electricity-settings` | 2 | 电费 ⋮ | 寝室/提醒/阈值 | 全 | 776 行，无入口表登记 |
| 畅行嘉大 | `/changxing-jiada` | 1 | 功能区 | 4 类申请 + 记录 | 全 | 加载态无超时出口（实测常驻） |
| 请假/离校/返校/加班 | 4 条 | 2 | 畅行嘉大 | 表单 | 仅加载 | 4 个页面 3 套表单骨架 |
| 外部 WebView | `/external-webview` | 1 | 3 个入口 | 三选一外壳 | 全 | 一个路由三种页面 |

## 4. 弹层与页内视图

不进导航栈、不计深度，但都是需要单独设计的界面。完整清单见 `navigation-map.md` §5。此处只记状态：

| 弹层 | 是否有加载态 | 是否有错误态 |
|---|---|---|
| 课程详情 sheet | 无（数据已在内存） | 无 |
| 调课 sheet | 无 | 无 |
| 寝室选择 sheet | 有 | 无 |
| 区域选择 | 无 | 无 |
| HSV 取色器 | 无 | 无 |
| 通用确认框 | — | — |
| 更新可用 / 受管更新 | 有 | 有 |
| 日历同步两步弹窗 | 有 | 无 |
| 遗留日程清理三步 | 有 | 有 |
| 统一认证登录 | 有 | 有 |

## 5. 索引自身的可信度说明

- 33 条路由与 `routes.dart` 逐条核对，无遗漏、无虚构。
- 「状态」列由 `rg` 统计页面文件对 `AppEmptyView` / `AppErrorView` / `AuthRequiredView` / `SkeletonBox` / `CircularProgressIndicator` / `LinearProgressIndicator` / `RefreshIndicator` / `AppBanner` 的实际引用得出，**不是**根据设计文档推断。
- 未截到实际画面的状态：所有错误态、除公告/通知/电费外的空态、统一认证登录弹层、更新弹窗、课程详情 sheet、寝室选择 sheet。这些在代码中存在但**本轮无视觉证据**，不得用于 To-Be 对照。
- `second_classroom` 的空/错误态未使用共享组件，因此矩阵中记为「○」而非「●」——它有处理，但不走统一实现。
