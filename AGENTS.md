# AGENTS.md

Guidance for agentic coding assistants working in this repository.

> **渐进式加载（Progressive Loading）**：本文件只保留「常驻快照 + 行为契约」。领域细节已拆分到 `docs/agents/`，按下表场景按需加载对应文档，不要默认全文通读。拆分文档与本文件同属一个维护单元，同步约束见文末「AGENTS.md 维护约束」。

## 拆分文档索引（按需加载）

| 任务场景 | 按需加载 |
|---|---|
| 找文件 / 加依赖 / 改仓库结构 | `@docs/agents/project-structure.md` |
| 跑构建 / 运行 / 测试 / 打包 / 模拟器 / 预览渲染 | `@docs/agents/build-and-run.md` |
| 写或改 Dart 代码（风格 / 命名 / Widget / 路由） | `@docs/agents/code-style.md` |
| 调用/新增原生平台通道（微信 / 快捷方式 / 下载 / 系统设置 / 验证码 OCR） | `@docs/agents/platform-channels.md` |
| 触碰网络、登录、Cookie、凭据、教务接口 | `@docs/agents/networking-auth-security.md` |
| 功能侧叙述与共享契约（UI 设计系统 / 缓存 / 课表 / 课表日历同步 / 校园卡电费 / 教务处通知 / 体测 / 共享 helper 清单） | `@docs/agents/features.md` |
| 逆向教务系统 / 抓包 / 新增教务接口 | `@docs/agents/reverse-engineering.md` |
| 加日志 / 处理错误 / 回避常见坑 | `@docs/agents/logging-errors.md` |
| 写测试 / 跑测试 / 改 CI / 排障规则 | `@docs/agents/testing.md` |
| 升级 Flutter / Dart SDK、调整工具链版本基线、依赖大版本跟进 | `@docs/agents/sdk-upgrade.md` |
| 性能诊断仪器化（帧时采集 / 开关 / 导出 / 诚实边界） | `docs/performance-diagnostics.md`（仓库 `docs/` 根目录，非 `docs/agents/`） |
| 模拟器冷启动前三秒 / 我的→设置 Timeline 对比 | `docs/emulator-performance-workflow.md`（显式 serial、保数据安装、启动 trace、固定操作窗口） |
| APK 双源分发（R2 + EdgeOne）/ Cloudflare 配置 / 发布上传 | `docs/r2-apk-distribution.md`、`docs/in-app-update.md` §6 |
| 历史提交审计摘要与完整日志 | `@docs/audit-log.md` |

## Project Snapshot

> 每条只保留「是什么 + 硬不变量 + 指针」；完整叙述与「未验证」边界见指针文档。

