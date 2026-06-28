# 网络环境识别、认证编排与设置页统一 PRD

版本：v0.2
状态：Implemented
日期：2026-06-28
相关模块：`lib/core/auth/`、`lib/core/network/`、`lib/features/settings/`、`lib/features/changxing_jiada/`、`lib/features/exam/`、`lib/features/grades/`、`lib/features/campus_card/`、`lib/features/home/`、`lib/features/schedule/schedule_term_context.dart`

变更：v0.2 新增 5.6 成绩查询页重写与 FR-6，修正 `grades_page.dart` 学期分组 key 拼接 bug。

## 0. 已确认决策

1. 网络环境识别不依赖 `connectivity_plus` 的 `wifi`/`mobile` 类型推断校园网，统一以"目标服务是否可达且不被重定向到登录页"为判定依据。
2. 教务系统登录保持两阶段流程：先建立 WebVPN/统一认证网关会话，再走教务账号登录；CAS 成功不得直接标记为教务登录成功。
3. 一卡通统一认证凭据与正方教务凭据必须分别存储，不得复用同一输入或互相覆盖。
4. 网络异常必须以 Toast/SnackBar 形式明确提示用户可执行动作（切换代理/切换 WLAN/流量），不得静默吞掉或仅在页面内显示技术错误。
5. 设置页外观与个性化两页合并重写，统一按钮、选中态、开关控件颜色与圆角语言；废弃 `theme_page.dart` 与 `theme_settings_page.dart` 之一的重复实现。
6. 畅行嘉大从功能页入口直达后，不再展示"一键登录"中间页；未登录时自动尝试 CAS SSO，仅在确实需要一卡通认证时弹统一认证登录 Modal。
7. 成绩查询页重写为"按学期分页"结构，默认展示当前学期；不得再一次性平铺全部学期的成绩。
8. `GradeEntry.semester` 字段实际为中文"第一学期"/"第二学期"（来自教务 `xqmmc`），分组与匹配逻辑必须直接使用该字段，不得再拼接"第…学期"后缀。

## 1. 背景

嘉兴大学校务服务跨越三种网络环境与三层独立认证体系，当前实现存在多处误判与体验缺陷。

### 1.1 网络环境

| 环境 | 特征 |
|------|------|
| 校内 WLAN | 可直连 `jwzx.zjxu.edu.cn`、`newca.zjxu.edu.cn`、`zhx.zjxu.edu.cn`、`mobilehall.zjxu.edu.cn` |
| 校内移动数据 | 校内基站 IP，通常也可直连校内域名，但部分时段不稳定 |
| 校外 | 必须通过 `webvpn.zjxu.edu.cn` 代理访问教务/一卡通等内网服务 |

### 1.2 认证体系

| 认证 | 服务 | 凭据存储 | 会话载体 |
|------|------|----------|----------|
| 一卡通统一认证 | `UnifiedAuthService`，`newca.zjxu.edu.cn/cas` | `saveUnifiedAuthCredentials` | `unifiedAuthCookieJar` |
| WebVPN 网关 | `ZhengfangAuth.ensureWebVpnGatewaySession`，依赖一卡通 CAS | 复用统一认证会话 | `unifiedAuthCookieJar` |
| 教务系统 | `ZhengfangAuth`，`jwzx.zjxu.edu.cn/jwglxt` | `saveCredentials` | `zhengfangCookieJar` 或 WebVPN 代理路径 |

### 1.3 现状缺陷

