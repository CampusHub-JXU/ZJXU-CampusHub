# JXU CampusHub 首页重设计与 Apple 风格迁移方案

> 文档日期：2026-08-29  
> 仓库：`FHfanshu/JXU-CampusHub`，`master`  
> 当前技术基线：Flutter 3.47.2 / Dart 3.13.2 / Material 3 / `go_router`  
> 目标：保留 Material 3 作为工程与组件基础，逐步迁移到更强的 Apple HIG 信息层级、空间关系、交互和视觉语言。

## 1. 结论

首页应从当前的“卡片入口墙”改成“每天打开一次也有价值的校园状态页”，信息组织参考天气 App：首屏只突出当前最重要状态，向下滚动逐步展开今天、本周、资产状态和服务入口。

核心目标可以压成一句话：

> **3 秒看懂今天，30 秒看完校园。**

迁移策略：

1. **继续以 Material 3 为底座**，暂时保留 `MaterialApp.router`、现有 Theme、路由和业务页。
2. **首页改为单一纵向滚动面**，Hero、提醒、状态、今日、本周、服务全部参与同一个滚动，而不是固定顶部加局部滚动。
3. **玻璃只留给功能层**，优先用于底部导航、浮动工具、弹层。内容卡片减少 BackdropFilter，改用标准 surface、轻透明 surface 或纯内容分组。
4. **首页采用动态优先级**，无内容的模块直接消失，不展示“暂无考试信息”这类低价值占位。
5. **保留当前浮动底栏方向**。`StatefulShellRoute.indexedStack`、`extendBody: true` 和 `GlassNavBar` 都是很好的基础。
6. **Flutter 先升级到 3.47，再做设计系统解耦评估**。不要为了“果味”立刻把全 App 改成 `CupertinoApp`。
7. **修正文字缩放**。当前 App 顶层覆盖系统 `textScaler`，会压掉系统文字大小设置，与 Apple Dynamic Type 方向冲突。

## 2. 2026-08-29 平台现状

### 2.1 Flutter

Flutter 当前稳定版已经进入 **3.47**。官方在 2026-08-12 发布 3.47，并开始提供独立的 `material_ui` 和 `cupertino_ui` 包。

Flutter 3.47 的重要变化之一，是 Material 和 Cupertino 设计库开始从 Flutter SDK 中解耦。`package:material_ui` 和 `package:cupertino_ui` 已可选用，未来可以独立于 Flutter SDK 更快迭代。

对当前项目的影响：

- 当前仓库已升级至 Flutter 3.47.2（2026-08-30；本文撰写时为 3.41.6）。
- 当前代码大量使用 `package:flutter/material.dart`。
- 3.47 可以作为下一次 SDK 基线。
- 独立 `material_ui` / `cupertino_ui` 暂时建议放到后续实验分支，因为第三方依赖可能仍暴露旧 Material 类型，直接切换可能出现类型边界问题。

### 2.2 Flutter 对 iOS 26 / Liquid Glass 的现实状态

Flutter 已完整支持 iOS 26 平台运行环境，但 **官方 Cupertino 的 iOS 26 Liquid Glass 组件仍未完整落地**。Flutter 官方跟踪 issue `#170310` 截至本文日期仍为 Open。

Flutter 3.47 的独立 `cupertino_ui` 解决了设计库迭代速度问题，但其初始 1.0 版本与冻结前的框架实现保持一致，所以现在不应把“换成 Cupertino”理解为“自动拥有原生 iOS 26 Liquid Glass”。

因此当前最合适的路线是：

> **Material 3 工程底座 + Apple HIG 信息架构 + 自有 Apple-flavored Design Tokens + 少量自定义玻璃功能层。**

### 2.3 Apple 2026 HIG 的几个关键点

Apple 最新 HIG 对 Liquid Glass 的边界非常明确：