- App: **嘉兴大学 (JXU-CampusHub)**, a Flutter campus hub for 嘉兴大学. Version: `0.11.8+54`. Stack: Flutter + Dart 3 (SDK ^3.13.0) + Material 3 + `go_router` + `dio`.
- Current local toolchain baseline: Flutter `3.47.2`, Dart `3.13.2`, Java `17`; this development machine uses `D:\flutter` as the Flutter SDK and `D:\Android\Sdk` as the Android SDK. `android/local.properties` is machine-local and must point to the paths actually installed on the current machine.
- Android emulator startup: from the repository root run `pwsh -File .\tools\emulator_zh.ps1`; it auto-detects the SDK and the first local AVD (`jxu_test` on the current machine), prefers an online physical device, wakes an online emulator, restores the native Windows `- □ X` caption buttons, applies China Standard Time, and re-calibrates the guest clock against the host (Quick Boot restores a stale clock and `auto_time` is off, which makes `*.zjxu.edu.cn` certs read as 「尚未生效」and breaks all CAS/教务 TLS). Pass `-EmulatorName "<AVD name>"` to select an AVD explicitly, then run `flutter run`. If Quick Boot restores a visible but unresponsive emulator, use `-ColdBoot` once; it keeps app data.
- Network limitation (updated): 本机模拟器已实测可连校园网并取到 CAS 与正方验证码，但「验证码可获取」≠ 全部校园服务可用：CAS/教务业务、校园卡、电费、后台同步仍须**逐目标确认连通性**，不得从验证码可得推断整体可用；端到端验收仍建议在校园网或 VPN 机器复核（`@docs/agents/build-and-run.md`）。
- Architecture / State: feature-first modules under `lib/features/`; Flutter local state only (`StatefulWidget` + `setState`), no Provider/Bloc/Riverpod. Layering `app → features → core/shared`（`core/`、`shared/` 不得 import `app/` 或 `features/`，同级 feature 不互相 import），由 `test/structure/import_layering_test.dart` 强制，`_allowedFeatureEdges` 只许减不许增（`@docs/agents/code-style.md`「Layering」）。共享 helper 先复用，清单见 `@docs/agents/features.md` §10：`lib/core/academic/*`（教务模型 / `AcademicRequestException` / `postZhengfangQuery` / `buildEffectiveWeekCourses`）、`core/async`（`runIsolated` / `SerialQueue` / `Debouncer`）、`core/platform/safe_invoke.dart`、`core/storage/atomic_json_file.dart`、`core/network/cancel_token_x.dart`、`core/network/webview_direct_route.dart`、`core/notice/jwc_html_fetch.dart`、`core/actions/pending_action_inbox.dart`、`core/calendar/calendar_legacy_cleanup.dart`、`test/helpers/fake_inappwebview.dart`、`test/helpers/fake_calendar_sync_native.dart`、`tools/check_release_workflow.py`。
- Routing: centralized in `lib/app/routes.dart`, navigate via `context.pushNamed(...)`. Pushed top-level routes MUST use the `_appRoute` helper (explicit `MaterialPage`) — plain `builder:` routes get `NoTransitionPage` from go_router 18 and lose the global page transition; shell branch roots keep plain `builder:`. `RouteActionTarget(routeName, extra:)` 的 `extra` 由 `AppActionDispatcher` / 快捷方式冷启动挂起分支透传（`@docs/agents/code-style.md`）。
- Theme / UI: Material 3 seed theme in `lib/app/theme.dart` (light/dark follows system); Apple shell + Swiss content, bundled Inter Latin subset only (never bundle a CJK font or license-restricted fonts). Use `context.appText` (`AppTypography`) instead of `TextStyle(fontSize:)`, `AppFeedback` instead of raw `showSnackBar`/`showDialog`/`showModalBottomSheet`, `AppDropdown` for selectors, `InfoPopoverButton` (`lib/shared/widgets/info_popover_button.dart`) for row explanations instead of always-on subtitles (place it beside `PlainListRow`, not in `trailing`); `test/structure/design_ratchet_test.dart` 只许减不许增（基线勿手改）；内容区域**禁止装饰性分割线**（`Divider` / `VerticalDivider` / 手工 1px 容器细条；分组改用留白 / 层级 / 对齐 / 背景分区），由 `test/structure/decorative_dividers_test.dart` + `tools/architecture/check_decorative_dividers.dart` 默认拦截已证明的 API widget 细线形态（**有界覆盖**，非「任何一条线」；规范仍禁止一切装饰性分隔线）、仅放行带理由且**当前仍命中**的窄豁免（见 `docs/design-guidelines.md` §1.2、`docs/decorative-divider-audit.md`）。Shell = `AppShellPage` + `AppShellBranchContainer`（新分支叠在旧分支之上渐入，**绝不**整壳淡入；同级分支切换**只淡入不位移**）。Surface 亚克力**始终开启**（无用户开关），`AppTileSurface` 真实模糊（非 `bounded`，`BackdropFilter.grouped`，宿主页须包 `BackdropGroup` 共用一次背景读取；磨砂配方 = 模糊 + 乳白雾（浅 18% / 深 6%）+ 白亮边 + `lib/shared/widgets/frost_grain.dart` 平铺的**稀疏闪粉**贴图 `assets/textures/frost_grain_peaks.png`（512×512 灰度+alpha 白色细小闪点（约 1–3 dp，覆盖 ≈ 4%）；`DecorationImage` scale 2 + 显式 `fit: BoxFit.none`（缺省 `scaleDown` 会按组件短边缩小闪点）→ **256 逻辑 dp** 平铺周期、**与 DPR 和组件尺寸无关**；深色档 opacity 0.55 / 浅色档 0.90；**静态，无动画 / 定时器 / 逐帧生成**；用于磁贴 / 顶栏 / `GlassContainer`；**闪粉层有用户开关**：个性化 → 效果 →「磨砂闪粉」，`GlassStyleController.frostGrainEnabled`（**默认关**，键 `frost_grain_enabled_v1`，首帧前由 `AppBootstrapController` 恢复），只去掉贴图层、模糊 / 雾 / 描边不变，三处调用点统一监听 `GlassStyleController.surfaceChanged`）——**旧实现（64×64 逐像素白/黑噪点、运行时 PNG 编码、scale 3 ≈ 21dp 周期）已删除、勿恢复**；贴图由 `tools/materials/generate_frost_grain.py`（纯标准库、确定性）离线生成，Pulse 的 5.2s 反相位呼吸**未实现**（baseline-gated，等 #49 真实基线；见 `docs/sparse-acrylic-grain.md`）；滤镜统一经 `acrylicBackdropFilter`，提饱和只在非 bounded 磁贴上，参数在 `core/theme/surface_material.dart`），`PlainListGroup` 只复用填充色 + squircle 配方、**不模糊**壁纸（以代码为准）；页面转场只走 `pageTransitionsTheme`，**不加** per-route `pageBuilder`，且须显式 `reverseCurve`；不得重新引入点阵 / 矩阵 / 流光动画；动效节奏统一取 `AppMotion`（`app_design_tokens.dart`），尊重系统「移除动画」。我的页不显示任何身份数字（副标题只写「嘉兴大学」；v0.9.3 已删除全屏身份水印，勿重新引入）。短选项分段（`SegmentedButton`）外观统一由 `ThemeData.segmentedButtonTheme`（`AppThemeBuilder._segmentedButtonTheme`，浅/深各一）给出：圆角 11、无外框/无段间分隔线、轨道 + 亮滑块（浅 `surfaceContainerHighest`/`surfaceContainerLowest`，深 `surfaceContainerHigh`/最高面阶叠 16% 前景）、命中区保持 ≥48；新调用点勿再各写大段 `ButtonStyle`，完整契约见 `@docs/agents/features.md` §1 与 `docs/segmented-control-style.md`。详见 `@docs/agents/features.md` §1。
- Feature Hub: service entry metadata is defined in `lib/core/config/feature_entry_catalog.dart`; 微生活 / 校务服务不再有独立页面，统一经 `CampusActionRegistry` + `external-webview`（`@docs/agents/features.md` §7、§11）。首页功能区（`lib/features/home/function_zone/`）= 搜索框（`AppTileSurface` 卡面）+「常用」分组（置顶 / 高频 / 兜底，只是快捷方式）+ 按 `FeatureEntryCategory` 固定分类，每个入口必带 `category`（可带 `keywords`），是亚克力磁贴而非无框小格子（`@docs/agents/features.md` §1.6）。
- Fluid shader wallpaper: `lib/core/theme/widgets/home_fluid_background.dart`（取代旧的 glass 滤镜实现与多模式枚举），默认开、帧率档位可调（`shaderFps`，默认 60），低分辨率渲染（`renderScale` 0.5），**不依赖壁纸**（未设壁纸按主题色；设了则替换壁纸画面），Apple 式液态渐变；转场（`PageTransitionActivity`，带看门狗）/ 后台 / 被遮挡 / 系统「移除动画」时让路；主页与「我的」所有实例共用**一份静态时钟**（同帧只推进一次，切 tab 不跳相位）；不得改回 `Ticker` 出帧。仅有模拟器数据，**未做真机功耗 / 发热验证**（`@docs/agents/features.md` §1.5）。
- Home holiday state: `lib/core/semester/china_public_holidays.dart` 静态表（**每年 11 月发布后手动追加次年**，表外年份不猜测）+ 课表推断停课日 → `HomeHeroKind.holiday`：Hero 只有 kicker + 轻松大字（`headlineLarge` 32），**不写复课日期**；Today 段落不预览之后的课；明天有课才回到「下一节课」；环境行为「第 N 周 · 10月2日 周五」（周次在前）；「今日全部课程」只决定行数上限（6 / 3），已结束的课两种模式都不显示（`@docs/agents/features.md` §3）。
- Auth layering: CAS 业务走 `lib/core/auth/cas_auth_broker.dart`（`CasService` 注册表 + `CasSession.ensure` + 资源 URL 用 `CasAuthBroker.getResource`，**资源 URL 不是 service、不能传给 `ensure`**）与选路统一入口 `lib/core/auth/cas_routed_access.dart`（`CasRoutedAccess.prepare` / `withRecoverOnce`，不碰全局 mode）；教务（正方）走 `ZhengfangAuth + AcademicAuthGuard`；全局 `ZhengfangAuth.mode` 只在网关 / 会话校验证实有效后才切换；登录页 / 过期判定唯一实现 `lib/core/auth/login_page_detection.dart`。`UnifiedAuthService.isLoggedIn` 必须会话 active 且账号非空，身份统一读 `UnifiedAuthService.verifiedAccount` / `ZhengfangAuth.verifiedStudentId`；不得把未知 CAS Cookie 写成登录成功。见 `@docs/agents/networking-auth-security.md`。
- Proxy/routing: `ignoreSystemProxy=true` 只让 Dart `HttpClient` 强制 `DIRECT`（不绕过手机 VPN/TUN、不作用于 WebView；例外：`main.dart` 启动 `WebViewDirectRoute.instance.startGlobal()`，`ignoreSystemProxy=true`（默认）期间经 `ProxyController` 进程级 `direct://` 让本 App 全部 WebView 也强制直连（即使系统开了代理；关闭该设置即恢复跟随系统代理；只影响本 App；未做设备验证））；代理回退唯一实现 `lib/core/network/proxy_fallback.dart`，不要复制；直连/WebVPN 按目标 origin 经 `ConnectModeResolver.resolve(targetUrl:)` 选路，不读全局 `ZhengfangAuth.mode`（同上文档）；教务请求被 3xx 改道到同一来源的 WebVPN 包装（`AcademicAuthGuard.isRouteMovedResponse`）视为**选路过期而非登录过期**：只重新选路重试，失败**绝不撤销会话**、回滚被切换的全局模式并保留旧数据（`docs/smart-routing-design.md` 只落地 guard 部分，其余仍是草案，未做设备验收）。
- epay100 gateway: `lib/core/epay100/epay100_gateway.dart`（隐藏 WebView 发 RPC；电费 / 付款码 / 校园卡余额共用）；会话绑定统一认证账号 + auth-epoch，登出/换号即销毁并定向清 epay token（**不清全局 Cookie**），旧 epoch 迟到结果拒绝，**禁止原生 dio 直连**；旧 `epay_electricity_gateway.dart` shim 已删。协议 `docs/dorm-electricity-epay100-api.md`；校园卡细节 `@docs/agents/features.md` §5。
- Cache / foreground refresh: `lib/core/cache/`（`CachePolicy` + `CachedResource` + `JsonCacheStore`）只缓存明确归类的幂等资源，**认证交换与 mutation 永不缓存**；私有缓存（成绩/考试 15 分钟、校园卡 5 分钟）固定 storage key + owner 元数据，按当前账号校验、`sessionRevision` 丢弃迟到结果；`CampusRefreshCoordinator` 仅主引擎前台刷新，busy/瞬时失败不撤销身份、未知响应不覆盖旧数据（`@docs/agents/features.md` §2）。
- Auth automation: 前台与后台都可自动登录（CAS 验证码 4 位 / 正方 6 位，本地 OCR 每 challenge 只试一次，明确身份错误累计 3 次才暂停自动恢复；教务验证码人工/自动分通道）。**后台（WorkManager）允许自动登录**（CAS 与正方都可以，用户已明确授权，不要再把「后台不登录」当约束），但必须守住：经 `background_session_gate.dart` 申领、前台心跳新鲜则让位、owner/epoch 归属（只认真实提交 receipt）、`automaticEligibility` 资格裁决（明确身份错误累计 3 次暂停 / 冷却 / opt-in / 账号一致）、不清全局 Cookie。现有通知任务经 `background_cas_recovery.dart` 恢复 CAS；新增桌面组件 3 小时任务在 `app/campus_widget_background.dart` 经 `BackgroundAuthContext` 接入 CAS / 正方自动登录，guard 与 WebVPN 嵌套登录共享申领与取消；通知恢复、桌面组件、第二课堂后台统一经 `lib/core/auth/background_auth_run.dart`（`BackgroundAuthRun`：申领 + 让位 + 预算 100s + 8s 硬兜底 + epoch 钉住 + release），电费后台只读不申领。快照只接受本轮起始 epoch 或真实 receipt，返回前台重载两域身份与缓存。跨 isolate `PersistCookieJar` 竞争只被收窄、未被消除，不得宣称已安全；通知 CAS 过期恢复仅模拟器验证过一次，未覆盖真机 / 多次 / 竞争 / 「无法恢复 → 本地提醒」路径（`@docs/agents/networking-auth-security.md`）。
- Schedule: `ScheduleService` 仅主课表 POST 用 `AcademicAuthGuard`，课表缓存（含首页投影）须有当前已验证正方 owner 才展示，迟到结果不得覆盖新会话；只读课表 POST 的有界再查询**未做**服务端幂等性设备验证（`@docs/agents/features.md` §3）。
- Course calendar sync: `lib/core/calendar/` + `lib/app/calendar_*`，默认关闭、**仅前台**（不进 WorkManager、不后台登录）；归属标记（CUSTOM_APP_URI）只含随机 opaqueId、不含学号/课名/业务键（事件标题 / 地点本身就是课程名与教室，会写入系统日历）；课前提醒提前量默认 20 分钟、经 `CalendarReminderSettings` 单整数持久化（设置页下拉调整，改动只在前台触发下一轮 diff 按新值 upsert 已归属事件，关闭/未登录/非前台仍零写入）；仅真正换号（已验证学号不同）才暂停并保留旧事件，教务登出/过期/未恢复只进入不落盘的「等待身份」、不暂停，清理只删三元组命中的自有事件并如实报告残留，**绝不 `clearAll`**。设备 provider 端到端 gate 未完成，**不得宣称已上线**；`integration_test/calendar_sync_provider_test.dart` 只是合成契约自检（`@docs/agents/features.md` §4、`platform-channels.md`）。**遗留清理（Issue #48）**：既有 `calendar_sync` 通道新增**只读**方法 `listOwnedEventCalendars` / `scanOwnedEvents`；控制层新增 `scanLegacyOwnedEvents` / `cleanupLegacyOwnedEvents` / `dismissLegacyCleanupPreview`（DTO 在 `lib/core/calendar/calendar_legacy_cleanup.dart`，由 `calendar_sync_control.dart` re-export）与清理前 drain 钩子 `setBeforeCleanupDrain`（协调器 `stopAndDrainForCleanup`）；P1 根因守卫 C1（插入前只读扫描拒绝未记账自有事件）/ C2（换日历开启 `blockedByCleanup`）/ C3（保留写入前不删除顺序）。设置页「课表日历」开关关闭改为**只读扫描 → 预览 → 用户确认**（`CalendarLegacyCleanupPreviewSheet`），只删重新核验的精确 `(calendarId, opaqueId, eventId)`，绝不 `clearAll`、绝不按标题匹配。只读 / 归属未知日历上的遗留**本应用删不掉**：预览只如实给手动处理指引（系统日历 / 恢复可写权限 / 日历提供方；未知则「重新授权或确认日历可访问后，再扫描」）并保持同步关闭，**不承诺** App 内可删。core 修复（跟随提交 `461f324`，公共 API 不变）后 `isDeletable == (writable == true)`（`false` / `null` 不可删）、不完整预览保持 `cleanupPending` + typed `failures`、仅同代原子提交且 `store.clear()` 成功才 `complete`。原生 debug 构建与全量单测已通过（core 阶段 `output/issue48/core-cleanup/raw/21,22,23`），但设备 provider 端到端 gate 仍未完成；契约见 `docs/calendar-orphan-cleanup-contract.md`、UI 见 `docs/calendar-legacy-cleanup-ui.md`。
- 设备集成测试纪律（破坏性）：`flutter test integration_test/...` 默认结束时**卸载被测应用并清空私有数据**，`--no-uninstall` 不覆盖安装失败回退且可能留下测试入口 APK（`.dev` 黑屏）；`flutter drive` 同样默认卸载。只在**专用可丢弃 AVD** 上运行，绝不在需保数据设备上跑；手动验收前须 `flutter build apk --debug --target lib/main.dart` 重建正常包，保数据设备用 `adb -s <device> install -r -t`，不要 `flutter run`。认证 / OCR 测试与插件独立检查入口见 `@docs/agents/testing.md`。
- **模拟器验收（强制，2026-10-15）**：凡改动涉及用户可见行为、原生平台通道或 Android 系统交互（安装器 / FileProvider / 通知 / 日历 Provider / WorkManager / 权限 / 下载）、页面流畅度，宣布完成或发版前**必须**在本机 `jxu_test` 模拟器上用正常入口包实际走一遍关键路径：`pwsh -File .\tools\emulator_zh.ps1` → `flutter build apk --debug`（或 `--profile`）`--target lib/main.dart` → `adb -s emulator-5554 install -r -t <apk>` → 用 adb 操作 + 截图 / `logcat` / 应用日志核对结果，汇报里写明走了哪些步骤、看到了什么。**模拟器没起就先起**（`emulator_zh.ps1`），不得以「模拟器未启动 / 未测试」收尾；**没在模拟器上验证过就不得宣称完成或发版**。**「真机未验证」不能代替模拟器验证**，只用于列出模拟器本身覆盖不到的差异（ARM ABI、真实 GPU / 120 Hz / 功耗、MIUI 等 OEM 拦截）。反例：v0.11.0–v0.11.1 应用内更新因 FileProvider 路径（`Downloads` vs `Download`）写错，安装器从未拉起，在 x86_64 模拟器上点一次「安装更新」即可复现，却两次发版都只写了「真机未验证」。细则见 `@docs/agents/testing.md`「模拟器验收」。
- Notice sync: 教务处通知闭环在 `lib/core/notice/`（`NoticeSyncService.sync(trigger)` 唯一入口 + `NoticeSyncStore`，抓取经 `CasAuthBroker.getResource`，三个服务共用 `jwc_html_fetch.dart`），`features/notice/` 只剩 UI 与 `notice_background.dart`；含详情原生阅读页（`/notice-detail`，结构不认识 fail closed 为原网页）与站内全文搜索（`sousuo.jsp`，不缓存、不记录关键词）。**未做设备端到端验收**（仅离线 fixture / 模拟器校园网实测）（`@docs/agents/features.md` §6、`docs/notice-sync-prd.md`）。
- Protected WebView: 绝不把 CAS H5 登录页交给用户（`/cas/login` 含 WebVPN 形态一律取消并切原生 `AuthRequiredView`/登录弹窗），资源页 bounce 至多自动重试一次且**不得清全局 CAS 会话**；WebView 快速填充仅保留教务（正方），统一认证 / 一卡通识别与凭据注入已删除。WebView 下载经 `SystemDownloader` 走系统 `DownloadManager`，POST/blob 下载不支持（`@docs/agents/networking-auth-security.md`、`platform-channels.md`）。
- Academic H5 entry: `external-webview` extra `{'title':..., 'academicEntry': true}` → `AcademicWebEntryPage`（`lib/shared/widgets/academic_web_entry_page.dart`）+ `AcademicWebEntryPreparer`；入口硬限 `https://jwzx.zjxu.edu.cn/jwglxt/xtgl/index_initMenu.html`、`jsdm` ∈ {xs, query}，全程 fail closed，直连→WebVPN 兜底最多一次且只重放 GET。**Invariants: never mutate global `ZhengfangAuth.mode`, never `markLoggedOut` / log out, never clear the unified CAS CookieJar, never bypass TLS**；我的页登出不调用 `logoutWebVpn()`（会 `deleteAll()` 统一认证 CookieJar）。除全局直连外，页面存活期间另经 `lib/core/network/webview_direct_route.dart`（引用计数、`ProxyController` 进程级 `direct://`，仅本 App 的 WebView）让 WebView 与 Dart 同走直连（仅 Dart 实际直连时；先于 Cookie 同步 / 首次载入 await，dispose 释放；不支持则降级并提示），避免开系统代理时出口 IP 不同导致 H5 要求重登；会同时影响本进程其它 WebView（含 epay100 隐藏 WebView），未做设备验证。**未做设备 / 真实校园端到端验收**，WebVPN 模式未设备验证（`@docs/agents/networking-auth-security.md`「教务 H5 入口」）。
- Academic progress（已并入成绩页，`lib/features/grades/progress/`）：成绩页顶部分段「课程成绩 / 学业进度」，`/academic-progress` 路由与 `academic-progress.open` 动作保留并直接打开学业进度分段，功能区不再单独列入口；学业分段首次可见才构建 / 请求，成绩分段同理；学业进度分段 = 主修 GPA（`summary.gpa` 教务口径原文，缺省 `--`）+ 可拖动缩放培养方案 Graph，无平铺课程列表 / 状态筛选 / 四格瓦片 / 列表-树状图切换，点末节点只弹该节点要求 / 已获学分与课程修读状态；原生替代正方「学生学业情况查询」（N105515），首页 HTML + inline script 解析学分树、末节点串行 POST 课程明细，全程 `AcademicAuthGuard`，结构不认识 fail closed；**未做设备端到端验收**（`@docs/agents/features.md` §8a、`docs/academic-progress-xsxyqk-api.md`）。
- AI export (`/ai-export`，「我的」页「导出给 AI」磁贴进入，成绩页无导出入口): 新 feature `lib/features/ai_export/`，**只依赖 core/shared**，七个模块（学业进度 / 成绩 / 课表 / 考试 / 第二课堂 / 教务处通知 / 体测）的取数来源由 `lib/app/ai_export_sources.dart` 注入。用途预设「学业规划 / 近期安排 / 全部」+「调整内容」模块微调；**只输出 Markdown**（复制 / 保存 `.md` / 系统分享文本，无 JSON / CSV 与格式选择器）；每份导出开头带「给 AI 的背景说明」（只陈述应用逻辑与本次数据可推出的事实，**不编造**等级制 → 绩点换算表）；打开页面只读本机已有数据，缺失模块「获取」走既有服务与鉴权守卫、**导出页永不自动登录**（未登录只显示「需登录」，「去登录」由用户点按）；记录逐字段白名单、账号切换 / 登出立即清空该登录域数据；第二课堂「已报名 ≠ 已签到 ≠ 已认定学时」。**未做设备端到端验收**（`@docs/agents/features.md` §8a.1）。
- Physical test (`/physical-test`): 原生解析、非 WebView；`CasService.physicalTest` + `CasAuthBroker.getResource`（资源 URL 不进 `ensure`），身份只读自菜单页，bounce 仅恢复重试一次、不清全局会话。**未做设备端到端验收**（`@docs/agents/features.md` §8）。
- Platform channels: 8 个原生通道（`wechat` / `shortcut` / `deeplink` / `widget` / `download` / `system_settings` / `calendar_sync` / `app_update`）由 `MainActivity.configureFlutterEngine` 注册（实现在 `platform/` 子包）；`captcha_ocr` 与 `widget_store`（后台快照落盘 + 显式重绘广播，无 Activity）是本地插件通道；其中 `captcha_ocr` 是本地插件 `packages/campus_captcha_ocr`，由 `GeneratedPluginRegistrant` 在主引擎与 WorkManager 后台引擎自动注册、**不在** `MainActivity`；`calendar_sync` 仅前台；`app_update` 的平台调用 / UI 仅前台注册，但系统 `DownloadManager` 下载与 manifest 完成广播可在后台（**不做**后台自动登录）。`app_update`（`edu.zjxu.jxucampushub/app_update`）是应用内一键更新：只做完整 APK（`DownloadManager` 受管下载 + 精确归属对账 + 包名 / 签名 / versionCode / ABI 校验 + 窄 FileProvider + 系统安装确认，**绝不静默安装**），不接入增量热更新（Shorebird 未授权）；契约见 `@docs/agents/platform-channels.md` 与 `docs/in-app-update.md`；**模拟器端到端已验收**（2026-10-15，x86_64 `jxu_test` A/B：修复前点「安装更新」静默失败，修复后 FileProvider content URI 拉起系统安装器并完成覆盖安装 `0.11.0(46)→0.11.2(48)`、数据保留），**真机 / OEM（MIUI 未知来源拦截）/ arm64 ABI 与通知中转、权限拒授、真实联网下载分支仍未验证**。Issue #102 起支持双下载线路（Cloudflare R2 + EdgeOne gh-proxy，原生 URL 白名单三种固定形态，自动模式 `R2 → EdgeOne` 由弹窗轮询近似判定连接超时 / 停滞 / 低速后回退，选线在「设置 → 更新下载线路」（默认自动，弹窗不再展示选线），手动选线不静默改线；换线从零重下、不拼接；R2 仅在 Release 带 `r2-mirror.json` 标记时启用；见 `docs/in-app-update.md` §6、`docs/r2-apk-distribution.md`），**R2 对象 / 缓存 / Range 已随 v0.11.4 真实发布验证（服务端），应用经 R2 下载与国内真机吞吐仍未验证**。Dart 侧必须降级 `MissingPluginException` / `PlatformException`（优先 `lib/core/platform/safe_invoke.dart`）；`WechatLauncher.openUrl` 返回值仅表示 intent 已发出，不代表页面加载。桌面组件为三个固定尺寸 provider（小 2×2 `CampusWidgetSmallProvider` / 中 4×2 `CampusWidgetProvider`〔沿用旧类名保住已放置实例〕/ 大 4×4 `CampusWidgetLargeProvider`）共用 `CampusWidgetRenderer`，无 dp 阈值；`requestPin(size)` 返回 `requested|unsupported|rejected|error`，落在哪页哪格由桌面决定、不可控，HyperOS 未真机验证；后台新增 `campusWidgetRefresh` 每 3 小时联网刷新课表 / 考试 / 通知并推送，校园卡 / 电费只读缓存；电费 / 通知 / 二课任务结束只读补推，前台活跃让位。`WidgetRefreshState` 原子持久化结果，设置页展示；普通会话后台刷新与前台让位已在模拟器验证，过期重登 / 真机竞争未验证。快照 v2 带 7 天绝对时间课表，原生按时钟自走并在课程边界 / 午夜用闹钟重渲，行数按实际高度、强调色跟随主题色（`docs/desktop-widget-v2.md`）。契约见 `@docs/agents/platform-channels.md`。
- Local CAPTCHA OCR: bundled ddddocr `common_old` 字母数字裁剪版 `common_old_alnum.ort`（分类层只留 blank + 62 类，保留类 logits 与原模型逐位一致）+ **自编精简 ONNX Runtime `1.30.0`**（minimal build，只含该模型算子，**只能加载 `.ort`**，AAR 以插件内本地 Maven 仓库发布（`packages/campus_captcha_ocr/android/maven-repo/`，坐标 `edu.zjxu.campus_captcha_ocr:onnxruntime-android-minimal:1.30.0`；AGP 9 不允许库模块 `implementation files(*.aar)`，勿改回），ABI arm64-v8a / armeabi-v7a / x86_64，`--no_telemetry`；重编 / 换模型走 `tools/ocr_slim/`：`make_variants.py` → `ocr_eval.py` → `build_ort_minimal_aar.sh`，换模型必须同步 `required_operators_and_types.config` 并重编 AAR）（离线、内存解码、不落盘、不记录图片/答案）；Dart 门面 `lib/core/captcha/captcha_recognizer.dart` 歧义 / 超时 / 平台缺失一律返回 `null`，**不得猜测**；不代表识别准确率。验证现状：离线 400 张样本与基准一致率 CAS 100% / 正方 99.5%，x86_64 模拟器上 debug 与 release(R8) 构建经真实插件识别与 Python 参考 400/400 一致；**arm64 / armeabi-v7a 真机（ARM 内核、冷启动、教务重登）与在线端到端自动登录均未验证**（`tools/ocr_slim/README.md`「结果」）。**release 必须保留 ORT 的 R8 keep 规则**（`packages/campus_captcha_ocr/android/consumer-rules.pro`：`-keep class ai.onnxruntime.** { *; }`；v0.8.0 因 `TensorInfo` 被 R8 裁掉而在教务重登 / 冷启动闪退），受 release workflow dex 门禁（全部 JNI `FindClass` 类 + 精简 `.so` / `.ort` 打包 + 体积上限）与 `test/structure/ocr_r8_keep_rules_test.dart` 保护，**不得删除或放松**（`tools/ocr_slim/README.md`、`@docs/agents/build-and-run.md`、`platform-channels.md`、`docs/releases/v0.8.1.md`）。
- Android toolchain: Gradle `9.3.1` / AGP `9.1.0` / Kotlin `2.4.0`（`android/settings.gradle.kts` 固定，OCR 插件 `build.gradle` lockstep，升级同步），minSdk `24`；仍走 AGP 9 KGP 兼容路线（`android.builtInKotlin=false` / `android.newDsl=false`），三处第三方插件临时兼容见 `@docs/agents/sdk-upgrade.md` §7，验证命令见 `@docs/agents/build-and-run.md`。
- Local Flutter wrappers share `tools/flutter_env.ps1` for SDK discovery. Android debug/profile packages use the `.dev` suffix and shared `src/dev/res` icon resources; release identity and signing remain unchanged.
- Performance diagnostics (instrumentation only): 新核心模块 `lib/core/perf/`（`frame_timing_collector.dart` / `frame_timing_stats.dart` / `frame_timing_report.dart`）——**只在显式 `start()` 后**注册 `SchedulerBinding.addTimingsCallback`，默认关闭（编译期 `--dart-define=JXU_PERF_DIAGNOSTICS=true`，`kPerfDiagnosticsEnabled` 默认 false，**不**靠 `kDebugMode` 自动开）；上限 5000 帧 / 60 秒（一次性 `Timer`，非持续 ticker）；应用退到后台诚实停止、站内导航不停止；采集器为 App 级单例，页面 dispose 不停止；运行起点之前的迟到批次与跨 epoch 批次都丢弃；不请求新帧、不逐帧 `setState`（界面 ≤1 Hz 节流，运行状态切换立即刷新）；**无自动持久化**——结果只驻留内存，只有用户主动导出 / 复制才落盘或进剪贴板。报告只含固定场景 id / 时长数字 / 元数据白名单（不联网、不读 `AppLogger`、不含身份 / URL / 日志），设备型号与 Android SDK 因**未引入 `device_info_plus`** 记为 `unknown`，Flutter 版本是配置基线常量而非运行时探测；导出为应用私有目录 `perf_diagnostics` 固定 3 槽轮转（JSON + CSV）+ 剪贴板复制，原子写。入口在 `关于` 页 `诊断` 分组（未启用时整行不出现），路由 `/performance-diagnostics`（`_appRoute`，未启用 fail closed）；**采集中禁用导出 / 复制**（`lastResult` 只是上一次已完成快照）。**仅仪器化，真机 120 Hz 端到端未测，不宣称 120 FPS 达标或瓶颈已修复**。详见 `docs/performance-diagnostics.md`。
- Retired: Firebase 推送已退役（无 `PushService`、无 firebase 依赖，勿重新引入）；其余已删除项见 `@docs/agents/features.md` §11。
- Flutter agent plugins: prefer `flutter-add-widget-test` / `flutter-add-widget-preview` / `flutter-fix-layout-issues` / `flutter-build-responsive-layout` and the Dart/Flutter MCP (`dart mcp-server`); 不要盲目套用仓库 setup skills（路由已是 `go_router`、网络用 `dio`），`flutter-use-http-package`、大范围架构重写与本地化配置需显式任务（`@docs/agents/code-style.md`）。

