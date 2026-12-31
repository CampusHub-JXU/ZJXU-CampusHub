# 嘉兴大学 App 设计规范 (Design Guidelines)

## 1. 核心定位与设计原则
本应用定位于**“校园服务与个人效率型工具”**。视觉语言一句话：**Apple 的外壳 + 瑞士式的内容；装饰只留在外壳和 Tab 页，不进入内容**——外壳像 iOS，内容像一张排好版的数据海报。三层各管各的：

*   **外壳层（导航、列表骨架、弹层）= Apple HIG**：贴底通栏液态玻璃底栏 / 磨砂顶栏 / 弹层、squircle 连续圆角、无分隔线的分组卡片列表、浅色模式零投影。
*   **内容层（数据怎么排）= 瑞士国际主义排版（Swiss / International Typographic Style）**：靠字号与字重建立层级，数字是主角，左对齐，少套卡，颜色只作功能性强调。具体规则见 1.1，所有数据页、列表页、详情页都按它排。
*   **氛围层（壁纸、shader、环境光晕）= 只在 A 型 Tab 页（首页、我的）**：不进入二级页与数据页的内容区；内容层**不使用循环装饰动效**（点阵、矩阵、流光、呼吸），只允许一次性入场 / 过渡与刷新中的小转圈，且全部尊重 `MediaQuery.disableAnimationsOf`。氛围层的流体 Shader（`lib/core/theme/widgets/home_fluid_background.dart`）是 Apple 动态壁纸式的低频液态渐变，默认开启、不依赖壁纸（未设壁纸按主题色配色）、帧率与速度可在个性化中调（耗电标注）；页面转场、后台、被遮挡与系统「移除动画」时让路，主页与「我的」共用同一份时钟，切 tab 不跳相位。
*   **MD3 是工程底座，不是视觉语言**：页面结构、导航逻辑、状态反馈、触达区域、控件与 ColorScheme 语义色角色沿用 MD3；观感按上面三层取舍，不追 MD3 默认样式（如彩色容器底、大面积 tonal 卡）。
*   **毛玻璃为分级材质体系**：通过 `GlassTier`（card / nav / overlay）与 `GlassStyleController`（参数单一来源）管理真实高斯模糊（`BackdropFilter + ImageFilter.blur`），亚克力始终开启（用户侧无开关），材质风格固定为亚克力（磨砂玻璃：真实背景模糊 + 乳白雾半透明填充 + 白色亮边 + 平铺细颗粒，磁贴上再叠 1.2 倍提饱和；颗粒是预生成的 256dp 周期稀疏闪点贴图，不逐帧生成）、模糊/透明度基准固定为默认值（不再提供风格切换与滑条）；普通卡片 / 磁贴仍**禁止**折射、镜面扭曲、形变等“液态玻璃”拟态算法，也**禁止**在卡面上叠加方向性受光高光/sheen 渐变（模糊提饱和除外）——唯一例外是浮动 Dock（`GlassTier.nav`）的液态玻璃，见 4.1。`AppTileSurface` 在亚克力下为真实 `BackdropFilter`（功能页瓦片、我的页、分组列表均用它；首页今日/资产/公告区保持无框、不套卡），`AppCard` 为不模糊的平色实底。磁贴模糊用 `BackdropFilter.grouped`，宿主页（首页、我的）用一个 `BackdropGroup` 包住，所有磁贴共用一次背景读取——不这样做时首页功能区十几块磁贴各自重采样壁纸，滚动掉到约 30fps。
*   **效率至上**：信息获取的效率和操作的确定性永远高于视觉装饰。
*   **微信链接兜底**：微信跳转提示始终提供「复制链接」；充值跳转失败自动复制，剪贴板失败明确反馈。仅启动微信首页不算网页打开成功，URL Intent 启动也不代表页面加载完成。
*   **弱网反馈**：统一认证验证码准备最多等待 20 秒，超时提供点击重试，加载期间禁止重复刷新，关闭页面取消在途请求。校园卡、电费等数据页刷新失败保留上次数据并提示失败，不以缓存值冒充本次刷新成功；网络未知显示可重试错误态，只有明确认证失效才引导登录（统一加载契约见 4.5）。
*   **校园卡访问一致性**：账单等交互页面走 `CampusCardService.prepareStatusPage`（先建立网关再校验目标 CAS，统一选择直连或 HTTPS WebVPN；受保护 WebView 在登录后和 CAS 回跳重试时也复用该准备流程）；余额改为经共享 `Epay100Gateway` 的 `app.yktservice.getBalance` RPC 获取，与交互页面不再共用同一准备流程。

### 1.1 内容层排版规则（瑞士式）
样板页：单值详情看寝室电费 / 校园卡（4.7），列表数据看成绩。推广计划与逐页清单见 `docs/ui-unification-plan.md`。

1.  **左对齐**：例外只有空状态、错误视图与付款码。
2.  **层级靠字号和字重**：不靠边框、色块、竖条或图标撑结构；卡片不嵌套卡片，能不套卡就不套（4.6「数字即主角，卡片少套」）。
3.  **数字三档**，同一页最多出现一个最大档，均用等宽数字（`FontFeature.tabularFigures()`）：

    | 档 | 规格 | 用于 | 现有实现 |
    |---|---|---|---|
    | 读数 | 76 w700，字距 -2.5 | 单值详情页主数值 | `DetailReadout` |
    | 概览 | 48 w600，字距 -1 | 多指标页的主指标 | 成绩 GPA |
    | 行值 | 24 w700 | 列表行右侧关键值 | 成绩行 |

    单位写在数字后、缩小变灰、基线对齐（「128.50 元」「46.8 度」，不用前置「¥」）；无数据写 `--`（`outlineVariant`）。
4.  **标签在数字上方**：13 w600 `onSurfaceVariant`（`DetailReadout` 标签行），说明「这是什么数」，不另加图标。
5.  **网格**：4pt 基准；页边距两档——A / B 型（Tab 页、分组列表页）24，数据页与表单页 16；并列动作或信息用等宽列（`DetailActionGrid` 三等分）。
6.  **颜色克制**：中性灰阶 + 主题 `primary`；状态只用 ColorScheme 角色（4.6），**不写死颜色值**。
7.  **文案客观**：值不写成句子，副标题写状态或去向，不写空话。

**字体**：全局 `fontFamily: 'Inter'`，以拉丁 + 数字子集随包分发（`assets/fonts/inter/`，Inter 4.1，SIL OFL 1.1，400 / 500 / 600 / 700 四档，约 336KB）；中文不在子集内，由系统字体回退。这样大号读数在不同品牌手机上观感一致。不要引入需要授权的系统字体（如 `DIN Alternate`），也不要打包中文字体。

**写法**：字号不要写 `TextStyle(fontSize: …)`，用 `context.appText` 的角色（`label` / `listTitle` / `rowTitle` / `secondary` / `meta` / `tag` / `readout` / `overview` / `rowValue` / `unit`，定义在 `lib/core/theme/app_typography.dart`）或主题 `textTheme`；轻提示、确认框、底部弹层走 `AppFeedback`（`lib/shared/widgets/app_feedback.dart`，底层是亚克力弹层）。列表数据页的条目用 `AppListTile`（平色底，不做背景模糊），状态标签用 `AppStatusTag`（只取 ColorScheme container 色调），分区标题用 `PlainSectionHeader`「标题 · 数量」，不画竖条。页内横幅用 `AppBanner`；单一维度的筛选用一行 `AppFilterChips`，其余维度收进「筛选」弹层。`test/structure/design_ratchet_test.dart` 按文件锁住写死字号 / 颜色值、直接 `showSnackBar` / `showDialog` / `showModalBottomSheet` 与裸 `Card` 的数量，只许减少。

### 1.2 禁止装饰性分割线
用户明确要求：**内容区域不再用一根横线 / 竖线机械分隔信息**。分组靠**留白、字号 / 字重层级、对齐关系、低对比背景分区**，不靠尺子画线（否则像旧式管理后台表格，与「Apple 外壳 + 瑞士式内容」不符）。

