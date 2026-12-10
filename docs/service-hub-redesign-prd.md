# 功能页重写与刷题 WebView 接入 PRD

版本：v0.1  
状态：Draft  
日期：2026-06-09  
相关模块：`lib/features/service_hub/`、`lib/core/config/feature_entry_catalog.dart`、`lib/app/routes.dart`、`lib/shared/widgets/webview_page.dart`  
外部项目：`F:\Coding\vibecoding\shuatipwa`

## 0. 已确认决策

1. 刷题 PWA 随应用打包，不采用发布期远程 HTTPS URL 作为 MVP 主方案。
2. “刷题助手”只出现在功能页，不加入首页学习区。
3. 功能页需要“访问统计驱动的高频入口”和“置顶”能力。
4. 分类名称暂定为“学业、校园生活、通知公告、办事与账号”。
5. 刷题助手页面需要原生 AppBar 操作：刷新、复制链接、在外部浏览器打开。
6. 不在 Flutter 页面或设置页展示刷题 PWA 版本号。
7. 允许刷题助手的 AI 解析功能在 App WebView 中访问用户配置的 OpenAI-compatible endpoint，但需要清晰的隐私与风险提示。
8. 用户通过长按功能入口进行置顶/取消置顶。
9. 高频入口由用户实际访问次数决定，不使用固定产品列表。
10. 内置 PWA 使用 `InAppWebView` 自定义资源拦截配合固定虚拟 HTTPS origin 加载。
11. 外部浏览器打开内置资源 URL 时直接提示不可打开。
12. 置顶入口最多 6 个，超出时自动移除最早置顶的入口。

## 1. 背景

当前功能页使用虚拟网格与大卡片排布，适合展示少量服务，但不适合承载高频校园工具集合。随着功能入口增加，页面首屏可见入口少、扫描效率低、分类关系不明显，用户需要滚动和辨认较多装饰信息才能找到目标服务。

本次需求同时需要把 `shuatipwa` 刷题 PWA 作为功能页入口接入应用，通过 WebView 提供本地优先的刷题能力。

## 2. 目标

1. 重写功能页，使其成为高信息密度、可快速扫描的校园工具台。
2. 在功能页新增“刷题助手”入口，点击后进入内嵌 WebView。
3. 保留现有路由、功能入口配置、Material 3 设计基线，不引入新的全局状态管理框架。
4. 为后续未明确需求留出扩展点，包括搜索、分类、访问统计、置顶服务、入口角标。

## 3. 非目标

1. 不把 `shuatipwa` 重写为 Flutter 原生页面。
2. 不在本阶段打通学校账号、教务数据与刷题数据。
3. 不在功能页做营销式落地页、巨型 Hero 或低密度展示。
4. 不在本阶段重构首页、我的页或全局导航结构。

## 4. 用户与场景

目标用户是嘉兴大学学生。主要场景：

1. 想快速进入课表、成绩、考试、一卡通、通知、服务大厅等已有功能。
2. 想在一个页面中按“学习、生活、通知、工具”等心智模型找到服务。
3. 想从应用内直接打开刷题助手，导入题库后离线练习、查看错题和进度。

## 5. 产品范围

### 5.1 功能页信息架构

功能页从“卡片橱窗”调整为“工具目录”。

核心结构：

1. 顶部：页面标题、轻量说明、搜索入口。
2. 高频区：展示置顶和高频入口，最多 4 到 6 个。
3. 分类区：按服务类型分组展示全部入口。
4. 入口项：采用紧凑列表或小尺寸网格，优先展示标题、图标、状态/说明、可选角标。

MVP 分类：

1. 学业：课表、成绩、考试、刷题助手、第二课堂、图书馆。
2. 校园生活：一卡通、宿舍电费、寝室服务。
3. 通知公告：校园公告、实践通知、通知中心。
4. 办事与账号：服务大厅、畅行嘉大、统一认证、教务登录。

分类最终以 `FeatureEntryCatalog` 元数据为准。

### 5.2 功能页视觉方向

设计方向：高密度校园工作台。

原则：

1. 信息密度优先，首屏应显著多于当前网格卡片。
2. 使用 Material 3 的 Surface、ListTile、SegmentedButton、SearchBar 等稳定组件语言。
3. 允许少量品牌化酒红色强调，但不能把页面做成大面积装饰卡片。
4. 不再依赖瀑布流或跨行大卡作为主要排布。
5. 移动端优先，兼顾平板宽屏。

移动端建议：

1. 搜索框高度约 48dp。
2. 高频入口使用 2 列紧凑按钮或横向短列表。
3. 全部服务按分组使用 56 到 72dp 高度的紧凑入口行。
4. 首屏目标至少可见 8 个服务入口名称。

