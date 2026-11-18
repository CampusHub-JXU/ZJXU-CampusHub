# AGENTS.md

> **渐进式加载**：本文件只保留「常驻快照 + 行为契约」；领域细节见 `docs/agents/`，按表按需加载，**不要**全文通读。拆分文档与本文件同属一个维护单元（见文末）。
> **通用规则**（沟通、删除安全、代理设置等）见 `C:\Users\25588\.config\opencode\AGENTS.md`，不再重复。

## 拆分文档索引

| 任务场景 | 按需加载 |
|---|---|
| 找文件 / 加依赖 / 仓库结构 | `@docs/agents/project-structure.md` |
| 构建 / 测试 / 打包 / 模拟器 | `@docs/agents/build-and-run.md` |
| 写改 Dart（风格 / 命名 / Widget） | `@docs/agents/code-style.md` |
| 原生平台通道（微信 / 快捷方式 / 下载 / OCR） | `@docs/agents/platform-channels.md` |
| 网络 / 登录 / Cookie / 教务接口 | `@docs/agents/networking-auth-security.md` |
| 功能契约（设计系统 / 缓存 / 课表 / 日历 / 电费 / 通知 / helper） | `@docs/agents/features.md` |
| 逆向教务 / 抓包 / 新接口 | `@docs/agents/reverse-engineering.md` |
| 日志 / 错误处理 / 常见坑 | `@docs/agents/logging-errors.md` |
| 测试 / CI / 排障规则 | `@docs/agents/testing.md` |
| SDK / 工具链基线 / 依赖大版本 | `@docs/agents/sdk-upgrade.md` |
| 性能诊断仪器化 | `docs/performance-diagnostics.md` |
| 模拟器冷启动 / Timeline 对比 | `docs/emulator-performance-workflow.md` |
| APK 双源分发 / 发布 | `docs/r2-apk-distribution.md`、`docs/in-app-update.md` §6 |

## Project Snapshot

> 每条＝是什么 + 硬不变量 + 指针；完整叙述见指针文档。

