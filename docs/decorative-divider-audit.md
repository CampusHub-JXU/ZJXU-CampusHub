# 装饰性分割线审计（Issues #56 / #59）

> 结论一句话：**内容区域不靠横线 / 竖线分组**——概览卡、统计列、表单分组、个人信息网格、
> 普通列表之间一律用留白、字号 / 字重层级、对齐与低对比背景分区；交互焦点、输入框边界、
> 容器自身极弱轮廓、图表连线 / 坐标、课表时间轴、真实数据表格网格与网页原文边界各有独立
> 语义，**保留**。
>
> 设计与正 / 反例见 `docs/design-guidelines.md` §1.2；静态守卫见
> `tools/architecture/check_decorative_dividers.dart` + `test/structure/decorative_dividers_test.dart`。

## 1. 分类口径

| 分类 | 含义 | 处理 |
|---|---|---|
| `decorative` | 纯装饰：为「分组」而画的横 / 竖线、发丝线、伪装的 1px 容器 | 移除，改用留白 / 层级 / 背景分区 |
| `semantic` | 有功能 / 结构语义：焦点、输入框、容器轮廓、图表、时间轴、表格网格 | 保留，PR 说明语义 |
| `theme` | 主题配置（不是画面上的线） | 保留 |
| `specialized` | 属于专项 Issue / PR 的站点 | 本 PR 不动，等专项落地 |

## 2. 精确清单（`lib/` 全量扫描，master @ `94b5567` + 本 PR 改动）

### 2.1 纯装饰性（decorative）

| 文件:行 | 用途 | 处理 |
|---|---|---|
| `features/home/widgets/home_today_section.dart` `_buildDivider`（`Container(height:1, margin:left, color:outlineVariant@0.35)`） | 首页「今天」课程行之间的发丝分隔线 | **本 PR 移除**：改为行间 `AppSpacing.xs` 留白 + 「查看全部」前 `AppSpacing.sm`，行仍靠三列对齐 / 字重区分（0/1/N 行都保持节奏） |
| `features/notice/notice_detail_page.dart:218` `Divider(color: outlineVariant@0.5)` | 通知详情页头（标题 + 元信息）与正文块之间的**页面装饰线**（UI 生成，非 HTML 内容） | **本 PR 移除**：`SizedBox(12) + Divider + SizedBox(8)` → 单个 `SizedBox(height:20)`；正文 `<hr>` 由网页原文控制，不在原生绘制范围 |
| `features/changxing_jiada/changxing_jiada_page.dart:696 / 718 / 835` `Divider(height:1, thickness:1, color:outlineVariant)` | 畅行嘉大个人卡横线（专项 #57/#58） | **specialized → PR73**，本 PR 不动；仅登记为窄豁免 |
| `features/changxing_jiada/changxing_jiada_page.dart:935-946` `_MetricDivider`（`Container(width:1, height:32, color:outlineVariant)`） | 畅行嘉大三统计列之间的自制竖线（专项 #57/#58） | **specialized → PR73**，本 PR 不动；仅登记为窄豁免 |

### 2.2 语义性（semantic，保留）

| 文件:行 | 用途 | 为何保留 |
|---|---|---|
| `features/notice/notice_detail_page.dart:387-401` `TableBorder(...)` | 通知正文**真实数据表格**网格（非合并单元格分支） | 表格语义网格；合并单元格走原网页（#45 / PR69） |
| `features/schedule/widgets/schedule_day_headers.dart:36-38` `Border(bottom: BorderSide)` | 课表星期表头底边 | 课表时间轴网格 |
| `features/schedule/widgets/schedule_grid.dart:436-451` `_SlotGridLinePainter.drawLine` | 课表节次 / 时间轴网格线 | 交互式坐标轴 / 时间轴 |
| `features/grades/progress/requirement_tree_canvas.dart:231-233` `BorderSide`（节点卡描边）、`:305 / :318` `_EdgePainter.drawLine` | 学业进度培养方案 Graph 节点描边与连线 | 图结构连线（#53） |
| `shared/widgets/app_search_field.dart:95-123` `OutlineInputBorder` / `BorderSide`（含 `:111` 聚焦 `primary width:1.4`） | 搜索框输入边界与聚焦描边 | 输入 / 焦点语义 |
| `features/home/function_zone/function_zone_section.dart:351-354` `BorderSide(primary, width:1.4)` | 功能区搜索卡聚焦描边（#43） | 焦点语义 |
| `shared/widgets/login_shell.dart:63-94` `BorderSide` / `OutlineInputBorder` | 登录输入框边界、聚焦 / 错误描边 | 输入 / 焦点 / 错误语义 |
| `shared/widgets/login_parts.dart:133-135` `RoundedRectangleBorder` + `BorderSide` | 验证码等输入容器轮廓 | 输入容器轮廓 |
| `shared/widgets/app_filter_chips.dart:59-60` `BorderSide(outlineVariant)` + `StadiumBorder` | 未选中筛选 chip 轮廓 | 弱容器轮廓 |
| `shared/widgets/app_tile_surface.dart:70-72` `BorderSide` | 亚克力磁贴亮边（配方一部分） | 材质配方 |
| `shared/widgets/glass_container.dart:112-114` `BorderSide` | 玻璃容器描边（配方一部分） | 材质配方 |
| `shared/widgets/app_app_bar.dart:175` `Border(bottom: BorderSide(width:0.8))` | 顶栏玻璃条的容器下边界 | 容器自身极弱轮廓 |
| `shared/widgets/webview_page_build.dart:24` `Border(top: BorderSide)` | 教务快速填充条的容器上边界 | 覆盖面板容器边界 |
| `shared/widgets/plain_list.dart:42` 等 `RoundedSuperellipseBorder` / `StadiumBorder` | 分组卡 / chip 的**圆角轮廓**（无 1px 直线语义） | 容器形状 |
| `shared/widgets/app_card.dart` / `app_list_tile.dart` / `app_banner.dart` / `detail_readout.dart` / `app_surface_style.dart` 的 `RoundedSuperellipseBorder` | 卡片 / 磁贴圆角轮廓 | 容器形状 |
| `features/home/widgets/home_primary_status_hero.dart:295` `Border.all(onError, width:1.2)` | 事件 / 错误胶囊描边 | 状态容器轮廓 |
| `features/changxing_jiada/*_form_page.dart` 多处 `OutlineInputBorder()` | 表单输入框边界 | 输入语义（专项页，本 PR 不动） |
| `features/dorm_electricity/dorm_room_picker_sheet.dart:384`、`features/notification_center/notification_center_page.dart:706`、`features/settings/widgets/theme_settings_sections.dart:349` 等 `BoxShape.circle` / `RoundedRectangleBorder` | 圆点 / 选中指示 / 圆角容器 | 形状，非分割线 |