*   **反例（禁止）**：概览卡 / 个人信息网格里的横向 `Divider`；三列统计值之间的 1px 竖线（如 `_MetricDivider`）；普通列表行之间的发丝线；卡片内区块之间的分隔线；用 `Container(width:1)` / `Container(height:1)`、`BorderSide`、`BoxDecoration.border` 细条**伪装**的分割线；把 `DividerThemeData` 设成透明来「掩盖」已有布局缺陷。
*   **正例（推荐）**：用 `AppSpacing`（`xs` 4 / `sm` 8 / `md` 12 / `lg` 16）建立行 / 段节奏；用 `context.appText` 角色（`rowTitle` / `secondary` / `meta`）与字重区分主次；用列对齐（等宽数字、右对齐值）建立「行」的边界；需要更强分组时用低对比背景分区（`surfaceContainerHighest` 等 ColorScheme 角色）而不是画线；列表页优先复用 `PlainListGroup`（**行之间不画分隔线**，见 5.2）。
*   **例外（保留，各自独立语义，PR 需说明用途）**：交互焦点描边（`primary`，如搜索框 / 输入框聚焦）；输入框 / 表单边界；容器自身极弱轮廓（玻璃顶栏下边界、磁贴亮边、chip / 卡片圆角轮廓）；图表坐标 / 节点连线（学业进度 Graph）、课表时间轴网格；**真实数据表格的语义网格**（如通知原文合并表格 #45）；滑动指示；以及第三方网页原文（`<hr>` 等由来源页面控制，不承诺修改）。
*   **不得用边框 / 阴影偷偷替换旧分隔线**：删掉一条装饰线后，也不许换成 `BoxDecoration.border` 细线或阴影「补上」分隔感。
*   **静态守卫（有界自动兜底，≠ 规范范围）**：规范**禁止一切**装饰性分隔线（见上）；检测器只是有界的自动兜底，**不**声称能识别「任何一条线」。`tools/architecture/check_decorative_dividers.dart` + `test/structure/decorative_dividers_test.dart` 默认拦截：`Divider(` / `VerticalDivider(`，以及已证明的 API widget 细线形态——宿主 `Container` / `AnimatedContainer` / `ColoredBox` / `DecoratedBox` 的完整平衡实参区间内含细尺寸（`width` / `height` 取 `0.5|1|1.0`）+ 可见绘制（`color:` / `decoration:`），或其直接 `child:` 为细盒子（`Container` / `AnimatedContainer` / `ColoredBox` / `DecoratedBox` / `SizedBox`）。字面量与注释经词法遮蔽（保留偏移 / 换行），字符串插值内部代码整体遮蔽属已知盲区。`BorderSide` / `Border` / `TableBorder` / `CustomPainter.drawLine` 等**功能性线条**不在自动拦截范围，靠人工审计语义（图表连线、时间轴、表格网格、输入 / 焦点 / 轮廓）。豁免为窄范围：`decorativeDividerAllowlist` 每条带理由 + 数量上限，且**必须当前仍命中**（站点删除后因「豁免已过期」失败，强制随 PR73 移除畅行专项条目）。精确清单、分类与已知盲区见 `docs/decorative-divider-audit.md`。

### 1.3 页面外壳与顶栏一致性（硬约束）

*   **统一外壳**：所有可从功能区/路由进入的业务页面统一使用 `GlassTopBar`，或使用 `WebViewPage` / `UnifiedAuthProtectedWebViewPage` 的统一 WebView 外壳；禁止裸 `AppBar` 或自绘另一套顶部栏。仅 A 型 Tab 页（首页、我的）、启动/欢迎/强制更新/启动恢复等全屏流程允许不渲染标准顶栏，并且必须在结构测试中登记例外。
*   **统一顶栏操作**：返回、首页、更多操作统一使用 `CampusGlassIconButton` / `CampusGlassAction`，加载态、错误态、空态与正常内容态保持同一套顶栏结构和按钮位置；WebView 页不得只给内容态换一套按钮。
*   **统一视觉语言**：新模块只使用主题 `ColorScheme` 语义色、`context.appText`/主题字阶、`AppSpacing`/`AppRadius`、`CampusButton`、`AppCard`/`AppTileSurface`、`AppBanner` 等共享组件，不引入独立配色、字体或第三套按钮体系。
*   **外部 H5 外壳**：嵌入第三方/校内 H5 时保留官方业务内容，但原生顶栏、加载/错误态、页面提示条、返回行为必须使用 App 统一外壳；H5 自带重复头部应隐藏或适配，页面业务限制（如受理时段）用原生中性提示条说明，不改写官方业务规则。
*   **静态守卫**：`test/structure/ui_shell_consistency_test.dart` 拦截裸 `AppBar` 与未使用统一外壳且未登记例外的 `Scaffold` 页面，新增模块必须随 PR 通过该测试。

---

## 2. 材质与层级约束 (Material & Elevation)

为了防止过度设计导致审美崩塌和性能浪费，特制定以下材质使用约束：

### 玻璃材质三级体系 (GlassTier)
*   **`GlassTier.card`（内容卡）**：默认开启真实模糊，模糊强度 = 亚克力配方 `blurSigma`（×1.0）；密集列表/纯内容卡可显式 `blurred: false` 回到纯 tint。`AppCard` 不模糊（平色实底，内容面定位）。
*   **`GlassTier.nav`（导航/悬浮条）**：配方 `blurSigma` ×1.2、填充 +0.15，每屏至多一个（底部 `GlassNavBar`、顶栏 `GlassAppBarSpace` 即此档）。
*   **`GlassTier.overlay`（弹层）**：配方 `blurSigma` ×1.4、填充 +0.15，用于对话框/底部弹层，统一走 `showGlassDialog` / `showGlassModalBottomSheet`（`lib/shared/widgets/glass_dialog_route.dart`）。
*   **参数单一来源**：材质只有亚克力 / 实色两种（`SurfaceMaterialStyle`），模糊与 tint 强度是 `lib/core/theme/surface_material.dart` 里的常量（`kSurfaceBlurBase` / `kSurfaceTintOpacity`），亚克力始终开启，用户不可调；`GlassStyleController.enabled` 只留给测试切实色路径（实色时所有档位**完全不创建** `BackdropFilter`）。禁止自建开关或硬编码 sigma。亚克力配方当前值：`blurSigma = kSurfaceBlurBase × 1.2 + 2`、`surfaceOpacity = kSurfaceTintOpacity × 0.50`、`saturation = 1.2`；填充在底色上叠 18%（浅）/ 6%（深）白雾，浅色描边为 60% 白亮边、深色为淡白发丝线，细颗粒来自 `lib/shared/widgets/frost_grain.dart`：一张离线预生成的 **256 逻辑 dp** 周期白色细小闪点（约 1–3 dp）贴图（`assets/textures/frost_grain_peaks.png`，`DecorationImage` `scale` 2 + **显式 `fit: BoxFit.none`**（缺省 `scaleDown` 会让短边 < 256dp 的组件按短边 / 256 缩小闪点）、深色 opacity 0.55 / 浅色 0.90、**静态无动画**），铺在 `AppTileSurface` / `GlassTopBar` / `GlassContainer` 的装饰上；**闪粉用户开关已下线**，`GlassStyleController.frostGrainEnabled` 恒为 false（旧键 `frost_grain_enabled_v1` 随 `restore()` 清理；贴图资产与 `frostGrainImage` 调用点保留，只影响贴图层、模糊 / 雾 / 描边不变）；旧的 64×64 逐像素噪点（约 21dp 周期、像皮革 / 砂纸）已删除，参数与出处见 `docs/sparse-acrylic-grain.md`。滤镜统一经 `acrylicBackdropFilter`：提饱和只用于非 bounded 的 `AppTileSurface`，bounded 的顶栏 / `GlassContainer` 只做模糊（Impeller OpenGLES 下 bounded 模糊叠颜色矩阵会在底边画出紫 / 青横条）。弹层的拖拽把手画在玻璃表面内（`showGlassModalBottomSheet`），不悬在遮罩上。

### 🔴 仍然禁止的场景 (Don't)
*   **输入表单主区域**：登录、填写信息的输入框必须有明确的 MD3 轮廓与实色底。
*   **设置列表主承载层**：长列表区域必须保证滚动的性能与文字的绝对清晰。
*   **高频交互按钮**：主按钮必须具备明确的边界与对比度，使用页面语义明确的实色按钮；毛玻璃只归 dock/弹层等悬浮面，品牌按钮不占用背模糊预算。
*   **同屏模糊预算**：每屏 `BackdropFilter` 建议 ≤ 3（nav + appbar + 至多 1 个 overlay）；不要给成片内容卡叠模糊。
*   **裁剪铁律**：`ClipRRect`/`ClipRect` 必须位于 `BackdropFilter` 的**祖先**位置——它作用于整个父层 backdrop，不裁剪会把整屏内容糊掉。

### 层级策略
继续以 MD3 的 Surface / Elevation 体系为绝对基准。毛玻璃仅视作 `Surface` 上的一层“涂装”，**不替代**阴影和结构层级；玻璃面上方的文案必须满足 WCAG AA 对比度（tint alpha 与模糊强度共同保证）。

---

## 3. 色彩系统 (Color System)

*   **品牌基调**：以现有的**酒红主色**为品牌锚点。
*   **MD3 动态色 (Dynamic Color)**：以主色为种子，生成 Primary / Secondary / Tertiary 色阶。
*   **渐变约束**：允许在首页品牌背景中使用基于品牌色阶的弥散渐变，但前景可交互组件必须使用高可读性的纯色（Surface/Primary/Secondary 等）。
*   **语义色不另起色板**：成功/警示/待确认等状态一律映射到 ColorScheme 角色（secondary / tertiary / error 及其 container），不引入绿/橙等独立色值；详见 4.6。
*   **浅深色适配 (Dark Mode)**：
    *   浅色模式：以纯净、高亮为主，毛玻璃材质使用白色半透明遮罩。
    *   深色模式：必须收敛亮度，依靠 MD3 的偏色 Surface 区分层级，毛玻璃材质需转为暗色调透明，并严格控制发光边缘（Border highlight），防止刺眼。