- Liquid Glass 主要用于 **controls 和 navigation**。
- 内容层应优先使用 standard materials、普通 surface、blur、vibrancy 等较轻的结构表达。
- Apple 明确建议 **不要在 content layer 大量使用 Liquid Glass**。
- Glass 需要克制使用，避免多层玻璃互相叠加。
- Tab Bar 用于顶层导航，并应在顶层区域切换时保持可见。
- 内容可以滚动到浮动栏下面，利用透明度、材质和 scroll edge effect 保持层次。
- iOS 常规交互控件推荐 44×44 pt 的舒适点击区域。
- Typography 应支持 Dynamic Type，布局要能承受更大的系统字号。
- 新设计系统强调 hierarchy、harmony、consistency，以及更明显的左对齐标题、圆角同心关系和内容优先。

这对 CampusHub 很关键，因为当前已经有大量“玻璃卡片”，下一步应该减少内容卡的玻璃感，同时保留浮动导航和真正的交互层玻璃。

## 3. 当前仓库 UI 结构评估

### 3.1 已经做对的部分

当前工程里已有几项非常适合继续沿用：

- `MaterialApp.router` + `go_router`
- `StatefulShellRoute.indexedStack`
- 首页 / 功能 / 我的三个顶层区域
- `Scaffold(extendBody: true)`
- 自定义 `GlassNavBar`
- `RoundedSuperellipseBorder`
- 集中的 `AppRadius` / `AppSpacing` / `AppElevation`
- `GlassStyleController` 可以全局关闭玻璃效果
- 首页已有缓存优先和异步刷新逻辑
- `FeatureEntryCatalog` 已经把功能入口从页面硬编码逐步抽离

这些都不用推翻。

### 3.2 首页当前真正的问题

当前 `HomePage` 的骨架大致是：

```text
SafeArea
└─ Column
   ├─ HomeHeaderCard
   └─ Expanded
      └─ SingleChildScrollView
         └─ 双列 Dashboard
```

所以视觉上虽然已经能滚动，**实际滚动区域只有 Header 下方的 Dashboard**。顶部 Hero 永久固定，下面卡片自己滚动，和天气 App 那种“整页是一个连续信息流”的手感有明显差别。

第二个问题是首页采用左右双列卡片墙：

```text
左列                      右列
校园卡                    宿舍电费
寝室服务                  考试安排
第二课堂 / 图书馆等        成绩查询
                          更多服务
```

每个模块都获得了独立卡片、图标、标题、次级信息和点击入口，导致所有信息都在争夺同一级视觉权重。

第三个问题是固定高度较多：

- `HomeCampusCardBalanceCard`: 148
- `HomeDormElectricityCard`: 126
- `HomeExamCountdownCard`: 126
- `HomeGradeChartCard`: 126

固定高度会直接限制信息密度和 Dynamic Type 适配，也会让“暂无内容”的卡片仍然占据大量空间。

### 3.3 当前玻璃使用和 Apple HIG 的冲突

`HomeCardContainer` 当前默认：

```dart
GlassContainer(
  tier: GlassTier.card,
  blurred: true,
  ...
)
```

也就是说首页大量内容卡本身就在做 BackdropFilter。

Apple 目前的指导更倾向于：

```text
内容层
普通内容 / 标准材质 / 图片 / 列表 / 卡片

功能层
Liquid Glass 导航 / 工具 / 浮动控件 / 弹层
```

所以未来视觉方向应是 **减少 HomeCardContainer 的 blur 使用**，让内容本身成为页面主体，底部导航继续保持最强的玻璃表达。

### 3.4 当前文字缩放需要优先修正

`JXUCampusHubApp.builder` 当前最终做了：

```dart
MediaQuery.of(context).copyWith(
  textScaler: TextScaler.linear(normalizedScale),
)
```

同时 `TextScaleController` 将自定义比例限制在 `0.7 ~ 1.2`，默认 `0.9`。

这会直接替换系统的 `MediaQuery.textScaler`。用户在 iOS 或 Android 系统里设置的大字号可能无法正确传递到 App。

仓库里其实已经有更合理的 `AppTextScaleScope`，它会基于系统 `textScaler` 再乘用户偏好。首页重设计时建议同步修正：

- 首选：直接尊重系统 `textScaler`
- 如果保留 App 内文字缩放：使用“系统缩放 × App 用户倍率”
- 不要将最终字号硬限制在 1.2
- 在大字号下允许模块自然增高，不依赖固定高度卡片

## 4. 首页新的产品定义

首页承担：

