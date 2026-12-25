# 导航地图 / Navigation Map

> 交叉核对来源：`lib/app/routes.dart`（全部 GoRoute 定义，逐条读取）、`lib/core/config/feature_entry_catalog.dart`（入口注册）、`lib/core/actions/`（深链 action id）、真机实跑（`edu.zjxu.jxucampushub.dev`，2026-11-09）。
> 本文只描述**现状**，不含建议。

## 1. 顶层结构

```
GoRouter (initialLocation: '/')
└── StatefulShellRoute  ← AppShellPage + AppShellBranchContainer
    ├── branch 0  '/'    → HomePage       （裸 builder:）
    └── branch 1  '/my'  → MyPage         （裸 builder:）
└── 31 条 _appRoute()   → MaterialPage   （全部为顶层，与 shell 同级）
```

关键事实：

- **只有 2 个 shell branch**。设计文档与用户心智中的「主页 / 功能 / 我的」三段式，在代码里是 **2 个 branch + 1 个滚动锚点**。见 §4。
- 推入页共 **31 条**，全部与 shell **同级注册**，没有任何嵌套子路由。因此 `context.pop()` 的语义是「退回进入前的任意页」，而不是「退回父级列表」。
- `_appRoute` 包装 `MaterialPage` 是为了让 go_router 18 接回 `pageTransitionsTheme`；shell 分支根必须保持裸 `builder:`，否则每次切 tab 都会触发一次页面转场。
- 无 redirect、无 guard 路由。鉴权发生在页面内部（`AuthRequiredView` / 登录弹层），**不在路由层**。这意味着未登录也可以 push 到任意业务页，页面自行降级。

## 2. 路由全表（33 条 GoRoute）

深度按「用户从启动到该页需要的最少跳转次数」计，`shell = 0`。

| # | name | path | 页面 | 深度 | 入口 | 备注 |
|---|---|---|---|---|---|---|
| 1 | home | `/` | HomePage | 0 | 启动 / dock 主页 | shell branch 0 |
| 2 | my | `/my` | MyPage | 0 | dock 我的 | shell branch 1 |
| 3 | schedule | `/schedule` | SchedulePage | 1 | 首页 Hero「查看课表」/ 功能区和常用 tile / 课表 action | |
| 4 | grades | `/grades` | GradesPage | 1 | 功能区 学习教务 | 内含 2 个分段 |
| 5 | academic-progress | `/academic-progress` | GradesPage(initialView: progress) | 1 | **仅**旧快捷方式 / action `academic-progress.open` | 兼容别名，无 UI 入口 |
| 6 | exam | `/exam` | ExamPage | 1 | 功能区 学习教务 | |
| 7 | ai-export | `/ai-export` | AiExportPage | 1 | 仅 我的 →「导出给 AI」 | 无 catalog 条目、无 action |
| 8 | shuati-practice | `/shuati-practice` | ShuatiWebViewPage | 1 | 功能区 学习教务 | WebView 外壳 |
| 9 | campus-card | `/campus-card` | CampusCardPage | 1 | 功能区 校园生活 / 首页资产行 | |
| 10 | campus-card-payment | `/campus-card-payment` | CampusCardPaymentPage | 1 | 校园卡页「付款码」tile / action | 隐藏 WebView RPC |
| 11 | service-hall | `/service-hall` | ServiceHallPage | 1 | 功能区 办事与通知 | |
| 12 | library | `/library` | LibraryPage | 1 | 功能区 学习教务 | 外壳极薄（6.6KB） |
| 13 | library-book | `/library/book/:bid` | LibraryBookPage | 2 | 图书馆检索结果 | 带 query `title` |
| 14 | library-borrows | `/library/borrows` | LibraryBorrowsPage | 2 | 图书馆页内入口 | |
| 15 | physical-test | `/physical-test` | PhysicalTestPage | 1 | 功能区 学习教务 | |
| 16 | second-classroom | `/second-classroom?id=` | SecondClassroomPage | 1 | 功能区 / action / 订阅通知 | 详情为页内展开，非独立路由 |
| 17 | settings | `/settings` | SettingsPage | 1 | 我的 → 设置 | 37KB，全应用最大单页 |
| 18 | appearance | `/appearance` | AppearancePage | 2 | 设置 → 主题与色彩 | |
| 19 | personalization | `/personalization` | PersonalizationPage | 2 | 设置 → 个性化 | |
| 20 | background-editor | `/background-editor` | BackgroundEditorPage | 3 | 个性化 → 更换壁纸 | **需 `extra: BackgroundEditorArgs`**，直接 push 会渲染空 Widget |
| 21 | desktop-background | `/desktop-background` | DesktopBackgroundPage | 2 | 设置 → 桌面组件与后台 | |
| 22 | about | `/about` | AboutPage | 2 | 设置 → 关于 | |
| 23 | performance-diagnostics | `/performance-diagnostics` | PerformanceDiagnosticsPage | 2+ | 无 UI 入口 | 未启用时 fail closed |
| 24 | notification-center | `/notification-center` | NotificationCenterPage | 1 | 首页铃铛 / action | 内含 tab |
| 25 | notice-detail | `/notice-detail` | NoticeDetailPage | 2 | 首页公告卡 / 通知中心 | **需 `extra: {title,url}`**，直接 push 得「通知详情」+ 空 URL |
| 26 | sjjx-notice-list | `/sjjx-notice-list` | SjjxNoticeListPage | 1 | 功能区 办事与通知 | 与 25 是两套通知呈现 |
| 27 | dorm-electricity | `/dorm-electricity` | DormElectricityPage | 1 | 功能区 / 首页资产行 | |
| 28 | dorm-electricity-settings | `/dorm-electricity-settings` | DormElectricitySettingsPage | 2 | 宿舍电费 → ⋮ | 29KB，未出现在任何入口表 |
| 29 | external-webview | `/external-webview` | 三选一分派 | 1 | 微生活 / 校务服务 / 教务网页版 | 见 §5 |
| 30 | changxing-jiada | `/changxing-jiada` | ChangxingJiadaPage | 1 | 功能区 校园生活 | 32.8KB |
| 31 | leave-request | `/changxing-jiada/leave-request` | ChangxingLeaveFormPage | 2 | 畅行嘉大 → 请假 | |
| 32 | leave-school | `/changxing-jiada/leave-school` | ChangxingLeaveFormPage | 2 | 畅行嘉大 → 离校 | 与 31 共用页面类 |
| 33 | back-school | `/changxing-jiada/back-school` | ChangxingBackSchoolFormPage | 2 | 畅行嘉大 → 返校 | |
| 34 | overtime | `/changxing-jiada/overtime` | ChangxingOvertimeFormPage | 2 | 畅行嘉大 → 加班 | |

