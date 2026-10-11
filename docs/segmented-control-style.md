# 分段控件统一外观（SegmentedButton style）

> Issue [#51](https://github.com/FHfanshu/JXU-CampusHub/issues/51) ·
> 单一实现：`lib/core/theme/app_theme_builder.dart` 的
> `AppThemeBuilder._segmentedButtonTheme(ColorScheme)`，在 `light` / `dark`
> 两个 `ThemeData` 里注册为 `segmentedButtonTheme`。

## 1. 为什么统一

成绩页顶部的「课程成绩 / 学业进度」切换器此前用 Flutter Material 3 默认
`SegmentedButton`：一整条高对比灰描边、两端 stadium 胶囊、厚重的
`secondaryContainer` 选中填充、以及段间竖向分隔线。它和本 App「Apple 外壳 +
瑞士式内容」（`docs/design-guidelines.md` §1、§4.6）不协调。治理放在**主题级**
而不是页面级：一处定义，全 App 的 `SegmentedButton` 调用点自动继承，新页面不会
再退回默认样式，也避免每个 feature 复制大段 `ButtonStyle`。

## 2. 外观契约（浅 / 深同源，只取 ColorScheme 角色）

| `ButtonStyle` 属性 | 取值 | 说明 |
|---|---|---|
| `shape` | `RoundedRectangleBorder(radius = AppRadius.segment = 11)` | 替代 MD3 默认 `StadiumBorder`；半径落在 10–12 区间 |
| `side` | `BorderSide.none`（所有状态） | `SegmentedButton` 的外框**与**段间分隔线都由 `side` 绘制，设为 none 即一次去掉两者 |
| `minimumSize` | `Size.fromHeight(40)` | 视觉高度 40；移动端 `MaterialTapTargetSize.padded` 把命中区补到 48 |
| `padding` | `symmetric(horizontal: 16, vertical: 8)` | 决定框架视觉高度算式（`fontSize + vertical` 与 40 取 max） |
| `elevation` / `surfaceTintColor` | `0` / `transparent` | 无投影、无 tonal 染色，扁平 |
| `iconSize` | `18` | 与默认一致，带 icon 分段不抢视觉 |
| `backgroundColor` | 选中 `surfaceContainerHigh`；未选中 `surfaceContainer` | 中性面阶、不掺品牌色；不出现一大片生硬灰块 |
| `foregroundColor` | 选中 `onSurface`；未选中 `onSurfaceVariant`；禁用 `onSurface` @ 38% | 以字色主次 + 面阶共同表达选择（层级靠字重/字色，不靠边框） |
| `textStyle` | `labelLarge`（14），选中 w600 / 未选中 w500 | 与全局字阶一致，不放大成标题 |
| `overlayColor` | pressed `onSurface` 12%；hovered `onSurface` 6%；focused `primary` 16%；disabled 透明 | hover / 按下有反馈；键盘焦点用主色淡化（功能性焦点提示，非装饰性描边 / 下划线） |

选择语义完全沿用框架原生行为：`selected` / `emptySelectionAllowed` /
`multiSelectionEnabled` / `showSelectedIcon` / 逐段 `enabled` 均不改。

## 3. 调用点审计（只读，不改业务回调）

| 位置 | key | 段数 | 语义要点（保持） |
|---|---|---|---|
| `lib/features/grades/grades_page.dart:460` | `grades_view_switch` | 2 | `IndexedStack` 惰性激活、`showSelectedIcon:false` 不变 |
| `lib/features/library/library_borrows_page.dart:195` | — | 2 | 切换先清空再首次加载 + 下拉刷新的业务逻辑不变 |
| `lib/features/schedule/widgets/schedule_change_sheet.dart:145` | `schedule_change_segments` | 2 | 逐段 `enabled`（空组禁用）+ 默认选中逻辑不变 |
| `lib/features/settings/widgets/theme_settings_sections.dart:77` | — | 3 + icon | 主题模式三选一 |
| `lib/features/settings/widgets/theme_settings_sections.dart:188` | — | 3 | 首页卡片文字颜色 |
| `lib/features/settings/personalization_page.dart:122` | `personalization_scene_segments` | 3 | 已有本地紧凑 `style`（`visualDensity: compact` / `tapTargetSize: shrinkWrap`）**保留**，与主题叠加；不恢复 stadium / 分隔线 |
| `lib/features/settings/widgets/personalization_background_section.dart:182` | `personalization_fit_segments` | 3 | `emptySelectionAllowed:true`，再点已选不变更 |
| `lib/features/changxing_jiada/changxing_back_school_form_page.dart:286` | — | 3 | `emptySelectionAllowed:true`（**只读引用**；该文件归并发 #57/#58，本任务未改动） |

类型 / key / 回调签名均未改动，只改主题，故 `SegmentedButton<T>` 的既有
Widget Test（断言 `selected`、key）不受影响。

## 4. 实测几何 / 颜色（真实主题，`test/core/theme/segmented_button_theme_test.dart` + 本地几何探针）

* 视觉高度：scale 1.0 → 40.0；scale 2.0 → 42.0（自然增高、不裁剪）；命中区始终 ≥ 48
  （scale 1 时 `48`，scale 2 文本段 `50`）。360 / 412 宽、浅 / 深、2 段 / 3 段 /
  带 icon / 空选 / 禁用段均无 overflow，标签完整不截断。
* 颜色（中性品牌红种子，浅色）：轨道 `#F2F3F6`、选中 `#EAECF0`；选中字
  `#22191A`（对比 14.5:1）、未选中字 `#524343`（对比 8.4:1）。
  深色：轨道 `#171C20`、选中 `#242B30`；选中字对比 11.1:1、未选中 10.0:1。

## 5. 预览

`test/preview/preview_render_test.dart` 新增 `segmented_controls_light` /
`segmented_controls_dark` 场景，复刻成绩页 / 图书馆 / 外观 / 填充方式 / 调课
各调用点的配置，用于「调整前后」审阅；同时可复用 `page_appearance_*`、
`page_personalization_*` 场景（它们含分段控件）。渲染命令：
`.\tools\render_previews.ps1 -Filter segmented_controls`。

## 5.1 真实页面「调整前后」预览（本 Issue 验收证据）

`segmented_controls_*` 是**复刻配置的合成场景**；Issue #51 另要求真实页面
对比。`test/preview/segmented_actual_pages_preview_test.dart`（新增，与
`preview_render_test.dart` 同款 opt-in：`JXU_PREVIEW_RENDER=1` +
`--update-goldens`，默认 `flutter test` 8 个用例全部 skip、零副作用）**直接
渲染真实页面类**：

* 真实 `GradesPage`：注入 `fetchGrades` 合成 fixture + `ZhengfangAuth.debugSetSession`；
* 真实 `LibraryBorrowsPage`：经既有 Dio mock 适配器 + `LibrarySession` +
  `LibraryTokenReader.debugReadOverride` 注入缝（无真实账号 / 网络）。

每个用例只装载一种主题，浅 / 深各一对：

* `before`：`AppThemeBuilder.light/dark(seed).copyWith(segmentedButtonTheme:
  const SegmentedButtonThemeData())` —— 等价于改动前「主题里没有
  `segmentedButtonTheme`」的 MD3 默认外观；
* `after`：当前 `AppThemeBuilder`（含本次主题级 `segmentedButtonTheme`）。

命令：
`$env:JXU_PREVIEW_RENDER=1; flutter test test/preview/segmented_actual_pages_preview_test.dart --update-goldens`
产物落在被 gitignore 的 `output/issue51/raw/segmented-actual/{before,after}/`，
**不随 PR 提交**。

**程序化差异证据**（1236×2712，dpr 3，详见
`output/issue51/raw/followup-actual-preview-delta.txt`）：

| 页面 / 主题 | 顶栏带 maxΔ | 控件带 maxΔ |
|---|---|---|
| grades light | 4/255 | 221/255 |
| grades dark | 10/255 | 219/255 |
| library light | 3/255 | 221/255 |
| library dark | 9/255 | 219/255 |

可见变化（`maxΔ 219–221/255`）**只落在分段控件带**（y ≈ 65–107 logical）；
控件以下逐像素一致。顶栏带仅 3–10/255：`AppAppBar` 是半透明亚克力，其
`BackdropFilter` 会采样下方正文，分段控件改动在模糊场里留下**肉眼不可见**的
数级色差。另做**对照实验**（同一主题渲染两次）得 0 差异像素、逐字节一致，
排除渲染噪声，证明顶栏带差异确由主题变化驱动。

> 注意：上述是**渲染自动证据**，不是人工目视验收（见 §6）。

## 6. 已知限制 / 未验证

* **未做真机 / 视觉人工验收**：本分支只产出程序化几何 / 颜色数据与预览 PNG，
  浅 / 深观感、与 #53（成绩图）/#56（下划线指示器规则）的协调仍需维护者人工
  目视 gate。
* **中性种子的轨道面阶很接近页面底色**（浅色 `surfaceContainer` ≈ scaffold
  `surface`，深色中性 `surfaceContainer == surface`）：未选中时轨道几乎不可见，
  这是 Issue「低对比、去掉外框、不靠色块」的取舍；选择主要由**选中面阶 +
  字色/字重**表达。若后续要求轨道更明显，应回到本文件统一调整，不要在页面里覆盖。
* 深色中性种子下 `surfaceContainerHigh == surfaceContainerHighest`，因此选中项
  取 `surfaceContainerHigh`（不能再往上取一档）。
* `changxing_back_school_form_page.dart` 归并发 #57/#58，本任务只读审计、未改动；
  主题会作用于它的 `emptySelectionAllowed` 空选态（空选时轨道近乎不可见）。
* §5.1 的真实页面 PNG 由**测试进程离屏渲染**产出（含 `Inter` 运行时字体），
  与真机 GPU 合成（亚克力 / 颗粒）仍可能有差异；`output/issue51/raw/segmented-actual/`
  下的 before / after 需维护者**人工目视 gate**，尤其是浅 / 深下选中面阶的可辨识度。