---

## 4. 核心组件约束 (Components)

### 4.1 底部导航 (NavigationBar)
*   **结构**：贴底通栏液态玻璃底栏（`GlassNavBar`，`BorderRadius.zero`、主体高 58 + 底部安全区延伸），`extendBody: true` 让内容滚过底栏之下，借助磨砂材质保持层次；这是整屏唯一的玻璃表达。底栏不做悬浮岛、不做圆角药丸。
*   **液态玻璃（Dock 与「我的」入口卡）**：`GlassTier.nav` 与 `GlassContainer(liquid: true)` 在 Impeller 支持时叠加 `shaders/liquid_glass.frag` 折射（`lib/core/theme/glass_refraction.dart`，`ImageFilter.shader`）——经 `LiquidGlassBoundsTracker` 传入控件屏幕物理坐标 `u_bounds`，对非 bounded 模糊背景做 `refraction(blur(source))`，只在轮廓内侧 `16dp` 边带内弯折**已模糊**的背景（中心位移为 0、不掰弯 Dock 内容），最大位移 `8dp`、纵向镜面折叠 `5dp`、RGB 色散 `0.35dp`（参数已整体收敛，折射只做轻微真实感）；贴底通栏不绘四边高光框与外扩悬浮影，仅 `_NavTopDividerPainter` 画 `0.75dp` 顶缘细分割线。生效时模糊系数 `0.35`（σ≈6.58，滚过的列表文字保持可读）、填充浅色 `0.30–0.40` / 深色 `0.22–0.32`。无用户开关；shader 未就绪 / 后端不支持时自动静默退回纯磨砂（系数 `1.0` 即 σ≈18.8）。首页功能区密集磁贴仍用 `AppTileSurface` 纯亚克力，不做逐卡折射。
*   **交互**：选中态为顶部居中 `20×2dp` 品牌色短指示线 + 实体图标 + 字重提升（w600/w700），配合 `HitTestBehavior.opaque` 整格可点与轻按微缩反馈；顶栏（`GlassTopBar`）同步使用 nav 档磨砂，滚动内容在其下呈毛玻璃效果。

### 4.2 卡片与容器 (Cards)
*   **形态**：圆角已整体收敛为克制几何阶梯（`AppRadius`，见 `app_design_tokens.dart`）——tag=6、cell=6、control=8、segment=10、badge=10、card=12、sheet=20、dock=0；内容面（AppCard、品牌卡、功能区/服务瓦片、输入框、事件横幅）走 card=12 连续曲率 squircle，悬浮面仅 sheet/dialog=20。历史多档并存已收敛，**禁止回加大圆角或 stadium 胶囊**。
*   **卡面质感配方（Apple 平色系）**：标准卡面（`AppCard`、功能区 `AppTileSurface`）统一走 `lib/shared/widgets/app_surface_style.dart`，深度感只来自「平色 + 细线 + 柔影」三要素，**不做任何方向性受光渐变（受光环/sheen 已移除）**——①平色填充：深色 `surfaceContainerLow`、浅色 `surfaceContainerLowest`，`AppTileSurface` 在亚克力下替换为同色半透明磨砂 tint（`frostedFillColor`：叠乳白雾后半透明；`AppCard` 始终实底）；②均匀 hairline 描边：1px 统一细线，参数与 GlassContainer 边框同源（深色 white 0.10/玻璃 0.14，浅色 outlineVariant 0.55/玻璃 0.70）；③落底投影：**仅深色模式保留单层环境影，浅色模式零投影**——白卡与中性灰 scaffold 的色调对比 + hairline 描边完成分层，弱投影在浅底上只会糊成脏灰雾（#E1E2E4 观感），禁止回加。装饰单层直接作用于卡面（描边走 shape 的 side，无 ring/fill 双层内缩）；`AppCard` 与平色形态零 BackdropFilter，亚克力形态的 `AppTileSurface` 另有真实模糊 + 颗粒（见第 2 节，描边改为 `frostedBorderColor` 白亮边）；全局亚克力开关关闭走实色降级、投影保留。（`AppCard` 的玻璃 tint 分支与 `backgroundBuilder` 自定义背景已移除。）
*   **排版基准（Apple 字阶）**：全局 `textTheme` 见 `AppThemeBuilder._appleTextTheme`——展示档（headline/titleLarge）重字重 + 收紧字距（w600/w700，letterSpacing -0.2~-0.5），正文/标签档保持舒适行高；功能瓦片标题 small 15 / wide·large 16 w600（Apple semibold），统计副文案 13：实时数据（绩点/倒计时/余额/电费）用 `onSurface` w600 强调，无数据回退的描述保持常规 `onSurfaceVariant` 灰。
*   **表面阶梯中性化**：中性种子（品牌红/石墨）下深浅两模式的 surface 阶梯均取中性色（`AppThemeBuilder` 内写死）——浅色卡面纯白 + 中性灰描边、scaffold 中性冷灰，禁止种子色粉调（#FEF8F7 底、#E2DDDC 粉灰线）渗入背景/卡面/描边；品牌色只出现在 primary/强调场景。
*   **硬质磁贴描边（`AppHardTileShell` / `appHardTileDecoration`）**：首页「功能」磁贴网格与「今日」区卡片（含空态卡 `AppRadius.tile`）在浅色模式下采用柔和轮廓外框，增强与 `#F3F4F6` 浅灰底的区分度——浅色模式为实色 `surfaceContainerLowest` 衬底 + `0.8dp` 柔和中性细线（`appHardTileBorderColor`，取 `cs.onSurface.withValues(alpha: 0.11)`，与课表网格线 `matrixLine` 同色系）+ 极克制落底影（`blurRadius: 3, offset: (0, 1)`，alpha `0.04`）；深色模式直接透传子组件，维持现有平色/半透行为。helper 接受 `radius` 参数（默认 `AppRadius.control` 8dp），各调用方保留各自圆角档（如「今日」区卡片 `AppRadius.card` / `AppRadius.tile` 12dp，功能区磁贴 `AppRadius.control` 8dp）。
*   **磁贴与全局裸色图标（`AppIconBadge`）**：全局 `AppIconBadge` 不再绘制淡色圆角方块底座，仅作为统一取色（普通装饰图标走主题主色、状态语义色显式传 `semantic`、深色模式下向白提亮 15%）与三档尺寸对齐的裸图标容器（small：24dp 盒 / 22dp 图标；medium：28dp 盒 / 24dp 图标；large：32dp 盒 / 28dp 图标）；首页功能区磁贴亦直接使用主题主色裸图标，避免与外框形成「框套框」。
*   **内容**：卡片内部的排版需遵循网格对齐，留白充足。

### 4.3 图标与文案 (Iconography & Typography)
*   **语气**：客观、清晰、专业。如“当前未登录”，而不是“哎呀，你还没有登录哦”。
*   **Show, Don't Tell（文案克制原则）**：界面以自身排版和交互传达状态，不做多余的说明文字。禁止在设置项、导航卡片、空态或欢迎语中添加：
    *   **开发者视角/机制说明**（如“已内置在包内，不依赖系统字体”“读取桌面壁纸或配色方案”）；
    *   **营销自夸/情绪煽动**（如“OLED 省电推荐”“周末啦，去湖边吹吹风吧”）；
    *   **动作复述副标题**（标题已写明“检查更新”，副标题不再重复“检查新版本和下载最新安装包”）；
    *   **目录型/冗余提示**（如单条日程不再额外画孤立的时间轴圆点，也不额外贴“进行中”标签）。
*   **图标**：使用统一字重的无衬线图标（如 Material Symbols），禁止使用花哨的多色 3D 图标。