> **我现在最需要知道什么。**

功能页承担：

> **这个 App 能做什么。**

我的页面承担：

> **我的身份、账号、设置和个人状态。**

这样三个 Tab 的职责会更清楚。

首页不再长期展示全部服务入口，也不再让“成绩查询”“考试安排”“更多服务”永久占一张大卡。

## 5. 天气 App 式信息架构

天气 App 的价值来自持续变化的状态：首页永远先告诉用户“现在怎么样”，再逐层展开未来和细节。

CampusHub 可以直接映射：

```text
天气 App                  CampusHub
当前温度                  当前校园状态
气象预警                  紧急校园事件
今日天气                  今天课程 / 考试 / 待办
未来几天                  本周课程 / 本周考试
空气质量                  校园卡 / 电费 / 借阅等资产状态
更多气象指标              校园服务
```

首页建议顺序：

```text
1. Primary Status Hero
2. 高优先级事件提醒，可选
3. 高频资产状态条
4. 今天
5. 本周
6. 常用服务
7. 全部服务入口
```

整个页面是一条纵向连续滚动流。

## 6. 首屏设计

### 6.1 Primary Status Hero

首页永远只有一个最强视觉焦点。

状态示例：

#### 上课前

```text
42 分钟后上课
09:45
线性代数 B
铭德楼 240 · 第 3-5 节
```

#### 正在上课

```text
正在上课
线性代数 B
11:55 下课
铭德楼 240
```

#### 今天没课

```text
今天没课
下一节：明天 08:00
高等数学 · 1教 302
```

#### 未开学

```text
距离开学还有 9 天
9月7日 09:45
线性代数 B
铭德楼 240
```

#### 临近考试

当近期没有更紧急课程，考试进入 Hero：

```text
明天考试
09:00
微观经济学
1教 302
```

### 6.2 Hero 规则

建议建立统一解析器：

```text
P0  正在考试 / 正在上课 / 极近的下一节课
P1  24h 内考试 / 今天下一节课
P2  未开学倒计时 / 明天第一节课
P3  今天无课 / 学期结束等安静状态
```

Hero 只表达一个主状态，其他信息进入下面的事件卡或 Today Section。

## 7. 紧急提醒层

天气 App 只有发生气象预警时才显示预警卡。校园 App 也应该这样。

可以进入事件卡的内容：

- 明天考试
- 临时调课 / 停课
- 教室变更
- 宿舍电量低
- 校园卡余额过低
- 第二课堂活动即将截止
- 重要校内通知
- App 更新或系统异常，仅限真正需要用户处理的情况

没有事件时整块消失。

明确删除这种常驻占位：

```text
考试安排
暂无考试信息
```

空状态不应占据首页的主要高度。

## 8. 高频资产状态条

校园卡和宿舍电费属于“每天扫一眼即可”的状态，适合合并成一条横向信息区：

```text
校园卡  ¥38.20        宿舍电费  27.4 度
付款码                 充值 / 详情
```

默认状态高度控制在约 64 到 84 logical pixels，不再各占一张 126 到 148 高度的大卡。

异常时才升级视觉权重：

```text
宿舍剩余 3.2 度
电量偏低，建议及时充值
```

这样可以把“信息密度”和“注意力密度”分开。

## 9. Today Section

Hero 告诉用户“最重要的一件事”，Today Section 展示当天剩余信息。

例如：

```text
今天
09:45  线性代数 B     铭德楼240
14:00  大学英语       越秀校区...

第二课堂  1 个活动今天截止
```

如果当天真的没有任何事件：

```text
今天
暂无安排
```

这里可以保留轻量空状态，但不要做成独立大卡。

## 10. Week Section

向下滚动后再提供本周信息，类似天气 App 的未来天气。

建议先做摘要：

```text
本周
周一  3 节课
周二  2 节课 · 1 场考试
周三  1 节课
周四  无课
周五  2 节课

查看完整课表  >
```

后续可以升级成横向日期条或轻量日历，不建议第一版直接塞完整周课表。

## 11. 常用服务

首页只保留 4 个左右真正高频操作：

```text
付款码   课表   成绩   图书馆
```

第二行可按使用频率动态扩展，或者只显示：

