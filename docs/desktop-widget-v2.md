# 桌面组件 v2 与「桌面与后台」设置页契约

本文件是桌面组件重写（2026-10-16）的共享契约：Dart 投影、原生渲染、后台刷新、
设置页四个工作流都以这里为准。代码与本文冲突时以代码为准并回改本文。

## 1. 目标

1. **数据自走时**：快照携带带绝对起止时间的多日课程表，原生侧按当前时钟自行判定
   「进行中 / 下一节 / 今日已结束 → 明日」，并在下一个课程边界与午夜自行重渲染。
   App 不打开也不会显示过时的课。
2. **视觉重做**：采用「A · Swiss 排版」方向（设计稿：https://claude.ai/artifact/XFu58RyLtLyhjozbdZDjag
   的「A · Swiss 排版」与「可选内容」两块画板），规格见 §7。
3. **内容可配置**：每个实例可选显示内容（见 §3），三种尺寸都支持配置与重新配置。
4. **新增内容类型**：考试倒计时、一卡通 / 电费单项、近期考试列表、通知列表、
   7 日课程概览。
5. **后台刷新**：WorkManager 周期任务刷新数据并推送快照（**允许后台自动登录**，
   见 §5）；既有后台任务（电费 / 通知 / 二课）完成后也推送一次。

## 2. 快照 v2（Dart → 原生，JSON）

经 `CampusWidgetBridge.pushSnapshot(map)` 推送。主引擎与 WorkManager 后台引擎都可推送
（经本地插件 `packages/campus_widget_store`，通道 `edu.zjxu.jxucampushub/widget_store`，
方法 `push`，参数 `{'snapshot': <map>}`）。**不含任何凭据 / Cookie / 学号 / 姓名。**

时间一律为**本地时间、无时区后缀**的 ISO-8601 字符串（`2026-10-16T08:00:00`），原生按
设备默认时区解析。

```jsonc
{
  "schemaVersion": 2,
  "generatedAt": "2026-10-16T07:58:00",
  // 无课表可展示时的整体状态；null = 正常。
  // notLoggedIn | noCache | beforeSemester | afterSemester
  "emptyState": null,
  "emptyStateText": null,          // 对应中文提示，如「登录教务后显示课表」
  "weekLabel": "第 7 周",           // 今天所在周次文案，可为空串
  "days": [                         // 从今天起连续 7 天（含无课日），按日期升序
    {
      "date": "2026-10-16",
      "weekLabel": "第 7 周 · 周五",
      "holidayName": null,          // 法定节假日 / 停课日名称，非空时当天无课
      "courses": [                  // 按 startAt 升序
        {
          "startAt": "2026-10-16T08:00:00",
          "endAt": "2026-10-16T09:35:00",
          "timeText": "08:00-09:35",
          "lessonText": "1-2 节",
          "courseName": "高等数学",
          "locationText": "7-201"
        }
      ]
    }
  ],
  "exams": [                        // 未结束的考试，按 startAt 升序，最多 5 条
    {
      "startAt": "2026-10-20T09:00:00",
      "endAt": "2026-10-20T11:00:00",   // 可为 null
      "timeText": "10月20日 09:00-11:00",
      "courseName": "线性代数",
      "locationText": "3-105"
    }
  ],
  "campusCard": { "hasData": true, "balance": "32.50", "low": false },
  "electricity": { "hasData": true, "value": "48.2", "low": false },
  "theme": {                        // 强调色，跟随 设置 → 主题色；见 §7.1
    "accentLight": "#8B1A2D",       // 浅色桌面用，#RRGGBB
    "accentDark": "#E8A3AE"         // 深色桌面用
  },
  "notices": {
    "unreadCount": 2,
    "items": [ { "title": "关于……的通知", "publishedAt": "2026-10-15" } ]  // 最多 5 条最新
  },

  // —— v1 兼容字段（旧原生实现读取；新原生实现不得依赖）——
  "heroHeadline": "...", "heroTimeText": "...", "heroCourseName": "...",
  "heroLocationText": "...", "todayCourses": [ ... ], "hasTodayCourses": true,
  "todayTitle": "今天", "nextExamCourseName": "...", "nextExamTimeText": "...",
  "nextExamLocationText": "...", "campusCardBalance": "...",
  "hasCampusCardData": true, "dormElectricity": "...", "hasElectricityData": true,
  "unreadNoticeCount": 2
}
```

规则：