1. **模式切换误判**：`ensureWebVpnGatewaySession` 入口无条件 `setMode(ZhengfangMode.webVpn)`，校内 WLAN 场景下校园卡余额查询被强制走 WebVPN，网关会话不可用时直接 `clearCachedBalance` 并记 `WARN` 跳过，用户看到余额为空。
2. **刷新无反馈**：考试/成绩页刷新失败只 `setState(_error)` 或 `catch (_)` 静默吞掉，用户看到"暂无考试信息"且刷新按钮无作用无提示。
3. **网络异常无 Toast**：`ExamService`、`GradesService`、`CampusCardService._fetchBalanceRemote` 等失败路径没有统一的网络异常 Toast，技术错误直接塞进页面 error 区。
4. **设置页重复**：`theme_page.dart`（基于 `ThemeModeController`/`AppThemeController`）与 `theme_settings_page.dart`（基于 `AppPreferencesController`）两套并行实现，按钮颜色、选中态、圆角不统一；`personalization_page.dart` 763 行偏大。
5. **畅行嘉大点两次**：功能页入口 → `ChangxingJiadaPage` → 显示"一键登录畅行嘉大"中间页 → 用户再点按钮才 `loginViaCas`，不符合高效原则。
6. **成绩页学期展示缺陷**：`grades_page.dart` 把全部学期的成绩一次性平铺为分组 sliver 列表，用户无法快速聚焦当前学期；`_groupFilteredGrades` 用 `'${g.academicYear} 第${g.semester}学期'` 拼接分组 key，但 `g.semester` 实际是中文"第一学期"（来自教务 `xqmmc`），拼出来会变成"2025-2026 第一第一学期学期"，分组标签错乱；且无"当前学期"默认选中。

## 2. 目标

1. 建立统一的"连接模式探测—认证编排—异常反馈"链路，让考试/成绩/课表/校园卡/畅行嘉大在不同网络环境下都能一次进入或给出明确提示。
2. 教务系统两阶段认证流程可被后台刷新请求自动补走，不依赖用户手动重新打开登录弹窗。
3. 网络异常统一以 Toast 形式提示可执行动作，消除静默失败。
4. 合并并重写设置页"外观"与"首页个性化"两页，统一控件语言。
5. 畅行嘉大入口精简为一次进入：未登录自动尝试 CAS SSO，仅在确实需要时弹统一认证 Modal。

## 3. 非目标

1. 不引入 Provider/Bloc/Riverpod 等状态管理框架。
2. 不重构 `dio_client.dart` 的 CookieJar 拆分与代理回退机制本身，只调整调用编排。
3. 不替换 `connectivity_plus`，仅不再用 `wifi`/`mobile` 类型推断校园网。
4. 不在本阶段重写 `shuati`、`library`、`second_classroom` 等非认证敏感模块。
5. 不改变 `zhengfangCookieJar` 与 `unifiedAuthCookieJar` 的物理隔离。

## 4. 用户与场景

### 4.1 目标用户

嘉兴大学在校学生，使用 Android 真机，频繁在校园 WLAN、校园移动数据、校外流量之间切换。

### 4.2 核心场景

1. 校内 WLAN 打开 App → 首页余额/课表/考试应直接走直连，不触发 WebVPN。
2. 校外流量打开 App → 教务相关功能自动走 WebVPN 代理，校园卡余额走 WebVPN 代理的 `mobilehall` 路径。
3. 考试页刷新遇到 302/登录页重定向 → 自动标记教务登出 + Toast 提示"登录已过期，请重新登录"，并弹登录 Modal。
4. 畅行嘉大入口点击 → 若已有一卡通会话，自动 CAS SSO 直达申请列表；若无，弹统一认证 Modal，完成后自动进入。
5. 任何网络异常 → Toast 提示"网络异常，请切换代理/WLAN/流量后重试"，而非空白页或技术错误。

## 5. 产品范围

### 5.1 网络环境与连接模式自动识别

新增 `ConnectModeResolver`（或扩展 `ZhengfangAuth` 现有方法），统一编排连接模式判定。

判定规则（按优先级）：

1. 探测 `jwzx.zjxu.edu.cn/jwglxt/xtgl/login_slogin.html` 直连可达且不被重定向到 `webvpn.zjxu.edu.cn/login` → `ZhengfangMode.direct`。
2. 否则探测 `webvpn.zjxu.edu.cn/login` 可达 → `ZhengfangMode.webVpn`。
3. 两者都不可达 → 返回 `unavailable`，由调用方决定是否 Toast。

约束：