### 4.4 认证流程 (Authentication Flow)
*   **两阶段可见性**：校外登录教务系统时，界面必须明确区分“第 1 步：一卡通认证”和“第 2 步：教务系统登录”，不得将 CAS/WebVPN 网关认证成功展示为教务登录完成。
*   **凭据语义**：一卡通密码与教务系统密码使用独立字段、提示文案和安全存储槽位，禁止默认假设两套密码相同。
*   **会话一致性**：登录后的课表、成绩、考试等教务请求必须沿用当前直连/WebVPN 模式对应的会话客户端，避免界面显示已登录但业务接口使用另一套 Cookie。
*   **过期恢复与私有课表**：前台静默恢复只在真实 typed receipt 可验证后重试；OCR/网络瞬时失败不等于密码错误，三次明确身份错误才提示手动登录。课表与首页课程预览只能显示当前已验证教务账号的缓存，登出/换号/同账号重登后丢弃旧请求的可见结果；学期回退不再次触发 OCR。
*   **校园卡余额**：余额刷新经共享 `Epay100Gateway` 在 epay100 页面上下文发 `app.yktservice.getBalance` RPC（与电费、付款码同一会话）；账单 WebView 仅用于查看，不承担余额提取。
*   **完成条件**：只有正方教务登录成功并建立教务 Session 后，登录弹窗才能关闭并进入课表、成绩或考试页面。
*   **统一认证身份完整性**：一卡通登录成功必须以非空账号为准；仅有会话标记或残留 CAS Cookie、没有可信账号时不得关闭登录页，也不得把输入框里的学号无密码验证地绑到旧 session。
*   **CAS 登录页不进入 WebView**：受保护业务 WebView 命中统一认证登录页（`newca.zjxu.edu.cn/cas/login` 及 WebVPN 代理形态）时必须取消导航并切原生 `AuthRequiredView`/登录弹窗，不得把学校 CAS H5 交给用户；资源型页面连续 bounce 停在原生引导，不得成环或清全局会话。
*   **教务处公告原生阅读**：jwc 站点无移动版，详情页一律原生重排（标题 titleLarge → 发表时间次级灰 → 分隔线 → 正文 bodyLarge 行高 1.75、首行缩进、加粗/红字强调保留、可选中复制 → 附件列表），不在 WebView 里缩放桌面页；表格按 `rowspan`/`colspan` 真实重排（单元格内换行保留、`th` 表头语义保留、窄屏局部横向滚动、CJK 换行、暗色与字体缩放可用），仅嵌套 / 畸形跨度 / 超限等明确不支持的表格才诚实地给「查看原网页」，不硬画错位内容。表格网格线承载合并单元格边界这一内容语义，不是装饰性分隔线，不适用 Issue #59 的装饰性分隔线清理。
*   **快速填充仅限教务**：WebView 快速填充只服务教务（正方）登录表单，禁止识别/加载/注入统一认证（一卡通）凭据，禁止出现「一卡通快速填充」UI。

### 4.5 加载与状态反馈 (Loading & Refresh)
全部数据页（校园卡、电费、成绩、考试、课表等）统一遵循「缓存优先、后台补齐」，逐页落地见 `docs/page-redesign-async-plan.md`。
*   **首帧出内容**：进页同步读 service 已恢复的缓存（bootstrap 负责 `restoreCache` / `restoreBalance`），有缓存直接渲染真实值；**有缓存时禁止整页 spinner**，网络请求一律非阻塞在后台跑。阻塞式加载只允许用于「切换了数据主体」（如刚换寝室）且旧数据不应再显示的场景。
*   **无缓存首次加载**：主数值位显示 `--`（`outlineVariant` 色）+ 骨架条（`SkeletonBox`，`surfaceContainerHighest` 脉冲，减弱动效时静止）；与数据无关的区块（设置行、充值/主动作、导航）立即可用，不被加载挡住。
*   **刷新状态行**：刷新中与上次更新时间统一用主数值卡底部一行 12sp `onSurfaceVariant` 小字表达——纯文本「更新于 HH:mm」（非当天「更新于 M月d日 HH:mm」，正常态不挂打勾图标）；刷新中前缀 12px 小 spinner 并以空格追加「正在刷新」，失败空格追加失败原因。共享组件 `RefreshStatusLine`（UI 库 `CampusRefreshStatus`），行尾紧凑 44×44 刷新小图标，位置统一放在主读数卡下方，不要每页自写。
*   **刷新入口**：AppBar 图标（带 tooltip）、`RefreshIndicator` 下拉、或状态行尾部 44×44 小图标三选一/组合；**禁止通栏 `FilledButton`「刷新xx / 正在刷新」**——页面底部的主按钮位留给真正的业务主动作（付款码、去充值）。
*   **失败不清数据**：网络/服务失败保留缓存值，用状态行 + SnackBar（或卡内细横幅带重试）提示；只有明确认证失效才清缓存并给登录引导。不以缓存值冒充本次刷新成功（状态行时间即上次成功时间）。
*   **迟到结果守卫不可省**：UI 改为非阻塞后，各页既有的 ticket / generation / owner / epoch 守卫必须原样保留，换号、登出、重复刷新的迟到结果一律丢弃。

### 4.6 页面内控件选型 (In-page Controls)
*   **次要动作收进 ⋮**：AppBar 右侧至多一个直达图标 + 一个 `PopupMenuButton`（tooltip「更多操作」）；低频动作（添加到桌面、导出、手动刷新的备份入口）进 ⋮，不在页面主体放按钮。
*   **短选项集用分段 / 筛选栏，不用下拉**：2–3 个互斥选项用 `SegmentedButton`；数量不定的可横滑筛选（学期、活动状态）用 `AppFilterChips`；`AppDropdown` 只留给长列表或表单。`AppFilterChips` 两种形态：横向模式为**极简文字下划线栏**（选中 `onSurface` w600 + 底部居中 `20×2dp` `primary` 短线，未选中 `onSurfaceVariant` w500，无灰底块），`wrap` 弹层模式为 **8dp 圆角轻描边小块**（未选中透明底 + `outlineVariant` 描边，选中 `secondaryContainer`）；`Semantics(selected: …)` 保留可断言选中态。`SegmentedButton` 的**外观已由主题统一**（`ThemeData.segmentedButtonTheme`，见 `docs/segmented-control-style.md`）：`AppRadius.segment`=10、无显眼外框与段间分隔线、轨道 + 亮滑块（浅色轨道 `surfaceContainerHighest`、滑块 `surfaceContainerLowest`；深色轨道 `surfaceContainerHigh`、滑块为最高面阶叠 16% `onSurface`）、字色 `onSurfaceVariant` → `onSurface`、视觉高度 40 且命中区 ≥48——**新页面不要再逐处写 `ButtonStyle` 或退回 MD3 默认 stadium 胶囊**，也不要改回 `secondaryContainer` 大色块与描边分隔线。
*   **下拉选择只有一种实现**：全 App 的下拉选择一律用 `AppDropdown`（筛选条直接用；表单里传 `label`，得到「标题在上、撑满宽度」的字段；`onChanged: null` 或无选项即禁用态）。禁止 `DropdownButton` / `DropdownButtonFormField` / `DropdownMenu` 与 `CupertinoPicker` 底部滚轮（`test/structure/dropdown_unification_test.dart` 守卫）。AppBar 里的 `PopupMenuButton` 是动作菜单，材质由主题 `popupMenuTheme` 与 `AppDropdown` 弹层统一（surfaceContainerHigh + 输入框圆角 + 0.3 描边），不要逐处覆盖。
*   **列表用单列行**：成绩、提醒等条目用单列行（左标题+元信息、右关键值右对齐 tabular），不用 2 列小卡网格——窄屏与大字号下网格最先溢出。
*   **数字即主角，卡片少套**：概览类统计（GPA、余额、电量）用大号 tabular 数字 + 次级标签直接放在页面上，不再为每组统计单独套卡（单值详情页的完整骨架见 4.7）；分布用一条堆叠条 + 图例，不用可折叠统计卡。
*   **原文/细节默认折叠**：通知原文、解析明细等长文本默认「查看原文」折叠，列表层只放结构化结论（原 → 改 两行对照、删除线表示作废值）。
*   **状态色只取主题**：已完成/正常用 `secondaryContainer`，待确认/提醒用 `tertiaryContainer`，异常用 `error` / `errorContainer`；**禁止 `Color(0x…)` 硬编码绿/橙等语义色**（深色模式与动态色下会失配）。
*   **模式条与状态提示条（克制秩序感）**：页面顶部、表头下方或列表上方的编辑模式条、选择条与常规提示条，不套外层留白 + 圆角盒 + 主色半透明底 + 主色边框的彩色提示盒，也**不使用 `FilledButton.tonal` 药丸胶囊**抢主体视觉；统一采用**全宽中性底面**（如 `surfaces.card` / `surfaceContainerLowest`）配 `0.7dp` 细底边线（`surfaces.matrixLine` / `outlineVariant` 浅色细线）自然衔接邻接区域。品牌色只克制落点在极小状态指示符（如 `6dp` 圆点）与右侧紧凑 `TextButton`（主色、`w600`、最小热区 `48×36`）上，提示说明文案保持高可读的次要墨色（`surfaces.ink2` / `onSurfaceVariant`），确保浅色、深色、纯黑与任意自定义主题色下均不突兀（参考实现：`lib/features/schedule/schedule_page.dart` 的 `_buildEditModeBar`）。高危/异常告警横幅（如低电量、认证失效、网络阻断）可保留 `error` 语义强调，但仍避免浮夸重框。