- 课表缓存必须有当前已验证正方 owner 才输出 `days[*].courses`，否则 `emptyState`
  = `notLoggedIn` / `noCache` 且 `courses` 全空（与首页投影同一 owner 规则）。
- 校园卡 / 电费沿用各 service 的 owner 校验；无数据 `hasData=false`、值为空串。
- 调课规则（changeRules）与「全天课程」个性化开关在 Dart 侧应用后再投影；原生不再推导。
- 原生须容忍字段缺失 / 类型不符（按空处理），并在 `schemaVersion` 缺失时走 v1 兼容路径
  或渲染「打开 App 加载」占位。

## 3. 每实例内容配置（原生 `CampusWidgetConfigStore`）

| 尺寸 | `content` 取值（首个为默认） | 说明 |
|---|---|---|
| 小 2×2 | `next_course` / `exam_countdown` / `campus_card` / `electricity` | 下一节课（进行中优先）/ 最近考试倒计时「N 天」/ 余额 / 电量 |
| 中 4×2 | `today_schedule` / `upcoming_exams` / `notices` | 今日课表（今日课已全部结束自动显示明日）/ 近期考试 / 最新通知 |
| 大 4×4 | `overview` / `week_agenda` | 校园总览（下一节 + 今日余下 + 资产 + 考试 + 通知，各区块可开关）/ 7 日课程概览 |

`overview` 额外开关：`showBalance` / `showElectricity` / `showExam` / `showNotice`（默认全开）。
配置按 appWidgetId 存储，实例删除即清理。配置页在添加时与「重新配置」（Android 12+
`widgetFeatures="reconfigurable|configuration_optional"`）时出现；草稿语义保持：只有保存才落盘。
旧版 v1 配置（三个布尔开关）迁移为 `overview` + 对应开关。

## 4. 原生自走时与重渲染

- 每次渲染后，原生计算「下一个需要换内容的时刻」= min(所有实例相关的下一个课程
  start/end 边界, 次日 00:00, 下一场考试 start/end)，用 `AlarmManager` 设一次性闹钟
  （`canScheduleExactAlarms()` 为真时 `setExactAndAllowWhileIdle`，否则
  `setAndAllowWhileIdle`）→ 广播 `CampusWidgetRefreshReceiver` → `refreshAll`。
- `CampusWidgetRefreshReceiver`（不导出）同时接收插件推送后的刷新广播
  `edu.zjxu.jxucampushub.widget.ACTION_REFRESH`，以及 `TIME_SET` / `TIMEZONE_CHANGED` /
  `DATE_CHANGED`（经 manifest 注册的系统广播中仅保留允许隐式注册的那几个）。
- 「过期」不再以 6 小时一刀切：课程按绝对时间自走；资产 / 通知超过 24 小时未更新时在
  该区块标注「N 小时前」，不整块标红。

## 5. 后台刷新（WorkManager）

- 新周期任务 `campusWidgetRefresh`（3 小时，联网约束）：在后台引擎内恢复课表 / 考试 /
  校园卡 / 电费 / 通知的本地缓存 → 尝试刷新课表与考试（正方）与通知（CAS），会话过期时
  **允许后台自动登录**（复用 `AutomaticLoginService` + `BackgroundSessionGate`：前台心跳
  新鲜则让位；3 次身份错误暂停规则不变；不清全局 Cookie）→ 构建快照 → 推送。
- 校园卡余额与电费依赖 epay100 隐藏 WebView，本周期任务不刷新，只投影既有缓存。
- 实现：`lib/app/campus_widget_background.dart`，首次延迟 3 小时、联网约束；整轮经会话门申领，105 秒后取消登录并停止后续步骤，每 2 秒复查前台让位。在途只读请求沿用各 service 超时，推送前再次检查门与 epoch。
- 恢复前固定两域 owner/epoch，只有真实 receipt 可以推进本轮期望 epoch；推送前复核，旁路同号重登 / 换号 / 登出均拒绝迟到推送。返回前台重读 Cookie、两域身份与业务缓存，仍非跨 isolate 原子事务。
- 主引擎沿用 `widget.pushSnapshot`；后台走独立插件 `widget_store.push`，真实落盘返回 true 才算推送成功，随后显式广播给不导出的刷新 receiver，无 Activity 依赖。
- 电费 / 通知 / 二课后台任务结束时同样构建并推送快照（只读缓存）。
- 每次后台刷新写入 `WidgetRefreshState`（`lib/core/system_surface/widget_refresh_state.dart`）：
  `lastAttemptAt` / `lastSuccessAt` / `lastOutcome`（`ok` / `partial` / `authFailed` /
  `offline` / `error` / `skippedForeground`），设置页展示。