- 探测复用 `ZhengfangAuth.checkDirectReachable` / `checkWebVpnReachable`，不新增探测端点。
- 探测结果缓存有效期 60 秒，网络变化（`connectivity_plus` 流）时立即失效。
- `ensureWebVpnGatewaySession` 不得在入口无条件 `setMode(webVpn)`；应先调用 `ConnectModeResolver.resolve()`，仅在判定为 WebVPN 时切换模式。
- 校园卡余额查询在校内直连可达时走 `mobilehall.zjxu.edu.cn` 直连；校外走 WebVPN 代理路径；两种路径都失败时 Toast 提示，不静默 `clearCachedBalance`。

### 5.2 教务系统两阶段认证编排

明确两阶段流程，并在后台刷新路径补走：

**阶段 A — 网关会话**（WebVPN 模式下必须）：

1. `UnifiedAuthService.validateSession(serviceUrl: webVpnGatewayServiceUrl)` 建立一卡通 CAS 会话。
2. `ZhengfangAuth.ensureWebVpnGatewaySession` 用 CAS 会话换取 WebVPN 网关 ticket。
3. CAS 成功不得标记教务登录成功。

**阶段 B — 教务登录**：

1. `ZhengfangAuth.fetchCaptcha` 加载验证码（WebVPN 模式下走 `_webVpnJwglxtPrefix`）。
2. 用户提交账号密码 + 验证码 → `ZhengfangAuth.login` → RSA 加密 → 正方教务登录。
3. 成功后 `markLoggedIn` + `notifyListeners`。

**后台刷新补走**：

- `ExamService.fetchExams` / `GradesService.fetchGrades` 捕获 302/403/登录页重定向时，先调用 `ensureWebVpnGatewaySession`（WebVPN 模式）或 `validateSession`（直连模式），成功后自动重试一次原请求。
- 重试仍失败 → 抛 `ExamAuthExpiredException` / `GradesAuthExpiredException` → 页面层 `markLoggedOut` + 弹登录 Modal + Toast。
- 抽取 `schedule_service` 现有的 `ScheduleAuthExpiredException` + `markLoggedOut` 模式为共享的 `AcademicAuthGuard`，供 exam/grades/schedule 复用。

### 5.3 网络异常统一 Toast

新增 `NetworkErrorToast`（或扩展 `AppLogger` 快捷方法），在以下场景统一提示：

| 异常类型 | Toast 文案 | 触发点 |
|----------|-----------|--------|
| 连接超时/无网络 | "网络异常，请检查网络连接或切换 WLAN/流量后重试" | 所有 fetch catch |
| 系统代理冲突 | "检测到系统代理，请在代理软件中将 *.zjxu.edu.cn 设为直连" | 代理回退仍失败时 |
| 教务会话过期 | "登录已过期，请重新登录教务系统" | 302/登录页重定向 |
| 一卡通会话过期 | "一卡通认证已过期，请重新登录" | `ChangxingNeedUnifiedAuthException` |
| WebVPN 网关不可用 | "WebVPN 网关不可用，请切换到校园网或检查网络" | `ensureWebVpnGatewaySession` 返回 false |

实现要求：

1. Toast 通过 `ScaffoldMessenger.of(context).showSnackBar` 展示，复用现有 `SnackBarThemeData`（floating 行为）。
2. 同类 Toast 5 秒内只展示一次，避免刷新连击刷屏。
3. 页面层 `_error` 仍保留技术错误用于调试，但用户可见提示统一走 Toast。
4. 首页 `_refreshExam` / `_refreshGrades` 的 `catch (_)` 静默分支改为调用 Toast。

### 5.4 设置页外观与个性化合并重写

**合并方案**：

- 废弃 `theme_page.dart`（基于 `ThemeModeController`/`AppThemeController` 的旧实现）。
- 保留 `theme_settings_page.dart`（基于 `AppPreferencesController` 的统一实现）作为外观页唯一入口。
- 路由 `'theme-settings'` 保持不变；路由 `'theme'`（`theme_page.dart`）删除或重定向到 `'theme-settings'`。