### 4.7 单值详情页 (Single-value Detail Pages)
校园卡、寝室电费这类「一个主数值 + 少量动作」的详情页共用同一骨架，由 `lib/shared/widgets/detail_readout.dart` 提供（`DetailReadout` + `DetailLevelBar` + `DetailActionGrid`），不要每页自写一套卡片。逐页落地见 `docs/page-redesign-async-plan.md` §9。
*   **无框读数**：主数值直接落在页面底色上，不套 `AppCard`、不铺 `primaryContainer` 底。顶行 13sp w600 `onSurfaceVariant` 标签（「剩余电量」「校园卡余额」）+ 行尾一个元素（状态文字或 44×44 图标按钮）；下方大号数字（76sp w700、tabular、收紧字距，超宽时整体等比缩小）+ 22sp w600 单位。
*   **单位写在数字后**：金额写「128.50 元」、电量写「46.8 度」，不用前置「¥」；无数据写 `--`（`outlineVariant`），隐藏写 `****`。
*   **电平条只给有上限的量**：有明确满值的量（电量）才配一条 6dp 细实心条（圆角 3，轨道 `surfaceContainerHighest`，填充 `primary`，异常 `error`）；余额这类无上限的量不配条。**不使用点阵 / 矩阵 / 流光动效**表达电平——条**首帧直接呈现目标长度**（缓存读数一次到位，进页 / 重挂载 / 旋转 / 主题切换 / 同值刷新都不重播 `0→目标`），只有挂载后数值真实变化时才从**当前长度**做一次 600ms ease-out 过渡，减弱动效时任何变化都直接到位。
*   **状态行**：读数下方一行 `RefreshStatusLine`，可带前缀（「47% · 满电 100 度」）；刷新入口为行尾 44×44 小图标 + 下拉刷新。
*   **三格动作**：读数下方三等分瓦片（最小高 104，间距 10，圆角 `AppRadius.tile`）。第一格为页面主动作（`primary` 底 / `onPrimary` 字），其余两格 `AppTileSurface` + 主色图标；每格「图标在上、15sp w600 标题、12sp 副标题」左对齐。副标题写当前状态或去向（「微信」「低于 20 度」「消费明细」），不写空话。页面不再另放通栏 `FilledButton` 或单行设置列表。
*   **AppBar 只留 ⋮**：设置类入口进三格瓦片，AppBar 右侧只保留 `PopupMenuButton`（tooltip「更多操作」），放刷新的备份入口与低频动作。
*   **页脚说明**：三格下方一行 12sp 说明缓存有效期（「下拉可立即刷新；电量 30 分钟内有效…」）。

---

## 5. 核心页面布局原则 (Page Layout)

### 5.1 首页 (Home) - "校园状态页 + 功能区" 单滚动页
*   **定位**：天气 App 式信息架构——"3 秒看懂今天，继续下滑看完整校园"。首页与功能区合并在**单一 `SingleChildScrollView`**（内容有界，全量构建，便于锚点定位），底部浮动 dock 通过 `HomeZoneController` 做 ScrollSpy：功能区锚点顶部越过视口 45% 线且已发生滚动时高亮「功能」，否则高亮「首页」；「我的」仍是独立 branch。
*   **第一屏只回答**：日期/学校状态、下一节课、今日剩余安排、校园卡余额、宿舍电费、重要异常。信息顺序：环境行 → 无框 Hero →（可选）事件横幅 → 紧凑「今天」列表（含次日预览形态）→ 资产行 →（可选）校园公告区块。展示层由 `resolveHomePresentation`（纯函数，`lib/features/home/home_presentation_resolver.dart`）从 `HomeSnapshot` 派生。
*   **无框 Hero**：课程名（30sp w700）是全屏唯一最强视觉；层级 kicker（13sp 主色）→ 课程名 → 时间（17sp）→ 地点/节次（14sp 次级）→「查看课表 ›」（唯一课表入口，仅课程类 kind 显示）。课程类 kind 含「今天没课但近期有课」态（`nextCourseUpcoming`）：下一节课仍以课程大字呈现，kicker「今天没课 · 下一节」、日期标签（如「明天 08:00」）并入时间行——「下一节课是什么」在任何状态下都是第一屏最强视觉。**假期态**（`HomeHeroKind.holiday`，今天是法定节假日 / 整天停课且明天不上课）：Hero 只有 kicker（「国庆节 · 放假中」）+ 轻松大字（`headlineLarge` 32，与课程 Hero 同档，第一个「，」后换行），**不写复课日期、不显示下一节课**——放假就只放假；明天有课时才回到「今天没课 · 下一节」。法定假期表 `lib/core/semester/china_public_holidays.dart` 每年 11 月国务院公布次年安排后需手动追加。禁止给 Hero 套卡片容器或 BackdropFilter；顶部环境行「周次 · 日期」（如「第 5 周 · 10月2日 周五」）为 15sp 次级灰，通知铃/更新入口靠右。未开学态文案去重：环境行省略状态段、不出 kicker，Hero 只保留「距离开学还有 N 天」+ 开学日期（整块可点进课表），全屏「开学」字样不超过两处（倒计时 + 「开学首日」标题）。
*   **资产行（校园卡+电费）**：无框两区**按内容宽度左对齐并排（不画中间发丝线）**，label 13sp + 数值 18sp w600——刻意压低为「顺手扫一眼」的次级权重，禁止放大到与 Hero 争焦点；不放按钮、不放卡片底。正常状态不说话，异常（低电量/低余额）时数值转 error 色并加小圆点，严重异常升级为事件横幅。付款码/充值动作入口在功能区瓦片与对应页面，不在第一屏。**每项状态显式化**（不再用 `--` 反推）：校园卡与电费各自持有 `HomeAssetState`（`recovering`/`waiting`/`preparing`/`loading`/`refreshing`/`ready`/`error`/`notConfigured`），有值优先；**小转圈只看 `isBusy`（`loading`/`refreshing`，即真实在途请求）**，`preparing`（已登录但还没发起请求）/待登录/恢复中是静态文案不假装加载（`preparing` 与 `loading` 分开，避免身份复位后假永久转圈）；失败（无值）整行点击为受控重试、配置缺失显「未设置」，系统「移除动画」时转圈降级静态点。完整契约见 `docs/home-asset-state.md`。
*   **校园公告区块（`HomeCampusNoticeSection`）**：资产行之后、功能区之前的**常驻内容块**，紧随资产行（仅隔一个段落间距，不压首屏底部；数据源为磁盘收件箱前 3 条，首页零触网；收件箱为空——如首装未同步——整块消失，仍受「无内容模块直接消失」原则约束）。降噪简化形态、无卡片底：13sp 次级标题行「校园公告」+ 右侧「N 条未读」主色文字（0 未读省略）→ 3 行公告（14sp 标题单行省略，未读行 w500 微调字重，不画圆点与逐行日期）→「查看全部 ›」主色尾行。未读信号并入块内（不再有独立的未读横幅组件——常驻内容块与未读横幅语义重叠，二者取一）；公告行点击开详情（含标已读；教务处公告进原生阅读页，其余走 warmUpAsResource 预热的受保护 WebView），标题/尾行进通知中心，与 Hero 通知铃角标同源同一份 `inboxHead` ValueListenable，分工为「入口信号（角标）/ 内容预览（本块）」。不用 Toast：瞬时控件与「可回看、可清零」的持久通知语义相反。
*   **动态优先级**：无内容的模块直接消失（无考试不出横幅），禁止"暂无信息"类常驻占位大卡；Hero 优先级 正在上课 > 下一节课 > 24h 内考试 > 未开学倒计时 > 学期已结束 > 假期（明天不上课）> 今天没课/近期无课 > 未登录。
*   **「今天」列表与次日预览**：已结束课程不显示（两种模式一致）；「今日全部课程」只决定行数上限：开启合计最多 6 条（默认），关闭最多 3 条。考试行在前，超出截断为「查看全部 ›」尾行。今天没有课程且课表缓存能扫到之后某天的课时，整段降级为**次日预览**：开学前标题「开学首日」列开学第一天前 3 节课，学期中标题「明天」/日期列下一个有课日——两者都不触网、只读本地缓存，专门解决晚间上半屏空置导致功能区过早入镜的问题。**假期态不做预览**（Today 段落为空、整段不渲染，Hero 与资产行之间只留一段段间距）。预览与 Hero 的分工：Hero 已用课程大字承接命中日首课（今天没课态）时，预览**折叠**为单行摘要「之后还有 N 门课 · 下一门 … ›」（不渲染标题、剔除首课、总数不截断；命中日仅此一门时整段消失），次日列表不得与 Hero 抢视觉权重；开学前 Hero 是倒计时，预览保持完整前 3 条。预览是未来安排的轻量提示：整段可点进课表，字号比「今天」低一档（14/12、行距更紧）。
*   **校徽水印**：Hero 右下可显示低透明度校徽水印，默认开启且可在个性化设置关闭；水印必须忽略指针与无障碍语义，不得遮挡课程主信息或成为独立交互入口。
*   **默认背景**：用户未设背景图时使用 `HomeAmbientBackground`（暖灰底 + 极淡酒红径向光晕，深色模式同构）；自定义背景图功能保留，状态栏 scrim 仅在背景图模式下叠加。
*   **内容层去玻璃**：第一屏（Hero / 今天 / 资产行 / 校园公告，横幅除外）全部纯 tint/无框表面，零 `BackdropFilter`；功能区磁贴是例外，走亚克力 `AppTileSurface`（真实模糊，由首页一个 `BackdropGroup` 共用背景读取）；强玻璃另保留给底部浮动 dock（GlassTier.nav）与弹层。含文本容器不写固定高度，大字号下自然增高。
*   **功能区磁贴（`lib/features/home/function_zone/`）**：段落头「功能」+「长按置顶」→ 搜索框 →「常用」分组 → 固定分类（学习教务 / 校园生活 / 办事与通知，`FeatureEntryCategory`，每个目录入口必带 `category`、可带搜索别名 `keywords`）。全部入口平铺为 `AppTileSurface` 亚克力磁贴（徽标 + 标题，间距 10；窄屏 2 列、宽 ≥600 3 列、≥840 4 列），每个功能只出现一次（含课表；原快捷入口行已并入）。「常用」= 置顶全部 + 访问过的按频次补到至少 5 个，仍不足时用课表 / 成绩 / 考试 / 一卡通 / 宿舍电费兜底，首位渲染为唯一的宽磁贴（可带余额 / 电费实时副文案，其余为小磁贴）；「常用」只是快捷方式，入口本体仍完整留在各自分类里。搜索框嵌在与磁贴同款的 `AppTileSurface` 卡面内（`AppSearchField` borderless 形态，聚焦时卡面描边换 primary，固定 36dp 高），按空白拆词、每个词都要命中标题 / 短标签 / 副标题 / `keywords` 之一，输入时分组收起只显示「搜索结果 · N」，无结果显示「没有找到相关功能」。整格可点（命中区 ≥44 高）；口语化短标签（课表/成绩/考试/刷题/付款码）维护在 section 内的 `_shortLabelById`，其余入口直接用目录全称。排序与置顶复用 `ServiceHubUsageStore`：置顶标签后 12sp 主色图钉，其余按访问次数降序、同频按目录 sortOrder。dock「功能」滚动锚点用 `ensureVisible(alignment: 0)` 把功能区顶对齐视口顶。功能名为中文，不做 A–Z 侧边索引。视觉权重低于 Hero 与资产行：磁贴不放统计行，活数据由资产行承担。
*   **入口配置与统计**：首页与功能区共用的入口元数据统一维护在 `lib/core/config/feature_entry_catalog.dart` 的 Dart 常量层；访问统计与置顶复用 `ServiceHubUsageStore`（只记录入口 id、次数、最近访问），点击瓦片必须 `recordVisit`。依赖微信用户态的纯 H5 入口（如图书馆）配置 `wechatH5Url`，点击直接拉起微信打开，不再进 App 内 WebView；第二课堂等自带原生订阅能力的入口仍进原生页，页内再提供「在微信中打开」；其余外部 SSO 入口由独立页面承接认证。
*   **无障碍基线**：顶层文字缩放为"系统 textScaler × 用户倍率"（`AppTextScaleScope`，默认 0.9 = 跟随系统），禁止整体覆盖系统缩放；点击目标 ≥ 44×44；资产行/瓦片提供 Semantics label。