## 6. 设置页「桌面与后台」状态驱动

- 「桌面组件」：每种尺寸一行（标题 + 已放置数量，点按添加）+「上次同步」（原生收到快照的
  时间）+「上次后台刷新」及结果（`WidgetRefreshState` 原子 JSON 跨引擎持久化，读取走磁盘；
  这一行在有记录前不显示）。**预览卡暂缓**：等原生组件按 §7 重做后再画，免得示意与实物不符。
  （已实现，2026-10-16）
- 「后台运行」每项显示真实状态并只高亮未满足项：通知权限 / 精确闹钟
  （`canScheduleExactAlarms`，<12 视为不需要）/ 电池优化（`isIgnoringBatteryOptimizations`）/
  自启动（无法查询，仅小米系显示入口）。从系统设置返回（resumed）时重新查询。
- 状态接口：
  - `CampusWidgetBridge.getStatus()` → `CampusWidgetStatus { pinSupported, installed: Map<CampusWidgetSize,int>, lastSnapshotAt? }`
    （widget 通道方法 `getStatus` → `{pinSupported: bool, installed: {small: int, medium: int, large: int}, lastSnapshotAtMs: int?}`）
  - `SystemSettingsLauncher.getStatus()` → `SystemBackgroundStatus { notificationsEnabled?, exactAlarmsAllowed?, ignoringBatteryOptimizations?, isXiaomiFamily }`
    （system_settings 通道方法 `getStatus`；null = 不可查询 / 不适用）
  - `WidgetRefreshState.instance.load()` → `WidgetRefreshRecord?`
- 快捷方式区块保留（今日课表快捷方式 + 权限入口）。
- **行内不放说明性副标题**：页面上所有现有副标题（组件内容说明、「部分系统需手动允许」、
  后台 / 精确闹钟 / 电池优化 / 自启动的解释、降级提示前的背景说明等）一律收进该行的
  说明 popover，行本身只保留：标题 + 尾部短状态值（如「已开启」「未允许」「2 个」「3 小时前」，
  未满足项用强调色）+ 一个 ⓘ 按钮。
  - 点按行 = 执行动作（添加 / 跳系统设置），点按 ⓘ = 弹出说明 popover，两者命中区分开、各 ≥48dp。
  - 用 popover（点按弹出、点外部关闭、锚定在 ⓘ 旁），不用长按 `Tooltip`：手机上长按不可发现。
  - 共享组件 `lib/shared/widgets/info_popover_button.dart`（`InfoPopoverButton`），`AppMotion`
    节奏、尊重「移除动画」；之后其他设置页可复用。popover 用**实底 + 阴影**而非磨砂：模拟器
    实测磨砂盖在同色列表上会让下层行文字透出来。ⓘ 放在 `PlainListRow` **外面**（行内是
    `MergeSemantics`，放进 `trailing` 会把两个点按合并成一个读屏节点）。经过 `AppFeedback` 的 toast 降级提示（「未能直达…」）保持不变，
    不进 popover。
  - 无障碍：ⓘ 按钮有语义标签「关于 <行标题>」，popover 内容可被读屏读到。

## 7. 视觉规格（A · Swiss 排版）

设计稿里的课程 / 金额 / 通知标题都是示例数据，不是实测；尺寸以 dp 计，设计稿 1px = 1dp。

### 7.1 卡面与配色

- **实底卡面**，不透明、不模糊（RemoteViews 做不了真模糊，也不跟随 App 的亚克力开关）；
  圆角 API 31+ 用 `@android:dimen/system_app_widget_background_radius`，以下 22dp。
- 只用**一个强调色**，且只用在「进行中 / 未读 / 倒计时最近一场」上；其余文字只有主文字和
  次级文字两档。另设一个固定的**警示色**（浅 `#B8460E` / 深 `#FF9A5C`），只用于电费 / 余额
  偏低和 7 日概览里的考试行。