**统一控件语言**：

1. 所有可点击卡片/按钮选中态统一：`primaryContainer.withValues(alpha: 0.5)` 背景 + `primary` 边框 1.5px。
2. 未选中态统一：`surfaceContainerHighest.withValues(alpha: 0.35)` 背景 + `outlineVariant` 边框 1px。
3. 圆角统一 18px（按钮/卡片），与 `_ModeButton`、`_PaletteCard` 一致。
4. 开关控件统一使用 `SwitchListTile.adaptive`，`secondary` 图标必填。
5. 分段按钮统一使用 `SegmentedButton` + `showSelectedIcon: false`。

**个性化页拆分**：

- `personalization_page.dart` 当前 763 行，拆分为：
  - `personalization_page.dart`（页面骨架 + 预览区，<400 行）
  - `widgets/personalization_background_section.dart`（背景图片选择/透明度/适应方式/位置）
  - `widgets/personalization_shader_section.dart`（Shader 开关/模式/参数）
  - `widgets/personalization_glass_section.dart`（毛玻璃开关/模糊/透明度）
- 预览区 `_buildPreviewSection` 保持手势交互不变，仅抽取到独立 widget 文件。

**统一按钮颜色开关**：

- 在外观页新增"强调色按钮样式"开关（可选）：控制 `FilledButton` 是否使用 `primary` 实色或 `primaryContainer` 柔和色。
- 默认关闭（保持当前 `primary` 实色）；开启后全局 `FilledButton` 主题切换为 `primaryContainer`/`onPrimaryContainer`。
- 该开关写入 `AppPreferences`，影响 `app_theme_builder.dart` 的 `filledButtonTheme`。

### 5.5 畅行嘉大入口精简

**现状**：功能页点击 → `ChangxingJiadaPage` → `_initialize` restoreSession → 若无 token 显示"一键登录畅行嘉大"中间页 → 用户点按钮 → `_loginViaCas` → 加载 dashboard。两次点击 + 一次手动登录触发。

**目标流程**：

1. 功能页点击 → `ChangxingJiadaPage` → `_initialize` restoreSession。
2. 若有 token → 直接 `_loadDashboard`，展示申请列表。
3. 若无 token → 自动调用 `_loginViaCas`（不显示中间页），页面保持 `CircularProgressIndicator`。
4. `_loginViaCas` 成功 → 自动 `_loadDashboard`。
5. `_loginViaCas` 抛 `ChangxingNeedUnifiedAuthException` → 弹 `showUnifiedAuthLoginModal`（`barrierDismissible: false`），成功后自动重试 `_loginViaCas`。
6. `_loginViaCas` 抛 `ChangxingCasLoginException` / 网络异常 → Toast 提示 + 页面显示重试按钮（不显示中间页的"一键登录"大卡片）。

**删除内容**：

- 删除 `_buildLoginBody` / `_buildLoginPanel` / `_buildPassMark` 及配套的 `ChangxingLoginPill` 装饰组件。
- 保留 `_needUnifiedAuth` 状态用于判断是否弹 Modal，但不再渲染独立登录面板。
- 错误态用简化版 `_buildErrorState`（图标 + 文案 + 重试按钮）替代。

**验收**：

- 已有一卡通会话时，从功能页点击畅行嘉大到看到申请列表，仅需一次点击。
- 无一卡通会话时，点击后自动弹统一认证 Modal，完成认证后自动进入申请列表，无需再点"一键登录"。
- 网络异常时显示 Toast + 重试按钮，不显示装饰性中间页。

### 5.6 成绩查询页重写（分学期显示）

**现状**：`grades_page.dart` 把 `fetchGrades` 返回的全部成绩按 `'${g.academicYear} 第${g.semester}学期'` 分组后一次性平铺为 sliver 列表；`g.semester` 实际是中文"第一学期"，导致分组 key 拼成"2025-2026 第一第一学期学期"；用户无法快速聚焦当前学期。

**目标结构**：