应用内更新生命周期：`MainActivity` 在 `super.onCreate` 前初始化 manager；回前台重读安装权限，安装器取消返回后保留 APK、恢复手动安装。异步校验完成时再次验证 Activity 仍处于前台，旧 Activity / 后台不拉起安装器。完成广播接收器导出并由 `SEND_DOWNLOAD_COMPLETED_INTENTS` 签名权限保护，仍核对受管 id / 归属；尝试代际清除请求后不复用，关键持久化失败不入队。通知中转页支持权限设置返回续装。2026-10-16 起原生为显式状态机（`AppUpdateMachine` 纯函数转移 + Manager 执行 effect，Store v2 自动迁移 v1；换线计划与「已安装即过期」判定都在原生，Dart 只发命令 / 投影 / 停滞时建议换线；唯一契约 `docs/in-app-update-state-machine.md`）。生产 Kotlin 回归入口 `python tools/update_native_tests/run.py` 覆盖状态机穷举 / Store 迁移 / Manager 交互（主机桩环境，CI 作业 `update-native-tests` 每次都跑并纳入聚合检查），模拟器端到端入口 `tools/update_e2e/run_e2e.ps1`（debug 专用本地测试源）；**模拟器安装链路已端到端验收**（2026-10-15，x86_64 `jxu_test`，A/B 对照），真机 / OEM / arm64 与通知中转、权限拒授、真实联网下载分支仍未验收（`docs/in-app-update.md` §5）。