- **强调色跟随设置里的主题色**（`AppThemeController.instance.seedColor`，预设色板或自定义色）：
  - Dart 侧按 App 自己的规则取色：`AppThemeBuilder.light(seed)` / `.dark(seed)` 的
    `colorScheme.primary`，写入快照 `theme.accentLight` / `theme.accentDark`（§2）。
  - 可读性兜底在 Dart 侧做：强调色对卡面底（浅 `#FFFFFF` / 深 `#1C1D21`）对比度不足 4.5:1 时，
    浅色逐步压暗、深色逐步提亮（保持色相）直到达标；自定义成浅黄之类的颜色也不会看不清。
  - 原生按**桌面当前的**深浅色（系统 uiMode，不看 App 内的深浅色设置）选用其中一个；强调底 =
    该色 8%（浅）/ 14%（深）不透明。原生保存最近一次收到的 `theme`；快照里没有 `theme`
    （旧快照 / 后台没恢复到偏好）时沿用已保存的值，从未收到过则用 `campus_widget_accent` 兜底。
  - 主题色改动后 `CampusWidgetSync` 须立即重推（监听 `seedColor`）；后台刷新前先恢复偏好，
    恢复失败就不带 `theme`。
  - RemoteViews 着色：文字用 `setTextColor`；强调底在 API 31+ 用
    `setColorStateList(…, "setBackgroundTintList", …)`，以下用一层圆角形状 `ImageView` 叠底并
    `setInt(…, "setColorFilter", …)` + `setImageAlpha`，不得用 `setBackgroundColor`（会丢圆角）。
    进度条同理着色。
- 浅色：底 `#FFFFFF`，块底 `#F2F3F5`，进度轨 `#E4E6EB`，主文字 `#141518`，次级 `#5E6068`，
  强调底 = 强调色 8% 不透明。深色（values-night）：底 `#1C1D21`，块底 `#26272C`，
  进度轨 `#2E3036`，主文字 `#F2F2F4`，次级 `#A3A4AB`，强调色提亮一档、强调底 14%。
  次级文字对卡面对比度须 ≥ 4.5:1。
- **无任何分割线**：分组只靠留白、块底色（总览底部三格）和强调底（进行中那一行）。
  删除 `campus_widget_divider` / `campus_widget_stroke`。
- 数字一律等宽数字（`fontFeatureSettings="tnum"`，API 21+ 的 TextView 支持）。

### 7.2 字号层级（sp）

| 用途 | 字号 / 字重 |
|---|---|
| 倒计时 / 金额大数字 | 小组件 56 或 40 / bold，字距 -1 ~ -2 |
| 进行中课程名（大组件） | 28 / bold |
| 课程名（小组件） | 22 / bold |
| 组件标题（今日课表 / 近期考试…） | 16 / bold |
| 列表课程名 | 15 / medium（进行中 bold） |
| 时间、地点、周次 | 13（周次 12）/ regular |
| 角标标签（进行中、考试倒计时） | 12 / medium |

内边距：小 16，中 16×18，大 18；行间距 6，区块间距 10–14。

### 7.3 各尺寸版式

**密度原则（2026-10-16 模拟器验收后修订）**：设计稿按 364×176 画，但真实桌面格子（如 Pixel
启动器的 4×2）要高得多。原生按 `getAppWidgetOptions` 报告的实际高度（竖屏 MAX_HEIGHT /
横屏 MIN_HEIGHT，`onAppWidgetOptionsChanged` 时重渲）决定放几行，**加行不放大字号**，行从
标题下方自上而下排；**绝不只显示一行状态**——今天没课 / 今天的课已结束时，状态进标题行右侧，
正文接着列后续有课日的课程（每天一个「周一 10/19」小标签）。

- **小 2×2**：标签行（进行中时「进行中 · 11:55 下课」，宽 < 150dp 缩为「进行中 · 11:55」；
  之后的课写「周一 08:00」）→ 大字课程名 → 时间、地点；高度 ≥150 / ≥175dp 时再补 1 / 2 行后续课程。
  未登录：「登录教务后显示课表」+ 强调色「点按打开 App」。
- **中 4×2 今日课表**：标题行「今日课表」+ 右侧周次或状态 + 按高度排的三栏网格行
  `时间 92dp | 名称 自适应 | 地点 52–96dp 右对齐`，跨天续排；进行中那一行整行强调底 + 强调色文字。
- **大 4×4 总览**：标签「进行中 · 11:35 下课」+ 周次 → 课程名 28 → 「时间 · 地点」→ 4dp 进度条 →
  「接下来」按剩余高度跨天续排 → 底部三格（一卡通 / 电费 / 考试，各格可被开关隐藏，余下平分，
  贴底）→「N 条未读通知」（0 条不显示）。
- **大 4×4 7 日概览**：每天一组「日期列 56dp | 课程行」，今天整组强调底；连续无课日合并为
  一行（「周六–日 · 无课」）；考试行用警示色加粗；放不下的写「+N 节」。

