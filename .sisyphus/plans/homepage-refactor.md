# 首页重构：信息密度重构 + 卡片扁平化布局

## TL;DR

> **Quick Summary**: 将首页从 ShipCard 包裹的多卡片布局重构为校园仪表盘风格——纯扁平、紧凑间距、分割线分隔，删除冗余区块，一屏展示更多信息。
>
> **Deliverables**:
> - 重写后的 `home_page.dart`（保留所有业务逻辑，仅重构 UI 树）
> - 页面底色调整（仅首页级别）
>
> **Estimated Effort**: Short
> **Parallel Execution**: NO - 单文件顺序修改
> **Critical Path**: Task 1 → Task 2 → Task 3 → Task 4 → Task 5

---

## Context

### Original Request
首页重构，信息密度重构，卡片扁平化布局

### Interview Summary
**Key Discussions**:
- 卡片扁平化：纯扁平 + 分割线（去掉 ShipCard 包裹、渐变、阴影）
- 信息密度：紧凑型（减少 padding/间距）
- 功能增减：精简区块（移除待办提醒、校园动态）
- 参考风格：校园仪表盘 dashboard

**Research Findings**:
- 当前首页 1133 行，7 个私有 Widget 类，使用 CustomScrollView + SliverAppBar
- 依赖 4 个异步服务：CampusCardService, DormElectricityService, NoticeService, ScheduleService
- ShipCard 是统一卡片组件（上方圆角16dp，下方8dp），重构后首页不再使用
- 有未使用的字段和方法（flutter analyze 报告）

### Metis Review
**Identified Gaps** (addressed):
- 背景色修改范围：使用页面级别 override，不影响全局
- TodayOverview 数据保持硬编码（重构范围不包含数据接线）
- NextClassCard 用 Container 替代 ShipCard（统一 12dp 圆角）
- 暗色模式：保留现有暗色主题，新布局使用 Theme.of(context) 适配
- 通知相关代码全部清理（移除 NoticeService/NoticeModel import）
- 签到/导航按钮在有课状态下保留

---

## Work Objectives

### Core Objective
将首页从 ShipCard 包裹的多卡片布局重构为校园仪表盘风格——纯扁平、紧凑间距、分割线分隔

### Concrete Deliverables
- 修改 `lib/features/home/home_page.dart`：重写 build 方法和所有区块 Widget

### Definition of Done
- [ ] `flutter analyze` 返回 0 issues
- [ ] 首页启动无崩溃
- [ ] 3 个 NextClassCard 状态正确渲染
- [ ] 统计栏 4 项等宽平铺 + 垂直分割线
- [ ] 服务网格 4×2 紧凑布局，无 ShipCard 包裹
- [ ] 待办提醒和校园动态区块完全移除
- [ ] 页面可滚动

### Must Have
- 保留所有业务逻辑方法不变（_refreshAll, _refreshCampusCardBalance, _refreshDormElectricity, _refreshNextCourse, _openSchedule 等）
- 保留 NextClassCard 三种状态：未登录、已登录无课、已登录有课
- 保留所有 context.pushNamed 导航调用
- 保留 SemesterCalendar listener setup/teardown

### Must NOT Have (Guardrails)
- 不修改任何 Service 文件、Model 文件或 core 代码
- 不修改 routes.dart
- 不修改 theme.dart 全局值
- 不引入新的依赖包或状态管理
- 不修改 ShipCard 组件定义
- 不将硬编码的统计数据接线到真实数据（这是功能新增，不是重构）
- 不添加动画、过渡效果或滚动特效
- 不拆分首页为多个文件
- 不"改进"课程匹配逻辑

---

## Verification Strategy (MANDATORY)

> **ZERO HUMAN INTERVENTION** - ALL verification is agent-executed.

### Test Decision
- **Infrastructure exists**: NO
- **Automated tests**: None (项目无测试基础设施)
- **Agent-Executed QA**: Playwright 截图 + flutter analyze

### QA Policy
每个任务完成后执行：
- `flutter analyze` → 0 issues
- Playwright 截图验证 UI 渲染

---

## Execution Strategy

### Sequential Execution (单文件修改)