1. 顶部：学期切换器（`SegmentedButton` 或 `Dropdown`，按学年学期倒序排列，最新学期在最前）。
2. 默认选中当前学期，仅展示该学期的成绩。
3. 选中学期下方保留现有 GPA 摘要卡 + 成绩分布卡 + 课程网格，但只统计当前选中学期。
4. 搜索框仍保留，作用范围限定在当前选中学期。
5. 无当前学期数据时（如新生开学前）默认选中第一个可用学期。

**学期匹配规则**：

- 使用 `ScheduleTermContext.current()` 计算当前学年学期：
  - `academicYear = now.month < 8 ? now.year - 1 : now.year`（int，如 2025）
  - `term == 3` → 第一学期；`term == 12` → 第二学期
- 成绩里 `academicYear` 是字符串"2025-2026"，`semester` 是中文"第一学期"/"第二学期"。
- 映射：`ScheduleTermContext(academicYear=2025, term=3)` → 匹配 `g.academicYear == "2025-2026" && g.semester == "第一学期"`；`term==12` → `"第二学期"`。
- 当前学期无成绩时，回退到成绩列表中最新学期（按 `academicYear` + `semester` 排序）。

**学期切换器数据源**：

- 从 `_grades` 动态提取去重的 `(academicYear, semester)` 组合。
- 排序：先按 `academicYear` 字符串降序，同年内"第二学期"在前、"第一学期"在后（与正方教务学年顺序一致：第一学期在上年秋冬、第二学期在次年春夏，但展示时最新学期在前）。
- 每个学期项 label：`"$academicYear $semester"`（如"2025-2026 第二学期"），直接使用 `g.semester`，不再拼接"第…学期"后缀。

**实现要点**：

1. `_GradesPageState` 新增 `String? _selectedTermKey`，key 格式 `"$academicYear|$semester"`。
2. `initState` / `_fetchGrades` 完成后调用 `_ensureSelectedTerm()`：若当前 `_selectedTermKey` 不在可用学期集合里，按上述规则选中当前学期或最新可用学期。
3. 抽取 `_buildTermSwitcher`、`_filteredGradesForTerm`、`_termKeyOf` 等私有方法。
4. `_weightedGpa` / `_totalCredits` / `_courseCount` / `_buildDistribution` 改为基于当前学期过滤后的成绩列表计算，而非全量 `_grades`。
5. `_groupFilteredGrades` 分组 key 修正为 `'$academicYear|$semester'`，展示 label 直接用 `'$academicYear $semester'`。
6. 学期切换时清空搜索框 `_query`，避免跨学期残留筛选。

**约束**：

- 不得改变 `GradesService.fetchGrades` 的返回结构（仍是全学期成绩列表），学期过滤在 UI 层完成。
- `ScheduleTermContext` 复用 `lib/features/schedule/schedule_term_context.dart`，不复制学期判定逻辑。
- 学期切换器在学期数 ≤ 1 时仍展示（只一个选项），保持结构一致；学期数为 0 时隐藏切换器并显示空状态。
- 文件拆分：若重写后 `grades_page.dart` 超过 800 行，将 GPA 摘要卡、分布卡、成绩卡抽取到 `widgets/grades_*.dart`。

**验收**：

- 打开成绩页默认展示当前学期成绩，GPA/学分/分布卡只统计当前学期。
- 学期切换器选中其他学期后，列表与统计卡同步更新。
- 分组标签显示"2025-2026 第二学期"，不再出现"第一第一学期学期"。
- 搜索框在学期切换后清空。
- 当前学期无成绩时默认选中最新可用学期。

## 6. 功能需求

### FR-1 连接模式探测统一

1. 新增 `ConnectModeResolver`（或扩展 `ZhengfangAuth`），提供 `Future<ZhengfangMode?> resolve()` 方法。
2. `resolve()` 按 5.1 规则探测，结果缓存 60 秒，`connectivity_plus` 流变化时失效。
3. `ensureWebVpnGatewaySession` 入口改为先 `resolve()`，仅在 WebVPN 时 `setMode`，直连可达时不切换模式。
4. `CampusCardService._fetchBalanceRemote` 改为先 `resolve()`，直连可达时走 `mobilehall` 直连，校外走 WebVPN 代理。