（编号 34 行 = 33 条 GoRoute，其中 `leave-request` 与 `leave-school` 共用一个页面类。）

### 深度分布

| 深度 | 数量 | 页面 |
|---|---|---|
| 0（shell 根） | 2 | 主页、我的 |
| 1 | 19 | 课表、成绩、考试、刷题、校园卡、付款码、服务大厅、图书馆、体测、第二课堂、设置、通知中心、实践通知、宿舍电费、畅行嘉大、AI 导出、教务进度别名、external-webview |
| 2 | 11 | 图书馆详情、借阅、外观、个性化、桌面组件、关于、通知详情、电费设置、请假/离校/返校/加班 |
| 3 | 1 | 背景编辑器 |

最深路径：`我的 → 设置 → 个性化 → 更换壁纸` = 3 次 push。这也是全应用唯一的三级链路。

### 断链与不对称

1. **`ai-export` 是孤儿**：它有路由、有页面，但 `feature_entry_catalog` 无条目、无 action id，只能从「我的」页第二行进入。功能区搜索搜不到它。
2. **`academic-progress` 是纯别名**：同一页面 `GradesPage` 被两条路由实例化，`initialView` 不同。用户在成绩页切分段不会改 URL，返回手势会直接离开成绩页而不是退回「课程成绩」分段。
3. **`notice-detail` 与 `sjjx-notice-list` 是两套通知模型**：前者吃 `extra` 的标题+URL 走 WebView 正文，后者是原生列表。首页公告区、通知中心、实践通知三个入口各自指向不同实现。
4. **`dorm-electricity-settings` 只能从宿舍电费的 ⋮ 菜单进**，不在 catalog，不在搜索。
5. **需要 `extra` 的路由共 4 条**（`background-editor`、`notice-detail`、`external-webview`、`library-book` 的 query），全部无参数校验兜底 → 深链或快捷方式命中时表现为空白页或标题错乱。
6. **`external-webview` 一个路由三种页面**（`AcademicWebEntryPage` / `UnifiedAuthProtectedWebViewPage` / `WebViewPage`），由 `extra` 三个布尔开关决定。导航图上它是一个节点，实际是三个不同外壳。