```
Step 1: 移除死代码 + 清理状态
Step 2: 替换 SliverAppBar 为固定酒红色头部卡片
Step 3: 替换 TodayOverview 为扁平统计栏
Step 4: 服务网格紧凑化
Step 5: 背景色 + 间距 + 最终打磨
```

### Dependency Matrix
- Step 1: 无依赖（清理最先做最安全）
- Step 2: 依赖 Step 1（移除 SliverAppBar 需要先移除 sliver 引用的死代码）
- Step 3: 依赖 Step 2（布局重构后调整统计栏位置）
- Step 4: 依赖 Step 2（布局重构后调整网格）
- Step 5: 依赖 Step 3, Step 4（最终打磨在所有区块完成后）

### Agent Dispatch Summary
- Step 1: **quick** - 清理 import、移除死代码
- Step 2: **visual-engineering** - 重构头部卡片和整体布局
- Step 3: **visual-engineering** - 重构统计栏
- Step 4: **visual-engineering** - 重构服务网格
- Step 5: **visual-engineering** - 最终打磨

---

## TODOs

---

- [x] 1. 移除死代码 + 清理状态变量

  **What to do**:
  - 移除 `_buildTodoReminders()` 方法和 `_TodoItem` widget 类
  - 移除 `_buildCampusNews()` 方法和 `_NewsCard` widget 类
  - 移除 `_notices`、`_currentNoticeIndex`、`_refreshNotices()` 状态/方法
  - 移除 `NoticeService` 和 `NoticeModel` import
  - 移除 `DormElectricityService` import（如果重构后首页不再使用宿舍电费）
  - 移除 `build()` 中 TodoReminders 和 CampusNews 的 sliver 条目
  - 移除 `_openDormElectricity()` 方法（未使用）
  - 移除 `_campusCardBalanceValue` 字段（未使用）
  - 移除 `_dormElectricity` 字段（未使用，如果宿舍电费卡片移除）
  - 移除 `_buildTodayOverview` 中对 `_dormElectricity` 的引用
  - 运行 `flutter analyze` → 0 issues

  **Must NOT do**:
  - 不修改任何业务逻辑方法
  - 不修改服务层代码

  **Recommended Agent Profile**:
  - **Category**: `quick`
    - Reason: 纯代码清理，不涉及 UI 设计
  - **Skills**: []
    - No specialized skills needed

  **Parallelization**:
  - **Can Run In Parallel**: NO
  - **Parallel Group**: Sequential Step 1
  - **Blocks**: Task 2
  - **Blocked By**: None

  **References**:
  - `lib/features/home/home_page.dart:599-635` - TodoReminders 方法，需整体删除
  - `lib/features/home/home_page.dart:637-681` - CampusNews 方法，需整体删除
  - `lib/features/home/home_page.dart:69-73` - _refreshNotices 方法
  - `lib/features/home/home_page.dart:26-27` - _notices, _currentNoticeIndex 字段声明
  - `lib/features/home/home_page.dart:8-9` - NoticeService, NoticeModel import

  **Acceptance Criteria**:
  - [ ] `flutter analyze` 返回 0 issues
  - [ ] 无 NoticeService/NoticeModel 相关 import
  - [ ] build() 方法中无 TodoReminders 和 CampusNews sliver

  **QA Scenarios**:

  ```
  Scenario: flutter analyze 通过
    Tool: Bash (flutter analyze)
    Preconditions: 代码修改完成
    Steps:
      1. 运行 flutter analyze
    Expected Result: 0 issues found
    Failure Indicators: 存在 error 或 warning
    Evidence: .sisyphus/evidence/task-1-analyze.txt
  ```

  **Commit**: YES
  - Message: `refactor(home): 移除首页死代码和未使用的状态变量`
  - Files: `lib/features/home/home_page.dart`

---