### 5.2 我的 / 设置 / 关于 - 分组卡片列表页
*   **定位**：首页保持无框；列表类页面统一用分组卡片（`lib/shared/widgets/plain_list.dart`：`PlainSectionHeader` 13 号灰字标题 + `PlainListGroup` 卡片 + `PlainListRow` 行（左右内边距 16，标题 16 / 值 14 灰色靠右，可选 `leading` 图标、`titleBadge` 小标签），开关行 `PlainSwitchRow`，滑条行 `PlainSliderRow`（标题左、数值右、滑条下挂，不画刻度点）），页面左右留白 `kPlainListGutter`=24（与首页功能区一致），分组间距 `kPlainListGroupGap`=20。
*   **与功能页同材质**：`PlainListGroup` 不另立面色，直接复用 `AppTileSurface` 的卡面配方（`appSurfaceColor`，跟随亚克力开关，tint 为常量 `kSurfaceTintOpacity`，squircle 圆角 `AppRadius.tile`），列表看起来就是几块磁贴拼在一起；但列表卡**不做**背景模糊（仅填充色），真实模糊只用于 `AppTileSurface` 磁贴。
*   **按层级区分**：tab 页「我的」与功能区同语言——同一层 `AppWallpaperBackdrop`（壁纸 + Shader 渐隐遮罩，无壁纸时为环境光晕）+ 大标题（headlineMedium，0.8.2 行式）+ 与功能页同排版的「账号 · 点按进入对应服务」分组标题 + 功能页同配方磁贴（`AppTileSurface`、中号 `AppIconBadge`，磁贴间距 10）；点进去的二级页（设置 / 关于 / 通知）保持纯文字分组，不加图标。
*   **我的**：顶部大标题「我的」，有登录时标题行尾放低调的登出图标（确认框）；已验证身份时标题下展示一行只读「身份摘要」（`学号 2023xxxx · 2023 级`，meta 灰字，来源仅 `verifiedAccount` / `verifiedStudentId` 与身份派生年级；姓名 / 学院无可靠来源，一律不展示、不猜测）→「账号与子系统」分组标题 → **主副层级账号卡**（一卡通 / 统一身份认证为**主卡**：全宽横向磁贴，徽标 + 标题 + 「统一身份认证 · 主账号」副标题 + 本地会话状态；教务系统由一卡通 CAS 派生，为**次级紧凑行**紧随其下，小徽标 + 标题/状态一行 + 派生来源说明。两者仍可点：已登录带主色圆点，未登录「去登录」染主色；只显示「已登录 / 去登录」的**本地会话**状态——页面进入与子页面返回都**不做**网络测活，测活降级为弹层内的手动「检测会话状态」）→「学习概览」区块（已登录时；先瞬时读磁盘缓存，缓存缺失或超过 15 分钟 TTL 时按已登录域静默自动刷新一次，标题行尾提供手动刷新按钮，刷新中显示小转圈，失败不补零、如实保留 `--` / 空态）→「通用」分组标题 → 设置 / 意见反馈宽磁贴 → 底部锚定「嘉兴大学 v版本」签名（贴近悬浮导航条上缘，点按进关于）。点按已登录磁贴打开该域的亚克力底部弹层：证据分行（会话 / 账号或学号 / 已保存凭据存在性——凭据只证存在、永不展示内容）+ 主操作（打开一卡通 / 教务系统）+ 次级操作（重新登录、从一卡通同步教务会话、手动诊断）；诊断结果只如实表达「会话有效 / 已失效 / 网络异常无法确认」三种结局。不放缓存时间等细节。
*   **行文案**：标题 + 右侧灰色值（「开学日  9月1日」），不写成句子；副标题只留给确实需要解释的例外态（如「按日期推算」「已暂停」），常态不加说明文字。强调值（新版本）用主题色，不用红绿。行确实需要背景说明时，说明收进行尾 ⓘ（`InfoPopoverButton`，点按弹出），不常驻成副标题；「桌面与后台」页是范例：每行只有标题 + 真实状态值，未满足项用主题色强调。「上次后台刷新」只在有持久记录时出现，展示真实尝试时间与结果（成功 / 部分成功 / 登录失效 / 无网络 / 失败 / 前台已在刷新），不能把组件收到缓存快照的时间当作联网刷新成功；细节见 `docs/desktop-widget-v2.md` §5。
*   **信息密集型通知列表（例外，勿套分组卡片）**：通知中心（校园公告 / 站内搜索 / 实践通知）这类「条目多、标题长」的列表**不**套 `PlainListGroup` 圆角卡片，直接落在页面底色上：只保留**一层**页边距——通知页用 `AppSpacing.pageMargin`（约 16）而非 `kPlainListGutter`=24；分组语义与右侧计数保留（`NoticeGroupHeader` 与行标题首字对齐），未读圆点占固定窄列、读 / 未读标题首字对齐，行标题最多 3 行后省略（有界，不撑成巨型单项），日期次级且一直可见，整行最小高度 ≥ 48dp 且整行可点 / 可长按；信息层次靠间距 + 字重 + 次要日期，不画装饰分隔线（见 #56）、不加彩色背景 / M3 胶囊 / 毛玻璃。实践通知沿用 #64 / PR #66 的 **1518 条惰性 sliver 列表**（批 20 窗口 + 全量过滤），本例外不改其惰性行为。**不改** `PlainListGroup` 本身：设置 / 关于 / 我的 / 体测等页仍按本节其余规则用分组卡片。本例外**只针对信息密集型通知列表**——「不画分隔线」是列表规则，不是对表格 / 网格 / 图表 / 表单控件的全局禁用。度量与几何回归见 `docs/notice-wide-list-layout.md`。