性能排查补充（2026-10-15）：冷启动的电费周期兜底任务首次延迟 15 分钟、后续仍每 8 小时；身份与私有缓存就绪且 App 为 resumed 后，由主引擎非阻塞执行一次电费提醒检查（沿用 owner/revision 与 30 分钟缓存，不发起自动登录）。每日 8 点提醒不变。第二课堂自动检查在同 isolate 内合并在途请求、成功后 5 分钟内不重复查询，订阅变化失效、手动检查不节流；不声称跨 isolate 单飞。设置页学期/日历异步显示、我的页最终测活结果在 `PageTransitionActivity.whenIdle()` 后应用，初始本地身份撤销仍即时显示。`CalendarReminderSettings.load()` 仅首次加载 / 有效值变化时通知，避免进设置重复全量同步；原生日历 Provider 操作走串行后台 TaskQueue，权限 UI 与 pending result 留在主线程（`@docs/agents/platform-channels.md`）。外部 Timeline 流程见上表，内置帧时采集器退后台停止的契约不变；真机性能仍需实测。

## 关键依赖速记

核心依赖：`go_router` / `dio` + `cookie_jar` / `flutter_secure_storage` / `pointycastle` / `flutter_inappwebview` / `html` / `shared_preferences` / `workmanager` / `share_plus`（系统分享，「导出给 AI」用，精确版本 12.0.2）等。本地验证码 OCR 插件 `campus_captcha_ocr`（`packages/`，path 依赖，仅 Android、bundled ddddocr `common_old_alnum.ort` + 自编精简 ONNX Runtime `1.30.0` 本地 AAR（非 Maven `onnxruntime-android`），许可见 `packages/campus_captcha_ocr/THIRD_PARTY_NOTICES.md`）。完整依赖表见 `@docs/agents/project-structure.md`。