- [x] 2. 替换 SliverAppBar 为固定酒红色头部卡片 + 重构布局

  **What to do**:
  - 移除 `_buildSliverAppBar()` 方法
  - 移除 `_headerSolid` 状态变量和 `NotificationListener` 滚动监听
  - 将 `CustomScrollView` + slivers 替换为 `SingleChildScrollView` + `Column`
  - 新增固定酒红色头部卡片：
    - Container + BoxDecoration(color: AppColors.primary, borderRadius: BorderRadius.circular(12))
    - 内边距 16dp
    - 保留 NextClassCard 的三种状态逻辑整合到头部卡片中
    - 未登录：显示 "下节课" + "登录后查看课程" + 箭头
    - 已登录无课：显示 "下节课" + "近期无课" + 绿色勾
    - 已登录有课：显示课程名标签 + 时间 + 地点 + 签到/导航按钮
    - 点击跳转课表页面
  - 页面底色设置为 #F5F5F5（通过 Container 包裹，不影响全局主题）
  - 移除 `_NextClassCard` 类（逻辑合并到新的 header 构建方法中）
  - 移除 `_CardActionButton` 类
  - 运行 `flutter analyze` → 0 issues

  **Must NOT do**:
  - 不修改业务逻辑（_refreshNextCourse, _slotTimeRange 等）
  - 不修改课程匹配逻辑
  - 不添加动画效果

  **Recommended Agent Profile**:
  - **Category**: `visual-engineering`
    - Reason: 涉及 UI 布局重构和视觉样式调整
  - **Skills**: []
    - No specialized skills needed

  **Parallelization**:
  - **Can Run In Parallel**: NO
  - **Parallel Group**: Sequential Step 2
  - **Blocks**: Task 3, Task 4
  - **Blocked By**: Task 1

  **References**:
  - `lib/features/home/home_page.dart:327-404` - 当前 SliverAppBar 实现
  - `lib/features/home/home_page.dart:686-911` - 当前 _NextClassCard 实现（三种状态）
  - `lib/features/home/home_page.dart:913-948` - 当前 _CardActionButton 实现
  - `lib/app/theme.dart:7` - AppColors.primary = #8B1A2D

  **Acceptance Criteria**:
  - [ ] `flutter analyze` 返回 0 issues
  - [ ] 无 SliverAppBar 使用
  - [ ] 无 NotificationListener 包裹
  - [ ] 酒红色头部卡片圆角 12dp，内边距 16dp
  - [ ] 未登录状态显示 "登录后查看课程"
  - [ ] 已登录无课状态显示 "近期无课"
  - [ ] 已登录有课状态显示课程名、时间、地点
  - [ ] 页面底色为 #F5F5F5

  **QA Scenarios**:

  ```
  Scenario: 首页渲染无崩溃
    Tool: Bash (flutter run)
    Preconditions: 应用启动
    Steps:
      1. 启动应用
      2. 等待首页加载
    Expected Result: 首页正常显示，无红屏/崩溃
    Failure Indicators: 红屏、异常、渲染错误
    Evidence: .sisyphus/evidence/task-2-homepage-render.png

  Scenario: 头部卡片样式验证
    Tool: Playwright (截图)
    Preconditions: 首页已加载
    Steps:
      1. 截取首页顶部区域
    Expected Result: 酒红色背景卡片，圆角，"下节课" 标签可见
    Failure Indicators: 无卡片、颜色错误、圆角错误
    Evidence: .sisyphus/evidence/task-2-header-card.png
  ```

  **Commit**: YES
  - Message: `refactor(home): 替换 SliverAppBar 为固定酒红色头部卡片`
  - Files: `lib/features/home/home_page.dart`

---