## 3. 深链 / 快捷方式 action

`jxucampushub://action/<id>`，白名单校验，`-p <pkg>` 投递到运行中实例。

| action id | 目标路由 | catalog 条目 |
|---|---|---|
| `schedule.open` / `schedule.today` | `/schedule` | schedule |
| `grades.open` | `/grades` | grades |
| `academic-progress.open` | `/academic-progress` | —（无条目） |
| `exam.open` | `/exam` | exam |
| `academic-web.open` | `/external-webview`（academicEntry） | academic-web |
| `shuati.open` | `/shuati-practice` | shuati-practice |
| `second-classroom.open` | `/second-classroom` | second-classroom |
| `library.open` | `/library` | library |
| `campus-card.open` | `/campus-card` | campus-card |
| `campus-card.payment` | `/campus-card-payment` | campus-card-payment |
| `campus-card.recharge` / `.reset-password` | `/campus-card-payment`（内部 tab） | — |
| `electricity.open` / `.recharge` | `/dorm-electricity` | dorm-electricity |
| `notice.inbox` | 首页公告区锚点 | —（无独立路由） |
| `notification.center` | `/notification-center` | notification-center |
| `service-hall.open` | `/service-hall` | service-hall |
| `changxing-jiada.open` | `/changxing-jiada` | changxing-jiada |
| `sjjx-notice.open` | `/sjjx-notice-list` | sjjx-notice-list |
| `one-stop-service.open` | `/external-webview` | one-stop-service |
| `micro-life.open` | `/external-webview` | micro-life |
| `physical-test.open` | `/physical-test` | physical-test |

**缺口**：`ai-export`、`about`、`settings` 子页、`library-borrows`、`dorm-electricity-settings`、四个畅行嘉大表单均**不可深链**。桌面组件与通知点击能到达的面，比用户能自己「收藏 / 快捷方式」的面更广。

## 4. 「功能」不是页面

这是当前导航模型里最容易误判的一点：

```
HomePage
└── CustomScrollView
    ├── HomePrimaryStatusHero        ← Hero（今天没课 · 下一节）
    ├── HomeAssetStrip               ← 资产行（校园卡 / 宿舍电费）
    ├── HomeCampusNoticeSection      ← 条件渲染，可能整体消失
    └── FunctionZoneSection          ← 功能区（搜索 + 常用 + 3 个分类）
```

- `FunctionZoneSection`（`lib/features/home/function_zone/function_zone_section.dart`，20.3KB）是 Home 滚动视图里的**一个 section**，不是路由、不是 branch、不是页面。
- dock 的第三项「功能」是**滚动锚点**：点击 → `scrollTo(anchor)`；滚动经过锚点 → ScrollSpy 把选中态改成「功能」。
- 后果：用户在主页滚到功能区，dock 高亮「功能」；此时按返回键**不会**回到 Hero，而是直接退出 App（因为仍在 `/`）。选中态与导航栈脱钩，dock 表达的是「视口位置」，不是「当前位置」。
- 后果：功能区做不了深链、拿不到独立滚动状态、无法在自己的页面内 push 后保持位置感。`notice.inbox` action 也只能滚到公告锚点。

### dock 与真实可达面

| dock 项 | 实际行为 | 是否在导航栈里 |
|---|---|---|
| 主页 | `goBranch(0)` | 是 |
| 功能 | `scrollTo(functionZoneAnchor)` | **否** |
| 我的 | `goBranch(1)` | 是 |

## 5. 弹层与页内视图（不进导航栈）

这些不产生路由，因此**不计入深度**，但都是独立可截图的界面状态。

### 5.1 底部弹层（`showModalBottomSheet` / `showGlassSheet`）

| 弹层 | 触发 | 文件 |
|---|---|---|
| 课程详情 · `DraggableScrollableSheet` | 课表点课程块 | `schedule_page.dart:145` |
| 调课 / 变更说明 sheet | 课表 | `widgets/schedule_change_sheet.dart` |
| 寝室选择 sheet | 宿舍电费首次设置 | `dorm_room_picker_sheet.dart` |
| 区域选择（省市区） | 畅行嘉大表单 | `changxing_area_picker_dialog.dart`（名为 dialog，实现为 sheet 风格弹层） |
| HSV 取色器 sheet | 个性化 → 自定义主题色 | `settings/widgets/hsv_color_picker_sheet.dart` |

### 5.2 对话框（`showGlassDialog` → 亚克力 AlertDialog）