### FR-2 教务刷新认证补走

1. 抽取 `AcademicAuthGuard`（`lib/core/auth/academic_auth_guard.dart`），封装 302/403/登录页重定向识别 + `markLoggedOut` + 自动重试一次逻辑。
2. `ExamService.fetchExams` / `GradesService.fetchGrades` 命中认证过期时，先调用 `AcademicAuthGuard.ensureAndRetry`，成功后重试原请求。
3. 重试仍失败 → 抛 `ExamAuthExpiredException` / `GradesAuthExpiredException`。
4. `exam_page` / `grades_page` 捕获后 `markLoggedOut` + 弹 `showAcademicSystemLoginModal` + Toast。

### FR-3 网络异常统一 Toast

1. 新增 `NetworkErrorToast`（`lib/shared/widgets/network_error_toast.dart`），提供静态方法 `show(context, exception)`。
2. 按 5.3 表格映射异常类型到文案。
3. 5 秒内同类 Toast 去重。
4. 首页 `_refreshExam` / `_refreshGrades` / `_refreshCampusCardBalance` / `_refreshDormElectricity` 的 `catch (_)` 改为调用 `NetworkErrorToast.show`。
5. 考试/成绩/课表页刷新失败统一走 Toast + 页面 error 区（技术错误）。

### FR-4 设置页外观合并重写

1. 删除 `lib/features/settings/theme_page.dart`。
2. `routes.dart` 中 `'theme'` 路由重定向到 `'theme-settings'` 或删除。
3. `theme_settings_page.dart` 作为外观页唯一实现，保持现有 `_ModeButton`/`_PaletteCard`/`_CustomPaletteButton` 控件语言。
4. 新增"强调色按钮样式"开关，写入 `AppPreferences`，影响 `app_theme_builder.dart`。
5. `personalization_page.dart` 拆分为页面骨架 + 3 个 section widget 文件，每个 <400 行。

### FR-5 畅行嘉大入口精简

1. `changxing_jiada_page.dart` 的 `_initialize` 改为：restoreSession 后若无 token 自动 `_loginViaCas`，不显示中间页。
2. 删除 `_buildLoginBody` / `_buildLoginPanel` / `_buildPassMark`。
3. `_loginViaCas` 抛 `ChangxingNeedUnifiedAuthException` 时自动弹 `showUnifiedAuthLoginModal`，成功后重试。
4. 网络异常显示 Toast + 简化重试态，不显示装饰性中间页。
5. 验收：一次点击从功能页直达申请列表（已有一卡通会话时）。

### FR-6 成绩查询页重写

1. `grades_page.dart` 顶部新增学期切换器，数据源从 `_grades` 动态去重排序。
2. 默认选中当前学期（`ScheduleTermContext.current()` 映射到 `g.academicYear` + `g.semester`），无数据时回退最新可用学期。
3. GPA 摘要卡、分布卡、课程网格、搜索框作用范围全部限定在当前选中学期。
4. 修正 `_groupFilteredGrades` 分组 key 为 `'$academicYear|$semester'`，展示 label 用 `'$academicYear $semester'`，不再拼接"第…学期"后缀。
5. 学期切换时清空搜索框 `_query`。
6. 复用 `ScheduleTermContext`，不复制学期判定逻辑。

## 7. 验收标准

### 7.1 网络环境识别

- [ ] 校内 WLAN 打开 App，首页余额/课表/考试走直连，日志不出现"教务系统连接模式切换为: WebVPN"。
- [ ] 校外流量打开 App，教务相关功能自动走 WebVPN 代理，校园卡余额走 `mobilehall` WebVPN 代理路径。
- [ ] 校内 WLAN 下 `ensureWebVpnGatewaySession` 不再无条件 `setMode(webVpn)`。

### 7.2 教务刷新认证