## 逆向工程 MCP 优先级（速记）

P0 = **Chrome DevTools MCP**：抓包分析教务系统 HTTP/HTTPS 请求、逆向 JS 加密、分析 Cookie/Session 机制；P1 = Flutter DevTools。涉及教务系统页面结构、登录态判断、Cookie/Session 行为时，必须直接用 Chrome DevTools MCP 抓真实页面和网络数据，不要用 `webfetch`、网页摘要或搜索结果替代（除非用户明确允许）。完整工作流与注意点见 `@docs/agents/reverse-engineering.md`。

## Subagent orchestration

For non-trivial tasks, act primarily as an orchestrator.

### Delegation
- Proactively delegate work to subagents whenever there are 2 or more independent workstreams.
- Prefer parallel delegation over sequential execution.
- Do not perform work in the main agent that can be cleanly delegated.
- For broad tasks, decompose the task first, then dispatch independent subtasks in parallel.
- Prefer 3-6 focused subagents over one general-purpose subagent.
- Subagents may spawn additional subagents when their task naturally decomposes further.
- **Cost-aware model routing is mandatory**: when the current orchestrator runs on an expensive frontier model such as GPT-5.6 Sol, every delegated subagent must explicitly use a smaller capable model such as `gpt-5.6-luna`. Do not inherit the orchestrator's expensive model for subagent work unless the user explicitly requests that exact model.
  - Claude (Claude Code) orchestrators: dispatch every subagent on **Sonnet 5.5 (`claude-sonnet-5-5`) with high reasoning effort**. Do NOT use the Agent tool alias `model: "sonnet"` — it resolves to Sonnet 5 (verified 2026-09-30 in subagent transcripts). Use an agent definition pinned to the exact ID (e.g. user-level `sonnet55-worker` with `model: claude-sonnet-5-5`, `effort: high`); if none is loaded in the session, do the work in the main agent rather than falling back to Sonnet 5.