宽屏建议：

1. 左侧分类索引，右侧服务列表或紧凑网格。
2. 最大内容宽度受控，避免入口横向拉伸过度。

### 5.3 搜索与筛选

MVP 建议加入搜索，理由是入口数量会继续增长。

搜索规则：

1. 按标题、subtitle、keywords 匹配。
2. 搜索结果按 `sortOrder` 和置顶权重排序。
3. 无结果时展示空状态。

筛选规则：

1. 分类可通过 Tab、SegmentedButton 或粘性分组标题承载。
2. MVP 可以先不提供多选筛选。

### 5.4 刷题助手入口

新增入口：

1. 标题：刷题助手
2. 副标题：题库导入、错题重练、离线练习
3. 分类：学业
4. 放置：功能页
5. 路由建议：`shuati-practice`
6. 页面建议：`lib/features/shuati/shuati_webview_page.dart`
7. 首页展示：不展示

点击行为：

1. 从功能页点击“刷题助手”。
2. 打开原生 Flutter 页面壳，顶部显示“刷题助手”。
3. 页面主体为 `InAppWebView`，加载随 App 打包的 `shuatipwa` 静态资源。
4. 支持网页内返回、刷新、复制当前链接、在外部浏览器打开、加载失败重试。
5. 不要求统一认证或教务登录。

## 6. 刷题 PWA 接入方案

`shuatipwa` 当前是 React 19 + Vite PWA，生产构建输出在 `dist/`，默认生产 `base=/shuatipwa/`，数据存储在 IndexedDB/localStorage。WebView 接入必须保持稳定 origin，否则用户题库和练习记录会跟随 URL 或 origin 变化而不可见。

### 6.1 MVP 方案：随 App 打包静态资源

MVP 要求刷题 PWA 随 Flutter App 打包。安装 App 后，即使没有外网，也应能打开刷题助手主页面并使用已缓存/已导入的数据。

实施要点：

1. 将 `shuatipwa/dist` 纳入 Flutter 构建流程，使用 `tools/sync_shuati_pwa.ps1` 同步到 App assets 或等价的内置静态资源目录，禁止发布前手动复制。
2. WebView 使用 `InAppWebView` 自定义资源拦截配合固定虚拟 HTTPS origin 加载资源，例如 `https://shuati.local.app/shuatipwa/`，避免 `file://`、临时 localhost 端口、调试 URL 变化导致 IndexedDB/localStorage 不稳定。
3. 为 App 嵌入场景单独调整 `shuatipwa` 构建 base，避免当前 `/shuatipwa/` 绝对路径在本地资源场景下失效。
4. 明确静态资源更新策略：PWA 更新随 App 发版；旧版用户数据应继续可读。
5. 不允许把开发机绝对路径 `F:\Coding\vibecoding\shuatipwa` 写入 Flutter 运行时代码。
6. 自定义资源拦截应正确返回 `index.html`、JS、CSS、SVG、manifest、service worker 等资源的 MIME type 与缓存头。
7. 对 PWA 内部 SPA 路由，应 fallback 到内置 `index.html`。
8. 每次同步后生成 `assets/shuatipwa/embed_manifest.json`，记录 PWA 包版本、来源 commit、dirty 状态、文件数量与 dist hash，仅用于工程审计，不在 Flutter UI 展示。

验收重点：

1. 首次安装后断网打开 App，刷题助手主页面可加载。
2. 导入题库后退出再进入，题库仍存在。
3. App 升级后，既有题库和练习记录仍存在。
4. Android 真机 WebView 中 JSON/CSV/XLSX 导入可用。

优点：

1. 用户不依赖外部部署地址即可使用刷题助手。
2. 数据本地优先，与刷题 PWA 定位一致。
3. 发布可控，避免远程站点不可用影响 App 内入口。

风险：

1. APK 体积增加。
2. PWA 更新需要跟随 App 发版。
3. Android/iOS WebView 对本地 service worker、IndexedDB、文件导入的支持需要实机验证。
4. 若本地 origin 设计不稳定，用户数据可能随版本迁移不可见。

### 6.2 开发期辅助：可配置调试 URL

为了便于联调，开发版本可以保留一个调试入口或配置项，让 WebView 临时加载 `npm run dev` / `npm run preview` 的局域网地址。

约束：

1. 调试 URL 不作为发布默认值。
2. 调试 URL 不参与用户数据持久性承诺。
3. 发布包必须默认加载内置静态资源。

### 6.3 本阶段建议决策

MVP 采用“随 App 打包静态资源”。实现时可以保留开发期调试 URL，但发布包的默认路径必须是内置资源。

更新流程：