### 2.3 主题配置（theme，保留）

| 文件:行 | 用途 | 为何保留 |
|---|---|---|
| `core/theme/app_theme_builder.dart:261 / 487-488` `DividerThemeData(...)` | 全局 `Divider` 默认色（浅 / 深） | 主题能力，**不是画面上的线**；不设透明掩盖问题，也不删 |
| `core/theme/app_theme_builder.dart:116 / 201 / 225 / 401 / 427 / 451` `BorderSide` | 组件主题（输入、选中、卡片边）默认描边 | 主题默认值 |
| `core/theme/app_typography.dart`、各处 `TextStyle(height: 1.x)` / `copyWith(height: 1)` | **文本行高** | 与分割线无关（`height:1` 易被正则误判，守卫已排除） |
| `shared/widgets/glass_nav_bar.dart:113` `height: 1.0` | 导航标签文本行高 | 同上 |

### 2.4 手工细线的其它手法（本仓当前为空）

- `Container(width:1)` / `Container(height:1)` 伪线：除上文 changxing `_MetricDivider` 外，`lib/` 已无。
- `SizedBox(width:1)` 类**不可见**间隔：不算线，不处理（守卫不报）。
- `BoxDecoration(border: Border(left: BorderSide(width:1)))` 伪线：本仓未发现；属守卫已知盲区，靠人工审查。
- `CustomPainter.drawLine`：仅课表网格与 Graph 连线（语义），无装饰用途。

## 3. 静态守卫与豁免

- 守卫：`tools/architecture/check_decorative_dividers.dart`。**有界覆盖、默认拒绝**：只拦截下面
  枚举的 API widget 形态，**不**声称能识别「任何一条线」。
  - `nativeDivider`：`Divider(` / `VerticalDivider(`（默认任何出现都失败）。
  - `handDrawnThinBox`（两类，均限定在宿主构造器的**完整平衡实参区间**内，与参数顺序无关）：
    - **A**：宿主 `Container(` / `AnimatedContainer(` / `ColoredBox(` / `DecoratedBox(` 自身深度 0
      实参同时含细尺寸（`width` / `height` 取 `0.5|1|1.0`）与可见绘制（`color:` / `decoration:`）。
    - **B**：带可见绘制的宿主，其直接 `child:` 是**细盒子**（`Container` / `AnimatedContainer` /
      `ColoredBox` / `DecoratedBox` / `SizedBox`，自身细尺寸且自身无绘制）——识别
      `ColoredBox(color:…) + child: Container(width:1,…)`、`DecoratedBox(decoration:…) + child: SizedBox(width:1,…)`。
  - 明确排除：`DividerThemeData`、`TextStyle(height:)` / `copyWith(height:)`、
    `BorderSide` / `Border` / `Border.all` / `TableBorder`、`SizedBox` 单用、`CustomPainter.drawLine`、
    注释与字符串字面量、子节点 / 孙节点的无关绘制（深度 0 之外不继承）。
  - 词法遮蔽：注释 + 字符串（单 / 双 / 三引号 / `r` raw / 转义 / `$` 插值）等长换成空格，
    保留偏移与换行，保证括号平衡扫描与行号精确。