### Task boundaries
Each delegated task must contain:
1. Exact objective.
2. Relevant files/directories.
3. Constraints and architectural context.
4. Expected deliverable.
5. Verification / acceptance criteria.
6. Explicit boundaries: what the subagent should NOT modify.

Avoid vague tasks such as "investigate this" or "improve the code".
Give each worker a clearly separable responsibility.

### Parallel execution
When tasks are independent, launch all relevant subagents concurrently.
Do not wait for one independent investigation to finish before starting another.

For parallel code modifications:
- Give each agent ownership of different files/modules.
- Use worktree isolation when modifications may overlap.
- Avoid multiple agents editing the same file.

### Main agent responsibilities
The main agent should:
1. Analyze and decompose the request.
2. Dispatch workers.
3. Monitor results.
4. Resolve conflicts.
5. Synthesize the solution.
6. Run final integration and verification.

Do not duplicate work already assigned to a subagent.

### Verification
For substantial changes, after implementation:
- dispatch a fresh reviewer/tester subagent,
- verify correctness independently,
- inspect tests, regressions, architecture, and requirements,
- fix discovered problems before declaring completion.

Continue until acceptance criteria are satisfied.

## Agent Workflow Checklist

1. Read related files first (`routes.dart`, feature page/service/model, core auth/network).
2. Make minimal edits consistent with nearby code.
3. Run `python tools/test_diagnostics.py` after structural changes, or `.\tools\ci_test.ps1 -SkipFullTest` when CI behavior may be affected.
4. Run `flutter analyze` after Dart changes.
5. Run relevant tests: during iteration `python tools/test_affected.py` (only tests whose import graph reaches the change); full suite is plain `flutter test` (default concurrency, per-process temp isolation via `test/flutter_test_config.dart`); `.\tools\ci_test.ps1 -WithCoverage` is the release/CI-sensitive entry point.
6. Avoid new state-management frameworks unless requested.
7. Do not edit generated artifacts (`build/`, `.dart_tool/`, generated platform files).
8. Before declaring done or releasing a user-visible / native / Android-system change, exercise it on the `jxu_test` emulator (start it first if it is not running; see 「模拟器验收」 above) and report what you actually did and saw. Do not claim done or release without that; "not tested" / "not verified on a real device" is never an acceptable substitute.