```text
更多校园服务  >
```

低频入口继续全部留在“功能”Tab。

当前 `FeatureEntryCatalog` 已经非常适合做这件事，可以新增 placement：

```dart
enum FeatureEntryPlacement {
  serviceHub,
  homeQuickAction,
}
```

首页不再为这些入口创建一堆大小不同的独立卡片。

## 12. 推荐首页线框

```text
┌──────────────────────────────┐
│  嘉兴大学                 🔔 │
│                              │
│  42 分钟后上课               │
│  09:45                       │
│  线性代数 B                  │
│  铭德楼 240 · 第 3-5 节      │
│                              │
│  查看课表  >                  │
├──────────────────────────────┤
│  ⚠ 明天 09:00 微观经济学考试 │  可选
├──────────────────────────────┤
│  校园卡 ¥38.2   电费 27.4 度  │
│  付款码          查看         │
├──────────────────────────────┤
│  今天                         │
│  14:00 大学英语 · 越秀...     │
│  第二课堂 1 个活动今天截止     │
├──────────────────────────────┤
│  本周                         │
│  周一 3节  周二 2节 + 1考试    │
│  周三 1节  周四 无课          │
│  查看完整课表 >                │
├──────────────────────────────┤
│  常用                         │
│  付款码   课表   成绩   图书馆 │
│                              │
│  全部校园服务 >                │
└──────────────────────────────┘

       [ 主页   功能   我的 ]
```

## 13. Apple 风格视觉语言

### 13.1 玻璃层级

建议把现有 `GlassTier` 的语义进一步收紧：

```text
content
普通 Surface / standard material

navigation
强玻璃，可模糊

interactive overlay
菜单 / Sheet / 浮层，可玻璃
```

首页普通信息卡默认：

```dart
blurred: false
```

甚至很多 Section 可以完全移除卡片外框，只用留白、背景层和分隔关系。

### 13.2 卡片数量

Apple 味道很大一部分来自“减少容器”。

当前很多 UI 结构是：

```text
卡片
  图标底座
  标题
  副标题
  箭头
```

新的首页应该更多采用：

```text
Section Title
内容
内容
内容
```

只有真正需要从背景中浮出来的信息才使用 surface。

### 13.3 圆角

当前已有 `RoundedSuperellipseBorder`，建议保留。

可以把当前较多的 radius 档位收敛到 4 档：

```text
small     12
medium    18
large     24
floating  28
```

重点是同一组嵌套元素保持同心圆角关系。

### 13.4 Typography

当前全局 `fontFamily: 'Inter'`。

如果目标是明显增强 Apple 味，可以分阶段处理：

- iOS 优先使用系统字体体验
- Android 可以继续 Inter，或统一改成系统 sans
- 标题更偏左对齐
- Hero 数字 / 时间可以使用更大字号
- 正文减少全局粗体
- 层级更多依赖字号、字重、留白，而不是每块都加背景

建议的语义层级：

```text
Hero Value        44-64
Large Title       28-34
Section Title     20-22
Headline          17
Body              16-17
Secondary         13-15
Caption           11-13
```

不要把这些尺寸硬绑定为固定值，最终仍应接受 `TextScaler`。

### 13.5 图标

视觉上优先使用简洁、单色、统一 stroke 的图标。

跨平台主 UI 不建议把 SF Symbols 当作唯一资产来源。iOS 可以使用平台适配图标，Android 继续使用 Material Symbols 或视觉等价图标即可。

## 14. 底部导航

当前 `GlassNavBar` 是最应该保留的 Apple 化组件之一。

现状优点：

- 悬浮
- `extendBody: true`
- 内容可以延伸到底栏下面
- 只有三个顶层目的地
- `StatefulShellRoute` 会保留各 Tab 的导航状态

第一阶段只需要做两点：

1. 首页底部预留足够 scroll padding，让最后一项内容能完整滚过悬浮导航。
2. 下滚时可以在后续加入轻量 compact 行为，但第一版不必急着实现 iOS 26 的自动收缩 Tab Bar。

底部导航继续作为整屏最强玻璃区域，首页内容卡反而降低玻璃强度，这样层级会自然很多。