1. 在 App 仓库根目录运行 `.\tools\sync_shuati_pwa.ps1`；如 PWA 依赖未安装，运行 `.\tools\sync_shuati_pwa.ps1 -Install`。
2. 本地联调 release 时使用 `.\tools\flutter_with_shuati_pwa.ps1 run --release`，它会先构建并同步 sibling `..\shuatipwa`，再调用 Flutter。
3. 检查 `assets/shuatipwa/` 与 `assets/shuatipwa/embed_manifest.json` 的 diff。
4. 运行 `flutter test test/features/shuati/shuati_asset_service_test.dart` 与 `python tools/verify.py --profile affected`。
5. 发布 workflow 会 checkout `FHfanshu/shuatipwa`、构建并同步后再 `flutter build apk --release`；手动触发时可通过 `shuati_pwa_ref` 指定 PWA branch/tag/commit。
6. 若 `FHfanshu/shuatipwa` 为私有仓库，CI 需要配置 `SHUATI_PWA_REPO_TOKEN`。
7. 发布前至少构建一次 APK，并确认 APK 内包含 `assets/flutter_assets/assets/shuatipwa/`。

## 7. 功能需求

### FR-1 重写功能页布局

1. 用户进入底部导航“功能”页后，看到紧凑工具目录。
2. 页面不再以 StaggeredGrid 大卡作为主要布局。
3. 功能入口按分类展示。
4. 支持空状态。
5. 支持深色/浅色主题。
6. 支持系统字体缩放，入口文字不得溢出。

### FR-2 功能入口元数据扩展

在 `FeatureEntryDefinition` 中按需扩展：

1. `category`：功能分类。
2. `keywords`：搜索关键词。
3. `badge`：可选角标，如“新”“外部”。
4. `entryKind`：原生路由、WebView、外部链接等。
5. `authRequirement`：无、统一认证、教务、WebVPN。

MVP 可以先只实现 `category` 与 `keywords`，其余字段预留。

### FR-3 搜索入口

1. 用户可以按服务名称搜索。
2. 搜索应匹配标题、副标题、关键词。
3. 搜索结果即时更新。
4. 无匹配时展示“未找到相关服务”。

### FR-4 刷题助手 WebView

1. 功能页展示“刷题助手”入口。
2. 点击后打开刷题 WebView 页面。
3. 页面支持加载进度、失败重试、网页内返回。
4. WebView 中题库导入、练习、错题、设置等 PWA 内部功能可用。
5. WebView 不应触发学校认证弹窗。

### FR-5 高频与置顶入口

MVP 必做。

1. 访问统计只记录功能入口 id、访问次数、最近访问时间，不记录用户隐私内容。
2. 用户长按功能入口可置顶或取消置顶。
3. 高频区最多展示 6 个入口；置顶入口超过 6 个时，自动移除最早置顶的入口。
4. 高频入口按用户实际访问次数排序；访问次数相同时，按最近访问时间排序。
5. 置顶入口优先展示；置顶不足时，使用访问次数最高的入口补足。
6. 若没有置顶或访问记录，可暂不展示高频区，或展示“常用功能会在使用后出现在这里”的轻量空状态。
7. 从搜索结果进入功能后，也应计入访问次数。
8. 访问统计只保存入口 id、访问次数、最近访问时间，不记录具体业务数据。

### FR-6 刷题助手 AppBar 操作

刷题助手 Flutter 页面 AppBar 必须提供以下操作：

1. 刷新：重新加载当前 WebView 页面。
2. 复制链接：复制当前 WebView URL 或本地资源映射 URL。
3. 外部浏览器打开：若当前是内置资源 URL，直接提示“内置页面无法在外部浏览器打开”；若后续存在真实外部 URL，再使用系统浏览器打开。

AppBar 不展示刷题 PWA 版本号。

## 8. 非功能需求

性能：

1. 功能页首屏渲染应无明显卡顿。
2. 搜索在当前入口规模下应即时完成，无需异步索引。
3. 刷题 WebView 首次加载应展示进度反馈。

可访问性：

1. 入口触控区域不小于 48dp。
2. 文本对比度满足 WCAG AA。
3. 支持系统字体缩放。
4. 搜索框、分类、入口项应有清晰语义。

安全与隐私：

1. 不记录题库内容、答案、刷题进度到 Flutter 日志。
2. 不在日志中输出 WebView localStorage、IndexedDB 内容。
3. 刷题数据默认留在 PWA 本地存储。
4. 允许用户在刷题助手中配置 OpenAI-compatible endpoint 使用 AI 解析；提交题目到第三方 endpoint 前，PWA 内应有明确提示或由用户主动配置确认。

架构：