### 5.3 功能区 (Function Zone) - "服务空间地图"
*   **定位**：原独立「功能」Tab 已并入首页单滚动页底部锚点段落；dock「功能」点击滚动到该锚点（`HomeZoneController.requestFunction`，`Scrollable.ensureVisible` 实现，禁止硬编码 offset）。
*   **布局**：搜索框 →「常用」（首位宽磁贴 + 小磁贴）→ 三个固定分类（见 5.1 功能区磁贴条）；窄屏 2 列、宽 ≥600 3 列、≥840 4 列；禁止退化为按点击量连续缩放面积，也不再有 large / 整行 wide 的 Bento 混排（只有「常用」首位一块宽磁贴）。
*   **入口行为**：功能入口元数据统一维护在 `lib/core/config/feature_entry_catalog.dart`；访问统计和置顶复用 `ServiceHubUsageStore`（`lib/core/config/service_hub_usage_store.dart`，键 `service_hub_usage_v1` / `service_hub_pinned_ids_v1`），只记录入口 id、访问次数与最近访问时间，不记录业务内容。长按瓦片置顶。
*   **刷题助手**：仅以功能区瓦片为入口，通过 `lib/features/shuati/` 的专用 WebView 页面加载随 App 打包的 PWA。内置资源必须使用稳定虚拟 HTTPS origin，外部浏览器打开内置 URL 时给出不可打开提示。
*   **PWA 更新**：刷题 PWA 的内置资源由 `tools/sync_shuati_pwa.ps1` 从源码构建同步；本地 release 联调用 `tools/flutter_with_shuati_pwa.ps1`，发布 workflow 在 APK 构建前从 `FHfanshu/shuatipwa` 源码构建同步。PWA 源码变更后需要重新通过 wrapper 构建/安装，运行中的 App 不直接读取本地 PWA 源码目录。

---

## 6. 动效与无障碍 (Motion & Accessibility)

*   **动效边界**：核心交互（点击、页面切换）以 MD3 的标准缓动曲线和涟漪反馈（Ripple）为主。**禁止引入大幅度的粘滞（Gooey）形变或夸张的弹簧效果**。色彩流动仅限 tab 页背景的流体 Shader：它铺在整屏底层，但经渐隐遮罩只在**上半部分**可见、向下过渡到纯主题底色，正文区不出现流动；不得改成全屏可见的流动背景。
*   **页面转场统一走主题**：`AppThemeBuilder` 的 `pageTransitionsTheme` 定义了全局页面转场（Android：对齐 Android 14+ 系统 Activity 转场 / Material「共享轴 X」——`AppMotion.page` 450ms，上层页横移 10% ↔ 0、下层页反向视差 0 ↔ -10%，位移曲线 `AppMotion.emphasized`（`fast_out_extra_slow_in`）；只有上层页在开头约 83ms 内快速交叉淡化，下层页不淡出、始终垫底，不透出窗口底色；无缩放；iOS/macOS 保留 Cupertino 侧滑）。**返回（pop）方向必须显式指定 `reverseCurve`**（位移用 `AppMotion.emphasizedReverse`，淡出用 AOSP close 时序的区间）：`CurvedAnimation` 默认反向沿用正向曲线，倒放后返回会变成「起步几乎不动、末尾突然冲刺」的先慢后快。转场进行中页面内容经 `SnapshotWidget` 栅格化快照后再变换，避免玻璃背景层逐帧重模糊导致掉帧（含平台视图的页面自动跳过快照）；返回后要 setState 的页面先 `await PageTransitionActivity.instance.whenIdle()`，别在快照期间让整页重绘。**禁止在单条 GoRoute 上加 `pageBuilder`/`transitionsBuilder` 自定义转场**，避免与全局节奏分裂。**被 push 的顶层路由必须在 `lib/app/routes.dart` 用 `_appRoute`（显式 `MaterialPage`）声明**：go_router 18 在 `MaterialApp.router` 下会把普通 `builder:` 路由包成 `NoTransitionPage`（零时长硬切），主题转场根本不会被读取。
*   **动效节奏统一取 `AppMotion`**（`app_design_tokens.dart`：`quick` 150 / `switchFade` 180 / `page` 220 / `scroll` 360，`standard` / `standardReverse` 曲线，`reduced(context)`），不写字面量时长。**高频、可来回切换的同级交互（底部分支、dock 指示器）只做短促淡入，不加位移**：位移在反复切换时叠成左右晃动，看久了累；过渡中再次切换直接落位、不重播。方向性位移只留给层级跳转（push / pop）。
*   **状态视图自带入场**：`AppEmptyView` / `AppErrorView` / `AuthRequiredView` 内部已通过 `AppStateViewTransition`（`lib/shared/widgets/app_state_view_transition.dart`，240ms 淡入 + 4% 上浮，尊重系统"减弱动效"）播放入场动画。业务页面直接裸用这三个组件即可，**不要再在调用点外面包 AnimatedSwitcher/FadeTransition**。
*   **可读性优先**：任何时候，文字内容的色彩对比度必须满足 WCAG AA 标准。如果在毛玻璃或渐变材质上方放置文案，必须使用局部 Scrim（柔光/暗化遮罩）来保护文案的可读性。

---

## 7. 发布协作约束 (Release Collaboration)

*   **权威构建来源**：APK 仅由 dev 仓库 GitHub Actions 构建，避免 public 仓库独立构建导致运行时差异。
*   **统一分发产物**：GitHub public Release 必须复用同一份由 dev 仓库产出的 APK。
*   **镜像仓职责**：public 仓库承载公开源码镜像与 Release 页面，不应再引入与 dev 构建链路分叉的产物来源；应用内更新入口通过 EdgeOne GitHub Release 镜像访问 public Release。

---

## 8. 调试与测试协作约束 (Logging & Testing)

