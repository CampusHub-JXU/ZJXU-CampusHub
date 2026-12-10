# 畅行嘉大仪表盘版式（#57 / #58）

> 范围：`lib/features/changxing_jiada/changxing_jiada_page.dart` 仪表盘
> （顶部个人概览 + 概览统计 + 最近申请 + 快速办理 + 我的申请）与
> `changxing_jiada_widgets.dart` 的 `ChangxingMetric`。**只改表现层**，
> 不触碰 `ChangxingJiadaService`、CAS / token 恢复、账号 / revision 隔离、
> generation 守卫与任何审批业务动作。
>
> 关联：#56 / #59「全局消除装饰性分割线」由各自 Issue 单独做全站审计；
> 本 PR 只重排畅行嘉大这一个页面，不复制它们的全局实现，也不改其它页面。
> 后续若全局规范落地，可直接以本 PR 的页面为「已合规样板」引用。

## 1. 问题

用户截图反馈：畅行嘉大个人信息卡里，「身份 → 三个统计 → 最近申请」被
两条横向 `Divider` 与两根 1dp 竖向 `Container` 强行切开，像传统后台表格，
与 App 的 Apple 外壳 + 瑞士式内容不一致。

代码定位（重排前）：

| 位置 | 元素 |
|---|---|
| `_buildProfileCard`（信息网格 → 统计之间） | `Divider(height: 1, thickness: 1, color: outlineVariant)` |
| `_buildProfileCard`（统计 → 最近申请之间） | 同上第二条 `Divider` |
| 三个 `ChangxingMetric` 之间 | `_MetricDivider`（`Container(width: 1, height: 32)`）×2 |
| `_buildApplicationCard`（标题 → 明细之间） | 第三条 `Divider` |

同时，身份卡把姓名 / 学号 / 联系电话 / 紧急联系人 / 三项统计 / 最近申请全部
塞进一张卡，首屏密度过高；360dp + 2x 字号下「最近申请」行会
`RenderFlex overflowed`（见 §5 证据）。

## 2. 重排后的版式

自上而下（`ListView`，左右留白 `AppSpacing.pageMargin` = 16）：

1. **身份卡**（`AppCard`，无内部线）
   * 头像（`CircleAvatar`，姓名首字）+ 姓名为主视觉（`listTitle` w600，超长省略）；
   * 学号 / 联系电话 / 紧急联系人收进 **「个人资料」轻量折叠**：默认收起，
     标题行常驻且可点（13 w600 标签 + 「学号 · 联系电话 · 紧急联系人」副行 +
     展开箭头），展开后按 `ChangxingInfoGrid` 两列展示。**紧急联系人不会被藏到
     无路径可达**，只是不再占首屏、不当敏感学号 / 手机号的主视觉。
2. **「概览」段落**（无卡，靠间距 / 字号明暗分组）
   * 统计行沿用成绩页无卡概览配方：左「办理中」为主读数（`rowValue` 24 w700、
     有值取 `primary`、零值取 `onSurfaceVariant`），右「未读消息 / 申请总数」
     为次级小字（`titleMedium` 16 w600、有值 `onSurface`、零值
     `onSurfaceVariant`）。**三项数字全部来自既有真实数据，不做等权大数字**，
     也**不再用任何竖线分栏**；
   * 「最近申请」单行：类型（`rowTitle`）+ `AppStatusTag`（沿用既有状态语义
     映射，不新造状态）+ 「更新 时间」（`meta`，等宽数字）。无申请时整块不渲染。
3. **「快速办理」**：`PlainListGroup` + `PlainListRow`（`AppIconBadge` 小号 +
   标题 + 右侧去向），四入口（请假 / 离校 / 返校 / 超时）与回调不变。
4. **「我的申请 · n」**：错误横幅（`AppBanner`）/ 骨架屏 / 空态
   （`ChangxingEmptyApplications`）/ 申请卡列表。申请卡内部**同样去掉装饰
   `Divider`**，标题行与明细网格之间只剩留白；可编辑状态仍显示「编辑申请」。

「数字三档」按设计规范取档：概览用 **行值档 24**（仅一处强调）与
**主题 `titleMedium` 16** 次级档，不新增 20 号等中间档位文字。

## 3. 硬约束（不变量）

* **无装饰性线**：页面内不出现 `Divider` / `VerticalDivider`，也不用
  `BorderSide` / 1dp `Container` / 自绘 / 阴影换种方式重画分隔线。卡片描边来自
  `AppCard` 卡面配方（是卡片边缘，不是内容分隔线）。
* **不新增材质 / 动效**：不引入额外 `BackdropFilter`、shader 或大范围动画；
  折叠展开是即时切换（天然尊重系统「移除动画」）。
* **认证 / 数据零改动**：`ChangxingJiadaService`、CAS SSO、token 归属 /
  revision、登录 / 登出 / 换号清空、generation + 身份戳丢弃迟到结果、下拉刷新
  与错误提示语义全部原样保留（由既有测试原样守护）。
* **字段可达**：申请卡的班级 / 学号 / 电话 / 时间 / 交通 / 审批备注 /
  返校紧急联系人等 `specs` 一条不少；个人资料的学号 / 电话 / 紧急联系人经
  「个人资料」可达。

## 4. 测试与证据

* 版式回归：`test/features/changxing_jiada/changxing_jiada_dashboard_layout_test.dart`
  （无分割线、统计真实数据与主次、最近申请类型 / 状态 / 时间、个人资料折叠可达、
  空态、四入口命中高度、可编辑入口、360dp + 2x + 超长文本不溢出、版式几何顺序）。
* 统计组件：`changxing_jiada_widgets_test.dart` 新增强调档 / 次级档 / 零值配色断言；
  既有「行值档」断言原样保留。
* 认证回归：`changxing_jiada_page_test.dart` **原样未改**，CAS / 会话恢复 / 登出 /
  A→B 切换 / 迟到响应丢弃全部通过。
* 视觉预览：`tools/previews/preview_render_test.dart` 新增
  `page_changxing_dashboard_{light,dark,empty_light,edge_light}` 四个合成数据场景
  （合成姓名 / 学号 / 手机号均为占位值，**不含任何真实账号信息**），经
  `tools/render_previews.ps1` 渲染（产物在 gitignore 的 `preview/render/`）。
  * 重排前同场景 `edge_light`（360dp + 2x）在 `changxing_jiada_page.dart:720`
    的「最近申请」`Row` 上 `RenderFlex overflowed by 17 pixels`；重排后四个场景
    全部渲染通过。

## 5. 未覆盖 / 人工闸门

* 本机渲染的是 widget-test 内的合成数据画面，**不是真机截图**；作者模型无图像
  输入能力，本 PR **不声称已完成肉眼视觉验收**。深浅色、空态、360dp + 2x 的
  视觉裁定留作维护者 / Claude 审阅的人工闸门。
* 未做设备 / 真实校园网端到端验收（本页本就只读服务层，不在本次范围）。