## 15. Flutter 页面结构重构

### 15.1 旧结构

```dart
SafeArea(
  child: Column(
    children: [
      HomeHeaderCard(...),
      Expanded(
        child: SingleChildScrollView(
          child: Dashboard(...),
        ),
      ),
    ],
  ),
)
```

### 15.2 新结构

建议改成一个 `CustomScrollView`：

```dart
CustomScrollView(
  slivers: [
    SliverPadding(
      padding: EdgeInsets.fromLTRB(16, 24, 16, 0),
      sliver: SliverList.list(
        children: [
          HomePrimaryStatusHero(...),
          if (alert != null) ...[
            SizedBox(height: 12),
            HomeEventBanner(...),
          ],
          SizedBox(height: 16),
          HomeStatusStrip(...),
          SizedBox(height: 24),
          HomeTodaySection(...),
          SizedBox(height: 24),
          HomeWeekSection(...),
          SizedBox(height: 24),
          HomeQuickActions(...),
          SizedBox(height: bottomNavClearance),
        ],
      ),
    ),
  ],
)
```

首要原则：

> **一个页面，一个主滚动容器。**

不要继续保留固定 Header + 内部滚动 Dashboard。

## 16. 状态模型重构

当前 HomePage 内部直接维护：

```text
_campusCardBalance
_dormElectricity
_nextExam
_grades
_nextCourse
_nextCourseLabel
...
```

短期可以继续用，首页结构稳定后建议聚合为：

```dart
class HomeSnapshot {
  final DateTime now;
  final CourseEntry? currentCourse;
  final CourseEntry? nextCourse;
  final ExamEntry? nextExam;
  final String? campusCardBalance;
  final String? dormElectricity;
  final List<HomeEvent> events;
  final List<HomeQuickAction> quickActions;
}
```

再由纯逻辑 resolver 生成 UI：

```dart
class HomePresentation {
  final HomeHeroModel hero;
  final HomeEventModel? alert;
  final HomeStatusModel status;
  final HomeTodayModel today;
  final HomeWeekModel week;
}
```

这样业务数据和“今天应该展示什么”可以分开测试。

## 17. 动态优先级

建议统一分四级：

| 等级 | 内容 | 首页行为 |
|---|---|---|
| P0 | 正在上课、马上考试、临时调课、严重低电量 | 首屏强提示 |
| P1 | 下一节课、24h 内考试、今天截止事项 | Hero / Event |
| P2 | 校园卡、电费、本周安排 | 状态条 / Section |
| P3 | 成绩入口、图书馆、寝室服务、普通工具 | Quick Actions / 功能页 |

规则：

- P0 可以抢占普通 Hero 文案
- P1 最多展示 1 到 2 条
- P2 紧凑展示
- P3 不应长期占大卡

## 18. 首页各现有模块去向

| 当前模块 | 新首页处理 |
|---|---|
| 下节课 | 升级为 Primary Status Hero |
| 校园卡 | 合并到 Status Strip |
| 付款码 | Quick Action + Status Strip 次操作 |
| 宿舍电费 | 合并到 Status Strip，低电量时升级为 Event |
| 寝室服务 | 移到 Quick Actions 或功能页 |
| 第二课堂 | 临期时进入 Today/Event，普通状态留功能页 |
| 图书馆 | Quick Action，借阅临期时进入 Today/Event |
| 考试安排 | 有考试时动态出现，无考试时消失 |
| 成绩查询 | Quick Action，新成绩发布时动态出现 |
| 更多服务 | 变成轻量“全部校园服务”入口 |

## 19. Material 3 与 Apple 风格的边界

继续保留 Material 3 的部分：

- `ColorScheme`
- Theme 继承体系
- Form / Input / Button 的成熟状态管理
- Semantics
- Android 交互习惯
- 现有业务组件和依赖兼容性

向 Apple HIG 靠拢的部分：

- 信息层级
- 页面空间结构
- 单一主视觉焦点
- 左对齐标题
- 大量留白
- 少容器
- 连续圆角
- 浮动导航
- 内容滚到导航下方
- 动态出现的事件信息
- 标准材质和功能玻璃分层
- 平滑、有物理感的过渡