### 7.4 会随时间变旧的元素

原生只在课程边界和午夜重渲染（§4），所以：

- 设计稿里的「还剩 75 分」**不在组件上用**，改成静态的「11:35 下课」，到边界前一直正确。
- 进度条：进行中时额外排**非唤醒** `RTC` 闹钟，每 10 分钟重渲一次（设备睡眠时不唤醒，
  亮屏后补发一次）；没有进行中的课时不排。
- 考试倒计时「N 天」按自然日计算，午夜重渲后自动正确。

## 原生实现备注（2026-10-16，渲染层 + 自走时）

- 代码：`android/.../widget/` — `CampusWidgetTimeLogic`（纯 Kotlin，无 Android 依赖，宿主 JVM 单测：
  `python tools/widget_native_tests/run.py`）、`CampusWidgetSnapshot`（容错解析）、`CampusWidgetTheme`
  （强调色 / 深浅色）、`CampusWidgetRenderer`、`CampusWidgetScheduler`（闹钟）、
  `CampusWidgetRefreshReceiver`（不导出；`ACTION_REFRESH` + 闹钟 + `TIME_SET` / `TIMEZONE_CHANGED` /
  `DATE_CHANGED` / `BOOT_COMPLETED` / `MY_PACKAGE_REPLACED`）、`CampusWidgetSlotIds`（课程行槽位 id，
  由布局生成脚本产出）。当前仍是三个固定尺寸 + 各自固定内容（小 = 下一节课，中 = 课表，大 = 总览），
  §3 的每实例内容选择与新内容类型未实现。
- 课程行数按桌面给实例的**实际高度**决定（`getAppWidgetOptions`：竖屏 MAX_HEIGHT / 横屏 MIN_HEIGHT，
  `onAppWidgetOptionsChanged` 重排），不放大字号，只加行；中 10 行 / 大「接下来」12 行槽位，自上而下排；
  没课的日子跳过，有课的日子带「周一 10/19」小标题；今天没课 / 已结束只在标题行右侧写小字状态，
  正文仍是之后有课的日子。高度预算是估算值（`COURSE_ROW_DP` 等），在 Pixel 模拟器上校过，
  其它字体缩放 / 桌面可能略有出入。
- 根视图 id 为 `@android:id/background` + `clipToOutline`；强调底统一走 ImageView
  `setColorFilter` + `setImageAlpha`（API 24+ 同一条路径，没有另写 31+ 的 `setBackgroundTintList` 分支）；
  进度条仅 API 31+ 按主题色着色，旧系统用资源强调色。
- 深浅色（`CampusWidgetTheme` + `CampusWidgetRenderer.textColor/tintImage/renderProgress`）：API 34+ 用
  RemoteViews 的浅 / 深双值重载（`setColorInt(id, "setTextColor", light, night)`、
  `setColorStateList(id, "setImageTintList" / "setProgressTintList", lightCsl, nightCsl)`），
  所有动态颜色（强调色 = 快照 `theme.accentLight/accentDark`、强调底 8% / 14%、警示色、主 / 次级文字）
  由 launcher 在深浅色切换时自行换值，**不需要重渲**（模拟器 API 35：浅色渲染后
  `cmd uimode night yes` / `no` 不打开 App 两边都正确）。注意双值重载是 **API 34** 才有（31–33 只有单值
  `setColorStateList`）。API 34 以下：只对会随状态切换的颜色（进行中行的时间 / 地点、各标签、
  数值、通知行）按渲染时的深浅色取一个值写入，切换后要到下一次重渲才变；不切换的颜色
  不写，留在 XML `@color` 由 values-night 跟随。API 34 以下强调底仍是
  `setColorFilter` + `setImageAlpha`，进度条 31–33 单值着色、24–30 用资源强调色。
- 小组件进行中标签：宽 >= 150dp 写「进行中 · 11:55 下课」，更窄写「进行中 · 11:55」。

## 后台刷新验收（2026-10-16）

正常入口 debug 包、jxu_test（API 35 / x86_64）、adb install -r -t 保数据覆盖安装。仅调整 campusWidgetRefresh 的 WorkSpec 上次入队时间并强制 JobScheduler 运行提前验收，没有等满 3 小时。前台记录 skippedForeground；退桌面后记录 ok、lastSuccessAt，WorkManager SUCCESS。后台插件落盘、重绘及设置页结果详见 `docs/desktop-widget-background-validation.md`。真实过期登录、真机/OEM 调度与长时间竞争仍不作为本次设备验收结论。
