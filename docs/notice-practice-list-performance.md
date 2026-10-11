# 实践通知列表性能（Notification Center · 实践通知 Tab）

关联 Issue：[#64](https://github.com/FHfanshu/JXU-CampusHub/issues/64)
范围：`lib/features/notification_center/`（通知中心「实践通知」Tab）

## 1. 根因

通知中心的「实践通知」Tab 复用了校内公告的分组卡片路径：

```dart
// 旧实现（回归路径）
final visibleNotices = query.isEmpty ? _notices : _notices.where(...).toList();
RefreshIndicator(
  onRefresh: _load,
  child: ListView(children: [
    NoticeGroupSection(
      trailing: '${visibleNotices.length} 条',
      children: [for (final notice in visibleNotices) _NoticeTile(...)],
    ),
  ]),
)
```

`NoticeGroupSection` 会把全部 `children` 塞进 `PlainListGroup` 的 `Column`，
而 `PlainListGroup` 只是一个普通圆角卡片容器。所以 1518 条时：

- 外层 `ListView` 只有一个子项（分组卡片），**没有 sliver 虚拟化**；
- 卡片内部的 `Column` 一次性实例化并布局 **1518 个行 widget**。

上游 `SjjxNoticeService.fetchAllNotices()` 抓取的是一个完整 HTML 页面
（`morenews.aspx?NewsType=gonggao`）。**原网页没有可靠的服务端分页接口**，
因此本修复**不新增任何 `page=` 参数、不截断数据**：完整 1518 条仍留在内存，
只在 UI 层做增量窗口 + 真实惰性构建。

参考基线：独立页 `lib/features/sjjx_notice/sjjx_notice_list_page.dart` 早已用
`_pageSize = 20` + `ListView.builder` 解决同类问题（提交 `d222c0b`）。

## 2. 改动

新增 `lib/features/notification_center/practice_notice_list_view.dart`：

- `PracticeNoticeListView`：`CustomScrollView` + `SliverList.builder` 的**真实
  惰性列表**（不是「切 20 条塞进 Column」）。首屏只放出 `pageSize`（默认 20）行，
  滚动接近窗口末端（阈值 320 逻辑像素）时每帧最多追加一批 20 行，直到第 1518 条。
  追加经 `WidgetsBinding.addPostFrameCallback` 节流，`_growScheduled` 防重入，
  不会每帧重复 `setState`，也不会失控翻页。
- 固定 sliver 表头：`NoticeGroupHeader`（标题「全部 / 匹配结果」+ 总匹配数），
  列表行直接平铺为惰性行。
- `PracticeNoticeRow`：实践通知行本身**无框、无卡片、无分隔线、无 blur**，只有
  标题（最多 2 行）+ 日期 / 分类小标签，保持原有点击 `external-webview`、
  长按复制链接语义。
- `resetKey`（传查询串）：查询变化 / 清空时窗口回到首屏并滚回顶部；窗口大于
  新总数时收窄到总数（同尺寸替换 / 数据变少的边界）。

`notification_center_page.dart` 的 `_PracticeNoticeTab`：

- 保留一次性抓取完整数据，搜索在**完整 `_notices` 上过滤**（含第 1518 条），
  只把匹配结果交给惰性列表；
- 下拉刷新 / 重新认证经 `_loadEpoch` **同一个 Tab 的调用序守卫**：每次 `_load`
  自增序号，**只有最新一次发起的请求能写回状态**，早发起的迟到响应（无论成功
  还是认证失效）都被丢弃；测试用可注入 `debugOnPracticeTabReady` 钩子确定性地
  驱动同一次挂载内的多次 `_load`；
- 可注入 `practiceNoticeLoader`（默认仍走真实
  `SjjxNoticeService.instance.fetchAllNotices`），供测试喂合成数据，不请求真实校园环境。

> **`_loadEpoch` 是什么 / 不是什么（重要）**：它只是**同一次挂载内的「后发起者胜出」
> 调用序计数器**，**不读取任何账号 / 会话 revision**，因此**不等于账号身份隔离**。
> 它不解决、也不声称解决「A 账号在途响应落到 B 登录态」这类跨账号隐私问题。
> 另外，`SjjxNoticeService._cachedNotices` 是**既有的全局兜底缓存，并非按账号
> 作用域**（本 PR 未改）；真实账号切换场景**未做验证**。

校内公告 Tab（`_CampusNoticeTab`）的行为与外观**未改动**：仅移除了
`_NoticeTile` 上实践通知专用的 `tag` 参数与其渲染（校内公告从不传 `tag`，
渲染结果完全一致）。通知中心站内搜索仍复用共享的 `CampusNoticeSiteSearch`
（自带 500ms `Debouncer` 节流网络检索）。

## 3. 验收对照

| 验收点 | 落点 |
|---|---|
| 保留完整数据 + 批次 ~20 + 真实 sliver 虚拟化 | `PracticeNoticeListView`（`SliverList.builder`，`pageSize=20`） |
| 顶部显示总匹配数 | sliver 表头 `headerTrailing: '${matched.length} 条'` |
| 有界滚动 `setState` | 320px 阈值 + `_growScheduled` 每帧至多一次 |
| 搜索覆盖全部 1518 条 | 在完整 `_notices` 上 `where`，非当前窗口 |
| 高频输入 debounce（适当） | 见 §5：网络检索已在 `CampusNoticeSiteSearch` 内 500ms 防抖；本地过滤 O(n) 且重建有界，无需再加 debounce |
| 重置窗口 / 滚动（查询 / 清空 / 刷新 / 切换 / 离开再进入） | `resetKey` + `didUpdateWidget`；刷新与登录经 `_loading` 重建首屏窗口 |
| 同尺寸替换 / 数据变少 | `_windowSize > itemCount` 时收窄 |
| 无缺失 / 无重复行 | 绝对索引唯一，`onItemBuilt` 记录无越界 |
| 反复切 Tab 不放大 element / 网络 | `AutomaticKeepAliveClientMixin` + loader 只调用一次 |
| 行点击 / 长按 / 认证 / 错误 / 空态 | `_openPracticeNotice`、`copyTextWithFeedback`、`AuthRequiredView`、`AppErrorView`、`AppEmptyView` |
| 迟到结果（同 Tab 调用序）安全 | `_loadEpoch` latest-wins + `mounted`；**仅调用序，非账号隔离** |
| 不虚构分页 / 不截断 | 未改 service / 未加 `page=` 参数 |
| service 认证 / 缓存不动 | `SjjxNoticeService` 未修改 |
| 轻量无框惰性 UI | `PracticeNoticeRow` 无卡片 / 分隔线 / blur |
| 校内公告不变 | `_CampusNoticeTab` 逻辑与外观不变 |

## 4. 性能证据（合成数据，非真实校园环境）

### 4.1 可追溯的运行 artifact

性能测试每次运行都写**独立、可追溯**的 artifact（不再写固定文件名，避免后续
`flutter test` 覆盖基线运行）：

- `output/issue-64/perf-run-<runID>.txt`：本次运行明细（run id、被测 revision /
  工作树身份、场景、counts、宿主墙钟耗时）。
- `output/issue-64/perf-runs.jsonl`：每次运行**追加**一行摘要，保留全部历史运行。
- run id = UTC 时间戳 + 进程号；被测身份来自真实 `git rev-parse/status`
  （读不到则标 `unknown`，**不编造 SHA**）。

本 PR 保留的两条独立运行（`flutter test test/features/notification_center/`
聚焦运行 与 全量 `flutter test`），被测身份均为 `30b1f9b+working-tree-dirty`
（在已提交基线 `30b1f9b` 之上的工作树，随后提交为本次 follow-up）：

| run id | 命令 | eager `pumpWidget` | lazy `pumpWidget` |
|---|---|---|---|
| `20261011T043043Z-p37932` | 聚焦 `flutter test test/features/notification_center/` | 3153.9 ms | 492.3 ms |
| `20261011T043210Z-p29952` | 全量 `flutter test` | 12330.5 ms | 1230.0 ms |

### 4.2 硬指标（counts，跨运行稳定）

两条运行（以及此前若干次运行）的 counts **完全一致**：

| 指标 | 修复前（eager 分组卡片） | 修复后（惰性窗口） |
|---|---|---|
| 首屏构建的行 widget 数 | **1518** | **13**（`itemBuilder` 17 次，窗口 20） |
| 树内 element 总数 | **47289** | **860** |

→ 首屏少构建 **≈117×** 的行、约 **55×** 更少的 element。

### 4.3 宿主墙钟耗时（仅为数量级参考，**非真机帧时间**）

仅就 §4.1 保留的两条运行而言：eager `pumpWidget` **3153.9–12330.5 ms**（≈3.2–12.3 s），
lazy **492.3–1230.0 ms**（≈0.5–1.2 s）；单次比值约 **6.4×**（聚焦运行）与 **10.0×**
（全量运行）。这只能说明「少构建 ~117× 的行 / ~55× 的 element」，host 上的绝对耗时
受并发与调度影响很大，**不能**把任何单次毫秒数当作设备帧时基准。

分阶段耗时（min of 5 runs，同一合成 1518 条 GBK 源），§4.1 两条保留运行的区间为：
GBK 解码 **4.019–7.744 ms**；DOM 嗅探 **52.051–85.118 ms**；DOM 解析 **68.026–148.694 ms**；
Dart 全量过滤 **0.300–0.546 ms**。

结论：UI 构建/布局是卡顿主因（已修）；解码 + DOM 解析在测试宿主上约**数十毫秒**
量级，本轮**未**引入 worker isolate（Issue 要求「先修列表，再基于 Profile 判断」；
本机无真机 Profile 数据，不做未经验证的 isolate 改造）。

### 局限（诚实边界）

- 上表耗时是 **Widget 测试宿主机的墙钟时间**（含 test binding 开销），
  **不等于真机帧时间**；只有 §4.2 的 counts 是可复现的硬指标。
- **未做骁龙 8 Elite / 120Hz 真机验证**，也没有 120Hz 帧时数据；
  **不声明**已在维护者高刷真机上通过。
- 合成数据不覆盖真实 1518 条 HTML 的网络耗时 / WebVPN URL 重写，那两段沿用原实现。
- 预览 PNG（`output/issue-64/preview-practice-first-screen.png`）用测试字体渲染
  （字形为方块），仅用于确认「表头 + 有界行窗口」的布局，**不是视觉设计评审**。

## 5. 关于搜索 debounce

Issue 提到「高频输入适当 debounce」。本实现判定**无需**再给本地过滤加 debounce：

- 实践通知的过滤是对内存中 1518 条做一次 `where`（本 PR 保留运行
  `20261011T043043Z-p37932` / `20261011T043210Z-p29952` 实测 0.300–0.546 ms，<1 ms），
  且重建被限制在窗口内；不存在「每输入一个汉字全树重构」。
- 真正昂贵的**网络**站内检索在共享搜索框的校内公告分支里，已由
  `CampusNoticeSiteSearch` 的 `Debouncer(500ms)` 节流。
- 共享搜索框上的额外 debounce 会同时改变校内公告分支的延迟与语义，超出本 Issue
  范围；因此在**有度量支撑**的前提下选择不加。

## 6. 与 #63 的依赖 / rebase 策略

#63「通知中心移除大圆角分组卡片、恢复宽幅无框列表」**会改同一个文件**
`lib/features/notification_center/notification_center_page.dart`。

- 本 PR 保留 `_CampusNoticeTab` 的现有卡片路径不动，只在实践通知 Tab 换成
  无框惰性 sliver 列表（`PracticeNoticeListView` / `PracticeNoticeRow`）。
- 建议 **串行 rebase**：先合其中一个 Draft，另一个在其上 rebase。
  `PracticeNoticeListView` 已尽量做成可复用、与模型解耦的组件，便于 #63 直接
  推到校内公告分支共用。
- 本 PR 为 **Draft**，不自动合并；由维护者决定先后与 rebase。

## 7. 测试清单

- `test/features/notification_center/practice_notice_list_view_test.dart`：惰性列表单元 /
  Widget 回归（首屏有界、20→40→60→80→100 追加、滚动到第 1518 条、reset、刷新、空列表、行交互）。
- `test/features/notification_center/notification_center_practice_tab_test.dart`：实践 Tab
  端到端（离线）——总匹配数、首屏有界、滚动到末尾、搜索命中第 1518 条并打开
  `external-webview`、清空 / 反复切 Tab、认证 / 错误 / 空态、360dp/412dp × 1.5x/2x ×
  浅/深；新增长期结果 race 组（3 例）：更早的旧成功 / 旧认证失效迟到均不覆盖最新态。
- `test/features/notification_center/practice_notice_list_perf_test.dart`：合成性能证据
  （每次运行独立 artifact + 首屏布局预览），本文件。
- `test/features/notification_center/notification_center_page_test.dart`：校内公告既有回归
  （未改动，继续作为回归基线）。

## 8. 未完成 / 风险

- 真机（骁龙 8 Elite / 120Hz）性能与帧时**未验证**。
- **跨账号 / 会话切换**的隐私安全**未验证**：`_loadEpoch` 只做同 Tab 调用序 latest-wins；
  `SjjxNoticeService._cachedNotices` 全局兜底缓存非账号作用域（既有行为，未改）。
  任何「已解决跨账号隐私」的说法都不成立。
- 若 1518 条 DOM 解析在真机上造成明显长帧，后续可评估 `compute` / isolate
  （需证明收益、类型安全、成本与可测试性），本轮不做。
- 与 #63 同文件，需 rebase 协调（见 §6）。