| 对话框 | 触发 | 文件 |
|---|---|---|
| 通用确认框 | 登出、清缓存、删除日程等 | `app_feedback.dart:89`（唯一合法入口） |
| 更新可用 | 我的 → 关于 → 检查更新 | `update_dialog.dart:31` |
| 受管更新 | 应用内更新状态机 | `update_dialog.dart:45` |
| 日历同步目标选择 | 设置 → 同步到系统日历 | `settings_page.dart:803` |
| 可写日历选择 | 上一项的第二步 | `settings_page.dart:869` |
| 遗留日程清理向导 | 设置 → 扫描遗留日程 | `calendar_legacy_cleanup_dialog.dart`（13.8KB，含扫描/预览/确认三步） |
| 登录（统一认证） | 任意需鉴权动作 | `login_shell.dart:267` `showGeneralDialog` |
| 登录（弱网/重登） | 同上 | `login_shell.dart:318` |

### 5.3 弹出菜单（`PopupMenuButton`）

| 位置 | 菜单内容 | 文件 |
|---|---|---|
| 课表 AppBar | 3 项（含导入 / 周次） | `schedule_page.dart:267` |
| 校园卡 ⋮ | 充值 / 重置密码 / 账单 | `campus_card_page.dart:226` |
| 付款码 | 切换码 / 刷新 | `campus_card_payment_page.dart:372` |
| 宿舍电费 ⋮ | 设置 / 刷新 | `dorm_electricity_page.dart:312` |
| 通知详情 | 复制链接 / 浏览器打开 | `notice_detail_page.dart:136` |
| 第二课堂 | 排序（最新 / 报名截止…） | `second_classroom_page.dart:762` |
| 通用 WebView | 刷新 / 浏览器打开 / 复制 | `webview_page_build.dart:166` |
| 刷题 WebView | 同上 | `shuati_webview_page.dart:137` |

### 5.4 页内视图（Segmented / Tab / 展开）

| 视图 | 所属页 | 机制 |
|---|---|---|
| 课程成绩 / 学业进度 | 成绩 | `SegmentedButton`，切换不换路由 |
| 本学期 / 全部学期 | 成绩 | term chips |
| 通知分类 tab | 通知中心 | 页内 tab |
| 活动列表 / 活动详情 | 第二课堂 | 页内状态切换（`initialActivityId` 可直入详情） |
| 主页 / 功能 / 我的 预览 | 个性化 | `SegmentedButton` + `HomeSurfaceScene` |
| 填充方式 铺满/适应/居中 | 个性化 | segmented |
| 主页滚动分区 | 主页 | 单一 `CustomScrollView` + 锚点 |

### 5.5 内嵌 WebView

| 外壳 | 用途 |
|---|---|
| `WebViewPage` | 通用外链（`/external-webview` 默认分支） |
| `UnifiedAuthProtectedWebViewPage` | 需统一认证的资源，自带登录弹层与 CAS 拦截 |
| `AcademicWebEntryPage` | 教务 H5，headless 选路 + 直连→WebVPN 一次兜底 |
| `ShuatiWebViewPage` | 刷题助手（独立外壳） |
| `CampusCardPaymentPage` 内隐藏 WebView | epay100 RPC，用户不可见 |
| `NoticeDetailPage` 内 WebView | 公告正文 |

## 6. 入口 / 路由一致性核对

| 检查项 | 结果 |
|---|---|
| routes.dart 中定义的 GoRoute | 33 |
| feature_entry_catalog 中注册的条目 | 16 |
| 有 catalog 条目但无独立路由 | 2（micro-life、one-stop-service → 共用 `/external-webview`） |
| 有路由但无 catalog 条目 | `ai-export`、`academic-progress`、`library/book`、`library/borrows`、`dorm-electricity-settings`、`about`、`appearance`、`personalization`、`background-editor`、`desktop-background`、`performance-diagnostics`、`notice-detail`、4 个畅行嘉大表单、`settings` |
| 功能区实际渲染的 tile 数 | 17（catalog 16 + 付款码） |
| 常用组重复出现的 tile | 5（课表、成绩查询、考试安排、一卡通、宿舍电费） |
| 深度 ≥3 的页面 | 1（背景编辑器） |
| 需 `extra` 才能正确渲染的路由 | 3（background-editor、notice-detail、external-webview 的部分分支） |
| 无任何 UI 入口的路由 | 1（performance-diagnostics，且自身 fail closed） |