- **App**：JXU-CampusHub（嘉兴大学），Flutter + Dart 3 (SDK ^3.13.0) + Material 3 + `go_router` + `dio`，`0.12.2+58`。
- **工具链**：Flutter `3.47.2` / Dart `3.13.2` / Java `17`；本机（`LAPTOP-9GGN3PJU`，Lenovo Legion 83LV）Flutter `F:\Coding\vibecoding\flutter`、Android SDK `C:\Users\FHfanshu\AppData\Local\Android\sdk`；旧机 `DESKTOP-3090` 为 `D:\flutter`、`D:\Android\Sdk`；`android/local.properties` 必须指向本机实际路径。
- **模拟器**：仓库根 `pwsh -File .\tools\emulator_zh.ps1` 后 `flutter run`（本机 `Pixel_9`；`-EmulatorName` 指定、`-ColdBoot` 解假死）。坑：Quick Boot 恢复陈旧时钟且 `auto_time` 关，`*.zjxu.edu.cn` 证书读作「尚未生效」致 CAS/教务 TLS 全断，脚本已按宿主校准。
- **校园网**：能取 CAS/正方验证码 ≠ 服务可用；CAS/教务、校园卡、电费、后台同步须**逐目标确认连通性**，不得据此推断整体可用。
- **发版 runner**：默认走 GitHub 托管 `ubuntu-latest`（仓库变量 `RELEASE_SELF_HOSTED=false`）；Actions 分钟数耗尽时才置 `true` 切到本机 WSL 发行版 `jxu-runner`（runner `jxu-laptop-wsl`，标签 `jxu-release`，systemd 服务 + Windows 计划任务保活，网络走 NAT + `winhost` 网关代理）。重建与排障见 `docs/local-github-runner.md`。
- **架构**：`lib/features/` feature-first；仅 `StatefulWidget`+`setState`，**禁止** Provider/Bloc/Riverpod。分层 `app → features → core/shared`：`core/`、`shared/` 不得 import `app/`/`features/`，同级 feature 不得互 import；`test/structure/import_layering_test.dart` 强制，`_allowedFeatureEdges` 只许减不许增。共享 helper 先复用，全表见 `@docs/agents/features.md` §10。
- **路由**：`lib/app/routes.dart` + `context.pushNamed`。顶层 push MUST 用 `_appRoute`（显式 `MaterialPage`）；裸 `builder:` 在 go_router 18 下丢失转场；shell 分支根仍用裸 `builder:`。`RouteActionTarget.extra` 经 `AppActionDispatcher` / 快捷方式透传。
- **主题 / 组件**：`lib/app/theme.dart` M3 seed（跟随系统）；Apple shell + Swiss content；只捆 Inter Latin subset，**不得**捆 CJK 或受限字体。必须 `context.appText`（非 `TextStyle(fontSize:)`）、`AppFeedback`（非裸 snackbar/dialog）、`AppDropdown`、`InfoPopoverButton`（放 `PlainListRow` 旁、不在 `trailing`）；`design_ratchet_test.dart` 只许减不许增。
- **分割线**：内容区域**禁止装饰性分割线**（`Divider`/`VerticalDivider`/手工 1px；分组用留白 / 层级 / 背景）；`decorative_dividers_test.dart` + `tools/architecture/check_decorative_dividers.dart` 拦截已证明形态（有界覆盖），仅放行仍命中的带理由豁免。
- **Shell**：`AppShellPage` + `AppShellBranchContainer`，新分支叠旧分支渐入，**绝不**整壳淡入；同级切换只淡入不位移。
- **亚克力**：始终开启（无开关）；`AppTileSurface` 真实模糊（`BackdropFilter.grouped` + 宿主 `BackdropGroup`），滤镜统一 `acrylicBackdropFilter`；`PlainListGroup` 不模糊壁纸。
- **磨砂**：模糊 + 乳白雾（浅 18%/深 6%）+ 白亮边 + 稀疏闪粉（256dp 平铺，静态无动画）；旧实现（64×64 噪点 / 运行时 PNG）**已删除勿恢复**；闪粉 UI 开关已下线，`frost_grain_enabled_v1` 并入 `GlassStyleController` 退役键、`restore()` 清理并恒置为关（贴图资产与 `frostGrainImage` 调用点保留），只去贴图层。
- **液态玻璃**：浮动 Dock（`GlassTier.nav`）与「我的」页 4 张核心卡片（`GlassContainer(liquid: true)`）在 Impeller 支持时启用 `shaders/liquid_glass.frag` + `glass_refraction.dart`：经 `LiquidGlassBoundsTracker` 传入屏幕物理坐标 `u_bounds`，对非 bounded 模糊背景做 `refraction(blur(source))`（`band=28dp`、`displacement=18dp`、`chroma=0.8dp`、`mirror=14dp`，仅竖直方向透镜缩放 + 严格夹在控件内的纵向镜面折叠 + 沿位移向量微弱分通道 IOR 色散，不加内侧泛白高光带），轮廓高光与挖空外投影由 `_NavLiquidEdgePainter` / `_NavOuterShadowPainter` 绘制；生效时模糊系数收至 0.15（σ≈2.82）、填充浅色 0.18–0.26 / 深色 0.10–0.18、白描边收轻（`scale: 0.35`）。首页功能区密集磁贴仍用 `AppTileSurface` 纯亚克力，不做逐卡折射。无用户开关，shader 未就绪 / 后端不支持时自动退回纯磨砂（模糊系数 1.0 即 σ≈18.8、填充 0.18–0.26、描边 scale 1.0）。
- **转场**：只走 `pageTransitionsTheme`，**不加** per-route `pageBuilder` 且须显式 `reverseCurve`；不得重新引入点阵 / 矩阵 / 流光动画；动效取 `AppMotion`，尊重系统「移除动画」。
- **我的页**：不显示身份数字（副标题只写「嘉兴大学」；水印已删勿重新引入）。
- **Segment**：`SegmentedButton` 统一由 `ThemeData.segmentedButtonTheme` 给出（圆角 11、无外框 / 段间线、命中区 ≥48），新调用点勿各写 `ButtonStyle`。
- **首页功能区**：`lib/features/home/function_zone/`，入口元数据 `feature_entry_catalog.dart`；每个入口**必带** `category`；微生活 / 校务服务经 `CampusActionRegistry` + `external-webview`。
- **流体壁纸**：`home_fluid_background.dart`，默认开、`shaderFps` 60、`renderScale` 0.3、不依赖壁纸；转场 / 后台 / 遮挡 / 滚动中 / 滚出视口 /「移除动画」让路，挂 `scrollController` 时闲置按 `scrollBoostFps`（默认 15）降频；实例共用一份静态时钟，**不得改回 `Ticker`**。
- **节假日**：`china_public_holidays.dart` 静态表，**每年 11 月手动追加次年**、表外年份不猜测；Hero 只 kicker + 大字，**不写复课日期**。
- **认证分层**：CAS 走 `CasAuthBroker`（`CasSession.ensure`；资源 URL 用 `getResource`，**不能传 `ensure`**）+ `CasRoutedAccess`；教务走 `ZhengfangAuth` + `AcademicAuthGuard`；全局 `ZhengfangAuth.mode` 只在网关 / 会话校验证实有效后才切换；登录页 / 过期判定唯一实现 `lib/core/auth/login_page_detection.dart`。`isLoggedIn` 必须会话 active 且账号非空；身份读 `verifiedAccount`/`verifiedStudentId`；不得把未知 CAS Cookie 写成登录成功。
- **第二课堂**：`SecondClassroomAuth` 独立 CAS ticket（`CasService.secondClassroom`，service 必须 `/dekt/`，不能 `/dekt/wx/index`）；API 用 `unifiedAuthDio`，不进正方 jar；只清 `twdekt` host-only `SESSION`，不调用全局 CAS 校验 / 登出；详情报名状态三态 `sfbm`/`hdbm`，`mobile/search.sfbm` 不可信；微信仅降级，**禁止自动报名**。契约 `docs/second-classroom-cas-auth.md`。
- **代理 / 选路**：`ignoreSystemProxy=true` 只让 Dart HttpClient `DIRECT`，WebView 也经 `WebViewDirectRoute` 直连；代理回退唯一实现 `proxy_fallback.dart`，**不要复制**；按 origin 用 `ConnectModeResolver.resolve` 选路，**不读**全局 `ZhengfangAuth.mode`；3xx 改道同源 WebVPN = **选路过期**：只重试，失败**绝不撤销会话**、回滚模式、保留旧数据。
- **epay100**：`epay100_gateway.dart`（隐藏 WebView RPC，电费 / 付款码 / 校园卡）；会话绑账号 + epoch，登出 / 换号即销毁并定向清 token（**不清全局 Cookie**），旧 epoch 迟到结果拒绝，**禁止原生 dio 直连**。
- **缓存**：`lib/core/cache/` 只缓存归类幂等资源，**认证交换与 mutation 永不缓存**；私有缓存（成绩 / 考试 15 分钟、校园卡 5 分钟）固定 key + owner + `sessionRevision`；`CampusRefreshCoordinator` 仅前台，busy / 瞬时失败不撤销身份、未知响应不覆盖旧数据。
- **自动登录**：前后台均可（4 / 6 位验证码，每张验证码只 OCR 一次；OCR 未识别或验证码被服务端明确拒绝时**最多换一张新验证码重试一次**，密码/网络/协议错误不重试；明确身份错误 3 次暂停）。**后台允许**（用户已授权，勿再当「后台不登录」约束），但必须经 `background_session_gate.dart` 申领、前台心跳让位、owner/epoch 归属、`automaticEligibility` 裁决、不清全局 Cookie；通知恢复、桌面组件、第二课堂后台统一经 `lib/core/auth/background_auth_run.dart`（`BackgroundAuthRun`：申领 + 让位 + 预算 100s + 8s 硬兜底 + epoch 钉住 + release），电费后台只读不申领；跨 isolate `PersistCookieJar` 竞争**未消除，不得宣称安全**。
- **课表**：`ScheduleService` 仅主课表 POST 用 guard；缓存须已验证正方 owner，迟到结果不得覆盖新会话；只读 POST 有界再查询未做幂等性设备验证。特定日期编辑 UI：长按本周课程块进编辑模式（共享 ticker 抖动 / `AppMotion.reduced` 改描边高亮；非本周灰块不参与），拖拽改期 + `schedule_course_edit_sheet` + 快捷回退统一经 `buildCourseEditOverride` 写 `ScheduleDateOverride`；坑与测试要点见 `@docs/agents/features.md` §3。
- **日历同步**：`lib/core/calendar/`，**默认关闭仅前台**；归属标记只含随机 opaqueId；提醒默认 20 分钟（`CalendarReminderSettings`）；清理只删三元组命中自有事件，**绝不 `clearAll`**、绝不按标题匹配；设备 provider gate 未完成，**不得宣称已上线**。
- **日历遗留清理 (#48)**：只读 `listOwnedEventCalendars` / `scanOwnedEvents` + 控制层 `scanLegacyOwnedEvents` / `cleanupLegacyOwnedEvents` + drain 钩子；关闭开关改为**扫描 → 预览 → 确认**，只删核验过的 `(calendarId, opaqueId, eventId)`；`isDeletable == (writable == true)`；删不掉的只给手动指引，**不承诺** App 内可删。
- **集成测试（破坏性）**：`flutter test integration_test/...` 与 `flutter drive` 默认**卸载并清空数据**，`--no-uninstall` 不可靠；只在**专用可丢弃 AVD** 跑，绝不在保数据设备跑；手动验收前 `flutter build apk --debug --target lib/main.dart`，用 `adb install -r -t`，**不要** `flutter run`。
- **模拟器验收（强制）**：用户可见 / 原生 / Android 系统 / 流畅度改动，宣布完成或发版前**必须**在 `jxu_test` 用正常入口包实走：`emulator_zh.ps1` → `flutter build apk --debug --target lib/main.dart` → `adb -s emulator-5554 install -r -t` → adb 操作 + 截图 / logcat 核对并汇报所见。**不得**以「未启动 / 未测试」收尾；**未验不得宣称完成**；「真机未验证」不能代替。
- **通知同步**：`lib/core/notice/`（`NoticeSyncService.sync` 唯一入口）；详情 `/notice-detail` 结构不认识 fail closed；站内搜索不缓存、不记录关键词。
- **受保护 WebView**：**绝不**把 CAS H5 登录页交给用户（一律取消并切原生 `AuthRequiredView`）；bounce 至多重试一次且**不得清全局 CAS 会话**；快速填充仅教务；下载经 `SystemDownloader`，POST / blob 不支持。
- **教务 H5 入口**：硬限 `jwzx.zjxu.edu.cn/jwglxt/xtgl/index_initMenu.html`、`jsdm` ∈ {xs, query}，全程 fail closed，直连 → WebVPN 最多一次且只重放 GET。**never mutate `ZhengfangAuth.mode`, never `markLoggedOut`/log out, never clear unified CAS CookieJar, never bypass TLS**；登出不调 `logoutWebVpn()`（会 `deleteAll()` CookieJar）。
- **学业进度**（并入成绩页）：`/academic-progress` 分段保留，首次可见才构建；GPA 取教务原文；原生替代 N105515，全程 guard、fail closed。
- **AI 导出**：`lib/features/ai_export/` **只依赖 core/shared**；**只输出 Markdown**；背景说明**不编造**换算表；**导出页永不自动登录**；账号切换 / 登出立即清空；「已报名 ≠ 已签到 ≠ 已认定学时」。
- **体测**：原生解析；`CasAuthBroker.getResource`（资源 URL 不进 `ensure`），bounce 只重试一次、不清全局会话。
- **平台通道**：9 个原生通道（wechat/shortcut/deeplink/widget/download/system_settings/calendar_sync/app_update/app_icon）由 `MainActivity.configureFlutterEngine` 注册；`captcha_ocr` 是本地插件、由 `GeneratedPluginRegistrant` 注册、**不在** `MainActivity`；`calendar_sync` 仅前台。Dart 侧必须降级 `MissingPluginException`/`PlatformException`（`safe_invoke.dart`）；`WechatLauncher.openUrl` 返回值只代表 intent 已发出；桌面图标走 `app_icon` 通道按 `<activity-alias>` 动态切换（`AppIconSwitcher`），样式偏好经 `resolveAppIconLauncherAlias` 映射到固定 manifest alias（4 款固定风格，深浅靠 `drawable-night`/`values-night` 资源限定符），通道失败只降级日志、不影响设置页状态；**坑：前台禁用启动当前任务的 launcher alias 会被 HyperOS 退回桌面，切换必须排队到 `Activity.onStop`（`AppIconChannelHandler.onActivityStopped`）执行，运行时不得随主题模式翻转 alias**。
- **应用内更新**：只做完整 APK（受管下载 + 归属对账 + 包名 / 签名 / versionCode / ABI 校验 + 窄 FileProvider），**绝不静默安装**；不接增量热更新。原生显式状态机（`AppUpdateMachine`，Dart 只发命令），契约 `docs/in-app-update-state-machine.md`；双线路 R2/EdgeOne 自动回退、换线从零重下不拼接。坑：FileProvider `Downloads` vs `Download` 写错则安装器从不拉起。回归 `python tools/update_native_tests/run.py`。
- **桌面组件**：三固定尺寸 provider 共用 `CampusWidgetRenderer`；`requestPin` 返回 `requested|unsupported|rejected|error`；后台每 3 小时刷新并推送，电费只读缓存，前台让位。
- **验证码 OCR**：ddddocr `common_old_alnum.ort` + 精简 ONNX Runtime `1.30.0`（**只能加载 `.ort`**，本地 Maven AAR，AGP 9 **勿改回** `files(*.aar)`）；重编走 `tools/ocr_slim/`：`make_variants.py` → `ocr_eval.py` → `build_ort_minimal_aar.sh`；换模型必须同步 `required_operators_and_types.config` 并重编 AAR；门面歧义 / 超时 / 缺失一律 `null`，**不得猜测**；**release 必须保留 R8 keep 规则**，**不得删除或放松**。
- **Android**：Gradle `9.3.1`/AGP `9.1.0`/Kotlin `2.4.0`（`settings.gradle.kts` 固定，插件 lockstep），minSdk `24`；AGP 9 KGP 兼容（`builtInKotlin=false`/`newDsl=false`）；debug/profile 用 `.dev` 后缀，release 身份与签名不变。
- **性能诊断**（仅仪器化）：`lib/core/perf/`，**只在显式 `start()` 后**注册，默认关闭（`--dart-define=JXU_PERF_DIAGNOSTICS=true`）；上限 5000 帧 / 60 秒；**无自动持久化**；**采集中禁用导出 / 复制**；真机 120 Hz 未测，**不宣称**达标。
- **已退役**：Firebase 推送（**勿重新引入**）；其余见 `@docs/agents/features.md` §11。
- **Flutter agent 插件**：优先 widget-test/preview/layout 类插件与 Dart/Flutter MCP；**不要**盲目套用仓库 setup skills（路由 `go_router`、网络 `dio`），`flutter-use-http-package` 与架构重写需显式任务。
- **定时契约**：电费兜底首次 15 分钟、后续每 8 小时，每日 8 点提醒不变；二课成功 5 分钟内不重复、手动不节流；测活结果 `whenIdle()` 后应用。

## 关键依赖速记

`go_router` / `dio` + `cookie_jar` / `flutter_secure_storage` / `pointycastle` / `flutter_inappwebview` / `html` / `shared_preferences` / `workmanager` / `share_plus`（系统分享，精确 `12.0.2`）。OCR 插件 `campus_captcha_ocr` 为 `packages/` 下 path 依赖、仅 Android。完整依赖表见 `@docs/agents/project-structure.md`。

## 逆向工程 MCP 优先级（速记）

P0 = **Chrome DevTools MCP**（抓包、逆向 JS 加密、Cookie/Session）；P1 = Flutter DevTools。涉及教务页面 / 登录态 / Cookie 时，**必须**直接用 Chrome DevTools MCP 抓真实页面与网络数据，**不要**用 `webfetch`、网页摘要或搜索结果替代（除非用户明确允许）。完整工作流见 `@docs/agents/reverse-engineering.md`。

## Subagent orchestration

Non-trivial 任务以编排为主。

- **派发**：≥2 条独立工作流即主动派发；并行优先；能干净拆出去的**不要**留主 agent；宽任务先分解；优先 3–6 个聚焦 subagent；可再分时允许继续派生。
- **成本路由（强制）**：编排者用昂贵前沿模型（如 GPT-5.6 Sol）时，每个 subagent **必须**显式用较小模型（如 `gpt-5.6-luna`）；除用户明确要求，**不得**继承昂贵模型。Claude Code 编排：subagent 用 **Sonnet 5.5（`claude-sonnet-5-5`）high effort**；**不要**用别名 `model: "sonnet"`（解析成 Sonnet 5）；未加载就在主 agent 做。
- **任务边界**：每个委派任务必须含 ①精确目标 ②相关文件 / 目录 ③约束与架构上下文 ④预期交付物 ⑤验收标准 ⑥明确边界（**不得**修改什么）。**不要**下发 "investigate this" / "improve the code" 这类模糊任务；职责必须可分离。
- **并行**：独立任务同时启动，**不要**等一个完成再开下一个；不同 agent 拥有不同文件 / 模块，可能重叠用 worktree 隔离，**避免**多个 agent 改同一文件。
- **主 agent**：分解 → 派发 → 监控 → 解冲突 → 综合 → 集成验证；**不要**重复 subagent 已承担的工作。
- **验证**：实质变更后派新 reviewer/tester subagent 独立验证，检查测试、回归、架构与需求，修复后再宣布完成。

## Agent Workflow Checklist

1. 先读相关文件（`routes.dart`、feature 页 / service、core auth/network）。
2. 最小改动，与邻近代码风格一致。
3. 结构变更后跑 `python tools/test_diagnostics.py`；可能影响 CI 时跑 `.\tools\ci_test.ps1 -SkipFullTest`。
4. Dart 改动后跑 `flutter analyze`。
5. 相关测试：迭代期 `python tools/test_affected.py`（只跑 import 图触达改动的测试）；全量 `flutter test`（默认并发，经 `test/flutter_test_config.dart` 每进程隔离）；发版 / CI 入口 `.\tools\ci_test.ps1 -WithCoverage`。
6. 未经要求**不要**引入新状态管理框架。
7. **不要**改生成物（`build/`、`.dart_tool/`、生成平台文件）。
8. 声明完成或发版前，用户可见 / 原生 / Android 系统改动必须在 `jxu_test` 模拟器实走并汇报所见；**不得**以未测试或「真机未验证」代替。

## AGENTS.md 维护约束

**发生以下重大变更时必须更新本文件：**

1. 仓库结构：`lib/features/` 模块、`lib/core/` 服务、`lib/shared/widgets/` 共享组件、`lib/app/` 架构的新增 / 删除 / 重命名。
2. 依赖：`pubspec.yaml` 核心依赖新增 / 删除 / 升级（影响 API、加密、WebView 等）；新增 / 删除平台通道。
3. 认证 / 授权：新增或替换登录方式；新增 / 删除 API 域名或 WebVPN 路由；加密算法变更。
4. 架构模式：引入新的状态管理 / 路由 / 网络请求方案。
5. CI / 测试排障：`.github/workflows/`、`tools/ci_test.ps1`、`tools/test_diagnostics.py` 的新增 / 删除 / 重命名；规则、阻断条件或报告产物调整；影响测试基线 / 排障 / CI 入口的新规范。
6. 渐进式加载结构：`docs/agents/` 拆分文档新增 / 删除 / 重命名；本文件索引、加载策略或 orchestration 契约调整。

更新本文件后应同步更新 `docs/design-guidelines.md`（如存在）；`docs/agents/*.md` 与本文件同属一个维护单元，须同步更新并核对索引仍准确。

## 验证状态

- **已验收**：更新安装链路 / FileProvider（`jxu_test` A/B）、R2 服务端、离线 OCR（CAS 100% / 正方 99.5%）。
- **未验收（不得宣称完成）**：真机 / OEM（MIUI）/ arm64、通知中转、权限拒授、真实联网下载、日历 provider、教务 / 通知 / 学业进度 / AI 导出 / 体测 / 教务 H5、OCR 真机与在线登录、真机 120 Hz、桌面组件过期重登、跨 isolate CookieJar 竞争。