- [x] 3. 替换 TodayOverview 为扁平统计栏

  **What to do**:
  - 移除 `_buildTodayOverview()` 方法和 `_OverviewItem` 类
  - 移除水平滚动 `ListView.separated` 实现
  - 替换为 `Row` + `Expanded` 子项 + `Container(width: 1, color: #E0E0E0)` 垂直分割线
  - 白色背景（surface #FFFFFF），内边距 垂直12dp / 水平16dp
  - 4 个统计项等宽平铺：
    - 图标 + 数值 + 标签，垂直居中
    - 今日课程(3节)、待办事项(2项)、卡余额(¥$_campusCardBalance)、校园网(已连接)
  - 仅卡余额动态绑定，其余保持硬编码
  - 统计栏外层用 Container 包裹，白色背景 + 圆角 8dp
  - 运行 `flutter analyze` → 0 issues

  **Must NOT do**：
  - 不将硬编码数据接线到真实服务
  - 不添加点击交互
  - 不修改 `_campusCardBalance` 的数据获取逻辑

  **Recommended Agent Profile**:
  - **Category**: `visual-engineering`
    - Reason: 涉及 UI 布局重构
  - **Skills**: []

  **Parallelization**:
  - **Can Run In Parallel**: NO
  - **Parallel Group**: Sequential Step 3
  - **Blocks**: Task 5
  - **Blocked By**: Task 2

  **References**:
  - `lib/features/home/home_page.dart:419-502` - 当前 TodayOverview 实现
  - `lib/features/home/home_page.dart:950-963` - 当前 _OverviewItem 数据类

  **Acceptance Criteria**：
  - [ ] `flutter analyze` 返回 0 issues
  - [ ] 统计栏 4 项等宽显示
  - [ ] 项之间有垂直分割线 (#E0E0E0, 1px)
  - [ ] 白色背景，内边距 12/16
  - [ ] 卡余额显示动态值

  **QA Scenarios**:

  ```
  Scenario: 统计栏布局验证
    Tool: Playwright (截图)
    Preconditions: 首页已加载
    Steps:
      1. 截取统计栏区域
    Expected Result: 4 项等宽平铺，垂直分割线可见
    Failure Indicators: 项目水平滚动、无分割线
    Evidence: .sisyphus/evidence/task-3-stats-bar.png
  ```

  **Commit**: YES
  - Message: `refactor(home): 替换滑动概览为扁平统计栏`
  - Files: `lib/features/home/home_page.dart`

---

- [x] 4. 服务网格紧凑化

  **What to do**:
  - 移除 `ShipCard` 包裹和 "服务" 标题文本
  - 将服务网格改为直接平铺在页面上
  - 图标容器调整：
    - 尺寸: 40×40dp（从 44 缩小）
    - 圆角: 8dp
    - 背景: 浅色主题色背景 (color.withValues(alpha: 0.08))
  - 标签字号: 12
  - 网格间距: 8dp（从 16 压缩）
  - 保持 4 列、2 行、8 个服务项不变
  - 保持所有路由导航不变
  - 外层用 Container 包裹，白色背景 + 圆角 8dp
  - 检查 `ShipCard` 是否在首页其他位置使用（用 lsp_find_references），如无则移除 import
  - 移除 `_buildServiceGrid()` 方法中的 ShipCard，改为直接返回 Container + Column + GridView
  - 移除 `_ServiceItem` 和 `_ServiceGridItem` 类中的冗余代码
  - 运行 `flutter analyze` → 0 issues

  **Must NOT do**:
  - 不修改服务项列表（保持 8 个不变）
  - 不修改路由绑定
  - 不修改 ShipCard 组件定义

  **Recommended Agent Profile**:
  - **Category**: `visual-engineering`
    - Reason: 涉及 UI 细节调整
  - **Skills**: []

  **Parallelization**:
  - **Can Run In Parallel**: NO
  - **Parallel Group**: Sequential Step 4
  - **Blocks**: Task 5
  - **Blocked By**: Task 2

  **References**:
  - `lib/features/home/home_page.dart:504-597` - 当前 ServiceGrid 实现
  - `lib/shared/widgets/ship_card.dart` - ShipCard 组件定义（仅供参考，不修改）

  **Acceptance Criteria**：
  - [ ] `flutter analyze` 返回 0 issues
  - [ ] 无 ShipCard 包裹
  - [ ] 图标容器 40×40dp，圆角 8dp
  - [ ] 网格间距 8dp
  - [ ] 8 个服务项正确显示
  - [ ] 点击服务项正确导航

  **QA Scenarios**:

  ```
  Scenario: 服务网格布局验证
    Tool: Playwright (截图)
    Preconditions: 首页已加载
    Steps:
      1. 截取服务网格区域
    Expected Result: 4×2 紧凑网格，图标+标签，无卡片包裹
    Failure Indicators: 有卡片边框/阴影、间距过大
    Evidence: .sisyphus/evidence/task-4-service-grid.png

  Scenario: 服务导航验证
    Tool: Bash (flutter test)
    Preconditions: 首页已加载
    Steps:
      1. 点击 "课表" 服务项
    Expected Result: 导航到 schedule 页面
    Failure Indicators: 无导航或导航到错误页面
    Evidence: .sisyphus/evidence/task-4-navigation.txt
  ```

  **Commit**: YES
  - Message: `refactor(home): 服务网格紧凑化，移除 ShipCard 包裹`
  - Files: `lib/features/home/home_page.dart`

---

- [x] 5. 最终打磨 + 暗色模式适配

  **What to do**：
  - 验证页面间距符合设计令牌（section 间距 8dp）
  - 暗色模式适配：
    - 页面底色使用 `Theme.of(context).scaffoldBackgroundColor`（保持现有暗色主题）
    - 统计栏白色背景在暗色模式下改为 `colorScheme.surfaceContainerLowest`
    - 分割线颜色在暗色模式下改为 `Colors.white.withValues(alpha: 0.08)`
    - 服务图标背景在暗色模式下保持 `color.withValues(alpha: 0.08)`（适配暗色）
  - 清理所有未使用的 import
  - 移除所有不再使用的私有类（_OverviewItem, _ServiceItem, _ServiceGridItem, _TodoItem, _NewsCard, _CardActionButton, _NextClassCard）
  - 确保文件结构清晰：主 HomePage 类 → 辅助方法 → 无多余私有类
  - 运行 `flutter analyze` → 0 issues
  - 运行 `flutter test`（如无测试文件则跳过）

  **Must NOT do**:
  - 不修改 theme.dart 全局值
  - 不添加新功能

  **Recommended Agent Profile**：
  - **Category**: `visual-engineering`
    - Reason: 涉及视觉打磨和暗色模式
  - **Skills**: []

  **Parallelization**:
  - **Can Run In Parallel**: NO
  - **Parallel Group**: Sequential Step 5
  - **Blocks**: 无
  - **Blocked By**: Task 3, Task 4

  **Acceptance Criteria**：
  - [ ] `flutter analyze` 返回 0 issues
  - [ ] 无未使用的 import
  - [ ] 无未使用的私有类
  - [ ] 暗色模式下首页无崩溃
  - [ ] 所有区块间距一致（8dp）

  **QA Scenarios**:

  ```
  Scenario: 暗色模式渲染
    Tool: Playwright (截图)
    Preconditions: 系统切换到暗色模式
    Steps:
      1. 启动应用
      2. 截取首页
    Expected Result: 暗色背景，文字可见，布局正确
    Failure Indicators: 白色闪烁、文字不可见、布局错乱
    Evidence: .sisyphus/evidence/task-5-dark-mode.png

  Scenario: 最终 analyze 验证
    Tool: Bash (flutter analyze)
    Preconditions: 所有修改完成
    Steps:
      1. 运行 flutter analyze
    Expected Result: No issues found!
    Failure Indicators: 存在任何 issue
    Evidence: .sisyphus/evidence/task-5-final-analyze.txt
  ```

  **Commit**: YES
  - Message: `refactor(home): 首页重构完成 - 暗色模式适配 + 代码清理`
  - Files: `lib/features/home/home_page.dart`

---

## Final Verification Wave

- [ ] F1. **Plan Compliance Audit** — `oracle`
  - 验证所有 Must Have 项存在
  - 验证所有 Must NOT Have 项不存在
  - 检查 `.sisyphus/evidence/` 中证据文件存在

- [ ] F2. **Code Quality Review** — `unspecified-high`
  - `flutter analyze` → 0 issues
  - 检查无 `as any`、空 catch、console.log
  - 检查无 AI slop（过度注释、泛型名）

- [ ] F3. **Real Manual QA** — `unspecified-high`
  - 执行所有 QA 场景
  - 截图对比：浅色模式 + 暗色模式
  - 导航测试：所有 8 个服务项

- [ ] F4. **Scope Fidelity Check** — `deep`
  - 仅修改 home_page.dart
  - 无 Service/Model/Core 文件变更
  - 无 routes.dart 变更
  - 无 theme.dart 全局值变更

---

## Commit Strategy

- **1-5**: 顺序提交，每步一个 commit
- 每步运行 `flutter analyze`
- 最终运行 `flutter test`（如有）

---

## Success Criteria

### Verification Commands
```bash
flutter analyze  # Expected: No issues found!
flutter test     # Expected: All tests passed (如有测试)
```

### Final Checklist
- [ ] 所有 "Must Have" 存在
- [ ] 所有 "Must NOT Have" 缺失
- [ ] `flutter analyze` 通过
- [ ] 首页浅色/暗色模式正常渲染