1. 不引入 Provider/Bloc/Riverpod。
2. WebView 配置放在 feature page 或 config 中，不散落在功能页 widget。
3. 新增路由必须同步更新 `lib/app/routes.dart`。
4. 新增入口必须同步更新 `lib/core/config/feature_entry_catalog.dart`。
5. 新增或修改路由/入口后必须运行 `python tools/test_diagnostics.py`。

## 9. 验收标准

### 功能页

1. 在常见手机宽度下，首屏至少可见 8 个服务入口名称。
2. 搜索“成绩”“电费”“刷题”等关键词能找到对应入口。
3. 所有现有功能入口仍可点击并进入正确页面。
4. 深色模式下文字与图标清晰可读。
5. 字体缩放到项目支持的上限时，入口项不发生明显溢出。

### 刷题助手

1. 功能页存在“刷题助手”入口。
2. 点击后进入 WebView 页面并成功加载随 App 打包的 PWA。
3. WebView 内部导航可正常使用。
4. 用户导入题库后，退出并重新进入 WebView，题库数据仍存在。
5. 加载失败时有重试入口。
6. 断网状态下首次打开刷题助手主页面可加载。
7. AppBar 的刷新、复制链接、外部浏览器打开操作可用或有明确不可用提示。
8. Flutter 页面或设置页不展示刷题 PWA 版本号。
9. 内置虚拟 HTTPS origin 在 App 重启后保持不变，题库与练习记录仍可读取。

### 质量门槛

1. `flutter analyze` 无新增错误。
2. `python tools/test_diagnostics.py` 无新增 error。
3. 更新或新增 `test/features/service_hub/` 覆盖布局、搜索、入口跳转。
4. 新增刷题入口的路由和 catalog 一致性通过诊断。

## 10. 实施计划

### Phase 1：功能页重写 MVP

1. 扩展 `FeatureEntryDefinition` 分类与关键词。
2. 新增入口访问统计与置顶存储。
3. 替换 `ServiceHubPage` 的 StaggeredGrid 主体。
4. 新增长按置顶、紧凑入口组件、分类分组组件、搜索空状态。
5. 补充 service hub widget tests。

### Phase 2：刷题 WebView 接入

1. 新增 `shuati` feature 目录。
2. 新增 `ShuatiWebViewPage`。
3. 新增 route 与 catalog entry。
4. 使用 `tools/sync_shuati_pwa.ps1` 将 `shuatipwa/dist` 纳入 App 打包流程。
5. 使用 `InAppWebView` 自定义资源拦截与固定虚拟 HTTPS origin 加载内置 PWA。
6. 增加刷新、复制链接、外部浏览器打开 AppBar 操作。
7. 验证 WebView 内 IndexedDB/localStorage 持久化。

### Phase 3：体验增强

1. 入口角标。
2. 宽屏分类侧栏。
3. 刷题 PWA 内置资源升级兼容性验证。

## 11. 风险与应对

1. WebView origin 变化导致刷题数据不可见。应对：发布前确定稳定 URL 或稳定本地 origin。
2. `shuatipwa` 当前构建 base 为 `/shuatipwa/`，本地打包时可能资源路径失效。应对：为 App 嵌入场景单独构建 base。
3. 文件导入在 WebView 中可能受平台限制。应对：Android/iOS 实机测试 JSON/CSV/XLSX 导入。
4. 功能页高密度后可读性下降。应对：入口高度不低于 56dp，使用分类与搜索降低认知负担。
5. 新增元数据导致 route/catalog 漂移。应对：继续依赖 `tools/test_diagnostics.py`。
6. AI 解析可能向第三方 endpoint 发送题目内容。应对：仅在用户主动配置 endpoint 后启用，并在 PWA 内给出隐私提示。

## 12. 已决策事项与待确认问题

已决策：

1. 刷题 PWA 随应用打包。
2. “刷题助手”只出现在功能页。
3. 功能页需要“访问统计驱动的高频入口/置顶”。
4. 分类名称暂时采用“学业、校园生活、通知公告、办事与账号”。
5. 刷题助手需要原生 AppBar 操作：刷新、复制链接、在外部浏览器打开。
6. 不展示刷题 PWA 版本号。
7. 允许 AI 解析功能访问用户配置的 OpenAI-compatible endpoint。
8. 长按入口置顶或取消置顶。
9. 高频入口由用户实际访问次数决定。
10. 内置 PWA 使用 `InAppWebView` 自定义资源拦截与固定虚拟 HTTPS origin 加载。
11. 外部浏览器打开内置资源 URL 时直接提示不可打开。
12. 置顶入口最多 6 个，超出时自动移除最早置顶的入口。

待确认：

1. 访问统计是否需要提供“一键清空常用记录”。
