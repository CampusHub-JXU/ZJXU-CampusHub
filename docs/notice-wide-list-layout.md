# 通知中心无框宽幅列表（Notification Center · 校园公告 / 站内搜索 / 实践通知）

关联 Issue：[#63](https://github.com/FHfanshu/JXU-CampusHub/issues/63)
范围：`lib/features/notification_center/`（通知列表的视觉，不含详情 / 业务逻辑）
依赖：建于 [#64](https://github.com/FHfanshu/JXU-CampusHub/issues/64) 的基线提交
`cdf8ecc0f9c5ce8726c345fbd354c7d799b107a1`（PR #66，未合并）之上，**保留**其
实践通知懒加载实现。性能细节见 `docs/notice-practice-list-performance.md`（本 PR 未改）。

## 1. 根因（用户真机反馈）

校园公告列表把**整组**公告塞进一张 `PlainListGroup` 圆角深色卡片，并且出现了
**两重水平缩进叠加**：

```text
[外层 AppSpacing.listGutter=24]  [NoticeTile 左 inset 12][圆点列 12][标题…][右 inset 16]  [外层 24]
```

- 卡面与屏幕底色对比低，对信息阅读没有帮助；
- 标题有效行宽被无意义压缩，长标题（如「关于2026级学生《军事理论与国家安全教育》
  课程教学安排相关事项的通知」）更早触发 2 行 ellipsis。

本次改动**撤销通知列表的这条视觉决策**（不恢复任何旧数据逻辑 / 已废弃行为），
把列表改为直接落在页面底色上的**无框、宽幅、连续滚动**列表，用间距 / 字重 / 日期
组织内容。**不改**全局共享的 `PlainListGroup`（设置 / 关于 / 体测等页面不受影响）。

## 2. 改动

> 单一事实来源：`lib/features/notification_center/notice_group_section.dart` 的
> `NoticeListMetrics`（页面边距、未读标记列宽、行高、标题行数上限）。

| 文件 | 改动 |
|---|---|
| `notice_group_section.dart` | `NoticeGroupSection` 去掉 `PlainListGroup` 包装，只留**一层** `NoticeListMetrics.pageMargin`；`NoticeGroupHeader` 新增 `leadingGap`，使分组标题与行标题首字对齐 |
| `notification_center_page.dart` | `_NoticeTile` 去掉行内左右 inset（改由分组单层承载），未读圆点占固定 12dp 列，标题 `maxLines` 2 → 3，日期单独一行 + 省略号兜底，整行 `minHeight` 48dp；`_authRequired` 横幅边距与列表统一为 `pageMargin` |
| `practice_notice_list_view.dart` | 表头与 `PracticeNoticeRow` 水平边距 `listGutter(24)` → `pageMargin(16)`，标题 `maxLines` 2 → 3，整行 `minHeight` 48dp |
| `campus_notice_site_search.dart` | 站内搜索的提示态与结果列表去掉 `PlainListGroup`，外层改 `pageMargin`，表头 `leadingGap` 对齐 |

- **分组标题 / 数量保留**：`NoticeGroupHeader` 仍是 `Semantics(header: true)`，
  「未读 / 最近 / 已读 / 更早」语义与右侧计数不变。
- **信息层次靠排版**：标题主、日期次（tabular 数字）；未读 `w500 / onSurface`，
  已读降权为 `w400 / onSurfaceVariant`；不新增彩色背景 / M3 胶囊 / 装饰分隔线
  （遵守 #56）。
- **无框但整行可点**：`InkWell` 覆盖整行，按压反馈仍是柔和 ink；无新动画、
  无毛玻璃图层（参考 #49 高刷目标）。

## 3. 几何前后对比（同视口 412dp，程序化测量）

| 项 | 旧（cdf8ecc 分组卡片） | 新（无框宽幅） | 变化 |
|---|---|---|---|
| 校园公告标题有效行宽 | `W - 88` = **324dp** | `W - 44` = **368dp** | **+44dp** |
| 校园公告水平 inset 合计 | 24 + 12 + 12(圆点) + 16 + 24 = **88dp** | 16 + 12(圆点) + 16 = **44dp** | 只剩一层页边距 |
| 分组标题左缘 | 24dp（与标题不齐） | 28dp = `pageMargin + markerWidth`（**与标题首字对齐**） | 对齐 |
| 实践通知标题有效行宽 | `W - 48` = 364dp | `W - 32` = **380dp** | +16dp |
| 标题行数上限 | 2 | **3** | 长标题多一行 |
| 整行最小点按高度 | 未显式约束 | **≥ 48dp** | 明确 |

> 旧值由 `test/preview/notice_wide_list_preview_test.dart` 内**就地重建的
> cdf8ecc 结构**在同一视口量出，非估算；新值由真实 `NotificationCenterPage`
> 量出。两者断言为 `newWidth - oldWidth ≥ 40dp`。

## 4. 与 #64 的关系（保留懒加载，不回归）

- `PracticeNoticeListView` 仍是 `CustomScrollView` + `SliverList.builder` 的**真实
  惰性列表**：首屏 `pageSize=20`、触底按批追加、完整 **1518 条**留在内存、搜索在
  完整数据上过滤。本次只改行内边距 / 标题行数与高度约束，**没有**把行塞回 eager
  `Column` / `SliverToBoxAdapter`，也没有裁剪数据 / 隐藏记录 / 让末条不可达。
- 行高变化（2 → 3 行）只影响滚动内容高度；增量窗口用「距末端 320 逻辑像素」阈值 +
  每帧至多一次 `addPostFrameCallback` 追加，窗口仍受 `itemCount` 上限约束，不会
  无限追加（见 `practice_notice_list_view_test.dart`：20→40→60→80→100、滚到第 1518 条）。
- #64 的 race 用例（同 Tab 调用序 latest-wins）**未改写**；`_loadEpoch` 仍只是
  **同一次挂载内「后发起者胜出」的调用序计数器，不是账号身份隔离**，
  `SjjxNoticeService._cachedNotices` 全局兜底缓存仍未按账号作用域（既有行为，未改）。
  本 PR **不声称**已修复跨账号隐私。
- **#64 性能证据的边界**：`practice_notice_list_perf_test.dart` 的「BEFORE」用
  `NoticeGroupSection` 就地重建旧 eager 形态。本次移除 `NoticeGroupSection` 内的
  `PlainListGroup` 后，该重建**少了一层卡片包装**（行数仍是 1518、仍远多于惰性路径），
  因此其中的 **counts 断言仍然成立**，但它是「**同输入下的相对对比**」，不能被当作
  跨代码结构的绝对基准。`docs/notice-practice-list-performance.md` 本轮**未更新**
  （不含未经验证的新指标）。

## 5. 测试

| 测试 | 覆盖 |
|---|---|
| `test/features/notification_center/notice_group_section_test.dart`（新增） | 分组无 `PlainListGroup`、header 语义、单层边距、`leadingGap` 对齐 |
| `test/features/notification_center/campus_notice_site_search_test.dart`（新增） | 站内搜索 4 个状态（加载成功 / 零结果 / 认证失效 / 不可用）树内均无 `PlainListGroup` |
| `test/preview/notice_wide_list_preview_test.dart`（新增，本文件） | before/after 宽度几何；320/360/412 × 1.0/1.5/2.0 × 深/浅色下的对齐 / 无溢出 / 点按区；浅深 / 搜索 / 实践 Tab 预览截图 |
| `test/features/notification_center/practice_notice_list_view_test.dart`（更新） | 行标题 `maxLines` 断言改为 `NoticeListMetrics.titleMaxLines`（2 → 3），其余懒加载用例不变 |
| `practice_notice_list_perf_test.dart` / `notification_center_practice_tab_test.dart` / `notification_center_page_test.dart` | **未改写**，作为 #64 / 校园公告回归基线继续通过 |

## 6. 视觉预览（本机产物，gitignore，不提交）

`preview/render/` 已被 gitignore，预览 PNG 仅用于本机人工核对：

- `preview/render/notice_wide_list_light.png`
- `preview/render/notice_wide_list_dark.png`
- `preview/render/notice_wide_list_search_light.png`
- `preview/render/notice_wide_list_practice_light.png`

生成：`$env:FLUTTER_ROOT='D:\flutter'; $env:JXU_PREVIEW_RENDER='1'; flutter test test/preview/notice_wide_list_preview_test.dart --update-goldens`。

## 7. 未完成 / 局限（诚实边界）

- **未做真机人工视觉评审**：本轮模型无图像输入，几何断言是**程序化测量**；
  预览截图用测试环境加载的**本机中文字体**渲染（非打包字体 / 不新增字体资产），
  与真机字形存在差异。真机手动目检仍待维护者进行。
- **未做设备 / 真实校园端到端验收**；无 GPU / FPS / 内存收益声明（本轮只改视觉）。
- **`docs/design-guidelines.md` 的推荐更新已排队但未落盘**：见
  `output/issue-63/shared-doc-amendment.md`（该全局文档与并行的 #56/#59 任务共享，
  按家长要求串行合并，本 PR 不并发编辑）。
- 合成数据 / 截图均为示例，**未复制**任何真实通知标题或用户截图内容。