所以这次迁移更适合叫：

> **Apple-flavored Material 3**

而不是全面替换成 Cupertino Widget 树。

## 20. Adaptive 组件策略

对具有明显平台习惯的交互，优先逐步适配：

- Dialog / Action Sheet
- Picker
- Switch
- Loading Indicator
- Context Menu
- Page transition
- Text selection
- Scroll physics

Flutter 自己会自动适配一部分 OS 行为，但设计结构类选择不会全部自动适配，所以这部分可以按页面逐步做。

不要为了一个 iOS 风格控件引入整套平行 UI 树。

## 21. Accessibility 基线

首页重构同时处理：

- 点击区域优先达到 44×44 logical pixels
- 支持系统文字缩放
- 大字号下卡片可以增高
- 不用颜色单独表达“正常 / 警告 / 错误”
- 自定义按钮必须有 pressed state
- `Semantics` 给 Hero、事件卡、Quick Action 提供清晰 label
- 读取 `MediaQuery.disableAnimationsOf(context)`，减少动画时关闭大幅位移、缩放和弹性效果
- 读取 `MediaQuery.highContrastOf(context)`，提高玻璃和文字对比度
- 玻璃关闭时仍保持完整信息层级

## 22. 性能约束

当前项目已经意识到 BackdropFilter 成本，下一版可以更激进：

- 底部 Nav：1 个主要 blur
- 临时 Overlay：需要时出现
- 普通 Home Card：默认 0 blur
- Hero：如果背景是图片，可以使用 1 个轻量标准 blur 或渐变遮罩
- 同屏不要给 6 到 10 张卡分别做实时 blur

首页卡片减少 blur 后，GPU 成本也会明显更稳定。

## 23. 实施顺序

### PR 1：基础升级与无障碍修复

- Flutter 3.41.6 -> 3.47 stable（已完成：2026-08-30 升级至 3.47.2）
- 更新 Dart / Gradle / 依赖兼容
- 暂时继续使用 `package:flutter/material.dart`
- 修正顶层 `textScaler`
- 补充 `disableAnimations` / `highContrast` 读取
- 全量跑现有 test / integration_test

### PR 2：首页单滚动面

- `HomeHeaderCard` 改造成 `HomePrimaryStatusHero`
- 删除固定 Header + `Expanded(SingleChildScrollView)`
- 改为统一 `CustomScrollView`
- 先保持现有业务数据和点击行为不变

### PR 3：信息密度重排

- 校园卡 + 电费合并为 Status Strip
- 删除双列 Dashboard
- 考试卡改条件显示
- 成绩卡改事件 / Quick Action
- 寝室服务移出永久大卡
- 新增 Today / Week Sections

### PR 4：Apple 视觉迁移

- 普通内容卡关闭 blur
- 底栏继续玻璃
- 收敛 radius token
- 减少边框和阴影
- 标题左对齐
- 调整 typography
- 使用更统一的图标 stroke 和 pressed state

### PR 5：动态首页

- `HomeSnapshot`
- Hero resolver
- Event priority resolver
- 状态升级规则
- 新成绩 / 调课 / 低电量 / 临近考试等触发

## 24. 第一版验收标准

### 信息架构

- 用户进入首页 3 秒内能看出下一项最重要校园事件
- 首屏只存在一个最强视觉焦点
- 无考试时不出现考试卡
- 无异常时不出现事件提醒卡
- 校园卡和电费不再各占一张大卡
- 所有低频入口仍可以在“功能”页找到

### 交互

- 首页从顶部到末尾是一个连续滚动面
- 底部 Tab 状态保持
- 最后一项内容可以滚过底部浮动导航
- 所有核心点击目标 ≥ 44×44

### 视觉

- 内容层最多只有少量标准 surface
- 强玻璃主要集中在底部导航和 Overlay
- 大标题左对齐
- Hero 视觉权重明显高于所有次级模块
- 不依赖固定高度维持布局

### Accessibility

- 系统大字号有效
- 1.5× 以上文字缩放仍不会遮挡核心内容
- Reduce Motion 下动画明显减少
- Increase Contrast 下文字、边框和玻璃可读

### 性能