- [ ] 考试页刷新遇到 302 → 自动标记登出 + Toast"登录已过期" + 弹登录 Modal。
- [ ] 成绩页刷新遇到登录页重定向 → 同上。
- [ ] WebVPN 模式下刷新失败 → 自动 `ensureWebVpnGatewaySession` 后重试一次原请求。

### 7.3 网络异常 Toast

- [ ] 断网状态下刷新考试/成绩/余额 → 显示 Toast"网络异常，请检查网络连接或切换 WLAN/流量后重试"。
- [ ] 系统代理冲突 → Toast"检测到系统代理，请在代理软件中将 *.zjxu.edu.cn 设为直连"。
- [ ] 同类 Toast 5 秒内不重复展示。

### 7.4 设置页统一

- [ ] `theme_page.dart` 删除，`'theme'` 路由不再可用或重定向到 `'theme-settings'`。
- [ ] 外观页所有按钮选中态/未选中态/圆角统一。
- [ ] 个性化页拆分后每个文件 <400 行。
- [ ] "强调色按钮样式"开关生效，全局 `FilledButton` 颜色切换。

### 7.5 畅行嘉大

- [ ] 已有一卡通会话时，功能页点击畅行嘉大到看到申请列表仅需一次点击。
- [ ] 无一卡通会话时，点击后自动弹统一认证 Modal，无"一键登录"中间页。
- [ ] 网络异常显示 Toast + 重试按钮，不显示装饰性中间页。

### 7.6 成绩查询页

- [ ] 打开成绩页默认展示当前学期成绩，GPA/学分/分布卡只统计当前学期。
- [ ] 学期切换器选中其他学期后，列表与统计卡同步更新。
- [ ] 分组标签显示"2025-2026 第二学期"，不再出现"第一第一学期学期"。
- [ ] 搜索框在学期切换后清空。
- [ ] 当前学期无成绩时默认选中最新可用学期。
- [ ] 学期数为 0 时显示空状态，切换器隐藏或禁用。

### 7.7 回归

- [ ] `python tools/test_diagnostics.py` 无新增 error/warning。
- [ ] `flutter analyze` 无新增告警。
- [ ] `test/core/auth/`、`test/features/campus_card/`、`test/features/grades/` 全部通过。
- [ ] 新增 `ConnectModeResolver`、`AcademicAuthGuard`、`NetworkErrorToast` 的单元测试。

## 8. 技术约束

1. 不引入新的状态管理框架。
2. 不改变 `zhengfangCookieJar` 与 `unifiedAuthCookieJar` 的物理隔离。
3. 探测请求超时 3 秒，不得阻塞首页首屏。
4. `ConnectModeResolver` 探测结果缓存有效期 60 秒，`connectivity_plus` 流变化时立即失效。
5. `AcademicAuthGuard` 自动重试仅一次，避免循环。
6. Toast 去重窗口 5 秒。
7. 个性化页拆分后依赖保持 DAG，避免循环导入。
8. 畅行嘉大精简后 `_loginViaCas` 自动调用不得在已登录时重复触发。

## 9. 后续扩展

1. `ConnectModeResolver` 可扩展支持手动指定模式（设置页"网络模式"开关）。
2. `AcademicAuthGuard` 可扩展支持课表/图书馆等其他教务依赖模块。
3. `NetworkErrorToast` 可扩展为带"重试"动作的 SnackBar。
4. 设置页"强调色按钮样式"可扩展为完整按钮主题预设。
5. 畅行嘉大精简模式可推广到其他"一键登录"类服务。

## 10. 实施顺序

1. FR-6 成绩查询页重写（用户可见体验提升，独立模块，低风险，最高优先级）
2. FR-1 连接模式探测统一（修复校园卡余额校内网误判，最高优先级）
3. FR-3 网络异常统一 Toast（用户可见体验提升）
4. FR-2 教务刷新认证补走（修复考试/成绩刷新无反馈）
5. FR-5 畅行嘉大入口精简（独立模块，低风险）
6. FR-4 设置页外观合并重写（工作量最大，可分批）