*   **文件规模约束**：单个 Dart 文件最好不要超过 1000 行；接近 800 行时应优先拆分页面子组件、控制器、模型或服务边界。
*   **拆分依赖约束**：拆分后的页面、组件、控制器、服务与模型依赖关系必须保持 DAG，低层模型/服务/组件可向上被引用，严禁通过互相 import 形成循环依赖。
*   **日志必须分类**：新增日志需优先使用 `auth / network / webview / ui / storage / bootstrap / general` 分类，不再追加无分类字符串日志。
*   **高噪音日志默认关闭**：WebView 生命周期、控制台日志与网络详细日志属于按需排障信号，应通过设置页或 `LogConfig` 显式开启。
*   **故障优先而非流水账**：`info` 记录关键状态变化，`warn` 记录回退/可恢复异常，`error` 记录真实失败；避免保留“正在请求/正在刷新”类步骤日志。
*   **本地运行优先过滤平台噪声**：Android 真机调试时优先使用 `tools/flutter_run_clean.ps1`，避免 MIUIInput、AccessibilityBridge 等系统日志淹没应用日志；需要只看应用日志时使用 `-OnlyAppLogs`。
*   **当前开发机基线**：Flutter 3.50.0 / Dart 3.14.0 / Java 17，SDK 目录预期为 `D:\flutter`，Android SDK 预期为 `D:\Android\Sdk`；模拟器统一先运行 `pwsh -File .\tools\emulator_zh.ps1`（脚本会校准 Quick Boot 恢复的陈旧 guest 时钟）。本次已在本机模拟器实测可连校园网并取到 CAS 与正方验证码，「不具备校园网条件」的旧结论已作废；但受保护业务流程仍须逐目标确认连通性，端到端验收建议在校园网或 VPN 机器完成。
*   **排障系统纳入协作基线**：结构性问题统一通过 `tools/test_diagnostics.py` 暴露，报告输出到 `build/test_diagnostics/`；新增路由、功能入口、网络调用、日志或大文件拆分时，需运行诊断或本地 CI 快速路径。
*   **CI 结果要可读**：GitHub Actions 应保留 `test-diagnostics` artifact，并把 Markdown 摘要写入 Step Summary，减少人工下载日志排查成本。
*   **测试重置要可复用**：新增缓存或单例状态时，应为测试提供 `debugReset()` 或等价钩子，并统一纳入 `test/helpers/test_setup.dart`。
*   **缓存必须按资源分类**：通用读穿缓存统一走 `lib/core/cache/`，只接入明确幂等的读取资源；认证交换、写操作和实时余额不得套用目录型长 TTL。电费园区/楼幢/楼层/房间目录可长期缓存，余额继续使用短时缓存。
*   **付款码敏感数据不落盘**：一卡通付款码经 `lib/core/epay100/` 共享网关原生取码（纯文本凭证 + qr_flutter 渲染，不做页面自动化）；二维码与响应原文不写日志、不缓存、不持久化；配置缺失或 `pay_select_enabled` 非显式 `false` 时安全失败并指向官方付款码页，绝不默选扣款渠道。
*   **视觉改动要过预览渲染**：玻璃/视觉/页面样式改动后，运行 `tools/render_previews.ps1` 重渲染 `preview/render/` 并逐张检查（组件画廊 + 关键页面 + 玻璃诊断场景），作为跨页面视觉一致性的验收基准；场景集维护在 `test/preview/preview_render_test.dart`。
*   **UI 测试遵循真实入口**：菜单、弹窗、平台通道等懒加载 UI 必须先触发真实入口，再断言内容与回调，避免测试绕过实际交互路径。
*   **系统设置快捷入口只表示打开设置页**：跳转成功不代表权限已授予，原生逐级降级（目标页 → 应用详情 → 系统设置首页）只负责指路，返回 App 后必须复查真实状态，不得凭跳转结果断言授权成功。按渠道跳转（如「第二课堂活动提醒」渠道页）同样只是指路：横幅 / 悬浮通知是否会出现由系统与厂商开关共同决定，App 读不到这些开关，只能如实说明限制，不得伪造「已开启」。
*   **课表系统日历同步默认关闭且仅前台**：开启后才把课程写入本 App 独占的系统本地日历（`ACCOUNT_TYPE=LOCAL` + packageName 派生身份），默认课前 20 分钟提醒（设置页可调、持久化）由系统日历负责，不依赖精确闹钟权限。`READ_CALENDAR`/`WRITE_CALENDAR` 运行时申请，申请结果只代表许可，不代表已写入；用户选择其他可写日历时只读列出、不自动写入。清理仅删除本 App 归属（`calendar_id + CUSTOM_APP_PACKAGE + CUSTOM_APP_URI`）的自有事件并如实返回未删项，绝不触碰日历行或他人事件；归属标记（CUSTOM_APP_URI）只含随机 opaqueId，不含学号/课名/业务键；事件标题 / 地点可包含课程名。登出或换账号暂停同步并保留原账号事件，由用户明确关闭时才清理；关闭开关先**只读扫描**再让用户确认（`CalendarLegacyCleanupPreviewSheet`），扫描本身不删任何日程、未确认退出只 `dismiss` 预览，只对 `writable == true` 的可删项提供删除按钮、只读 / 归属未知一律不给删，存在无法删除的遗留时如实引导用户到系统日历 / 恢复可写权限 / 日历提供方处理（**不承诺** App 内可删、不做只读逃逸），并说明同步会保持关闭直到重新扫描确认；控制状态机默认 off 且读盘损坏失败关闭为 off，结果不完整（`complete=false`）或仍有残留时文案为「清理未完成；仍有未能确认的范围」、不得写「0 残留 / 全部清理」或以清空账本假装完成；前台协调器已在主引擎启动、设置开关仅 Android 展示，但只差量删除当前学期事件、历史学期保留至用户明确关闭时清理。设备端 / OEM 日历可见性差异与端到端安全 gate 未验收，不得声称已上线或已通过。
*   **应用内更新只投影原生权威状态、安装仍需用户确认**：更新弹窗（`lib/shared/widgets/update_dialog.dart`）只展示 `ApkUpdateController` 的原生状态，不下载、不合成进度；关闭弹窗只停止本弹窗轮询、**不取消**下载（原生 DownloadManager 继续，重开弹窗再查询）；下载完成后的前台自动打开安装器由**原生**负责（弹窗不重复触发），`installerOpened` 只表示安装器已发起、**不代表安装成功**；缺「未知来源」权限时进入 `permissionRequired` 并引导打开设置页、回前台重新读取系统权限；安装器取消返回后保留 APK、恢复手动安装且不反复自动弹出，异步校验期间退后台或 Activity 被替换则不拉起安装器；无可信规范安装包资产时降级为外部浏览器下载。原生按「URL 精确 + 本地目标精确」认领受管下载（`AppUpdateOwnership`，`file://` 无 authority，`content://` / 编码穿越 fail closed），替换请求前先权威退役旧的自己行，无法对账时绝不盲目重开；完成广播接收器导出且由 `SEND_DOWNLOAD_COMPLETED_INTENTS` 签名权限保护，仍核对受管 id / 归属；尝试代际清除后不复用，关键持久化失败不入队；通知中转页支持未知来源设置返回续装。`DownloadManager` 下载与 manifest 完成广播可在后台，但平台调用 / UI 仅前台、**不做**后台自动登录。契约见 `docs/in-app-update.md`、`docs/update-ui-flow.md` 与 `@docs/agents/platform-channels.md`「In-App Update」；设备端安装 / 通知 / 进程死亡恢复未验收，不得声称已通过。
*   **设备集成测试只在专用可丢弃 AVD 上跑**：`flutter test integration_test` 默认结束时卸载被测应用并清空该包私有数据；`--no-uninstall` 只阻止该 finalizer、不覆盖安装失败回退卸载，`flutter drive` 默认也停止并卸载。绝不在需要保数据的设备上运行，也不得假定 `.dev`/release 隔离能保住 `.dev` 数据（同签名重装只得到全新安装，不能恢复旧私有状态）。课表日历设备 fixture `integration_test/calendar_sync_provider_test.dart` 只是合成 provider 契约自检（仅 `.dev`、合成课程 + 随机 opaqueId、按 `(calendarId, opaqueId, eventId)` 精确清理），不等于真实账号/真实课表端到端验收；`--no-uninstall` 还可能把**测试入口 APK** 留在设备上（实测 `.dev` 启动黑屏，Dart VM `rootLib` 为 `flutter_test_listener/listener.dart`、无 `lib/main.dart`），`build/app/outputs/flutter-apk/app-debug.apk` 也可能已是该测试入口；手动验收前须显式重建正常包（`flutter build apk --debug --target lib/main.dart`）并在专用可丢弃 AVD 验证启动，保数据设备改用 `adb -s <device> install -r -t` 修复（签名一致时失败即停、无卸载回退），不要用 `flutter run`；细节见 `docs/agents/testing.md`。
*   **认证测试断言真实行为**：一卡通/受保护 WebView 测试必须断言 CAS 登录 H5 不被导航或展示、且不出现统一认证一键填充，不能只检查布尔配置；详见 `docs/agents/testing.md`。
*   **体测成绩已原生接入**：`/physical-test` 是原生页面（非 WebView），`PhysicalTestService` 解析当前（`healthscore`）与历年（`scoreTotal`/`scoreDetails`）成绩 HTML；身份只从菜单页 hidden 字段读取，历年明细链接过白名单后用可信参数重建；CAS bounce 有界重试一次且不清全局会话，登出/换号清缓存并丢弃迟到结果。验证范围仅浏览器抓包 + 脱敏 fixtures + 离线测试，不得声称设备端到端验收已通过。
*   **学业情况已原生接入并并入成绩页**：成绩页顶部 `SegmentedButton`「课程成绩 / 学业进度」（与图书馆借阅页同款，pageMargin 留白），`/academic-progress` 打开学业进度分段；原生替代正方「学生学业情况查询」H5，只有两项核心内容：顶部 `DetailReadout`「主修平均学分绩点」取教务培养方案口径的 `summary.gpa` 原文（缺省显示 `--`，不本地猜算、不填 0）＋低调 `RefreshStatusLine` ＋一行说明与「课程成绩」按学期计算口径不同；下方 `Expanded + ClipRect` 铺满剩余视口的培养方案 Graph（`InteractiveViewer` 可拖动缩放、平移限定在树边界内，节点高度随系统文字缩放，点末节点经底部弹层只看该节点要求 / 已获学分与课程修读状态，不复刻成绩页）；AppBar 只保留刷新；旧的平铺课程列表 / 状态筛选 / 四格门数瓦片 / 列表-树状图切换已删除；姓名与学号不展示。验证范围仅 WebVPN 抓包 + 假数据 fixture + 离线测试，不得声称设备端到端验收已通过。
*   **内部工具页沿用现有组件与字号角色**：`性能诊断`（默认隐藏，需编译期开关）用 `PlainSectionHeader` / `PlainListGroup` / `PlainListRow` / `PlainTag` / `AppFeedback` / `AppDropdown` / `context.appText`；不引入新视觉语言、不新增动画或亚克力层；动作按钮最小高度 48；结果读数行允许换行，不用省略号截断数据。

---

## 9. Agent 编排成本约束 (Agent Orchestration Cost)

*   **高成本主模型必须下放到轻量模型**：当当前 Codex / orchestrator 使用 GPT-5.6 Sol 等高成本前沿模型时，派发子 Agent 必须显式指定为 `gpt-5.6-luna` 这类小而强的模型，禁止默认继承主 Agent 的高成本模型，以免快速耗尽 5 小时用量额度。
*   **用户显式指定优先**：只有用户明确要求某个子 Agent 使用特定模型时，才允许覆盖上述默认路由；模型名称必须按用户要求精确使用。