- 首页常态 BackdropFilter 数量显著降低
- 滚动时无明显 GPU jank
- 背景图模式和纯色模式都可用

## 25. 代码级建议清单

优先修改：

```text
lib/app/app.dart
lib/app/text_scale_controller.dart
lib/app/app_shell_page.dart
lib/core/theme/app_design_tokens.dart
lib/core/theme/app_theme_builder.dart
lib/shared/widgets/glass_container.dart
lib/shared/widgets/glass_nav_bar.dart
lib/features/home/home_page.dart
lib/features/home/home_controller.dart
lib/features/home/widgets/*
lib/core/config/feature_entry_catalog.dart
```

建议新增：

```text
lib/features/home/models/home_snapshot.dart
lib/features/home/models/home_presentation.dart
lib/features/home/home_presentation_resolver.dart
lib/features/home/widgets/home_primary_status_hero.dart
lib/features/home/widgets/home_event_banner.dart
lib/features/home/widgets/home_status_strip.dart
lib/features/home/widgets/home_today_section.dart
lib/features/home/widgets/home_week_section.dart
lib/features/home/widgets/home_quick_actions.dart
```

## 26. 暂时不要做的事

- 不要全量切换 `CupertinoApp`
- 不要为了 Liquid Glass 引入一堆第三方玻璃包
- 不要给每个内容卡继续叠 BackdropFilter
- 不要保留双列固定高度卡片墙作为新首页主体
- 不要把功能页所有入口重新塞回首页
- 不要让“暂无信息”占据永久大卡
- 不要在 UI 重构同时大改全部业务 Service
- 不要在第一版追求完全复刻 iOS 26 光学折射

## 27. 最终方向

CampusHub 首页应该越来越接近这种产品感觉：

> 打开天气 App，我先看现在几度。  
> 打开 CampusHub，我先看今天学校有什么事。

视觉上的“果味”只是第二层。真正让它像 Apple 系统 App 的核心，是信息主次足够明确、内容可以呼吸、控件和内容有清楚分层、用户只在需要的时候看到更多复杂度。

当前仓库已经具备 Material 3 Theme、浮动玻璃底栏、连续圆角和可配置玻璃材质，这些基础可以直接保留。下一步重点应放在 **首页信息架构、单滚动面、动态优先级和内容层去玻璃化**。

## 28. 官方参考资料

### Flutter

- Flutter 3.47 Release Notes  
  https://docs.flutter.dev/release/release-notes/release-notes-3.47.0

- Flutter What's New 2026  
  https://docs.flutter.dev/release/whats-new

- Migrate to standalone `material_ui` and `cupertino_ui` packages  
  https://docs.flutter.dev/release/breaking-changes/material-ui-and-cupertino-ui

- Cupertino design for Flutter  
  https://docs.flutter.dev/ui/design/cupertino

- Automatic platform adaptations  
  https://docs.flutter.dev/ui/adaptive-responsive/platform-adaptations

- Flutter MediaQuery accessibility properties  
  https://api.flutter.dev/flutter/widgets/MediaQueryData-class.html

- Flutter iOS 26 Liquid Glass tracking issue #170310  
  https://github.com/flutter/flutter/issues/170310

### Apple

- Human Interface Guidelines: Materials  
  https://developer.apple.com/design/human-interface-guidelines/materials

- Human Interface Guidelines: Layout  
  https://developer.apple.com/design/human-interface-guidelines/layout

- Human Interface Guidelines: Tab Bars  
  https://developer.apple.com/design/human-interface-guidelines/tab-bars

- Human Interface Guidelines: Scroll Views  
  https://developer.apple.com/design/human-interface-guidelines/scroll-views

- Human Interface Guidelines: Typography  
  https://developer.apple.com/design/human-interface-guidelines/typography

- Human Interface Guidelines: Accessibility  
  https://developer.apple.com/design/human-interface-guidelines/accessibility

- Human Interface Guidelines: Buttons  
  https://developer.apple.com/design/human-interface-guidelines/buttons

- WWDC25: Meet Liquid Glass  
  https://developer.apple.com/videos/play/wwdc2025/219/

- WWDC25: Get to know the new design system  
  https://developer.apple.com/videos/play/wwdc2025/356/