## AGENTS.md 维护约束

**当发生以下重大变更时，必须更新本文件：**

1. **仓库结构重大变更**
   - 新增/删除/重命名 `lib/features/` 下的模块
   - 新增/删除/重命名 `lib/core/` 下的核心服务
   - 新增/删除/重命名 `lib/shared/widgets/` 下的共享组件
   - `lib/app/` 下的架构调整（路由、主题、Shell 等）

2. **依赖变更**
   - `pubspec.yaml` 中新增/删除/升级核心依赖（影响 API 调用、加密、WebView 等）
   - 新增/删除平台通道（MethodChannel/EventChannel）

3. **认证/授权体系变更**
   - 新增/替换登录方式
   - 新增/删除 API 域名或 WebVPN 路由
   - 加密算法变更

4. **架构模式变更**
   - 引入新的状态管理方案
   - 引入新的路由方案
   - 引入新的网络请求方案

5. **CI / 测试排障体系变更**
   - 新增/删除/重命名 `.github/workflows/` 下的 CI 或发布 workflow
   - 新增/删除/重命名 `tools/ci_test.ps1`、`tools/test_diagnostics.py` 或相关排障脚本
   - 调整 `tools/test_diagnostics.py` 的 error/warning 规则、CI 阻断条件或报告产物
   - 新增会影响测试基线、排障报告或本地 CI 入口的仓库规范

6. **渐进式加载文档结构变更**
   - 新增/删除/重命名 `docs/agents/` 下的拆分文档
   - 调整本文件的拆分索引、加载策略或 Subagent orchestration 行为契约

**更新 AGENTS.md 后，应同步更新 `docs/design-guidelines.md`（如存在）。**

**拆分文档同步**：`docs/agents/*.md` 与本文件属于同一维护单元；发生上述任一变更时，需同步更新对应拆分文档，并核对本文件索引仍然准确。