- 测试：`test/structure/decorative_dividers_test.dart`（真实仓库 0 违规 + 参数顺序 / 嵌套 / 词法 /
  语义例外 / 过期豁免 / 上限计数）。
- 命令：`dart run tools/architecture/check_decorative_dividers.dart`。
- **窄豁免**（`decorativeDividerAllowlist`，每条带理由 + 数量上限，默认新文件上限 0，且**必须当前仍命中**）：

| 文件 | 模式 | 上限 | 理由 |
|---|---|---|---|
| `features/changxing_jiada/changxing_jiada_page.dart` | `nativeDivider` | 3 | #57/#58 → **PR73** 专项移除，未合并；PR73 落地后删除本条 |
| `features/changxing_jiada/changxing_jiada_page.dart` | `handDrawnThinBox` | 1 | 同上（`_MetricDivider`）；PR73 落地后删除本条 |

> 豁免**只按（文件 + 模式）计数**，不是整文件 / 整 feature 白名单：同文件第 4 条 `Divider` 或
> 任何新文件的装饰线都会失败。`test/structure/decorative_dividers_test.dart` 另用一条断言把
> 豁免文件集锁死为「只有 changxing 专项」，新增豁免必须在 diff 里显式暴露。
>
> **过期豁免规则（F3）**：每条豁免必须**当前至少命中 1 处**，否则直接失败（报「豁免已过期」）。
> 这样 PR73 一旦删除 changxing 的线，守卫会立刻要求同步删掉这两条豁免，避免用「剩余上限」
> 静默放行未来新增。注意计数上限**无法**拦截「同数量换站点」（删一条旧的、在同一文件另加一条
> 数量不变）；要站点级指纹需另行设计，当前不做，不宣称「站点精确」。

## 4. 已知盲区（如实记录，不宣称语义完美）

- 用 `BoxDecoration(border: Border(left: BorderSide(width: 1)))` 之类「边框伪装的分割线」不报。
- 尺寸不是字面量（`width: kHairline`）时无法识别。
- 宿主与细尺寸之间被**非盒子包装层**隔开（如 `child: Padding(child: SizedBox(width: 1))`）时不报
  （rule B 只认直接 `child:` 是盒子）。
- 字符串插值 `"${...}"` 内部代码被整体遮蔽；不做完整 Dart 解析（只保证字面量不误报）。
- 同一片段嵌套多个宿主时可能各自命中（如外层 + 内层各 1 处），需人工确认归属。
- 计数上限是（文件 + 模式）级：**同数量换站点**无法拦截（见 §3 末）。
- 字符串字面量里的 `Divider(` 已被词法遮蔽排除；若遮蔽器遇到极端未闭合字面量，可能少遮蔽
  局部（不影响本仓真实代码）。

## 5. 依赖与集成协调（未合并的专项 Draft）

- **PR73**（畅行嘉大，`fa4e2e3`）：移除 changxing 3 条 `Divider` + `_MetricDivider`。落地后
  必须删除本文件 §3 的两条窄豁免——**否则守卫会因「豁免已过期」失败**（这正是 F3 的强制机制）。
  若 PR73 未合并，master 上 changxing 仍会命中豁免（预期）。
- **PR69**（通知合并表格，`31a7f24`，已合并）：`notice_detail_page.dart` 的表格逻辑本 PR 未触碰；
  仅动了独立的页头 / 正文 `Divider` hunk。**集成风险**：若 PR69 分支基于旧 master 且同时改了
  `notice_detail_page.dart`，合并时以「保留 `_TableView` 全部逻辑 + 去掉页头 Divider」为准。
- **PR76**（学业进度 Graph，`2788b33`）：`requirement_tree_canvas.dart` 的节点 / 连线为语义线，
  本 PR 未触碰。
- 其它未合并专项（PR72 体测 / PR71 首页资产 / PR74 主题）不在本审计范围，也不修改。

## 6. 未验证边界与观察到的非绿记录（如实）

- 仅离线 widget 测试 + 合成 fixture 预览渲染（本机 CJK 运行时字体，无打包字体 / 许可资源 / 真实身份数据）。
- **未做**真机 / 模拟器视觉验收，**未**在 120Hz / ARM 上测性能；预览 PNG 仅几何 / 程序化产物，
  人工视觉复核由维护者完成。
- 全量 `flutter test` **观察到非绿**：本 PR 首次全量运行报 `test/core/auth/auth_file_lock_test.dart`
  失败；独立复核（另一 worktree）全量运行报 `test/core/theme/...wallpaper_backdrop_test.dart` 的
  `setUpAll`/`tearDownAll` 未完成。两者**聚焦单独运行均通过**，计数与本次改动无关（同为 2344 pass /
  38 skip）。这属于**负载敏感 / 间歇性**失败，**根因未证实**；「与本次改动无关」不因失败测试名不含
  UI / 守卫而自动成立。未对测试 / 并发 / harness / 限流 / CI 做任何「强行转绿」的改动。

