# 审计日志（Audit Log）

> 下方「压缩摘要」覆盖 2026-04 早期提交，自仓库根目录 `AGENTS.md` 迁移（渐进式加载拆分，2026-08-29），与 AGENTS.md 的拆分文档索引互链。完整条目按时间倒序排列于分隔线以下；新增条目继续追加在完整日志顶部。

## 压缩摘要（2026-04 早期提交）

| 日期 | 哈希 | 类型 | 修改摘要 |
|------|------|------|----------|
| 2026-04-11 | `acc6beb` | fix | 版本修正 0.2.2+3，补强 Gitee Release 上传链路 |
| 2026-04-11 | `bc7d954` | fix | 修复 Gitee tag 返回 200 null 时误判已有 release |
| 2026-04-11 | `d18ccf8` | feat | 更新检查切换 Gitee 镜像，新增 GitHub→Gitee 同步工作流 |
| 2026-04-11 | `02d8883` | refactor | 课表分页滚动优化，RepaintBoundary 减少重绘 |
| 2026-04-11 | `01de721` | refactor | 抽取 WebVPN 认证/校验入口，补齐首进校验过渡态 |
| 2026-04-11 | `db06034` | fix | WebVPN 页面首进前置 session 校验 |
| 2026-04-11 | `9df42a2` | fix | WebVPN 受保护页原生登录兜底与模式强制切换 |
| 2026-04-11 | `9d05d73` | fix | 修复非校园网场景误走直连导致 WebVPN session 缺失 |
| 2026-04-11 | `b6ae559` | refactor | 统一登录体，合并三个登录组件，WebVPN 无感切换 |
| 2026-04-10 | `12c274b` | feat | 统一登录弹窗，GitHub Release 更新检查 |
| 2026-04-10 | `de4085d` | fix | 提取硬编码 WeChat App ID 到 AppConfig |
| 2026-04-10 | `8644706` | feat | 实践教学通知模块 sjjx_notice |
| 2026-04-10 | `7fa833c` | feat | Android 桌面快捷方式，课表调课提醒面板 |
| 2026-04-10 | `631cd66` | fix | 拆分统一认证与教务会话存储，代理回退 |
| 2026-04-10 | `3d5920a` | feat | wx.scanQRCode 桥接，原生扫码 |
| 2026-04-10 | `daea2b1` | fix | WebVPN CAS SSO 自动重定向增加 5 秒超时 |
| 2026-04-10 | `c2ed6d7` | fix | 修复 WebVPN 已认证状态下验证码加载 404 |
| 2026-04-10 | `34bb8ce` | feat | WebVPN 一卡通入口统一，微信拉起通道 |

---

## 2026-10-02（v0.10.0）

**提交哈希**: `v0.10.0 发布前文档对齐`（未提交；覆盖 v0.9.3..HEAD，最近提交 `6da35a2`）
**修改类型**: feat / fix / perf / docs / chore
**修改范围**: lib/core/auth, lib/core/theme, lib/core/semester, lib/features/{home,academic_progress,schedule}, lib/shared/widgets, packages/campus_captcha_ocr, tools/ocr_slim, docs/, pubspec.yaml
**修改摘要**: 发布 v0.10.0：OCR 瘦身、智能分流修复、学业情况页、功能区「常用」、磨砂亚克力、流体 Shader 与统一动效、首页假期态
**详细说明**:
- OCR 瘦身：自编精简 ONNX Runtime `1.30.0`（minimal build，只能加载 `.ort`，ABI arm64-v8a / armeabi-v7a / x86_64）+ 字母数字裁剪模型 `common_old_alnum.ort`（保留类 logits 与原模型逐位一致），AAR 经插件内本地 Maven 仓库 `packages/campus_captcha_ocr/android/maven-repo/` 发布（AGP 9 不允许库模块直接依赖本地 AAR）；脚本与评估在 `tools/ocr_slim/`。400 张离线样本一致率 CAS 100% / 正方 99.5%，x86_64 模拟器 debug / release(R8) 与 Python 参考 400/400 一致；**arm64 / armv7 真机与在线端到端未验证**。R8 keep 规则与 dex 门禁保留。
- 智能分流修复（`AcademicAuthGuard`）：新增 `isRouteMovedResponse`——3xx 改道到同一来源的 WebVPN 包装视为选路过期而非登录过期，只重新选路重试，失败绝不撤销会话、回滚被切换的全局模式并保留旧数据；`postZhengfangQuery` 改以 `Object?` 接收响应体；网关 / 直连探测诊断日志补出错那一跳的 host/path（不含 query / jsessionid）。设计草案 `docs/smart-routing-design.md` 仅落地 guard 部分；仅离线测试，**未做设备验收**。
- 学业情况（`/academic-progress`）：原生替代正方 N105515 H5，解析学分要求树、末节点串行 POST 课程明细，列表 + 树状图两种视图，版式对齐校园卡详情页；协议见 `docs/academic-progress-xsxyqk-api.md`；**未做设备端到端验收**。
- 首页功能区：新增搜索框（磁贴卡面）、「常用」分组（置顶 / 高频 / 兜底，只是快捷方式）与固定分类（`FeatureEntryCategory`）。
- 材质：旧程序化颗粒绘制器删除，改为 `frost_grain.dart` 平铺 64×64 噪点 PNG（磁贴 / 顶栏 / `GlassContainer`）；亚克力配方 `blurSigma = kSurfaceBlurBase × 1.2 + 2`、`surfaceOpacity = kSurfaceTintOpacity × 0.50`、`saturation = 1.2`（仅非 bounded 磁贴生效），乳白雾填充（浅 18% / 深 6%）+ 白亮边；弹层拖拽把手画进玻璃表面；课程详情弹层标题上留白。
- 流体 Shader：`home_fluid_background.dart` 取代旧 glass 滤镜壁纸，默认开、帧率档位可调、低分辨率渲染、不依赖壁纸、Apple 式液态渐变；转场期间暂停；主页与「我的」所有实例共用一份静态时钟（同帧只推进一次）。仅模拟器数据，**无真机功耗 / 发热验证**。
- 动效与转场：统一 `AppMotion` 节奏，同级分支切换只淡入不位移，尊重系统「移除动画」；`PageTransitionActivity`（带看门狗）让首页返回刷新 / 数据变更重建推迟到转场结束；缓存噪点坐标的旧优化随颗粒绘制器删除；未做真机验证。
- 首页假期态：`china_public_holidays.dart` 静态表（每年 11 月后手动追加）+ 课表推断停课日 → `HomeHeroKind.holiday`，Hero 只留 kicker + 轻松大字（`headlineLarge` 32），不写复课日期，Today 不预览之后的课，明天有课才恢复下一节课提醒；环境行改为「第 N 周 · 10月2日 周五」；「今日全部课程」只决定行数上限 6 / 3，已结束的课不显示；Today 为空时只留一段间距。
- CI：`dart format` 门禁修复。
- 文档：同步 AGENTS.md（版本 `0.10.0+43`、Theme / UI、功能区、流体 Shader、假期态、选路、OCR 验证现状）与 `docs/agents/{features,networking-auth-security,platform-channels,build-and-run,project-structure}.md`、`docs/design-guidelines.md`；发布说明 `docs/releases/v0.10.0.md` 由发布流程另写。
**关联文件**:
- `lib/core/auth/academic_auth_guard.dart`
- `lib/core/theme/surface_material.dart`
- `lib/core/theme/widgets/home_fluid_background.dart`
- `lib/core/theme/page_transition_activity.dart`
- `lib/core/semester/china_public_holidays.dart`
- `lib/shared/widgets/frost_grain.dart`
- `lib/features/academic_progress/`
- `lib/features/home/function_zone/function_zone_section.dart`
- `lib/features/home/home_presentation_resolver.dart`
- `packages/campus_captcha_ocr/android/maven-repo/`
- `tools/ocr_slim/`
- `docs/smart-routing-design.md`
- `docs/academic-progress-xsxyqk-api.md`

---

## 2026-10-01（v0.9.3）

**提交哈希**: `v0.9.3 分支（待合并）`（未提交）
**修改类型**: refactor / docs / chore
**修改范围**: lib/features/my, lib/shared/widgets, test/, docs/, pubspec.yaml
**修改摘要**: 移除我的页全屏身份水印并发布 v0.9.3
**详细说明**:
- 我的页只显示「已登录 / 去登录」状态，无成绩 / 余额等敏感数据，身份水印无防外传价值，只增加画面干扰：删除 `lib/shared/widgets/identity_watermark.dart` 与 `test/shared/widgets/identity_watermark_test.dart`，`MyPage` 去掉水印层与 `_watermarkLines()`；我的页测试改为「副标题无身份数字」「360x640 / 1.5x 字号不溢出」。
- 文档：同步 AGENTS.md、`docs/agents/{features,testing,project-structure,code-style}.md`、`docs/design-guidelines.md`（均改为「不做身份水印、勿重新引入」），新增 `docs/releases/v0.9.3.md`；版本 `0.9.3+42`。
- 验证：离线单测 / CI 为准；纯 UI 元素删除，未做设备验证。
**关联文件**:
- `lib/features/my/my_page.dart`
- `test/features/my/my_page_test.dart`
- `docs/releases/v0.9.3.md`

## 2026-10-01

**提交哈希**: `v0.9.2 分支（待合并）`（分支 `fix/v0.9.2-login-calendar-watermark-widgets`，未提交）
**修改类型**: fix / feat / refactor / docs
**修改范围**: lib/core/auth, lib/core/calendar, lib/app/calendar_sync_coordinator.dart, lib/core/network, lib/core/system_surface, lib/features/{home/widget,my,settings}, lib/shared/widgets, android 桌面组件, docs/
**修改摘要**: 教务登录提交前校验会话保留、日历同步仅真换号暂停、我的页身份水印、桌面组件三固定尺寸、教务 H5 入口 WebView 直连覆盖
**详细说明**:
- 教务登录：`_performLogin` 在登录 POST 判成功后、提交前用隔离会话再 GET 一次受信菜单入口（复用 `classifyAcademicEntryResponse`）；新增 `AuthFailureKind.sessionNotRetained`（「登录未生效：教务系统没有保持会话…」），网络 / 5xx 无法确认归为「登录结果无法确认」；POST / 校验日志脱敏、取消记 info、错误横幅自动滚入可见。成因取自用户高速列车上的真实日志（蜂窝 IP 变化后正方在登录后立即丢弃会话）；仅做日志分析，未做设备复测。
- 课表日历同步：仅当前已验证学号非空且不同于绑定学号才暂停；登出 / 过期 / 冷启动进入不落盘的派生「等待登录教务系统」态（保持开启）；旧版因登出落盘的 `paused` 在同学号登录后恢复；无已验证 owner 时协调器 `noWork`、不写日历。仍默认关闭、仅前台、绝不 `clearAll`。
- 我的页：副标题仅「嘉兴大学」；新增 `lib/shared/widgets/identity_watermark.dart`（静态全屏斜向水印，一卡通号上行 / 学号下行，不拦截触摸）。
- Android 桌面组件重写：小 2×2（下一节课）/ 中 4×2（今日课表，沿用 `CampusWidgetProvider`）/ 大 4×4（校园总览），共用 `CampusWidgetRenderer`，`resizeMode="none"`，移除 dp 阈值与尺寸持久化；`requestPin(size)` 返回 `requested` / `unsupported` / `rejected` / `error`；设置页三行入口；配置页仅挂在大组件。旧实例一律渲染 4×2，可能被裁切，需移除重加；落点由 launcher 决定。
- 教务 H5 入口：新增 `lib/core/network/webview_direct_route.dart`，`main.dart` 启动 `startGlobal()`，`ignoreSystemProxy=true`（默认）期间经 `ProxyController` 让本 App 全部 WebView 强制直连；教务入口页另持页面租约（引用计数，在 preparer 之前 await），避免系统代理用户因出口 IP 不一致被要求重新登录。
- 文档：同步 AGENTS.md、`docs/agents/{features,networking-auth-security,platform-channels,testing,project-structure,code-style}.md`、`docs/design-guidelines.md`，新增 `docs/releases/v0.9.2.md`。
- 验证：离线单测 / CI 为准；以上改动均**未做设备验证**（含小米 HyperOS 固定落点、ProxyController 覆盖、登录校验的真实网络复测）。
**关联文件**:
- `lib/core/auth/zhengfang_auth_challenge.dart`
- `lib/core/auth/auth_failure.dart`
- `lib/app/calendar_sync_coordinator.dart`
- `lib/core/calendar/calendar_sync_control.dart`
- `lib/shared/widgets/identity_watermark.dart`
- `lib/core/network/webview_direct_route.dart`
- `lib/core/system_surface/campus_widget_bridge.dart`
- `android/app/src/main/kotlin/edu/zjxu/jxucampushub/widget/CampusWidgetRenderer.kt`
- `docs/releases/v0.9.2.md`

## 2026-06-06 19:30:00

**提交哈希**: `6fee941`
**修改类型**: docs
**修改范围**: CLAUDE.md, agent.md, lib/, test/
**修改摘要**: 更新项目规范文档，新增 Agent 工作指南
**详细说明**:
- CLAUDE.md 新增启动阶段表、数据缓存模式规范、通知架构说明、Testing 规范
- 新增 agent.md：Service 模板、测试模板、通知修改规范、常见陷阱
- dart format 格式化 6 个文件（background_task_service、exam_model、exam_page、exam_service、campus_card_page_test、exam_service_test）
**关联文件**:
- `CLAUDE.md`
- `agent.md`

## 2026-06-06 19:00:00

**提交哈希**: `be485c6`
**修改类型**: test
**修改范围**: test/features/exam, test/features/campus_card, test/helpers
**修改摘要**: 为三个修复添加测试覆盖，全量 228 测试通过
**详细说明**:
- 新增 exam_model_test.dart: fromJson 解析（含时间/日期/周次）、toJson 往返一致性、computed 属性（countdownLabel/timeRange/isPast）
- 新增 exam_service_test.dart: restoreCache 从 SharedPreferences 恢复、isCacheFresh 时效判断、accessors 在有/无缓存下的行为
- campus_card_page_test 新增 bootstrap-aware 三场景: warming 阶段不弹窗、localStateReady 无余额时弹窗、余额被 restore 后不弹窗
- ExamService 新增 debugReset() 方法供测试隔离
- test_setup.dart 追加 ExamService 重置
- CI 无需修改，现有 flutter test --coverage 自动覆盖新文件
**关联文件**:
- `test/features/exam/exam_model_test.dart`
- `test/features/exam/exam_service_test.dart`
- `test/features/campus_card/campus_card_page_test.dart`
- `test/helpers/test_setup.dart`

## 2026-06-06 18:30:00

**提交哈希**: `7eade7a`
**修改类型**: fix
**修改范围**: lib/features/campus_card, lib/features/exam, lib/core/notification, lib/main.dart
**修改摘要**: 修复校园卡认证页误跳转、考试信息无缓存、电费后台通知不可靠三个问题
**详细说明**:
- 校园卡页面新增 Bootstrap 阶段监听，等待 restoreBalance 完成后再决定是否打开 WebView 认证页
- 考试信息新增 SharedPreferences 磁盘缓存（JSON 序列化），6 小时刷新窗口，App 重启后直接读取本地缓存
- 电费提醒从纯 WorkManager 改为 zonedSchedule + alarmClock 模式（主）+ WorkManager（备）双机制
- 新增 AppLifecycleListener，在 App 恢复前台时自动检查电费并更新定时通知内容
- ExamEntry 新增 toJson() 方法支持序列化，ExamService 新增 restoreCache/persistCache/isCacheFresh
- AndroidManifest.xml 新增 SCHEDULE_EXACT_ALARM 权限
**关联文件**:
- `lib/features/campus_card/campus_card_page.dart`
- `lib/features/exam/exam_model.dart`
- `lib/features/exam/exam_service.dart`
- `lib/features/exam/exam_page.dart`
- `lib/core/notification/background_task_service.dart`
- `lib/app/app_bootstrap_controller.dart`
- `lib/main.dart`
- `android/app/src/main/AndroidManifest.xml`
- `pubspec.yaml`
## 2026-04-25 17:19:47

**提交哈希**: `ee169ad`
**修改类型**: feat
**修改范围**: lib/app, lib/features/home, lib/features/settings, shaders, pubspec.yaml
**修改摘要**: 发布 0.3.0 个性化主题与首页 Shader 优化
**详细说明**:
- 新增预设主题色，允许未设置首页背景图时切换全局主题色
- 提升浅色/深色 Shader 色彩表现，扩大莫奈取色对主题和背景的影响
- 为动态 Shader 增加动画速度控制，并限制动画刷新与后台恢复时间推进
- 修复流体 Shader 长时间运行后速度递增的问题
- 将应用版本号提升至 0.3.0+1
**关联文件**:
- `lib/app/app_theme_controller.dart`
- `lib/app/theme.dart`
- `lib/features/home/home_controller.dart`
- `lib/features/home/widgets/home_background_layer.dart`
- `lib/features/home/widgets/home_glass_background_filter.dart`
- `lib/features/settings/personalization_page.dart`
- `shaders/home_collage_background.frag`
- `shaders/home_glass_background.frag`
- `pubspec.yaml`

## 2026-04-13 09:40:00

**提交哈希**: `a78698a`
**修改类型**: fix
**修改范围**: lib/features/changxing_jiada/changxing_jiada_service.dart
**修改摘要**: 修复畅行嘉大登录误判 WebVPN 会话失效
**详细说明**:
- loginViaCas 改用 ensureWebVpnGatewaySession 替代 validateWebVpnTargetSession
- cas_wap_login 正常 SSO 流程始终 302 到 CAS 登录页，validateWebVpnTargetSession 误将 /cas/login 重定向识别为会话失效
- 仅校验 WebVPN 网关会话即可，CAS SSO 链路由 loginViaCas 手动跟随重定向链自行检测
**关联文件**:
- `lib/features/changxing_jiada/changxing_jiada_service.dart`

## 2026-04-12 17:40:00

**提交哈希**: `d154623`
**修改类型**: fix
**修改范围**: assets/config/feature_entries.yaml, lib/core/config/feature_entry_catalog.dart
**修改摘要**: 统一功能页卡片尺寸配置并修复调试态 YAML 改动不生效的问题
**详细说明**:
- 将功能入口 YAML 中现有服务卡片尺寸统一为单格配置，便于观察和调整布局
- 保留运行时从 YAML 读取卡片尺寸的机制，不改动服务页布局消费逻辑
- 调试模式下取消 `FeatureEntryCatalog` 的单例缓存，避免修改 YAML 后页面继续使用旧配置
**关联文件**:
- `assets/config/feature_entries.yaml`
- `lib/core/config/feature_entry_catalog.dart`

## 2026-04-12 13:56:07

**提交哈希**: `8e16454`
**修改类型**: fix
**修改范围**: lib/shared/widgets/webvpn_protected_webview_page.dart
**修改摘要**: 阻止 WebVPN 已认证时重复弹登录的回环死机
**详细说明**:
- 服务大厅切到 WebVPN 保护页后，CAS 转发页命中会弹登录
- 但 WebVPN 其实已认证，登录弹窗会立刻成功并重建 WebView
- 重建后再次命中 CAS 转发页，形成死循环
- 修复：弹登录前先检查 WebVPN/统一认证是否已登录，已登录则直接同步 cookie 重建 WebView
**关联文件**:
- `lib/shared/widgets/webvpn_protected_webview_page.dart`

## 2026-04-12 17:08:20

**提交哈希**: `b610daf`
**修改类型**: fix
**修改范围**: lib/app/app_shell_page.dart
**修改摘要**: 修复底栏点击“我的”时误跳到“功能”页的问题
**详细说明**:
- 移除 `AppShellPage` 中通过 `PageView` 手动驱动底栏页面切换的实现
- 改为直接使用 `StatefulNavigationShell` 作为底栏内容容器，避免动画经过中间页时误触发分支切换
- 保持底栏三项结构不变，仅修复索引同步错误
**关联文件**:
- `lib/app/app_shell_page.dart`

## 2026-04-12 16:57:42

**提交哈希**: `de2dc5c`
**修改类型**: fix
**修改范围**: lib/shared/widgets/login_shell.dart, lib/shared/widgets/unified_auth_login_widget.dart, test/shared/widgets/unified_auth_login_widget_test.dart
**修改摘要**: 恢复统一认证直连优先的默认登录策略，降低强制 WebVPN 引发的回归风险
**详细说明**:
- `showUnifiedAuthLoginModal` 默认不再强制 WebVPN，恢复为统一认证直连优先、WebVPN 兜底
- 登录组件优先尝试统一认证直连上下文与验证码，只有直连不可达时再切换到 WebVPN
- 保留显式 WebVPN 登录入口、弱网超时优化和第二课堂专项修复不变
- 同步更新登录组件测试，保持默认登录表单行为断言一致
**关联文件**:
- `lib/shared/widgets/login_shell.dart`
- `lib/shared/widgets/unified_auth_login_widget.dart`
- `test/shared/widgets/unified_auth_login_widget_test.dart`

## 2026-04-12 13:32:48

**提交哈希**: `8790e00`
**修改类型**: fix
**修改范围**: lib/features/service_hub/service_hub_page.dart, lib/features/second_classroom/second_classroom_page.dart, lib/shared/widgets/webvpn_protected_webview_page.dart
**修改摘要**: 修复功能页卡片溢出，并把第二课堂最终页面改为直连打开
**详细说明**:
- 功能页卡片去掉固定高度与 `Spacer`，改为自适应高度布局，避免小屏或字体缩放下出现 RenderFlex overflow
- 第二课堂保留 WebVPN 会话引导，但最终微信页改为直连打开，避免命中 WebVPN `wengine-vpn/denied` 拒绝页
- WebVPN 保护页增加访问拒绝页识别，避免页面停留在 denied 页面无响应
**关联文件**:
- `lib/features/service_hub/service_hub_page.dart`
- `lib/features/second_classroom/second_classroom_page.dart`
- `lib/shared/widgets/webvpn_protected_webview_page.dart`

## 2026-04-12 13:21:32

**提交哈希**: `2e6cced`
**修改类型**: fix
**修改范围**: lib/core/auth/unified_auth.dart, lib/core/auth/zhengfang_auth.dart
**修改摘要**: 放宽 WebVPN 连通性探测超时并增加代理重试，减少弱网误判
**详细说明**:
- 统一认证与教务侧 WebVPN 预检查由 3 秒超时提升到 6 秒连接/接收与 8 秒整体等待
- 统一认证 WebVPN 探测在忽略系统代理时增加一次系统代理重试，减少首次 DNS/TLS 建连误报不可达
- 保持现有登录主流程不变，仅降低“无法连接 WebVPN”提示的误判概率
**关联文件**:
- `lib/core/auth/unified_auth.dart`
- `lib/core/auth/zhengfang_auth.dart`

## 2026-04-12 12:59:48

**提交哈希**: `dfaf499`
**修改类型**: fix
**修改范围**: lib/features/second_classroom/second_classroom_page.dart
**修改摘要**: 补强第二课堂匿名态自动恢复与微信页回落逻辑
**详细说明**:
- provider 认证入口或中间落地页命中后自动切回第二课堂微信页，减少用户停留在中转页面
- 当微信页仍显示游客/ANONYMOUS 时自动重试一次认证引导，尽量恢复业务登录态
- 保持第二课堂现有 WebVPN 与微信环境适配不变，仅补强页面内恢复链路
**关联文件**:
- `lib/features/second_classroom/second_classroom_page.dart`

## 2026-04-12 12:53:12

**提交哈希**: `1d746f4`
**修改类型**: refactor
**修改范围**: lib/app/, lib/features/service_hall/, lib/features/second_classroom/, lib/features/service_hub/, lib/shared/widgets/, test/
**修改摘要**: 统一登录主路径到 WebVPN，新增底栏功能页并重构第二课堂入口
**详细说明**:
- 登录弹窗默认改为 WebVPN 主路径，减少登录表单因网络探测导致的重建与键盘抖动
- 新增底栏“功能”页，以瀑布流卡片承载更多服务，主页现有布局与入口保持不变
- 服务大厅切换到 WebVPN 保护页，统一校内 H5 主链路
- 新增第二课堂专用页面，补充微信环境 WebView 配置，并改为先走 provider/CAS 建立会话后再进入页面
- 补充底栏与登录组件相关测试，回归通过
**关联文件**:
- `lib/app/app_shell_page.dart`
- `lib/app/routes.dart`
- `lib/features/service_hall/service_hall_page.dart`
- `lib/features/second_classroom/second_classroom_page.dart`
- `lib/features/service_hub/service_hub_page.dart`
- `lib/shared/widgets/login_shell.dart`
- `lib/shared/widgets/unified_auth_login_widget.dart`
- `lib/shared/widgets/webview_page.dart`
- `lib/shared/widgets/webvpn_protected_webview_page.dart`
- `test/app/app_shell_page_test.dart`
- `test/shared/widgets/unified_auth_login_widget_test.dart`

## 2026-04-11 20:15:15

**提交哈希**: `c69d7fc`
**修改类型**: docs
**修改范围**: pubspec.yaml, AGENTS.md
**修改摘要**: 更新发版版本号至 0.2.4+1，为 v0.2.4 release 做准备
**详细说明**:
- 将应用版本号同步为 0.2.4+1
- 更新仓库说明中的版本信息，保持文档与发版元数据一致
**关联文件**:
- `pubspec.yaml`
- `AGENTS.md`

## 2026-04-11 20:51:12

**提交哈希**: `bb74e89`
**修改类型**: fix
**修改范围**: .github/workflows/release-to-public-and-gitee.yml
**修改摘要**: 过滤 release changelog 中的审计日志与仓库说明提交
**详细说明**:
- changelog 只统计代码相关提交，避免把审计日志里的旧版本号带进当前 release
- 同时排除 `AGENTS.md`，减少文档类噪音提交干扰发布说明
**关联文件**:
- `.github/workflows/release-to-public-and-gitee.yml`

## 2026-04-11 20:27:42

**提交哈希**: `3e47f1f`
**修改类型**: chore
**修改范围**: .github/workflows/release-to-public-and-gitee.yml
**修改摘要**: 移除 release changelog 中的构建来源说明
**详细说明**:
- 删除发布脚本生成中文更新日志时的“构建来源”条目
- 保留版本号、对比版本、发布时间和安装说明
**关联文件**:
- `.github/workflows/release-to-public-and-gitee.yml`

## 2026-04-12 02:16:00

**提交哈希**: `d222c0b`
**修改类型**: refactor
**修改范围**: lib/features/sjjx_notice/sjjx_notice_list_page.dart
**修改摘要**: 实践通知列表改为20条窗口渲染并按滚动分批追加
**详细说明**:
- 列表页保留现有一次性取数逻辑，但首屏仅渲染20条通知
- 新增滚动监听，接近底部时每次再追加20条可见项
- 分类切换与刷新时同步重置可见窗口，避免一次性渲染1400多条卡片
- 不修改服务端请求协议，仅优化前端长列表体验与首屏压力
**关联文件**:
- `lib/features/sjjx_notice/sjjx_notice_list_page.dart`

## 2026-04-12 02:08:00

**提交哈希**: `79eefc7`
**修改类型**: fix
**修改范围**: lib/core/auth/zhengfang_auth.dart, lib/features/sjjx_notice/sjjx_notice_service.dart
**修改摘要**: 修正实践通知的 WebVPN 网关会话恢复链路
**详细说明**:
- 新增 WebVPN 网关级会话恢复入口，统一认证改为使用 `https://webvpn.zjxu.edu.cn/login?cas_login=true` 作为 service 建立 WebVPN session
- 实践通知列表请求不再以前置目标页校验驱动，而是围绕 WebVPN proxy url 本身做恢复与重试
- 避免误用 `ydd` 一卡通统一认证链路去恢复 `sjjx` 的 WebVPN 目标会话
- 保留 WebVPN 登录页检测与单次重试，失败时统一收敛为 WebVPN 会话不可用
**关联文件**:
- `lib/core/auth/zhengfang_auth.dart`
- `lib/features/sjjx_notice/sjjx_notice_service.dart`

## 2026-04-12 01:58:00

**提交哈希**: `d1427bb`
**修改类型**: refactor
**修改范围**: lib/features/sjjx_notice/, test/features/sjjx_notice/, test/core/auth/
**修改摘要**: 重构实践通知认证链路为 WebVPN 目标优先的单一路径
**详细说明**:
- 实践通知不再先走 sjjx 直连地址再回退，改为直接按 WebVPN 目标站点处理
- 移除 sjjx service 中统一认证直连与 WebVPN 的嵌套回退，减少 CAS ticket 被无效消耗的链路
- 保留 WebVPN 结果页的二次恢复，但只在 WebVPN 代理地址上重试一次
- 新增 sjjx WebVPN 代理地址构建测试
- 新增 WebVPN 登录页识别测试，并补强实践通知列表页识别逻辑
**关联文件**:
- `lib/features/sjjx_notice/sjjx_notice_service.dart`
- `test/features/sjjx_notice/sjjx_notice_service_test.dart`
- `test/core/auth/zhengfang_auth_test.dart`

## 2026-04-12 01:45:00

**提交哈希**: `37cb347`
**修改类型**: fix
**修改范围**: lib/core/auth/zhengfang_auth.dart, lib/features/sjjx_notice/sjjx_notice_service.dart
**修改摘要**: 修复实践通知(sjjx)无法加载问题
**详细说明**:
- sjjx.zjxu.edu.cn 不在校园网直连范围内，需通过 WebVPN 访问
- 添加 sjjx.zjxu.edu.cn 的 WebVPN 加密主机前缀 (77726476706e69737468656265737421e3fd4b84692a62486b468ca88d1b203b)
- looksLikeSjjxResponseNeedsUnifiedAuth 增加 WebVPN 登录页检测(isZhengfangGatewayLoginUrl)
- _getThroughUnifiedAuth 在统一认证失败时降级到 _getThroughWebVpn
- _getThroughUnifiedAuth 在回退后仍命中登录页时降级到 _getThroughWebVpn
- 简化 DioException 回退流程：统一认证失败直接走 _getThroughUnifiedAuth（内含 WebVPN 降级）
**关联文件**:
- `lib/core/auth/zhengfang_auth.dart`
- `lib/features/sjjx_notice/sjjx_notice_service.dart`

## 2026-04-12 01:10:00

**提交哈希**: `05dc01e`
**修改类型**: fix
**修改范围**: lib/core/auth/unified_auth.dart, test/core/auth/unified_auth_test.dart
**修改摘要**: 修复统一认证 validateSession 误判 CAS 票据重定向为会话失效
**详细说明**:
- 当 CAS 返回 302 重定向到非预定义服务域名（如 jwc.zjxu.edu.cn）但携带 ST- 票据参数时，validateSession 误将有效会话标记为已登出
- 这导致通知公告和一卡通等需要统一认证的功能全部失败
- 新增 urlHasCasTicket() 函数检测重定向 URL 中的 CAS Service Ticket（ST- 前缀）
- validateSession 中 302 判断条件增加 urlHasCasTicket 检测
- 补充相关单元测试用例
**关联文件**:
- `lib/core/auth/unified_auth.dart`
- `test/core/auth/unified_auth_test.dart`

## 2026-04-12 00:08:00

**提交哈希**: `4fcefcf`
**修改类型**: test
**修改范围**: test/features/schedule/
**修改摘要**: 补充课表缓存、调停课规则与学期上下文的单元测试覆盖。
**详细说明**:
- 为 `ScheduleCacheSnapshot` 增加 copyWith 清空时间戳与刷新判定测试
- 为 `CourseChangeRule` 增加课程名归一化、冲突移除和未知类型默认值测试
- 为 `ScheduleTermContext` 增加学年跨年计算和 JSON 往返验证
**关联文件**:
- `test/features/schedule/schedule_cache_snapshot_test.dart`
- `test/features/schedule/schedule_change_rule_test.dart`
- `test/features/schedule/schedule_term_context_test.dart`

## 2026-04-11 23:58:00

**提交哈希**: `1bd53a8`
**修改类型**: feat
**修改范围**: lib/features/notice/, lib/features/sjjx_notice/, lib/app/routes.dart, android/app/src/main/res/xml/network_security_config.xml, pubspec.yaml, test/, integration_test/
**修改摘要**: 完善通知抓取链路并补齐测试基础设施与集成验证入口。
**详细说明**:
- 优化教务处通知与实践教学通知页面交互、过滤与外部 WebView 跳转链路
- 补强通知抓取服务解析逻辑与实践通知分类处理
- 为 `sjjx.zjxu.edu.cn` 增加 Android 明文流量白名单，保证实践通知源可访问
- 引入 `integration_test`，补充 app 启动、主题、凭证存储、日志、网络设置、学期日历、微信拉起等测试覆盖
- 新增测试辅助工具 `test/helpers/`，统一 mock adapter、pump 包装与测试环境重置
- 为设置页、校园卡充值页、登录壳等组件补充或修正测试用例
**关联文件**:
- `lib/features/notice/notice_list_page.dart`
- `lib/features/notice/notice_service.dart`
- `lib/features/sjjx_notice/sjjx_notice_list_page.dart`
- `lib/features/sjjx_notice/sjjx_notice_service.dart`
- `lib/app/routes.dart`
- `android/app/src/main/res/xml/network_security_config.xml`
- `pubspec.yaml`
- `integration_test/app_test.dart`
- `test/helpers/test_setup.dart`
- `test/features/notice/notice_service_test.dart`
- `test/features/sjjx_notice/sjjx_notice_service_test.dart`

## 2026-04-11 23:32:00

**提交哈希**: `ae8cb7b`
**修改类型**: refactor
**修改范围**: lib/core/logging/, lib/core/auth/, lib/core/network/, lib/shared/widgets/, lib/features/settings/, lib/features/campus_card/, lib/features/dorm_electricity/, test/, AGENTS.md, docs/design-guidelines.md
**修改摘要**: 重构日志系统并修复日志相关测试基线，统一高噪音链路的分类与验证约束。
**详细说明**:
- 重写 `AppLogger`，补齐日志分类、`warn` 级别、运行时过滤配置、文件落盘与全局异常接入
- 将 WebView、network、auth 等高噪音链路迁移到分类日志，默认压低 lifecycle/console/verbose 输出，只保留关键故障与决策信号
- 设置页新增日志级别与高噪音开关，便于按需排障
- 补齐校园卡、电费、更新检查、快捷方式、微信拉起等外围模块日志分类迁移
- 修复 `PopupMenuButton`、余额卡、更新弹窗、成绩服务等测试基线问题，并为缓存型 service 补充测试 reset 钩子
- 更新 AGENTS 与设计规范文档，沉淀新的日志与测试协作约束
**关联文件**:
- `lib/core/logging/app_logger.dart`
- `lib/main.dart`
- `lib/features/settings/settings_page.dart`
- `lib/shared/widgets/webview_page.dart`
- `lib/core/network/dio_client.dart`
- `lib/core/auth/zhengfang_auth.dart`
- `lib/core/auth/unified_auth.dart`
- `lib/features/campus_card/campus_card_page.dart`
- `lib/features/dorm_electricity/dorm_electricity_service.dart`
- `test/features/campus_card/campus_card_page_test.dart`
- `AGENTS.md`
- `docs/design-guidelines.md`

## 2026-04-11 21:20:00

**提交哈希**: `fc14837`
**修改类型**: chore
**修改范围**: .github/workflows/, AGENTS.md, docs/design-guidelines.md
**修改摘要**: 将发版构建迁移到 dev 仓统一构建并分发到 public GitHub 与 Gitee。
**详细说明**:
- 新增 dev 仓 `release-to-public-and-gitee.yml`，由 GitHub Actions 在 dev 仓内构建 APK
- 同一份构建产物由 workflow 直接分发到 public GitHub Release 与 Gitee public Release
- 删除旧的 GitHub Release 到 Gitee 的二段同步 workflow，避免链路重复
- 为 `workflow_dispatch` 增加 `dry_run` 开关，便于先做不分发的构建验链
- 更新双仓库发布协作约束说明
**关联文件**:
- `.github/workflows/release-to-public-and-gitee.yml`
- `.github/workflows/sync-github-release-to-gitee.yml`
- `AGENTS.md`
- `docs/design-guidelines.md`

## 2026-04-11 20:38:00

**提交哈希**: 待提交
**修改类型**: fix
**修改范围**: lib/core/auth/zhengfang_auth.dart
**修改摘要**: 修复教务系统登录验证码始终失败的 bug
**详细说明**:
- 移除 login() 中提交登录前调用的 login_logoutAccount 请求
- 该请求会销毁服务端 session，导致已获取的 CSRF token 和验证码全部失效
- 每次输入验证码后登录都返回"验证码错误或已过期"就是这个原因
- 增加登录请求前的 csrf 长度和模式诊断日志
**关联文件**:
- `lib/core/auth/zhengfang_auth.dart`

## 2026-04-10 22:52:46

**提交哈希**: `631cd66`
**修改类型**: fix
**修改范围**: lib/core/auth/, lib/core/network/, lib/features/campus_card/, lib/features/home/, lib/features/schedule/, lib/features/settings/, lib/shared/widgets/, test/core/
**修改摘要**: 拆分统一认证与教务会话存储，并优化代理回退和相关页面交互
**详细说明**:
- 为统一认证和教务系统拆分独立的 Dio 实例与 CookieJar，避免不同登录域共享会话状态
- 为统一认证、WebVPN CAS 与教务关键请求补充系统代理回退逻辑，提升忽略系统 HTTP 代理场景下的兼容性
- 校园卡页改为手动触发余额查询，调整充值文案并优化首页卡片点击反馈
- 课表页在未登录时点击刷新会先跳转登录，设置页明确系统 HTTP 代理开关的适用范围
- 补充 DioClient 初始化行为与统一认证、教务 URL 识别相关测试
**关联文件**:
- `lib/core/auth/unified_auth.dart`
- `lib/core/auth/zhengfang_auth.dart`
- `lib/core/network/dio_client.dart`
- `lib/features/campus_card/campus_card_page.dart`
- `lib/features/campus_card/campus_card_recharge_page.dart`
- `lib/features/home/home_page.dart`
- `lib/features/schedule/schedule_page.dart`
- `lib/features/settings/settings_page.dart`
- `lib/shared/widgets/login_shell.dart`
- `lib/shared/widgets/login_widget.dart`
- `lib/shared/widgets/unified_auth_login_widget.dart`
- `test/core/auth/unified_auth_test.dart`
- `test/core/auth/zhengfang_auth_test.dart`
- `test/core/network/dio_client_test.dart`

## 2026-04-10 20:58:00

**提交哈希**: `3d5920a`
**修改类型**: feat
**修改范围**: lib/shared/widgets/webview_page.dart, lib/shared/widgets/qr_scanner_page.dart, pubspec.yaml
**修改摘要**: 实现 wx.scanQRCode 桥接，支持 H5 页面调用原生扫码
**详细说明**:
- 在微信 SDK stub（_buildWeChatSdkStubResponse）中添加 scanQRCode 方法
- scanQRCode 通过 flutter_inappwebview JS Handler（wxScanQRCode）桥接到 Flutter 原生扫码
- 新增 QrScannerPage 使用 mobile_scanner 包实现原生二维码/条码扫描
- 扫码结果通过 Promise 回传给 H5 页面的 wx.scanQRCode onSuccess 回调
- 支持扫码取消时调用 onError 回调传递 cancel 信息
- pubspec.yaml 添加 mobile_scanner: ^6.0.5 依赖

## 2026-04-10 20:30:00

**提交哈希**: `daea2b1`
**修改类型**: fix
**修改范围**: lib/shared/widgets/webvpn_protected_webview_page.dart
**修改摘要**: 为 WebVPN CAS SSO 自动重定向增加 5 秒超时回退机制
**详细说明**:
- 新增 _casLoginPageSeenAt 字段记录首次命中 CAS 登录页时间
- 当 WebVPN 已认证且 CAS 登录页带 service 参数时，等待 SSO 自动重定向
- 若 5 秒后仍在 CAS 登录页且未触发登录提示，强制弹出手动登录
- 离开 CAS 登录页时清除计时器，避免误触发

## 2026-04-10 20:17:00

**提交哈希**: `c2ed6d7`
**修改类型**: fix
**修改范围**: lib/core/auth/zhengfang_auth.dart, lib/shared/widgets/unified_auth_login_widget.dart, lib/shared/widgets/webvpn_protected_webview_page.dart, lib/shared/widgets/unified_auth_protected_webview_page.dart, lib/features/schedule/schedule_page.dart
**修改摘要**: 修复 WebVPN 已认证状态下验证码加载 404 的问题
**详细说明**:
- 新增 WebVpnAlreadyAuthenticatedException 异常类，检测 WebVPN CAS 会话已有效的情况
- fetchWebVpnCasCaptcha 检测 /login 重定向到非 CAS 登录页（如 getUserDetail）时，判断为已认证状态
- 已认证时跟随重定向链建立会话 Cookie，抛出 WebVpnAlreadyAuthenticatedException
- 登录组件捕获该异常后直接触发 onLoginSuccess 回调，跳过验证码输入
- validateWebVpnProxySession 增加 SSO 重定向链自动恢复逻辑
- 添加 newca.zjxu.edu.cn 的 WebVPN 代理前缀映射
- 课表页面及相关组件同步更新
**关联文件**:
- `lib/core/auth/zhengfang_auth.dart`
- `lib/shared/widgets/unified_auth_login_widget.dart`
- `lib/shared/widgets/webvpn_protected_webview_page.dart`
- `lib/shared/widgets/unified_auth_protected_webview_page.dart`
- `lib/features/schedule/schedule_page.dart`

## 2026-04-10 16:15:00

**提交哈希**: `3ec6f89`
**修改类型**: refactor
**修改范围**: lib/shared/widgets/login_shell.dart, lib/shared/widgets/login_widget.dart, lib/shared/widgets/unified_auth_login_widget.dart
**修改摘要**: 优化登录界面视觉细节，解决拼凑感和对齐问题
**详细说明**:
- 统一 banner 卡片与表单区域水平边距为 16px，消除左右边距不一致
- 表单区域使用 Center + ConstrainedBox(maxWidth: 400) 垂直居中，修复头重脚轻问题
- 验证码行移除硬编码 SizedBox(height:56)，改为 CrossAxisAlignment.center 对齐，验证码图片添加与输入框一致的边框样式
- 按钮文字 letterSpacing 从 2 调整为 0.3，移除「登 录」多余空格
- 输入框 enabled 边框从 BorderSide.none 改为淡灰色 0.8px 边框，提升视觉质感
- 关闭按钮缩小至 36px，减少对水印 Logo 的遮挡；Row 改为 center 对齐
- 副标题增加行高 1.4 与底部留白；badge 标签移除多余描边，垂直居中
**关联文件**:
- `lib/shared/widgets/login_shell.dart`
- `lib/shared/widgets/login_widget.dart`
- `lib/shared/widgets/unified_auth_login_widget.dart`

---

## 2026-04-10 00:38:13

**提交哈希**: `34bb8ce`
**修改类型**: feat
**修改范围**: WebVPN 入口、畅行嘉大、校园卡充值、通用 WebView
**修改摘要**: 统一 WebVPN 一卡通入口路径，并修复图书馆白屏与微信拉起流程。
**详细说明**:
- 将第二课堂和图书馆入口切换为 WebVPN 代理 WebView，统一走一卡通认证
- 为畅行嘉大补齐 WebVPN 登录链路与 API 代理，支持在校外环境下正常登录和加载数据
- 新增原生微信拉起通道，优化校园卡充值跳转体验
- 为通用 WebView 增加被 WebVPN 拒绝的微信 SDK stub 拦截，避免图书馆首页因脚本报错白屏
**关联文件**:
- `android/app/src/main/kotlin/edu/zjxu/jiaxinguniversityportal/MainActivity.kt`
- `lib/app/routes.dart`
- `lib/core/auth/unified_auth.dart`
- `lib/core/auth/zhengfang_auth.dart`
- `lib/core/wechat/wechat_launcher.dart`
- `lib/features/campus_card/campus_card_recharge_page.dart`
- `lib/features/changxing_jiada/changxing_jiada_page.dart`
- `lib/features/changxing_jiada/changxing_jiada_service.dart`
- `lib/shared/widgets/webview_page.dart`
- `lib/shared/widgets/webvpn_cas_login_widget.dart`
- `lib/shared/widgets/webvpn_protected_webview_page.dart`
- `test/core/auth/unified_auth_test.dart`
- `test/core/auth/zhengfang_auth_test.dart`
- `test/features/campus_card/campus_card_recharge_page_test.dart`

---

## 2026-04-09 23:59:34

**提交哈希**: `3f0530c`
**修改类型**: chore
**修改范围**: `.gitignore`
**修改摘要**: 忽略本地开源版镜像目录，避免误追踪外部同步仓库。
**详细说明**:
- 将 `JXU-Portal-public/` 加入主仓库忽略规则
- 避免把由 GitHub Actions 同步的开源镜像目录误提交到当前私有主仓库
- 保持主仓库工作树状态更干净，减少后续提交噪音
**关联文件**:
- `.gitignore`

---

## 2026-04-09 23:52:56

**提交哈希**: `8f3efaa`
**修改类型**: feat
**修改范围**: 第二课堂入口、校园卡充值、课表、通用 WebView
**修改摘要**: 新增第二课堂统一认证入口，并优化校园卡充值流程与课表周视图性能。
**详细说明**:
- 新增第二课堂路由与首页入口，并补充统一认证登录态识别范围
- 扩展通用 WebView 与受保护 WebView 的导航回调和钉钉环境模拟开关
- 新增校园卡充值中转页，支持拉起微信充值、复制链接，并修复成功跳转后的提示上下文风险
- 优化课表周次区间解析缓存、邻近周视图预热和非本周课程展示逻辑
- 补充首页入口、统一认证、校园卡充值页和课表周次解析测试
**关联文件**:
- `lib/app/routes.dart`
- `lib/core/auth/unified_auth.dart`
- `lib/features/campus_card/campus_card_page.dart`
- `lib/features/campus_card/campus_card_recharge_page.dart`
- `lib/features/home/home_page.dart`
- `lib/features/schedule/schedule_model.dart`
- `lib/features/schedule/schedule_page.dart`
- `lib/shared/widgets/unified_auth_protected_webview_page.dart`
- `lib/shared/widgets/webview_page.dart`
- `test/core/auth/unified_auth_test.dart`
- `test/features/campus_card/campus_card_recharge_page_test.dart`
- `test/features/home/home_page_test.dart`
- `test/features/schedule/schedule_model_test.dart`

---

## 2026-04-08 22:15:00

**提交哈希**: `dc07552`
**修改类型**: style
**修改范围**: "我的"页面
**修改摘要**: 优化"我的"页面视觉效果，统一装饰风格
**详细说明**:
- 修复渐变颜色测试值，恢复白色背景
- 统一卡片装饰风格：边框、阴影、圆角20
- 账户状态卡片改为 Container 统一装饰
- 设置入口改为自定义卡片布局，与其他卡片风格一致
- 按钮添加图标（登录、刷新），视觉更清晰
- 调整页面边距：顶部12→16，底部24→32
- 卡片内边距统一为20
**关联文件**:
- `lib/features/my/my_page.dart`

---

## 2026-04-09 13:25:36

**提交哈希**: `b6e4360`
**修改类型**: chore
**修改范围**: `.sisyphus`、仓库根目录工具依赖
**修改摘要**: 清理西西弗斯产物并移除根目录冗余 ADB 相关 DLL
**详细说明**:
- 删除不再使用的 `.sisyphus` 规划与笔记文件
- 删除仓库根目录下已不再保留的 ADB 相关 DLL 文件
- 保留 `tools/` 下本地 ADB 文件为未跟踪状态，不纳入版本控制
**关联文件**:
- `.sisyphus/boulder.json`
- `.sisyphus/notepads/homepage-refactor/learnings.md`
- `.sisyphus/plans/homepage-refactor.md`
- `AdbWinApi.dll`
- `AdbWinUsbApi.dll`
- `libwinpthread-1.dll`

## 2026-04-09 13:22:07

**提交哈希**: `3f1475e`
**修改类型**: fix
**修改范围**: 统一认证登录跳转判定
**修改摘要**: 修复统一认证相对跳转地址被误判为未登录的问题
**详细说明**:
- 让统一认证登录页判定兼容 CAS 返回的相对登录地址
- 让统一认证成功跳转判定兼容相对 `casClient/login` 地址
- 补充统一认证 URL 判定回归测试，覆盖相对跳转场景
**关联文件**:
- `lib/core/auth/unified_auth.dart`
- `test/core/auth/unified_auth_test.dart`

## 2026-04-09 13:16:22

**提交哈希**: `0808c71`
**修改类型**: fix
**修改范围**: 统一认证、我的页、受保护 WebView
**修改摘要**: 修复统一认证登录态误判并统一一卡通相关认证文案
**详细说明**:
- 为统一认证补充会话校验逻辑，避免仅凭本地 session 标记误判已登录
- 我的页在展示统一认证和教务状态前先执行校验，减少“显示已登录但点进去还要重新认证”的情况
- 统一认证受保护 WebView 在进入服务页前先确认会话有效，失效时直接回登录界面
- 统一“一卡通/统一认证”相关文案，并补充统一认证状态与识别测试
**关联文件**:
- `lib/core/auth/unified_auth.dart`
- `lib/core/auth/zhengfang_auth.dart`
- `lib/features/my/my_page.dart`
- `lib/features/my/unified_auth_login_page.dart`
- `lib/features/campus_card/campus_card_page.dart`
- `lib/features/campus_card/campus_card_payment_page.dart`
- `lib/features/service_hall/service_hall_page.dart`
- `lib/shared/widgets/unified_auth_protected_webview_page.dart`
- `test/core/auth/unified_auth_test.dart`
- `test/features/my/my_page_test.dart`

---

## 2026-04-08 10:20:00

**提交哈希**: `4a9d596`
**修改类型**: refactor
**修改范围**: 宿舍电费设置页面、"我的"页面
**修改摘要**: 优化宿舍电费设置页面代码结构，调整"我的"页面颜色测试
**详细说明**:
- 宿舍电费设置：删除冗余的_restoreSavedConfig方法，简化代码
- 格式化代码，提高可读性
- 我的页面：调整颜色测试
**关联文件**:
- `lib/features/dorm_electricity/dorm_electricity_settings_page.dart`
- `lib/features/my/my_page.dart`

---

**提交哈希**: `cf761b8`
**修改类型**: style
**修改范围**: 首页卡片装饰
**修改摘要**: 统一所有首页卡片的装饰风格（边框、阴影、圆角）
**详细说明**:
- 宿舍电费卡片：圆角20，添加边框和阴影，调整padding
- 寝室服务卡片：圆角20，添加边框和阴影，调整padding
- 学习服务卡片：圆角20，添加边框和阴影，调整padding
- 公告卡片：圆角20，添加边框和阴影，调整padding
- 成绩卡片：圆角20，添加边框和阴影，调整padding
- 更多服务卡片：圆角20，添加边框和阴影，调整padding
- 统一padding: 水平20，垂直16（从all(16)调整）
- 边框：1像素，outline颜色20-30%透明度
- 阴影：黑色5%透明度，模糊半径10，偏移(0, 2)
**关联文件**:
- `lib/features/home/home_page.dart`

---

**提交哈希**: `c40ffc4`
**修改类型**: fix
**修改范围**: WebVPN CAS 登录 (zhengfang_auth.dart)
**修改摘要**: 修复 WebVPN CAS 登录发送明文密码和重定向处理错误
**详细说明**:
- 密码字段从明文改为 AES 加密密文（encryptedPassword），与浏览器行为一致
- 禁用 Dio 自动 followRedirects，改为手动检测 302 + location 判断登录成功
- 新增 `_followWebVpnRedirectChain` 方法，跟随完整 4 跳重定向链建立 session cookie
- 通过 Chrome DevTools 抓包验证：POST 返回 302 → ticket → token-login → 首页
**关联文件**:
- `lib/core/auth/zhengfang_auth.dart`

---

## 2026-04-08 00:24:10

**提交哈希**: `0d574e7`
**修改类型**: fix
**修改范围**: 登录模块 (zhengfang_auth.dart, login_widget.dart)
**修改摘要**: 修复 WebVPN 登录并添加自动 fallback 功能
**详细说明**:
- 修复 WebVPN CAS 验证码字段名: captcha → veriyCode (实际表单字段名)
- 修正 WebVPN 验证码 URL 路径为正确路径
- 添加自动检测网络环境功能，非校园网自动切换到 WebVPN 登录
- WebVPN 一卡通认证成功后同步 Cookie 到 WebView
- 添加 lt 参数到 WebVPN CAS 登录请求
**关联文件**:
- `lib/core/auth/zhengfang_auth.dart`
- `lib/shared/widgets/login_widget.dart`

## 2026-04-07 20:30:00

**提交哈希**: `7f5704a`
**修改类型**: feat
**修改范围**: home_page.dart, dorm_electricity_settings_page.dart, pubspec.yaml, assets/
**修改摘要**: 首页课表卡片添加 SVG 纹理、优化下拉框 UI
**详细说明**:
- 新增 flutter_svg 依赖
- 首页课表卡片添加装饰性 SVG 背景纹理
- 优化下拉框 isExpanded 和文本溢出显示
**关联文件**:
- `lib/features/home/home_page.dart`
- `lib/features/dorm_electricity/dorm_electricity_settings_page.dart`
- `pubspec.yaml`
- `pubspec.lock`
- `assets/header_texture.svg`

## 2026-04-07 16:33:44

**提交哈希**: `1bc8e9d`
**修改类型**: feat
**修改范围**: README.md, lib/features/home/home_page.dart
**修改摘要**: 首页 UI 优化与寝室服务链接
**详细说明**:
- README license 改为 All Rights Reserved
- 寝室服务按钮可点击跳转到宿舍服务网页
- 成绩查询卡片添加右箭头角标
**关联文件**:
- `README.md`
- `lib/features/home/home_page.dart`

## 2026-04-04 23:36:04

**提交哈希**: `6f6b69b`
**修改类型**: chore
**修改范围**: android/gradle.properties, android/gradle/wrapper/gradle-wrapper.properties, android/.gitignore
**修改摘要**: 优化 Android Gradle 构建参数并将缓存目录优先落在项目目录。
**详细说明**:
- 启用 Kotlin 增量编译与 Gradle 并行/缓存以提升后续构建速度
- 将 Gradle Wrapper 分发与压缩包存储从用户目录切换到项目目录
- 新增 /.gradle-user-home/ 忽略规则，避免误提交本地缓存
**关联文件**:
- `android/gradle.properties`
- `android/gradle/wrapper/gradle-wrapper.properties`
- `android/.gitignore`

## 2026-04-05 00:16:44

**提交哈希**: $hash
**修改类型**: chore
**修改范围**: tools/flutter_with_system_proxy.ps1
**修改摘要**: 新增按系统代理同步并执行 Flutter 的一键脚本。
**详细说明**:
- 读取 Windows 用户系统代理配置（ProxyEnable/ProxyServer）
- 将系统代理强制映射到当前终端 HTTP_PROXY/HTTPS_PROXY/ALL_PROXY
- 当系统代理关闭时自动清理代理变量，避免 Gradle 继承旧值
- 支持参数透传到 flutter，并提供 -SkipFlutter 仅同步代理模式
**关联文件**:
- 	ools/flutter_with_system_proxy.ps1

## 2026-04-05 00:27:00

**提交哈希**: $hash
**修改类型**: chore
**修改范围**: android/build.gradle.kts, android/settings.gradle.kts, tools/flutter_with_system_proxy.ps1
**修改摘要**: 配置 Gradle 阿里云镜像并统一 Flutter 国内源环境变量。
**详细说明**:
- 在 allprojects 与 pluginManagement 仓库中增加阿里云 google/public/jcenter 镜像
- 保留官方仓库作为回退，避免单镜像故障导致完全不可用
- 脚本启动时固定写入 PUB_HOSTED_URL 与 FLUTTER_STORAGE_BASE_URL
**关联文件**:
- android/build.gradle.kts
- android/settings.gradle.kts
- 	ools/flutter_with_system_proxy.ps1


## 2026-04-05 13:52:59

**提交哈希**: $hash
**修改类型**: fix
**修改范围**: lib/shared/widgets/ship_card.dart
**修改摘要**: 修复 ShipCard 暗色模式适配并优化 padding API
**详细说明**:
- 统一使用 Theme.of(context).colorScheme 获取颜色
- 背景色使用 surfaceContainerLowest (浅色) / surfaceContainerHighest (暗色)
- 边框色使用 outlineVariant.withOpacity(0.3)
- 添加 ClipBehavior.none 修复内容截断问题
- 支持 EdgeInsetsGeometry padding 参数
- flutter analyze 0 errors
**关联文件**:
- `lib/shared/widgets/ship_card.dart`

## 2026-04-05 14:03:40

**提交哈希**: `f7c2a4f`
**修改类型**: fix
**修改范围**: lib/features/schedule/schedule_page.dart
**修改摘要**: 修复课表页面课程卡片暗色模式适配
**详细说明**:
- 课程背景颜色改用 _courseColors 列表硬编码颜色
- 暗色模式下卡片背景色加深 (课程颜色 withOpacity(0.25))
- 课程文字颜色固定为 onSurface
- flutter analyze 0 errors
**关联文件**:
- `lib/features/schedule/schedule_page.dart`

## 2026-04-05 14:12:10

**提交哈希**: `d4e8b2a`
**修改类型**: refactor
**修改范围**: lib/features/home/home_page.dart
**修改摘要**: 重构首页布局结构
**详细说明**:
- 移除顶部 TabBar 和 "全部/课程/成绩/校园卡" 分类
- 移除 "校园卡" 独立卡片模块
- 使用 SingleChildScrollView + Column 实现简洁布局
- 新增固定酒红色头部卡片 (AppColors.primary, radius 12, padding 16)
- 保留 NextClassCard 三种状态 (未登录/已登录无课/已登录有课)
- 设置页面底色为 #F5F5F5 (浅色模式), 暗色模式保持系统默认
- 移除 _NextClassCard 类, 合并逻辑到 _buildHeader 和 _buildCourseContent
- flutter analyze 0 errors
**关联文件**:
- `lib/features/home/home_page.dart`

## 2026-04-05 14:30:22

**提交哈希**: `9c1f91d`
**修改类型**: refactor
**修改范围**: lib/features/home/home_page.dart
**修改摘要**: 替换滑动概览为扁平统计栏
**详细说明**:
- 将 _buildTodayOverview() 从水平滚动 ListView 重构为 Row + Expanded 扁平布局
- 4 项统计之间添加垂直分割线（1px，#E0E0E0，暗色模式用 white.withValues(alpha:0.08)）
- 白色背景容器（暗色模式用 surfaceContainerLowest），圆角 8dp
- 内边距调整为垂直 12dp / 水平 16dp
- 仅卡余额动态绑定 _campusCardBalance，其余硬编码
- 删除旧的 _OverviewItem 类，新增 _StatItem 数据类
**关联文件**:
- `lib/features/home/home_page.dart`

## 2026-04-06 12:55:36

**提交哈希**: `2a90aef`
**修改类型**: fix
**修改范围**: lib/features/home/home_page.dart
**修改摘要**: 统一首页成绩查询卡片宽度
**详细说明**:
- 为成绩查询卡片增加 `width: double.infinity`
- 修复右侧列中成绩卡片按内容收缩导致的视觉宽度不一致
- 保持首页公告、成绩、更多服务三张卡片的列宽表现一致
**关联文件**:
- `lib/features/home/home_page.dart`

## 2026-04-06 13:06:32

**提交哈希**: `11c7438`
**修改类型**: fix
**修改范围**: lib/features/schedule/schedule_page.dart
**修改摘要**: 优化课表页周次头部与课程块布局
**详细说明**:
- 为课表头部增加 `第X周` 与 `本周/非本周` 两行状态展示
- 为周一到周日补充对应日期，保留当前主题并高亮当天日期
- 重构每日课程排布逻辑，改为按真实冲突列数定位课程块
- 收紧窄课程块的文案展示策略，修复 `RenderFlex overflow`
**关联文件**:
- `lib/features/schedule/schedule_page.dart`

## 2026-04-06 13:09:08

**提交哈希**: `a0d37e5`
**修改类型**: fix
**修改范围**: lib/features/schedule/schedule_page.dart, lib/features/home/home_page.dart
**修改摘要**: 移除课表周次横条与首页不可用按钮
**详细说明**:
- 删除课表页顶部周次选择横条，保留左右滑动切周能力
- 让课表内容从日期头直接开始，减少顶部冗余信息
- 删除首页下节课卡片中的“签到”和“导航去这里”按钮
- 清理对应的无用私有组件定义
**关联文件**:
- `lib/features/schedule/schedule_page.dart`
- `lib/features/home/home_page.dart`

## 2026-04-06 13:11:23

**提交哈希**: `a17139e`
**修改类型**: fix
**修改范围**: lib/features/schedule/schedule_page.dart
**修改摘要**: 仅渲染当前查看周课程
**详细说明**:
- 按当前查看周过滤课表数据，只保留该周实际生效的课程
- 避免把其他周次课程一起渲染到同一天中
- 修复课表出现额外细列、视觉上超过七列的问题
**关联文件**:
- `lib/features/schedule/schedule_page.dart`

## 2026-04-06 13:20:41

**提交哈希**: `98f61ee`
**修改类型**: fix
**修改范围**: lib/shared/widgets/webview_page.dart, lib/features/service_hall/service_hall_page.dart, lib/features/campus_card/campus_card_page.dart, lib/features/home/home_page.dart
**修改摘要**: 精简校园卡入口并改进 WebView 诊断
**详细说明**:
- 过滤 WebView 中 DingTalk bridge 注入噪音日志，补充主框架加载与错误日志
- 为 Android WebView 启用 `useHybridComposition`，并增加疑似白屏检测
- 将服务大厅入口改为完整首页路由，避免进入空白壳页
- 首页校园卡卡片右下角新增付款码快捷入口
- 校园卡页删除占位交易记录，仅保留充值和账单两个动作卡片
**关联文件**:
- `lib/shared/widgets/webview_page.dart`
- `lib/features/service_hall/service_hall_page.dart`
- `lib/features/campus_card/campus_card_page.dart`
- `lib/features/home/home_page.dart`
## 2026-04-06 13:51:50

**提交哈希**: `bad124c`
**修改类型**: feat
**修改范围**: lib/features/schedule, lib/core/auth, lib/shared/widgets, lib/features/service_hall, lib/features/campus_card, lib/features/home, test/features/schedule
**修改摘要**: 支持课表调补停课解析并新增统一认证原生登录保护页
**详细说明**:
- 解析教务系统待阅事项中的调课、补课、停课消息，并生成按周生效的有效课表
- 课表页恢复展示非本周课程灰色占位，同时保持本周课程优先渲染，减少被细列挤压的问题
- 首页下节课计算改为使用有效课表，避免遗漏调课或补课后的课程
- 新增统一认证原生登录服务与验证码表单，并将服务大厅、校园卡充值和账单入口改为登录后再进入 WebView
- 为课表消息解析与有效课表构建补充单元测试
**关联文件**:
- `lib/features/schedule/schedule_service.dart`
- `lib/features/schedule/schedule_page.dart`
- `lib/features/home/home_page.dart`
- `lib/core/auth/unified_auth.dart`
- `lib/core/auth/credential_store.dart`
- `lib/shared/widgets/unified_auth_login_widget.dart`
- `lib/shared/widgets/unified_auth_protected_webview_page.dart`
- `lib/features/service_hall/service_hall_page.dart`
- `lib/features/campus_card/campus_card_page.dart`
- `test/features/schedule/schedule_service_test.dart`

## 2026-04-06 14:09:12

**提交哈希**: `0921d2b`
**修改类型**: refactor
**修改范围**: lib/features/home/home_page.dart
**修改摘要**: 调整首页服务卡片布局并移除重复成绩入口
**详细说明**:
- 将首页原快捷服务区拆分为宿舍电费卡片和学习服务卡片
- 扩展更多服务卡片，减少首页右下角留白
- 删除重复的成绩入口，仅保留右上角成绩查询卡片
**关联文件**:
- `lib/features/home/home_page.dart`


## 2026-04-07 00:00:00

**提交哈希**: `2f17da0`
**修改类型**: fix
**修改范围**: campus_card, webview_page, unified_auth_protected_webview_page
**修改摘要**: 消费码改用服务大厅 CAS 入口，修复 DingTalk bridge 注入时机与 SSO fragment 剥离问题
**详细说明**:
- 消费码页面从 CCB 直链改为服务大厅 CAS 认证入口（UnifiedAuthProtectedWebViewPage）
- WebViewPage 将 DingTalk bridge mock 移至 AT_DOCUMENT_START 注入，防止 dingtalk.open.js 先执行导致 notInDingTalk 错误
- 修复服务大厅 SSO 登录后 fragment id= 参数被剥离问题，检测到 /wfw 无 id 时自动重载原始 URL
- UnifiedAuthProtectedWebViewPage 新增 Cookie 重同步逻辑，CAS 重定向时先尝试重同步再重载
- CampusCardService 新增 paymentCodeServiceHallUrl 和 serviceHallCasServiceUrl 常量
**关联文件**:
- `lib/features/campus_card/campus_card_payment_page.dart`
- `lib/features/campus_card/campus_card_service.dart`
- `lib/features/campus_card/campus_card_page.dart`
- `lib/shared/widgets/webview_page.dart`
- `lib/shared/widgets/unified_auth_protected_webview_page.dart`

## 2026-04-07 00:01:00

**提交哈希**: `f2f9e6a`
**修改类型**: feat
**修改范围**: dorm_electricity, home, unified_auth
**修改摘要**: 首页展示宿舍电费余量，电费设置恢复已保存配置
**详细说明**:
- 首页新增宿舍电费余量展示，与校园卡余额并列刷新
- DormElectricitySettingsPage 加载时自动恢复已保存的楼栋/房间配置
- DormElectricityService 修复电费正则（可选冒号、dotAll）并补充调试日志
- unified_auth syncCookiesToWebView 改用带路径的完整 URI 以正确匹配子路径 cookie
**关联文件**:
- `lib/features/home/home_page.dart`
- `lib/features/dorm_electricity/dorm_electricity_page.dart`
- `lib/features/dorm_electricity/dorm_electricity_service.dart`
- `lib/features/dorm_electricity/dorm_electricity_settings_page.dart`
- `lib/core/auth/unified_auth.dart`

## 2026-04-07 00:02:00

**提交哈希**: `adc266a`
**修改类型**: refactor
**修改范围**: schedule
**修改摘要**: 课表提取 ScheduleSlotTimes 工具类并改进单双周解析
**详细说明**:
- 新增 ScheduleSlotTimes 工具类，集中管理节次时间映射
- isInWeek 支持"单/双"周修饰符
- 课表页面使用 ScheduleSlotTimes 替换内联时间常量
**关联文件**:
- `lib/features/schedule/schedule_model.dart`
- `lib/features/schedule/schedule_page.dart`

## 2026-04-07 00:10:00

**提交哈希**: `dfb0369`
**修改类型**: fix
**修改范围**: campus_card_payment_page, webview_page, network_security_config
**修改摘要**: 消费码自动跳转付款码页、修复白屏误检测、允许 ecard 明文流量
**详细说明**:
- CampusCardPaymentPage 注入 JS 自动点击消费码，首页付款码按钮直达付款码页
- webview_page 白屏检测加 readyState==complete 条件，避免 SPA 加载中误触发
- network_security_config 新增 ecard.zjxu.edu.cn 明文流量例外，修复备用消费码加载失败
**关联文件**:
- `lib/features/campus_card/campus_card_payment_page.dart`
- `lib/shared/widgets/webview_page.dart`
- `android/app/src/main/res/xml/network_security_config.xml`
## 

**提交哈希**: `0d574e7`
**修改类型**: fix
**修改范围**: 登录模块 (zhengfang_auth.dart, login_widget.dart)
**修改摘要**: 修复 WebVPN 登录并添加自动 fallback 功能
**详细说明**:
- 修复 WebVPN CAS 验证码字段名: captcha → veriyCode (实际表单字段名)
- 修正 WebVPN 验证码 URL 路径为正确路径
- 添加自动检测网络环境功能，非校园网自动切换到 WebVPN 登录
- WebVPN 一卡通认证成功后同步 Cookie 到 WebView
- 添加 lt 参数到 WebVPN CAS 登录请求
**关联文件**:
- `lib/core/auth/zhengfang_auth.dart`
- `lib/shared/widgets/login_widget.dart`

## 2026-04-08 15:20:00

**提交哈希**: `65e166d`
**修改类型**: fix
**修改范围**: auth, home
**修改摘要**: 修复 WebVPN CAS 登录 AES 密钥，拆分寝室服务卡片
**详细说明**:
- 修复 AES 加密密钥从错误的 `__vpn_host_crypt_key` 改为正确的 `key_value_123456`
- 将宿舍电费卡片中的寝室服务按钮移除，拆分为独立宽幅卡片
- 简化更多服务卡片布局
**关联文件**:
- `lib/core/auth/zhengfang_auth.dart`
- `lib/features/home/home_page.dart`

## 2026-04-08 10:00:36

**提交哈希**: `5baebe1`
**修改类型**: fix
**修改范围**: home
**修改摘要**: 首页校园卡余额未登录提示增加未刷新说明
**详细说明**:
- 首页校园卡余额组件在未获取余额时提示改为“余额未刷新，请先登录一卡通”
- 保持余额刷新逻辑与页面跳转行为不变
**关联文件**:
- `lib/features/home/home_page.dart`

## 2026-04-08 10:05:51

**提交哈希**: `5a61a3b`
**修改类型**: fix
**修改范围**: home
**修改摘要**: 首页寝室服务卡片上移到右侧服务列空位
**详细说明**:
- 移除底部独立宽幅寝室服务卡片
- 在右侧列“更多服务”下方新增寝室服务卡片，填补瀑布流空位
**关联文件**:
- `lib/features/home/home_page.dart`

## 2026-04-08 10:12:06

**提交哈希**: `e8fd29b`
**修改类型**: feat
**修改范围**: home
**修改摘要**: 调整首页右侧服务卡片顺序并新增畅行嘉大小组件
**详细说明**:
- 右侧列卡片顺序调整为：寝室服务 -> 畅行嘉大 -> 更多服务
- 寝室服务副文案去除“离返校登记”，仅保留“电费查询、故障报修”
- 新增畅行嘉大卡片，点击跳转到指定离返校页面 URL
**关联文件**:
- `lib/features/home/home_page.dart`

## 2026-04-08 10:26:29

**提交哈希**: `7afceff`
**修改类型**: feat
**修改范围**: changxing_jiada, home, routes, main
**修改摘要**: 畅行嘉大入口改为原生 Dart 页面，替代 H5 登录与申请列表浏览
**详细说明**:
- 新增畅行嘉大原生模块：验证码获取、账号登录、token 持久化、用户信息与申请列表拉取
- 首页畅行嘉大小组件改为跳转原生页面，不再打开 WebView H5 链接
- 新增 changxing-jiada 路由，并在应用启动时恢复畅行嘉大会话 token
**关联文件**:
- `lib/features/changxing_jiada/changxing_jiada_model.dart`
- `lib/features/changxing_jiada/changxing_jiada_service.dart`
- `lib/features/changxing_jiada/changxing_jiada_page.dart`
- `lib/features/home/home_page.dart`
- `lib/app/routes.dart`
- `lib/main.dart`

## 2026-04-08 10:38:45

**提交哈希**: 5a6defc
**修改类型**: fix
**修改范围**: changxing_jiada, shared/widgets
**修改摘要**: 畅行嘉大登录页改为复用统一认证登录组件样式
**详细说明**:
- 移除畅行嘉大页面自定义账号密码验证码表单，统一为项目现有登录视觉风格
- 为 UnifiedAuthLoginWidget 增加可注入的凭据加载、验证码加载与登录提交流程回调
- 畅行嘉大页面接入原生服务登录回调，登录成功后自动拉取个人信息与申请列表
**关联文件**:
- lib/features/changxing_jiada/changxing_jiada_page.dart
- lib/shared/widgets/unified_auth_login_widget.dart

## 2026-04-08 10:38:45

**提交哈希**: 865dc26
**修改类型**: fix
**修改范围**: home
**修改摘要**: 缩小畅行嘉大小组件图标并改为白底绿色圆环样式
**详细说明**:
- 畅行嘉大图标容器由绿色方形改为白底绿色圆环
- 图标尺寸收紧为仅略大于箭头图标，提升紧凑感
- 保持卡片点击跳转行为与文案不变
**关联文件**:
- lib/features/home/home_page.dart

## 2026-04-08 10:42:45

**提交哈希**: 9108b01
**修改类型**: feat
**修改范围**: home
**修改摘要**: 首页引入大中小三类卡片尺寸并将畅行嘉大改为小正方形
**详细说明**:
- 首页瀑布流新增三类尺寸封装：大正方形、半高长方形、小正方形
- 校园卡余额、宿舍电费、成绩查询卡片统一使用大正方形布局
- 校园公告、寝室服务、更多服务统一使用半高长方形
- 畅行嘉大改为小正方形，避免横向拉伸占满整列
**关联文件**:
- lib/features/home/home_page.dart

## 2026-04-08 10:55:32

**提交哈希**: 9bc62bf
**修改类型**: fix
**修改范围**: home
**修改摘要**: 恢复首页自适应卡片布局并将畅行嘉大改回小方块按钮
**详细说明**:
- 学习服务移回左列，恢复更符合原先使用习惯的首页排布
- 删除固定半高卡片约束，校园公告、寝室服务、更多服务改回内容自适应高度
- 宿舍电费恢复为大卡样式，校园卡与成绩查询统一使用底部箭头
- 畅行嘉大恢复为固定小方块按钮，避免横向撑满整列
**关联文件**:
- lib/features/home/home_page.dart

## 2026-04-08 10:58:51

**提交哈希**: 9985229
**修改类型**: fix
**修改范围**: home, campus_card
**修改摘要**: 畅行嘉大并入学习服务入口并修复校园卡余额抓取后的自动关闭崩溃
**详细说明**:
- 删除首页独立的畅行嘉大卡片，占位改由学习服务列表承载
- 将学习服务中的空教室入口替换为畅行嘉大，并使用畅行嘉大专属绿色圆环箭头图标
- 校园卡余额自动抓取成功后不再直接同步 pop，而是改为 post-frame 的 maybePop，避免 go_router 栈被错误弹空
**关联文件**:
- lib/features/home/home_page.dart

## 2026-04-08 13:24:43

**提交哈希**: `2307a68`
**修改类型**: feat
**修改范围**: schedule, home, auth, main, test
**修改摘要**: 课表接入本地缓存与条件刷新，并在首页展示一卡通/教务状态
**详细说明**:
- 新增课表缓存快照、学期上下文与调停课规则序列化能力，按学号和学期持久化到本地
- ScheduleService 改为缓存优先、按 7 天/1 天窗口分别刷新基础课表和调停课提醒，并合并同学期并发刷新
- 课表页支持未登录时继续查看本地缓存课表，并显示缓存更新时间与刷新提示
- 首页下节课改为读取当前学期缓存，新增一卡通/教务登录状态与课表缓存时间展示
- 补充课表缓存相关测试，并顺手清理宿舍电费设置页与教务认证中的分析告警
**关联文件**:
- `lib/features/schedule/schedule_service.dart`
- `lib/features/schedule/schedule_cache_snapshot.dart`
- `lib/features/schedule/schedule_change_rule.dart`
- `lib/features/schedule/schedule_term_context.dart`
- `lib/features/schedule/schedule_page.dart`
- `lib/features/home/home_page.dart`
- `lib/main.dart`
- `test/features/schedule/schedule_service_test.dart`
- lib/features/campus_card/campus_card_page.dart

## 2026-04-08 11:02:03

**提交哈希**: e4c0c15
**修改类型**: style
**修改范围**: home
**修改摘要**: 调整学习服务中畅行嘉大入口的底色与图标底板配色
**详细说明**:
- 将畅行嘉大入口卡片背景改为更浅的薄荷白，减少灰绿脏感
- 提亮图标底板颜色，让绿色圆环箭头图标更协调
**关联文件**:
- lib/features/home/home_page.dart

## 2026-04-08 11:03:31

**提交哈希**: 0c879ab
**修改类型**: style
**修改范围**: home
**修改摘要**: 统一学习服务中畅行嘉大入口的背景与图标底板颜色
**详细说明**:
- 将畅行嘉大入口卡片背景与图标底板统一为 #F3FAF5
- 保持绿色圆环箭头图标与交互逻辑不变
**关联文件**:
- lib/features/home/home_page.dart

## 2026-04-08 12:23:22

**提交哈希**: 4b246ad
**修改类型**: fix
**修改范围**: home
**修改摘要**: 精简首页寝室服务卡片文案并统一箭头对齐
**详细说明**:
- 删除寝室服务卡片副标题，仅保留单行标题“寝室服务”
- 将卡片中部从双行列布局改为单行文本，避免文案冗余和高度膨胀
- 右侧箭头随卡片内容改为自然垂直居中，与校园公告和更多服务更一致
**关联文件**:
- lib/features/home/home_page.dart

## 2026-04-08 14:43:06

**提交哈希**: `2f3f16c`
**修改类型**: feat
**修改范围**: app/routes, home, my, schedule, dorm_electricity, auth, main, docs
**修改摘要**: 新增主页/我的 MD3 底栏导航并完成状态迁移、刷新节流与课表首开性能优化
**详细说明**:
- 新增 `StatefulShellRoute` 根壳与标准 MD3 `NavigationBar`，一级导航改为“主页/我的”
- 新增“我的”页与一卡通/教务登录入口页，首页头部仅保留下节课与课表缓存状态
- 首页返回刷新改为定向刷新，移除返回即全量 `_refreshAll` 链路，减少无效请求
- 宿舍电费服务新增本地缓存与 30 分钟窗口，主页优先命中缓存，详情页支持强制刷新
- 课表页改为首帧后刷新 + 按周懒计算视图，关闭隐式预构建以降低首次进入卡顿
- `UnifiedAuthService` 与 `ZhengfangAuth` 增加状态通知，页面可自动同步登录态
- 新增 `docs/design-guidelines.md` 设计规范并补充电费缓存单测
**关联文件**:
- `docs/design-guidelines.md`
- `lib/app/routes.dart`
- `lib/app/app_shell_page.dart`
- `lib/features/home/home_page.dart`
- `lib/features/my/my_page.dart`
- `lib/features/schedule/schedule_page.dart`
- `lib/features/dorm_electricity/dorm_electricity_service.dart`
- `lib/core/auth/unified_auth.dart`

## 2026-04-08 14:46:10

**提交哈希**: `5868816`
**修改类型**: chore
**修改范围**: changxing_jiada, tools, repository root
**修改摘要**: 同步本地改动并整理工具文件目录结构
**详细说明**:
- 提交 `changxing_jiada` 页面与服务的本地代码调整
- 将 `adb/fastboot` 等工具文件从仓库根目录迁移到 `tools/` 目录
- 删除根目录临时文件 `analyze_output.txt` 与 `cookies.txt`
**关联文件**:
- `lib/features/changxing_jiada/changxing_jiada_page.dart`
- `lib/features/changxing_jiada/changxing_jiada_service.dart`
- `tools/adb.exe`
- `tools/fastboot.exe`

## 2026-04-08 15:28:38

**提交哈希**: `4a4d55b`
**修改类型**: feat
**修改范围**: changxing_jiada, routes, tests
**修改摘要**: 完成畅行嘉大请假/离校/返校/超时四功能原生化与可编辑提交流程
**详细说明**:
- 新增请假、离校、返校、超时四个原生表单页面，支持新增与编辑回填
- 扩展 `ChangxingJiadaService`，封装详情查询、地区级联、返校开关、附件上传及四类提交/编辑接口
- 首页四按钮改为路由跳转，申请卡片仅待审核状态展示“编辑”入口并按类型分发
- 新增表单校验工具与单元测试，覆盖手机号、时间顺序、返校原因长度、提交接口 path/payload 映射
- 保持 token 注入与 `500001` 失效处理逻辑一致，提交成功后返回并刷新申请列表
**关联文件**:
- `lib/app/routes.dart`
- `lib/features/changxing_jiada/changxing_jiada_page.dart`
- `lib/features/changxing_jiada/changxing_jiada_service.dart`
- `lib/features/changxing_jiada/changxing_leave_form_page.dart`
- `lib/features/changxing_jiada/changxing_back_school_form_page.dart`
- `lib/features/changxing_jiada/changxing_overtime_form_page.dart`
- `test/features/changxing_jiada/changxing_jiada_service_submit_mapping_test.dart`

## 2026-04-08 15:36:19

**提交哈希**: `3a6f1d5`
**修改类型**: fix
**修改范围**: android/gradle
**修改摘要**: 移除仓库级 Gradle 强制代理，修复 file_picker 依赖下载 TLS 握手失败
**详细说明**:
- 删除 `android/gradle.properties` 中固定 `127.0.0.1:7890` 的 HTTP/HTTPS 代理配置
- 保留项目镜像仓库策略，避免本地代理未启动或握手异常导致 Maven Central 下载失败
- 本地执行 `flutter build apk --debug` 已验证可成功构建
**关联文件**:
- `android/gradle.properties`

## 2026-04-08 15:40:48

**提交哈希**: `4751dd2`
**修改类型**: fix
**修改范围**: changxing_jiada/返校登记页面
**修改摘要**: 修复返校登记报到状态分段按钮在未选择状态下的断言崩溃
**详细说明**:
- 为 `SegmentedButton<int>` 增加 `emptySelectionAllowed: true`
- 保持 `_backStatus` 初始为空时不默认选中任何报到状态
- 避免 `selected` 为空集合触发 Flutter 断言导致页面崩溃
**关联文件**:
- `lib/features/changxing_jiada/changxing_back_school_form_page.dart`

## 2026-04-08 15:45:17

**提交哈希**: `9af78d0`
**修改类型**: style
**修改范围**: home/课表头部卡片
**修改摘要**: 将下节课程标题标签调整为胶囊圆角并补充细边框
**详细说明**:
- 课程标题容器圆角从 `BorderRadius.circular(4)` 调整为 `BorderRadius.circular(999)`
- 新增半透明白色边框，提升在红色渐变背景上的视觉分层
- 保持现有布局与文案不变，仅优化显示样式
**关联文件**:
- `lib/features/home/home_page.dart`

## 2026-04-08 15:47:40

**提交哈希**: `97f3415`
**修改类型**: style
**修改范围**: home/课表头部双胶囊文案样式
**修改摘要**: 统一首页两个胶囊文案的视觉字重与清晰度
**详细说明**:
- 课程名胶囊字体由 `13/w600` 调整为 `12/w500`，降低视觉厚重感
- 课程名文字颜色改为 `Colors.white.withValues(alpha: 0.95)`，与课表胶囊一致
- 增加 `maxLines: 1` 与 `TextOverflow.ellipsis`，防止长课程名撑破布局
**关联文件**:
- `lib/features/home/home_page.dart`

## 2026-04-08 15:49:33

**提交哈希**: `a9d5aa8`
**修改类型**: style
**修改范围**: home/课表头部卡片
**修改摘要**: 上移课表状态胶囊并改为更新时间文案
**详细说明**:
- 将课表状态胶囊从课程信息区上方移动到“第X周”标题下方
- 胶囊文案改为 `更新于xxxx时间` 形式，无缓存时显示 `未更新`
- 调整胶囊内边距为更紧凑尺寸，减少头部纵向占用
**关联文件**:
- `lib/features/home/home_page.dart`

## 2026-04-08 15:51:13

**提交哈希**: `5f60c13`
**修改类型**: style
**修改范围**: home/课表头部卡片
**修改摘要**: 更新时间胶囊改为角落浮层，避免挤压下方课程信息布局
**详细说明**:
- 将更新时间胶囊从主内容流中移出，改为卡片右上角 `Positioned` 浮层
- 胶囊文案仅保留 `更新于xx-xx xx:xx`，不再显示 `课表` 前缀
- 调整为半透明小字号和轻字重，降低视觉干扰
**关联文件**:
- `lib/features/home/home_page.dart`

## 2026-04-08 15:55:08

**提交哈希**: `2b59058`
**修改类型**: style
**修改范围**: home/课表头部卡片
**修改摘要**: 将更新时间胶囊左移到标题区中左位置，避免与右上元素冲突
**详细说明**:
- 将更新时间胶囊定位由 `right: 56` 调整为 `left: 154`
- 保持胶囊为浮层 `Positioned`，不参与正文布局，不挤压下方课程信息
- 改善右上角校徽纹理与通知图标附近的视觉拥挤
**关联文件**:
- `lib/features/home/home_page.dart`

## 2026-04-08 16:34:06

**提交哈希**: `0cdc555`
**修改类型**: style
**修改范围**: home/课表状态浮层
**修改摘要**: 将首页课表状态标签继续向左微调
**详细说明**:
- 将首页头部课表状态浮层的横向定位由 `left: 154` 调整为 `left: 146`
- 保持标签尺寸、透明度、文字样式与现有布局不变
- 仅做位置微调，避免影响其他首页头部元素
**关联文件**:
- `lib/features/home/home_page.dart`

## 2026-04-08 16:53:16

**提交哈希**: `a51b3a1`
**修改类型**: style
**修改范围**: home/首页课表状态胶囊
**修改摘要**: 将首页课表状态胶囊移出 header 并调整为页面顶部辅助状态
**详细说明**:
- 将课表状态胶囊从首页 header 卡片内部移除，改为放置在 `SafeArea` 下方的内容区左上角
- 为胶囊增加与 header 一致的横向对齐和 `8` 垂直间距，避免与 header 内容、纹理和图标抢空间
- 保留胶囊的小尺寸与轻量视觉，同时优化其在浅色页面背景下的边框、底色和文字可读性
**关联文件**:
- `lib/features/home/home_page.dart`

## 2026-04-08 17:49:30

**提交哈希**: `266561a`
**修改类型**: style
**修改范围**: home/课表状态胶囊文案
**修改摘要**: 将首页课表状态胶囊改为课表更新时间文案
**详细说明**:
- 将有缓存时的课表状态文案从 `更新于xx-xx xx:xx` 调整为 `课表更新于xx-xx xx:xx`
- 保留无缓存时的 `未更新` 文案作为兜底状态
- 仅调整文案，不修改胶囊布局与样式
**关联文件**:
- `lib/features/home/home_page.dart`

## 2026-04-08 17:55:48

**提交哈希**: `ab3d59a`
**修改类型**: style
**修改范围**: home/宿舍电费卡片
**修改摘要**: 调整宿舍电费半高卡片文字间距，降低拥挤感
**详细说明**:
- 将宿舍电费卡片标题与副文案之间的垂直间距由 `2` 调整为 `6`
- 保持卡片半高布局、文字内容和样式不变
- 仅优化视觉呼吸感，避免标题与数值文案贴得过近
**关联文件**:
- `lib/features/home/home_page.dart`

## 2026-04-08 18:35:00

**提交哈希**: `d9b7eb0`
**修改类型**: fix
**修改范围**: 启动流程/统一认证会话恢复
**修改摘要**: 修复应用启动阶段等待统一认证 Cookie 同步导致卡在启动页的问题
**详细说明**:
- 为统一认证会话恢复增加可选的非阻塞 Cookie 同步模式
- 将启动阶段的统一认证恢复调整为先恢复登录态，再后台同步 WebView Cookie
- 为后台 Cookie 同步增加异常兜底日志，避免同步失败影响应用启动
**关联文件**:
- `lib/main.dart`
- `lib/core/auth/unified_auth.dart`

## 2026-04-08 18:52:21

**提交哈希**: `ae4a7f3`
**修改类型**: fix
**修改范围**: 首页/校园卡卡片布局
**修改摘要**: 修复首页校园卡卡片在滚动容器中的布局约束异常
**详细说明**:
- 为校园卡卡片内容列添加 `mainAxisSize: MainAxisSize.min`
- 移除顶部区域不必要的固定水平占位，降低布局约束冲突风险
- 保持卡片主体结构和其它未提交样式调整不变
**关联文件**:
- `lib/features/home/home_page.dart`

## 2026-04-08 18:52:21

**提交哈希**: `88aff55`
**修改类型**: fix
**修改范围**: 首页/校园卡卡片视觉对齐
**修改摘要**: 将校园卡卡片高度调整为 153 并让付款码区域贴齐右上角
**详细说明**:
- 为校园卡卡片设置固定高度 `153`
- 将顶部 `Row` 设置为顶部对齐，保证左右两侧元素都贴齐上边缘
- 使用 `Spacer()` 将付款码区域推至右上角
**关联文件**:
- `lib/features/home/home_page.dart`
- `docs/audit-log.md`

## 2026-04-08 21:52:00

**提交哈希**: `6254adc`
**修改类型**: fix
**修改范围**: 首页/校园卡卡片
**修改摘要**: 调整首页校园卡金额数字与单位的对齐和间距
**详细说明**:
- 将金额显示从 `RichText` 改为数字与单位分离布局
- 使用基线对齐修正数字与“元”的垂直位置
- 增加数字与单位之间的横向间距，缓解视觉过近问题
**关联文件**:
- `lib/features/home/home_page.dart`
- `docs/audit-log.md`

## 2026-04-08 21:18:00

**提交哈希**: `c96947a`
**修改类型**: fix
**修改范围**: 统一认证/一卡通登录
**修改摘要**: 为一卡通统一认证增加系统代理回退重试
**详细说明**:
- 为统一认证请求增加直连失败后的系统代理回退逻辑
- 覆盖登录上下文获取、验证码请求、登录提交与登录成功后的重定向链
- 缓解模拟器或依赖系统代理环境下一卡通登录卡在 CAS 请求的问题
**关联文件**:
- `lib/core/auth/unified_auth.dart`
- `docs/audit-log.md`

## 2026-04-08 21:28:00

**提交哈希**: `5158e16`
**修改类型**: fix
**修改范围**: 宿舍电费/寝室服务网络请求
**修改摘要**: 为宿舍电费相关请求增加系统代理回退与域名解析失败提示
**详细说明**:
- 为宿舍电费查询、楼栋列表、房间列表接口增加直连失败后的系统代理重试
- 针对 `Failed host lookup` 增加更明确的错误提示，提示关闭“忽略系统代理”或连接校园网
- 缓解 `jdhq.wap.zjxu.edu.cn` 在模拟器或代理环境下无法解析的问题
**关联文件**:
- `lib/features/dorm_electricity/dorm_electricity_service.dart`
- `docs/audit-log.md`

## 2026-04-08 21:40:00

**提交哈希**: `8757a3d`
**修改类型**: fix
**修改范围**: 宿舍电费/页面加载体验
**修改摘要**: 为宿舍电费请求增加总超时兜底并展示具体错误原因
**详细说明**:
- 为宿舍电费相关请求增加 12 秒总超时，避免 DNS 或连接阶段长时间卡住
- 在总超时场景下继续保留系统代理回退逻辑
- 将寝室电费页错误横幅改为直接展示具体错误信息，方便判断是超时、解析失败还是域名解析问题
**关联文件**:
- `lib/features/dorm_electricity/dorm_electricity_service.dart`
- `lib/features/dorm_electricity/dorm_electricity_page.dart`
- `docs/audit-log.md`

## 2026-04-08 20:36:00

**提交哈希**: `e3950b4`
**修改类型**: fix
**修改范围**: 首页/校园卡卡片
**修改摘要**: 修复付款码胶囊左移后触发的容器断言异常
**详细说明**:
- 将付款码胶囊的负 `margin` 写法改为 `Transform.translate`
- 保留按钮整体左移 4px 的视觉效果
- 避免触发 `Container` 对非负 `margin` 的断言限制
**关联文件**:
- `lib/features/home/home_page.dart`
- `docs/audit-log.md`

## 2026-04-08 20:24:00

**提交哈希**: `519a6c7`
**修改类型**: fix
**修改范围**: 首页/校园卡卡片
**修改摘要**: 微调付款码胶囊位置与视觉重心
**详细说明**:
- 去掉付款码胶囊左侧的额外偏移，让按钮整体更靠左贴近主内容区
- 调整付款码胶囊内部左右留白，修正图标与文字组合的视觉中心
- 顺手修正该卡片代码中的括号闭合与透明度写法，确保分析通过
**关联文件**:
- `lib/features/home/home_page.dart`
- `docs/audit-log.md`

## 2026-04-08 20:12:00

**提交哈希**: `a78b5da`
**修改类型**: fix
**修改范围**: 首页/校园卡卡片
**修改摘要**: 放松校园卡卡片内部间距并修正右下角箭头对齐
**详细说明**:
- 拉开标题、余额与付款码按钮之间的纵向间距，减少卡片内容拥挤感
- 为左侧内容预留右侧空位，避免金额区域与右侧角标互相挤压
- 将右下角箭头改为与宿舍电费卡片一致的底部对齐定位
**关联文件**:
- `lib/features/home/home_page.dart`
- `docs/audit-log.md`

## 2026-04-08 19:03:40

**提交哈希**: `86db3be`
**修改类型**: fix
**修改范围**: 首页/校园卡付款码入口
**修改摘要**: 将付款码入口改为无边样式并扩大可点击区域
**详细说明**:
- 将右上角付款码入口从上下结构改为横向 `图标 + 文案`
- 移除带底色容器，统一与卡片内其它元素的视觉高度关系
- 为付款码入口增加 `HitTestBehavior.opaque`，保证图标和周边文字区域都可点击进入付款码页面
**关联文件**:
- `lib/features/home/home_page.dart`
- `docs/audit-log.md`

## 2026-04-08 18:57:36

**提交哈希**: `9830c95`
**修改类型**: fix
**修改范围**: 首页/校园卡卡片布局
**修改摘要**: 将校园卡卡片改为四角对齐布局，修复固定高度下的底部溢出
**详细说明**:
- 将校园卡卡片主体从纵向 `Column` 改为 `Stack`
- 使用 `Align` 分别定位左上钱包图标、右上付款码、左下余额和右下箭头
- 去掉固定间距堆叠造成的高度挤压，避免 `RenderFlex overflowed by 19 pixels`
**关联文件**:
- `lib/features/home/home_page.dart`
- `docs/audit-log.md`

## 2026-04-08 19:25:53

**提交哈希**: `903ef90`
**修改类型**: feat
**修改范围**: 启动流程、首页、网络初始化、测试
**修改摘要**: 拆分应用 warm-up 阶段并优化首页首帧渲染速度
**详细说明**:
- 新增 `AppBootstrapController`，将首帧前初始化收敛为主题与学期信息，其他恢复逻辑改为首帧后执行
- 为 `DioClient` 和依赖网络客户端的认证/公告/成绩/畅行嘉大服务补充幂等惰性初始化，避免启动期 `LateInitializationError`
- 首页改为先展示占位态，再在本地缓存恢复后同步回填校园卡、电费与下节课数据，并异步补刷新
- 新增 `HomePage` 与 `DioClient` 启动相关测试，验证首帧占位和 warm-up 后回填行为
- 本地回归 `flutter analyze`、`flutter test` 与 `flutter run --profile --trace-startup -d emulator-5554`，首帧时间由 `1993ms` 降至 `1057ms`
**关联文件**:
- `lib/main.dart`
- `lib/app/app_bootstrap_controller.dart`
- `lib/core/network/dio_client.dart`
- `lib/features/home/home_page.dart`
- `test/features/home/home_page_test.dart`

## 2026-04-08 20:02:00

**提交哈希**: `2684f41`
**修改类型**: fix
**修改范围**: 首页/校园卡卡片
**修改摘要**: 调整首页校园卡卡片的余额与付款码布局
**详细说明**:
- 将卡片左上角入口改为“校园卡”标题文字，弱化装饰图标
- 将余额主信息上移，并改为 `金额 + 元` 的显示样式
- 将付款码入口移动到左下角，改为带背景的长方形可点击区域
**关联文件**:
- `lib/features/home/home_page.dart`
- `docs/audit-log.md`
## 2026-04-08 22:07:01

**提交哈希**: `0b134fe`
**修改类型**: fix
**修改范围**: 统一认证网络请求与 Cookie 同步
**修改摘要**: 缩短统一认证请求等待并降低 Cookie 同步导致卡顿的风险
**详细说明**:
- 为统一认证请求增加统一超时控制，并在直连超时后自动回退系统代理重试
- 为 WebView Cookie 同步增加并发保护，避免多处触发导致重复同步
- 将登录成功和已登录上下文中的 Cookie 同步改为后台安全执行，避免阻塞关键交互路径
- 恢复会话时仅在显式需要时触发 Cookie 同步，避免启动阶段额外同步负担
**关联文件**:
- `lib/core/auth/unified_auth.dart`
- `docs/audit-log.md`

## 2026-04-08 22:28:26

**提交哈希**: `794e61e`
**修改类型**: fix
**修改范围**: 教务认证状态与WebView进入流程
**修改摘要**: 修复教务显示已登录但进入服务仍跳转登录页的问题
**详细说明**:
- 新增教务会话有效性校验接口，检测到重定向登录时自动标记登出
- 在我的页进入教务服务前执行会话校验，失效时自动跳转教务登录页
- 修正教务 Cookie 同步中的双斜杠 URL 拼接问题
- 补充 index 页面 URI 的 Cookie 同步，提升 WebView 复用会话命中率
**关联文件**:
- `lib/core/auth/zhengfang_auth.dart`
- `lib/features/my/my_page.dart`
- `docs/audit-log.md`

## 2026-04-08 22:35:08

**提交哈希**: `2be6322`
**修改类型**: fix
**修改范围**: 教务会话校验
**修改摘要**: 修复教务会话校验返回 200 登录页时被误判为已登录
**详细说明**:
- 新增登录页特征识别方法，统一判断教务登录页 HTML
- 会话校验阶段加入标题/字段/提示词检测，覆盖 200 登录页场景
- 命中登录页时自动标记登出，避免继续带假登录态进入 WebView
**关联文件**:
- `lib/core/auth/zhengfang_auth.dart`
- `docs/audit-log.md`

## 2026-04-08 22:38:46

**提交哈希**: `e754f3b`
**修改类型**: fix
**修改范围**: 教务登录上下文与CSRF流程
**修改摘要**: 识别教务已登录重定向并跳过 CSRF 初始化失败分支
**详细说明**:
- 在获取 CSRF 时识别 login_slogin 重定向到 index 的已登录会话
- 新增上下文已登录标记，避免将已登录会话误判为初始化异常
- 登录流程中在已登录上下文下直接返回成功，避免重复刷新验证码
**关联文件**:
- `lib/core/auth/zhengfang_auth.dart`
- `docs/audit-log.md`

## 2026-04-08 22:42:35

**提交哈希**: `ed98558`
**修改类型**: fix
**修改范围**: 我的页/教务入口流程
**修改摘要**: 修复教务登录后回到我的页但未自动进入服务的问题
**详细说明**:
- 教务登录页返回 true 且登录态有效时，自动继续打开教务系统 H5
- 抽取教务服务页面打开方法，统一已登录、失效重登、首次登录三条分支行为
- 保留进入前 Cookie 同步和返回后的状态刷新逻辑
**关联文件**:
- `lib/features/my/my_page.dart`
- `docs/audit-log.md`

## 2026-04-08 22:51:16

**提交哈希**: `1267da4`
**修改类型**: fix
**修改范围**: 教务服务入口与 WebView 会话恢复
**修改摘要**: 修复教务显示已登录但进入服务仍跳回登录页的问题
**详细说明**:
- 新增教务受保护 WebView 页面，在命中 `login_slogin.html` 时自动重同步 Cookie 并重载一次
- 我的页改为进入专用教务服务路由，不再在进入前执行容易误判的教务会话校验
- 在教务受保护页中兜底回退到应用内登录表单，避免继续停留在原始网页登录页
- 补充教务登录 URL 识别测试，覆盖直连和 WebVPN 场景
**关联文件**:
- `lib/features/my/my_page.dart`
- `lib/features/my/academic_service_page.dart`
- `lib/shared/widgets/zhengfang_protected_webview_page.dart`
- `test/shared/widgets/zhengfang_protected_webview_page_test.dart`
- `docs/audit-log.md`

## 2026-04-08 22:59:21

**提交哈希**: `458d30a`
**修改类型**: fix
**修改范围**: 教务 WebView Cookie 接管
**修改摘要**: 修复教务原生登录态无法稳定接管到 WebView 的问题
**详细说明**:
- 教务 WebView 首次加载时追加原生 Cookie 与 Referer 请求头，减少首次请求落回登录页的概率
- 同步到 WebView 前定向清理教务域旧 Cookie，避免历史 `JSESSIONID` 与当前会话冲突
- 将教务受保护页的恢复策略改为重建 WebView 实例，避免同一登录页回调重入导致的 `MissingPluginException`
- 为同步后的 WebView Cookie 增加调试日志，便于继续定位会话下发情况
**关联文件**:
- `lib/core/auth/zhengfang_auth.dart`
- `lib/shared/widgets/webview_page.dart`
- `lib/shared/widgets/zhengfang_protected_webview_page.dart`
- `docs/audit-log.md`

## 2026-04-09 12:30:00

**提交哈希**: `5ff1719`
**修改类型**: fix
**修改范围**: 教务登录认证、首页UI、WebView
**修改摘要**: 修复教务登录旧会话 Cookie 误判及多项 UI 问题
**详细说明**:
- 修复 _refreshCsrfToken 检测到 302 重定向到首页时误判为已有有效会话的 bug
- 旧 JSESSIONID Cookie 导致 Dio 请求被 302 到首页，跳过 CSRF 获取，WebView 白屏
- 现在检测到 302 时先清除所有 Cookie，再重新请求登录页获取真实 CSRF Token
- 提取 _extractCsrfFromHtml 方法复用 HTML 解析逻辑
- 修复 home_page.dart 付款码按钮 Row 溢出（Flexible 包裹 Text）
- 修复 webview_page.dart 多处 setState after dispose 内存泄漏
**关联文件**:
- `lib/core/auth/zhengfang_auth.dart`
- `lib/features/home/home_page.dart`
- `lib/shared/widgets/webview_page.dart`


## 
2026-04-09 12:47:39

**提交哈希**: `83ecbc8`
**修改类型**: fix
**修改范围**: 教务登录、WebVPN 路由、课表请求
**修改摘要**: 修复教务系统在 WebVPN 模式下误判登录成功并继续走直连请求的问题
**详细说明**:
- 修复 WebVPN `/login` 被识别为教务登录成功，导致验证码和登录请求继续使用失效会话的问题
- 统一教务服务 URL 构建、WebView 受保护页 URL 解析和 WebVPN Cookie 头注入逻辑
- 让课表相关请求和 Referer 跟随当前连接模式使用正确地址
- 补充教务登录 URL 识别与模式化 URL 构建测试
**关联文件**:
- `lib/core/auth/zhengfang_auth.dart`
- `lib/core/network/dio_client.dart`
- `lib/features/my/academic_service_page.dart`
- `lib/features/schedule/schedule_service.dart`
- `lib/shared/widgets/zhengfang_protected_webview_page.dart`
- `test/shared/widgets/zhengfang_protected_webview_page_test.dart`
- `test/core/auth/zhengfang_auth_test.dart`

## 2026-04-09 12:52:52

**提交哈希**: `4d2f26e`
**修改类型**: fix
**修改范围**: 我的页/教务系统入口
**修改摘要**: 将我的页教务系统卡片拆分为登录按钮和直接进入 H5 按钮
**详细说明**:
- 教务系统卡片主按钮固定为“登录”，不再在登录成功后自动改成进入服务
- 新增“进入教务系统”按钮，直接打开教务系统 H5 页面
- 已登录状态下进入 H5 前先同步教务 Cookie，减少重新登录概率
- 进入 H5 的 URL 按当前教务连接模式动态拼接，并附带 `_t` 时间戳参数
**关联文件**:
- `lib/features/my/my_page.dart`

## 2026-04-09 13:07:52

**提交哈希**: `7514f27`
**修改类型**: feat
**修改范围**: 教务 WebView / 外部 H5 页面
**修改摘要**: 为教务网页登录页增加底部快捷填充条，复用已保存账号密码
**详细说明**:
- 在 WebView 中识别教务登录页和统一认证登录页，只在登录场景显示快捷填充条
- 复用已保存的教务/一卡通账号密码，支持一键填充、仅填账号、仅填密码
- 对未记住凭据场景增加明确提示，提示先用应用内登录一次后即可复用
- 为教务 H5 外部路由开启快捷填充能力，并补充登录页识别测试
**关联文件**:
- `lib/shared/widgets/webview_page.dart`
- `lib/app/routes.dart`

## 2026-04-09 15:48:00

**提交哈希**: `482961a`
**修改类型**: fix
**修改范围**: 设置页面/主题模式
**修改摘要**: 优化设置页面主题模式显示，修复文本换行问题
**详细说明**:
- 为"跟随系统"文本添加`overflow: TextOverflow.ellipsis`和`softWrap: false`防止换行
- 删除SegmentedButton下方重复的描述ListTile（跟随系统自适应描述）
- 保持"跟随系统"文本清晰可读，避免在某些机型上出现换行问题
- 所有测试通过，flutter analyze无错误
**关联文件**:
- `lib/features/settings/settings_page.dart`
- `lib/features/my/my_page.dart`
- `test/shared/widgets/webview_page_test.dart`

## 2026-04-09 13:01:37
**提交哈希**: `5e2a698`
**修改类型**: fix
**修改范围**: 首页卡片UI
**修改摘要**: 修复首页卡片文本截断和换行问题
**详细说明**:
- 调整寝室服务卡片的内边距和图标大小，提供更合适的文本空间
- 为更多服务卡片添加文本溢出处理，防止换行显示
- 保持寝室服务卡片的省略号显示，确保文本过长时优雅截断
**关联文件**:
- `lib/features/home/home_page.dart`

---

## 2026-04-09 13:12:40

**提交哈希**: `51c1e5b`
**修改类型**: fix
**修改范围**: 首页付款码按钮、学习服务卡片
**修改摘要**: 修复付款码显示不全并优化学习服务卡片布局
**详细说明**:
- 移除付款码文本的Flexible包装，确保文本完整显示
- 重新设计学习服务卡片布局，将三个项目水平排列
- 新增_buildLearningServiceItem方法，统一学习服务项样式
- 删除不再使用的_buildServiceListTile和_buildChangxingJiadaLearningTile方法
**关联文件**:
- `lib/features/home/home_page.dart`

---


## 2026-04-09 15:25:15

**提交哈希**: \541947c\
**修改类型**: fix
**修改范围**: 首页文本显示（学习服务卡片、校园卡付款码）
**修改摘要**: 修复不同手机上文本截断问题，确保付款码始终完整显示
**详细说明**:
- 为学习服务项目文本添加FittedBox，确保在小屏幕上自动缩放
- 为校园卡付款码按钮添加最小宽度约束和Expanded布局，确保文本始终完整显示
- 更新测试用例以匹配实际显示格式（移除¥符号）
**关联文件**:
- \lib/features/home/home_page.dart\
- \	est/features/home/home_page_test.dart\

---

## 2026-04-09 15:34:17

**提交哈希**: \27e4f93\
**修改类型**: fix
**修改范围**: 首页学习服务卡片布局
**修改摘要**: 恢复学习服务卡片为水平布局（图标在左，文本在右）
**详细说明**:
- 将_buildLearningServiceItem方法从垂直布局改为水平布局
- 恢复图标在左、文本在右的布局，与之前版本一致
- 调整图标尺寸（32→36）和内边距（8→12），保持视觉一致性
**关联文件**:
- \lib/features/home/home_page.dart\

---

## 2026-04-09 15:39:15

**提交哈希**: \6baa71\
**修改类型**: fix
**修改范围**: 首页学习服务卡片布局
**修改摘要**: 恢复学习服务卡片为垂直列表布局，每个项目为水平布局
**详细说明**:
- 将学习服务卡片从水平排列改为垂直排列
- 每个项目保持水平布局（图标在左，文本在右）
- 修复布局溢出问题，确保在不同屏幕尺寸下正常显示
**关联文件**:
- \lib/features/home/home_page.dart\

---

## 2026-04-09 15:45:56

**提交哈希**: `7c70f4f`
**修改类型**: fix
**修改范围**: 首页寝室服务和更多服务卡片
**修改摘要**: 统一寝室服务和更多服务widget高度为66px
**详细说明**:
- 调整寝室服务vertical padding从14改为15
- 调整更多服务vertical padding从16改为15，图标高度从40改为36，borderRadius从12改为10
- 现在两个widget高度均为66px
**关联文件**:
- `lib/features/home/home_page.dart`

---

## 2026-04-09 15:54:36

**提交哈希**: `20f6fe9`
**修改类型**: fix
**修改范围**: 首页学习服务卡片-畅行嘉大
**修改摘要**: 恢复畅行嘉大的独立点击跳转功能
**详细说明**:
- 将畅行嘉大从通用_buildLearningServiceItem改为独立方法_buildChangxingJiadaTile
- 恢复点击跳转到changxing-jiada路由
- 保留暗色模式适配和统一水平列表布局样式
**关联文件**:
- `lib/features/home/home_page.dart`

---

## 2026-04-09 16:35:00

**提交哈希**: `2e8d645`
**修改类型**: fix
**修改范围**: 统一认证登录页 / VS Code 调试模式 ANR 修复
**修改摘要**: 修复VS Code调试模式下打开统一认证登录页时ANR死机的问题
**详细说明**:
- `_bootstrapLoginState` 先同步检查 `isLoggedIn`，若已有活跃会话直接回调 `onLoginSuccess`，跳过所有网络IO
- `_refreshLoginContext` 在 `_sessionActive` 已为 true 时跳过网络请求，直接返回空上下文
- `prepareLogin` 在 `_sessionActive` 为 true 时立即返回 true，不走网络
- 在 `_bootstrapLoginState` 各阶段间插入 `Future.delayed(Duration.zero)` 让主线程有机会处理事件循环
- 新增测试：验证 session 快速短路（isLoggedIn 为 true 时跳过 prepareLogin 网络）
- 新增测试：验证 widget 在 isLoggedIn 为 true 时跳过 sessionPreflight 和 captcha
**关联文件**:
- `lib/core/auth/unified_auth.dart`
- `lib/shared/widgets/unified_auth_login_widget.dart`
- `test/core/auth/unified_auth_test.dart`
- `test/shared/widgets/unified_auth_login_widget_test.dart`

---

## 2026-04-09 16:51:00

**提交哈希**: `f09755a`
**修改类型**: fix
**修改范围**: 教务登录网络异常处理
**修改摘要**: 修复教务系统DNS解析失败(SocketException)时的优雅降级
**详细说明**:
- 网络自动检测：直连和WebVPN均不可达时直接提示用户，不再继续请求验证码
- `_refreshCaptcha` 捕获 `DioException`，区分连接错误和一般网络错误，提供针对性提示
- `DioClient` 拦截器将 connectionError/connectionTimeout/receiveTimeout 降级为 debug 日志，避免刷屏
- 所有 48 个测试通过
**关联文件**:
- `lib/core/network/dio_client.dart`
- `lib/shared/widgets/login_widget.dart`

---
## 2026-04-09 18:09:30

**提交哈希**: `bd14ba2`
**修改类型**: feat
**修改范围**: campus_card（消费码）
**修改摘要**: 逆向ecard API实现Flutter原生消费码，脱离WebView
**详细说明**:
- 通过Chrome DevTools MCP抓包分析ecard系统HTTP请求
- 从app.js的uaSg模块逆向发现Sign算法：MD5(params_values_sorted_by_key_joined_with_| + | + secret_key)
- Secret key: ok15we1@oid8x5afd@
- 新增 EcardService 封装ecard API（QueryAccInfo/QueryAccAuth/GetQRCode/GetQRCodeInfo）
- 重写 CampusCardPaymentPage 从WebView方式改为原生QR码显示（使用qr_flutter）
- 消费码加载速度从4+跳WebView中转提升为直接API调用
- 支持QR码状态轮询和支付结果展示
- 新增19个单元测试覆盖MD5/Sign生成/Base64编解码
**关联文件**:
- `lib/features/campus_card/ecard_service.dart`
- `lib/features/campus_card/campus_card_payment_page.dart`
- `test/features/campus_card/ecard_service_test.dart`
- `pubspec.yaml`

---

## 2026-04-09 22:58:27

**提交哈希**: `83d130d`
**修改类型**: feat
**修改范围**: WebView、设置、校园卡、畅行嘉大
**修改摘要**: 优化统一认证 WebView 导航与应用显示设置，并补强校园卡和畅行嘉大相关登录链路。
**详细说明**:
- 新增应用字号控制器与设置页滑杆，启动时恢复字号配置
- 为服务大厅和消费码页面补充返回主页、WebView 内返回与路由观察能力
- 优化统一认证重同步后的 service URL 回跳，并补充真实登录页/回跳 URL 判定测试
- 校园卡充值改为拉起微信认证页，消费码页补充建行 WebView 入口与备用码轮询逻辑
- 修正畅行嘉大 CAS 中转链路判定，避免服务大厅桥接页被误判为统一认证失效
- 调整首页付款码缩放布局与课表暗色模式配色，补充对应回归测试
**关联文件**:
- `lib/app/app.dart`
- `lib/app/text_scale_controller.dart`
- `lib/features/settings/settings_page.dart`
- `lib/shared/widgets/webview_page.dart`
- `lib/shared/widgets/unified_auth_protected_webview_page.dart`
- `lib/features/campus_card/campus_card_payment_page.dart`
- `lib/features/changxing_jiada/changxing_jiada_service.dart`
- `test/features/settings/settings_page_test.dart`

---

## 2026-04-09 23:20:13

**提交哈希**: `fd83ec5`
**修改类型**: docs
**修改范围**: `README.md`
**修改摘要**: 将本地 README 同步为开源版说明并补充致谢信息
**详细说明**:
- 将根目录 README 调整为开源版仓库当前的文档结构与运行说明
- 在致谢中补充学校 H5 基础设施开发者说明
- 统一本地项目对外展示文案，减少两个 README 内容漂移
**关联文件**:
- `README.md`

## 2026-04-10 00:52:14

**提交哈希**: `6e879bc`
**修改类型**: fix
**修改范围**: 首页付款码、成绩查询卡片
**修改摘要**: 修复主页付款码和成绩查询角标对齐问题
**详细说明**:
- 将主页付款码右下角箭头与付款码文本基线对齐
- 将成绩查询卡片右下角箭头与副标题文本基线对齐
- 修改付款码区域布局为Row，使用MainAxisAlignment.spaceBetween
- 修改成绩查询卡片布局为Row，使用MainAxisAlignment.spaceBetween
**关联文件**:
- `lib/features/home/home_page.dart`

## 2026-04-10 00:55:03

**提交哈希**: `3d44777`
**修改类型**: fix
**修改范围**: 首页付款码区域
**修改摘要**: 修复付款码区域Row溢出问题
**详细说明**:
- 将箭头移入付款码按钮内部，避免Row宽度溢出
- 保持箭头与付款码文本基线对齐
- 修复RenderFlex overflowed by 12 pixels on the right错误
**关联文件**:
- `lib/features/home/home_page.dart`

## 2026-04-10 00:56:52

**提交哈希**: `274e77a`
**修改类型**: feat
**修改范围**: 校园卡二级菜单
**修改摘要**: 为校园卡二级菜单添加箭头角标
**详细说明**:
- 为校园卡充值和账单卡片添加右下角箭头角标
- 使用Stack定位箭头在卡片右下角
- 保持卡片原有布局和样式不变
**关联文件**:
- `lib/features/campus_card/campus_card_page.dart`

## 2026-04-10 00:59:58

**提交哈希**: `fd2d85e`
**修改类型**: fix
**修改范围**: 首页宿舍电费卡片
**修改摘要**: 修复宿舍电费卡片箭头与副标题基线对齐问题
**详细说明**:
- 将宿舍电费卡片箭头移入副标题同一行
- 使用Row和MainAxisAlignment.spaceBetween布局
- 确保箭头与副标题文本基线对齐
**关联文件**:
- `lib/features/home/home_page.dart`

## 2026-04-10 01:10:00

**提交哈希**: `de4085d`
**修改类型**: fix
**修改范围**: 校园卡充值模块、项目配置
**修改摘要**: 提取硬编码 WeChat App ID 到 AppConfig，修复密钥泄露告警
**详细说明**:
- 新建 `lib/core/config/app_config.dart`，集中管理第三方 App ID 和 URL 常量
- 重构 `campus_card_recharge_page.dart`，移除内联硬编码，改用 `AppConfig.xiaofubaoRechargeUri`
- 重构测试用例，使用 `AppConfig` 引用替代硬编码 URL 字符串
- 将 `logcat_dump.txt` 加入 `.gitignore` 并从 git 跟踪中移除
**关联文件**:
- `lib/core/config/app_config.dart`
- `lib/features/campus_card/campus_card_recharge_page.dart`
- `test/features/campus_card/campus_card_recharge_page_test.dart`
- `.gitignore`

## 2026-04-10 15:01:25

**提交哈希**: `12c274b`
**修改类型**: feat
**修改范围**: 登录流程、更新检查、版本配置
**修改摘要**: 统一登录改为原生弹窗并接入 GitHub Release 更新检查
**详细说明**:
- 新增 `LoginShell` 与 `AuthRequiredView`，统一认证和教务登录改为原生弹窗交互
- 课表、成绩和受保护 WebView 页面接入新的登录提示流程，减少跳转登录页
- 新增 GitHub Release 更新模型、服务和检查器，首页静默检查并在设置页支持手动检查
- 首页右上角新增更新提示入口，检测到新版本时可直接查看更新说明并跳转下载
- 将应用版本号调整为 `0.1.4+2`，与 `0.1.x` release 版本体系对齐
**关联文件**:
- `lib/shared/widgets/login_shell.dart`
- `lib/shared/widgets/auth_required_view.dart`
- `lib/core/update/update_service.dart`
- `lib/features/home/home_page.dart`
- `lib/features/settings/settings_page.dart`
- `pubspec.yaml`

## 2026-04-11 01:30:00

**提交哈希**: `b6ae559`
**修改类型**: refactor
**修改范围**: 登录体系统一重构
**修改摘要**: 统一一卡通登录页，合并三个登录组件为一个，实现 WebVPN 模式无感切换
**详细说明**:
- 增强 `UnifiedAuthLoginWidget`，新增 `UnifiedAuthMode` 枚举（direct/webVpn）和自动网络检测逻辑
- 启动时自动检测 newca.zjxu.edu.cn 直连可达性，不可达时切换到 WebVPN CAS 模式
- WebVPN 模式通过 `ZhengfangAuth.loginWebVpnCas()` 完成一卡通认证，完全无感切换
- 精简 `LoginWidget`，移除内嵌的 WebVPN CAS 一卡通认证步骤（_authenticateCas、_buildWebVpnCasForm 等）
- 非校园网环境下，教务登录改为先弹统一认证 Modal 完成一卡通认证，再自动继续教务登录
- 删除 `WebVpnCasLoginWidget`，其功能完全由统一认证组件覆盖
- 畅行嘉大页面改用 `showUnifiedAuthLoginModal` 替代内嵌 `WebVpnCasLoginWidget`
- 在 `UnifiedAuthService` 新增 `checkDirectReachable()` 和 `checkWebVpnReachable()` 网络检测静态方法
**关联文件**:
- `lib/core/auth/unified_auth.dart`
- `lib/shared/widgets/unified_auth_login_widget.dart`
- `lib/shared/widgets/login_widget.dart`
- `lib/shared/widgets/login_shell.dart`
- `lib/shared/widgets/webvpn_cas_login_widget.dart`（已删除）
- `lib/features/changxing_jiada/changxing_jiada_page.dart`
- `lib/features/my/unified_auth_login_page.dart`
- `lib/features/my/academic_system_login_page.dart`

## 2026-04-11 01:45:00

**提交哈希**: `9d05d73`
**修改类型**: fix
**修改范围**: 统一认证 WebVPN 登录链路
**修改摘要**: 修复畅行嘉大和教务非校园网场景误走直连统一认证导致 WebVPN session 缺失
**详细说明**:
- 为 `UnifiedAuthLoginWidget` 增加 `forceWebVpn` 开关，允许调用方显式要求建立 WebVPN 登录态
- 强制 WebVPN 模式下跳过 `UnifiedAuthService.isLoggedIn` 的直连短路，避免“统一认证已登录但 WebVPN 未登录”的假成功
- 为统一认证弹窗 `showUnifiedAuthLoginModal` 透传 `forceWebVpn` 参数
- 将教务系统非校园网的一卡通认证前置流程切换为 `forceWebVpn: true`
- 将畅行嘉大的一卡通认证流程切换为 `forceWebVpn: true`，确保 `cas_wap_login` 前已获得 WebVPN session
**关联文件**:
- `lib/shared/widgets/unified_auth_login_widget.dart`
- `lib/shared/widgets/login_shell.dart`
- `lib/shared/widgets/login_widget.dart`
- `lib/features/changxing_jiada/changxing_jiada_page.dart`

## 2026-04-11 02:00:00

**提交哈希**: `9df42a2`
**修改类型**: fix
**修改范围**: WebVPN 受保护页面
**修改摘要**: 为 WebVPN 页面补上原生登录兜底与 WebVPN 模式强制切换
**详细说明**:
- 为 `WebVpnProtectedWebViewPage` 增加登录页检测，命中 `/login` 或 `/cas/login` 时切换到应用内登录流程
- 新增原生认证兜底视图，用户取消弹窗后仍可通过页面按钮重新发起一卡通认证
- 登录成功后重建 WebView，并重新同步 WebVPN Cookie，避免停留在旧登录页实例
- 在准备 WebVPN 会话前显式切换 `ZhengfangAuth` 到 `webVpn` 模式，修复 `syncWebVpnCookiesToWebView()` 在直连模式下空转的问题
**关联文件**:
- `lib/shared/widgets/webvpn_protected_webview_page.dart`

## 2026-04-11 02:10:00

**提交哈希**: `db06034`
**修改类型**: fix
**修改范围**: WebVPN 页面首进体验
**修改摘要**: 为 WebVPN 页面增加首进前置 session 校验，避免先闪网页登录页再切原生登录
**详细说明**:
- 在 `ZhengfangAuth` 新增按目标 URL 校验 WebVPN 代理会话的方法 `validateWebVpnProxySession`
- `WebVpnProtectedWebViewPage` 初始化时先校验目标页面的 WebVPN session，再决定直接加载 WebView 还是先提示登录
- 保持网络异常场景下的宽松策略：校验失败时仍继续尝试加载页面，不直接误判为未登录
- 减少图书馆、第二课堂等 WebVPN-only 页面首次进入时先闪网页登录页的体验问题
**关联文件**:
- `lib/core/auth/zhengfang_auth.dart`
- `lib/shared/widgets/webvpn_protected_webview_page.dart`

## 2026-04-11 02:20:00

**提交哈希**: `01de721`
**修改类型**: refactor
**修改范围**: WebVPN 登录辅助流程、WebVPN 页面过渡态、测试
**修改摘要**: 抽取可复用的 WebVPN 认证/校验入口，并补齐 WebVPN 页面首进校验中的过渡体验
**详细说明**:
- 新增 `showWebVpnUnifiedAuthModal`，统一封装 WebVPN 一卡通认证弹窗，避免各调用点重复传 `forceWebVpn`
- 新增 `validateWebVpnTargetSession`，统一切换到 WebVPN 模式并校验目标 URL 的代理会话
- 教务非校园网流程与畅行嘉大流程切换为复用新的 WebVPN 登录弹窗入口
- WebVPN 受保护页面补充明确的“正在校验 WebVPN 登录态”过渡视图，减少加载阶段的黑盒感
- 更新 `UnifiedAuthLoginWidget` 相关测试，使其只校验 `showHeader: false` 的真实目标，避免依赖异步登录态副作用
**关联文件**:
- `lib/shared/widgets/login_shell.dart`
- `lib/core/auth/zhengfang_auth.dart`
- `lib/shared/widgets/login_widget.dart`
- `lib/features/changxing_jiada/changxing_jiada_page.dart`
- `lib/shared/widgets/webvpn_protected_webview_page.dart`
- `test/shared/widgets/unified_auth_login_widget_test.dart`

## 2026-04-11 02:35:00

**提交哈希**: `02d8883`
**修改类型**: refactor
**修改范围**: schedule
**修改摘要**: 优化课表页分页滚动与课程格渲染，降低重绘开销并微调非本周课程视觉层次
**详细说明**:
- 为课表周分页和课表纵向滚动统一使用 `ClampingScrollPhysics`，收敛滚动行为
- 为每周课表、每日列和课程格增加 `RepaintBoundary`，减少翻页和局部更新时的重绘范围
- 精简课程格配色计算，按当前周/非当前周分别混合底色与强调色，提升层次稳定性
- 保留课程格点击详情交互，同时恢复 `Material + InkWell`，避免点击语义和反馈在重构中退化
**关联文件**:
- `lib/features/schedule/schedule_page.dart`


## 2026-04-10 19:36:25

**提交哈希**: `8644706`
**修改类型**: feat
**修改范围**: sjjx_notice 模块、首页学习服务、路由、notice 修复
**修改摘要**: 添加实践教学管理平台通知列表功能
**详细说明**:
- 新增 SjjxNotice 模型，支持分类标签（学科竞赛/毕业设计/实验教学/实践平台/创新训练）及分类颜色映射
- 新增 SjjxNoticeService 服务，从 sjjx.zjxu.edu.cn 抓取通知公告列表（GBK 编码），使用 charset 包解码
- 新增 SjjxNoticeListPage 页面，含分类筛选器、下拉刷新、点击跳转 WebView 详情
- 首页学习服务卡片新增「实践通知」入口（蓝色，Icons.science_outlined）
- 路由表添加 /sjjx-notice-list
- pubspec.yaml 添加 charset: ^2.0.1 依赖
- 修复 notice_service.dart 空安全运算符警告
**关联文件**:
- `lib/features/sjjx_notice/sjjx_notice_model.dart`
- `lib/features/sjjx_notice/sjjx_notice_service.dart`
- `lib/features/sjjx_notice/sjjx_notice_list_page.dart`
- `lib/app/routes.dart`
- `lib/features/home/home_page.dart`
- `lib/features/notice/notice_service.dart`
- `pubspec.yaml`

## 2026-04-10 20:30:00

**提交哈希**: `7fa833c`
**修改类型**: feat
**修改范围**: Android 快捷方式、课表调课面板、通知模块重构、校园卡页面
**修改摘要**: 添加 Android 桌面快捷方式、课表调课提醒面板及通知模块重构
**详细说明**:
- 新增 AppShortcutService（MethodChannel）+ MainActivity Kotlin 侧支持桌面快捷方式创建及 Deep Link 处理
- 新增 Android shortcuts.xml 静态快捷方式配置和 strings.xml 资源
- 校园卡页面新增「添加至桌面」操作卡片（仅 Android）
- 课表页新增 _ScheduleChangePanel 展示调课/停课/补课提醒（取前 3 条）
- Notice model 精简，移除废弃 fromClassAdjustment/fromNews 工厂方法
- notice_list_page 文案改为「通知公告」，fetchMoreNotices 方法名修正
- main.dart 初始化 AppShortcutService
- 新增 campus_card_page、notice_service、schedule_page 测试
**关联文件**:
- `lib/core/shortcut/app_shortcut_service.dart`
- `lib/features/campus_card/campus_card_page.dart`
- `lib/features/notice/notice_list_page.dart`
- `lib/features/notice/notice_model.dart`
- `lib/features/schedule/schedule_page.dart`
- `lib/main.dart`
- `android/app/src/main/AndroidManifest.xml`
- `android/app/src/main/kotlin/edu/zjxu/jiaxinguniversityportal/MainActivity.kt`
- `android/app/src/main/res/values/strings.xml`
- `android/app/src/main/res/xml/shortcuts.xml`

## 2026-04-10 20:01:26

**提交哈希**: `0b05f8b`
**修改类型**: fix
**修改范围**: 校园卡页面
**修改摘要**: 将校园卡页的桌面快捷方式入口收进右上角菜单并收敛操作区视觉层级
**详细说明**:
- 将 Android 的「添加至桌面」从独立大卡片改为 AppBar 右上角更多菜单入口
- 保留充值和账单两个高频主操作，避免低频操作占据主内容区
- 将余额卡顶部的刷新与显隐切换改为标准 `IconButton` 交互
- 为操作卡补充最小高度与文本截断，减少空白感和布局松散问题
**关联文件**:
- `lib/features/campus_card/campus_card_page.dart`

## 2026-04-11 00:25:00

**提交哈希**: `d18ccf8`
**修改类型**: feat
**修改范围**: 更新检查、更新工作流、更新测试
**修改摘要**: 将应用更新检查切换为优先使用 Gitee 镜像，并新增 GitHub Release 同步到 Gitee 的工作流。
**详细说明**:
- 更新检查优先请求 Gitee Release 最新版本，失败后自动回退到 GitHub Release
- 为 Gitee Release 增加独立解析逻辑，兼容 tag 页面回退链接与资源提取
- 补充 Gitee 解析和回退相关测试，覆盖镜像可用与镜像失败两种场景
- 新增 GitHub Release 同步到 Gitee Release 的工作流，便于国内镜像分发 APK
**关联文件**:
- `lib/core/update/update_model.dart`
- `lib/core/update/update_service.dart`
- `test/core/update/update_model_test.dart`
- `test/core/update/update_service_test.dart`
- `.github/workflows/sync-github-release-to-gitee.yml`

## 2026-04-11 00:40:00

**提交哈希**: `bc7d954`
**修改类型**: fix
**修改范围**: Gitee Release 同步工作流
**修改摘要**: 修复 Gitee tag 查询返回 `200 null` 时工作流误判为已有 release，导致无法继续创建 release 并上传 APK。
**详细说明**:
- 复现并确认 Gitee `releases/tags/{tag}` 在 release 不存在时会返回 `200` 且 body 为 `null`
- 调整工作流逻辑，仅在响应体中能解析出 `id` 时复用已有 release
- 对 `200 null` 和 `404` 两种场景统一走创建 release 分支，避免卡在 `Failed to resolve Gitee release id`
**关联文件**:
- `.github/workflows/sync-github-release-to-gitee.yml`

## 2026-04-11 00:58:10

**提交哈希**: `acc6beb`
**修改类型**: fix
**修改范围**: 版本配置、Gitee Release 同步工作流
**修改摘要**: 将应用版本修正为 0.2.2+3，并补强 Gitee Release 上传链路的日志、超时与重试配置。
**详细说明**:
- 更新 `pubspec.yaml` 版本号到 `0.2.2+3`，修复设置页与安装包元数据仍显示 `0.1.4` 的问题
- 确认 Android release 构建产物输出 `versionName=0.2.2`、`versionCode=3`
- 为 `sync-github-release-to-gitee.yml` 增加关键日志输出，便于定位同步阶段问题
- 为 Gitee APK 上传请求补充连接超时、总超时和重试参数，降低大文件上传失败概率
**关联文件**:
- `pubspec.yaml`
- `.github/workflows/sync-github-release-to-gitee.yml`

## 2026-04-11 03:10:00

**提交哈希**: `6d0f3a0`
**修改类型**: docs
**修改范围**: AGENTS.md
**修改摘要**: 重写 AGENTS.md，补充双仓库模型、更新约束与审计日志摘要
**详细说明**:
- 新增「Repository Model」章节，明确 dev（闭源）和 public（开源）双仓库模型
- 更新 Key Dependencies，补全 qr_flutter、mobile_scanner、charset 等依赖
- 更新 Repository Structure，反映当前 sjjx_notice、AppConfig、AppShortcutService 等模块
- 新增「AGENTS.md 维护约束」章节，规定仓库结构、依赖、认证体系等重大变更时必须更新 AGENTS.md
- 在末尾添加「Recent Audit Log Summary」作为 audit-log.md 的压缩摘要
- 更新 Recent Audit Log Summary 至最新提交记录
**关联文件**:
- `AGENTS.md`

## 2026-04-12 18:17:52

**提交哈希**: `d798b54`
**修改类型**: feat
**修改范围**: lib/core/config/, lib/features/service_hub/, lib/features/home/, assets/config/, pubspec.yaml, AGENTS.md
**修改摘要**: 为功能页引入 YAML 配置驱动的卡片布局元数据，并将功能页升级为支持 2 列/4 列响应式交错网格。
**详细说明**:
- 新增 `assets/config/feature_entries.yaml` 与 `FeatureEntryCatalog`，统一维护功能入口的文案、图标、颜色、路由与卡片布局元数据
- 功能页 `service_hub` 改为基于 `flutter_staggered_grid_view` 的交错网格，支持 `1x1`、`1x2`、`2x1`、`2x2` 四种卡片类型
- 首页 `home` 的学习服务区改为复用同一份入口配置，仅保留轻量列表式呈现，不直接耦合卡片布局实现
- 为功能入口配置解析、首页入口复用与功能页响应式布局补充测试，并在 `AGENTS.md` 中同步新增依赖与结构说明
**关联文件**:
- `assets/config/feature_entries.yaml`
- `lib/core/config/feature_entry_catalog.dart`
- `lib/features/service_hub/service_hub_page.dart`
- `lib/features/home/home_page.dart`
- `test/core/config/feature_entry_catalog_test.dart`
- `test/features/home/home_page_test.dart`
- `test/features/service_hub/service_hub_page_test.dart`
- `pubspec.yaml`
- `AGENTS.md`

## 2026-04-12 18:28:44

**提交哈希**: `9525b63`
**修改类型**: refactor
**修改范围**: lib/features/service_hub/, test/features/service_hub/, AGENTS.md
**修改摘要**: 统一功能页卡片的点击提示箭头样式与锚点规则，去除冗余动作文案。
**详细说明**:
- 将功能页卡片中的“进入服务”动作区收敛为统一的 `chevron_right_rounded` 提示，不再按卡片类型分别渲染动作文案
- 按卡片高度规则统一箭头锚点：`h=1` 卡片右侧居中，`h>1` 卡片右下角，避免不同尺寸卡片的点击提示位置漂移
- 为卡片内容区补充自适应内边距，给右侧或右下角的提示箭头预留安全空间
- 为功能页测试补充箭头锚点 helper 断言与 UI 回归，并在 `AGENTS.md` 记录该交互约定
**关联文件**:
- `lib/features/service_hub/service_hub_page.dart`
- `test/features/service_hub/service_hub_page_test.dart`
- `AGENTS.md`

## 2026-04-12 20:56:10

**提交哈希**: `f2c6477`
**修改类型**: fix
**修改范围**: lib/core/config/
**修改摘要**: 为功能入口配置加载增加内置兜底，避免首页学习服务因 YAML 资产异常而加载失败。
**详细说明**:
- 在 `FeatureEntryCatalog` 中内置一份默认功能入口配置，覆盖首页学习服务和功能页所需入口
- 运行时优先读取 `assets/config/feature_entries.yaml`，若资产缺失或解析失败则自动回退到内置配置
- 保持原有 YAML 驱动能力不变，同时消除首页“功能入口加载失败”的用户可见错误
**关联文件**:
- `lib/core/config/feature_entry_catalog.dart`

## 2026-04-12 21:15:39

**提交哈希**: `69b7052`
**修改类型**: refactor
**修改范围**: assets/config/, lib/core/config/, lib/features/service_hub/, test/core/config/, test/features/service_hub/, AGENTS.md
**修改摘要**: 为功能页卡片引入 compact/expanded 双断点布局配置，修正手机端大卡片过度占屏的问题。
**详细说明**:
- 将功能入口布局元数据从单一 `span` 升级为 `span.compact` / `span.expanded`，分别对应手机 2 列和宽屏 4 列布局
- 功能页渲染时根据当前断点选择有效 span，并从有效 span 自动推导卡片类型与箭头锚点规则
- 将服务大厅与畅行嘉大等卡片在手机端降级为更紧凑的横向布局，避免首屏被超大卡片撑出过多留白
- 配置解析层保留对旧版单一 `span` 写法的兼容，并补充断点布局相关单元测试与 widget 测试
- 在 `AGENTS.md` 记录功能页使用 `span.compact` / `span.expanded` 的响应式布局约定
**关联文件**:
- `assets/config/feature_entries.yaml`
- `lib/core/config/feature_entry_catalog.dart`
- `lib/features/service_hub/service_hub_page.dart`
- `test/core/config/feature_entry_catalog_test.dart`
- `test/features/service_hub/service_hub_page_test.dart`
- `AGENTS.md`

## 2026-04-13 09:59:28

**提交哈希**: `872278f`
**修改类型**: refactor
**修改范围**: 全项目（包名、命名空间、类名、CI/CD、文档）
**修改摘要**: 项目重命名 JXU-Portal → JXU-CampusHub（嘉兴大学-智能中台）
**详细说明**:
- Dart 包名 jiaxing_university_portal → jxu_campus_hub
- Android namespace/applicationId edu.zjxu.jiaxinguniversityportal → edu.zjxu.jxucampushub
- Android deep link scheme jiaxinguniversityportal → jxucampushub
- Kotlin 包目录迁移至 edu/zjxu/jxucampushub/
- MaterialApp title 嘉兴大学-校园门户 → 嘉兴大学-智能中台
- Widget 类名 JiaxingUniversityApp → JXUCampusHubApp
- Android label 嘉兴大学 → 智能中台
- Dart MethodChannel 名称统一更新
- CI/CD 仓库名 JXU-Portal → JXU-CampusHub
- 110 处 package import 和测试引用批量更新
- 设计规范文档标题更新
**关联文件**:
- pubspec.yaml
- lib/app/app.dart
- lib/main.dart
- lib/core/wechat/wechat_launcher.dart
- lib/core/shortcut/app_shortcut_service.dart
- lib/features/settings/settings_page.dart
- ndroid/app/build.gradle.kts
- ndroid/app/src/main/AndroidManifest.xml
- ndroid/app/src/main/res/xml/shortcuts.xml
- ndroid/app/src/main/kotlin/edu/zjxu/jxucampushub/MainActivity.kt
- .github/workflows/release-to-public-and-gitee.yml
- README.md
- AGENTS.md
- CLAUDE.md
- docs/design-guidelines.md
- 	est/helpers/test_setup.dart
- 全部 55 个测试文件的 import 语句

## 2026-04-13 10:30:00

**提交哈希**: `36bb3bc`
**修改类型**: refactor
**修改范围**: lib/features/home/, lib/features/schedule/, .gitignore
**修改摘要**: 拆分首页与课表页面组件并收敛课表配置常量
**详细说明**:
- 将首页头部、课程摘要、公告、成绩、校园卡、宿舍电费、寝室服务、更多服务等区块拆为独立 widgets
- 新增 HomeCardContainer，统一首页卡片的圆角、边框、阴影与内边距样式基座
- 将课表页拆分为 page/controller/widgets 结构，提取调课提醒、信息横幅、网格、课程卡片、节次列与周标题等组件
- 新增 schedule_constants.dart 与 schedule_slot_times.dart，集中管理课表常量、节次时间与课程类型映射
- 课程详情补充具体时间区间与课程类型展示，并将左侧节次列改为上下课时间换行显示
**关联文件**:
- `lib/features/home/home_page.dart`
- `lib/features/home/widgets/home_card_container.dart`
- `lib/features/home/widgets/home_header_card.dart`
- `lib/features/home/widgets/home_next_course_content.dart`
- `lib/features/schedule/controllers/schedule_page_controller.dart`
- `lib/features/schedule/schedule_constants.dart`
- `lib/features/schedule/schedule_slot_times.dart`
- `lib/features/schedule/widgets/schedule_grid.dart`

## 2026-04-13 10:45:00

**提交哈希**: `467e634`
**修改类型**: refactor
**修改范围**: lib/features/home/home_page.dart, lib/features/service_hub/
**修改摘要**: 首页更多服务改为切到功能页并按首页视觉重构功能页卡片
**详细说明**:
- 将首页“更多服务”入口从 `service-hall` 改为切换到 `service-hub` 功能页，信息架构更符合聚合入口语义
- 为功能页新增顶部说明区与卡片组件，复用首页卡片视觉语言统一圆角、边框、留白与图标徽章风格
- 保持功能页现有卡片布局逻辑与测试断言兼容，仅调整视觉承载与跳转入口
**关联文件**:
- `lib/features/home/home_page.dart`
- `lib/features/service_hub/service_hub_page.dart`
- `lib/features/service_hub/widgets/service_hub_header.dart`
- `lib/features/service_hub/widgets/service_hub_card.dart`


## 2026-04-13 11:10:00

**提交哈希**: `c6f99a2`
**修改类型**: feat
**修改范围**: lib/app/, lib/core/network/, lib/features/dorm_electricity/, test/app/, test/core/network/, integration_test/
**修改摘要**: 增加系统代理与 VPN 环境探测，并在启动时给出一次性风险提示
**详细说明**:
- 新增 detectSystemProxy 与统一的系统代理重试原因判断，覆盖 TLS 握手失败、超时与连接异常场景
- 应用启动后会检测系统代理和 VPN 网络环境，并通过 SnackBar 提示部分校务功能可能异常
- 宿舍电费服务接入共享的代理重试判定逻辑，减少网络环境差异导致的误判
- 补充 app 启动提示与 proxy_mode 的测试覆盖，保证代理提示只在单次启动中出现一次
**关联文件**:
- `lib/core/network/proxy_mode_io.dart`
- `lib/core/network/proxy_mode_stub.dart`
- `lib/app/app.dart`
- `lib/main.dart`
- `lib/features/dorm_electricity/dorm_electricity_service.dart`
- `test/core/network/proxy_mode_test.dart`
- `test/app/app_test.dart`
- `integration_test/app_test.dart`

## 2026-04-13 11:20:00

**提交哈希**: `e1a6087`
**修改类型**: refactor
**修改范围**: lib/core/config/, lib/core/update/, lib/app/app_bootstrap_controller.dart, lib/features/settings/, test/core/update/, test/features/settings/
**修改摘要**: 将在线更新机制切换为 manifest/source 模型并默认关闭内部构建的在线更新
**详细说明**:
- AppConfig 新增 updateMode、updateManifestUrl 与 updateChannel，允许内部构建按配置决定是否开启在线更新
- UpdateChecker、UpdateModel、UpdateService 重构为基于 update source/manifest 的数据模型，统一 disabled 场景文案
- 启动流程只在启用在线更新时执行静默检查，设置页同步显示“当前版本暂未开放在线更新”说明
- 补充 update checker/model/service 与设置页测试，保证关闭更新和 manifest 解析行为稳定
**关联文件**:
- `lib/core/config/app_config.dart`
- `lib/core/update/update_checker.dart`
- `lib/core/update/update_model.dart`
- `lib/core/update/update_service.dart`
- `lib/core/update/update_source.dart`
- `lib/app/app_bootstrap_controller.dart`
- `lib/features/settings/settings_page.dart`
- `test/core/update/update_checker_test.dart`
- `test/core/update/update_model_test.dart`
- `test/core/update/update_service_test.dart`
- `test/features/settings/settings_page_test.dart`

## 2026-04-13 11:30:00

**提交哈希**: `1c58856`
**修改类型**: refactor
**修改范围**: lib/features/changxing_jiada/, test/features/changxing_jiada/, test/helpers/
**修改摘要**: 将畅行嘉大登录与 SSO 重定向处理收敛到统一认证直连链路
**详细说明**:
- 畅行嘉大页面文案改为统一认证直连语义，减少对 WebVPN 登录模式的误导
- 服务层改为依赖 UnifiedAuthService.validateSession，并规范化 CAS 重定向与 tokenId 提取链路
- 补充畅行嘉大 SSO redirect normalization 的测试覆盖，验证 raw callback 与代理地址转换行为
- 同步更新测试初始化辅助，保证畅行嘉大服务测试在当前认证环境下稳定运行
**关联文件**:
- `lib/features/changxing_jiada/changxing_jiada_page.dart`
- `lib/features/changxing_jiada/changxing_jiada_service.dart`
- `test/features/changxing_jiada/changxing_jiada_service_test.dart`
- `test/helpers/test_setup.dart`

## 2026-04-13 11:40:00

**提交哈希**: `2fbd849`
**修改类型**: refactor
**修改范围**: lib/app/routes.dart, lib/features/campus_card/, lib/features/library/, lib/features/notice/, lib/features/second_classroom/, lib/features/service_hall/, lib/features/sjjx_notice/, lib/features/schedule/schedule_service.dart, test/features/notice/, test/features/sjjx_notice/
**修改摘要**: 调整多个校务功能入口的访问策略，弱化 WebVPN 路由依赖
**详细说明**:
- 校园卡、图书馆、服务大厅、第二课堂、校园公告与实践通知入口按新的统一认证/直连策略调整页面承载方式
- routes 与相关功能页移除不再需要的 WebVPN 保护路由分支，保持功能入口语义更清晰
- 实践通知服务改为更直接的访问链路，同时移除首页与列表页中过时的 WebVPN 路由保护判断
- 同步更新 notice 与 sjjx_notice 的路由测试断言，确保新的入口访问策略可回归验证
**关联文件**:
- `lib/app/routes.dart`
- `lib/features/campus_card/campus_card_page.dart`
- `lib/features/library/library_page.dart`
- `lib/features/notice/notice_list_page.dart`
- `lib/features/second_classroom/second_classroom_page.dart`
- `lib/features/service_hall/service_hall_page.dart`
- `lib/features/sjjx_notice/sjjx_notice_list_page.dart`
- `lib/features/sjjx_notice/sjjx_notice_service.dart`
- `lib/features/schedule/schedule_service.dart`
- `test/features/notice/notice_webvpn_routing_test.dart`
- `test/features/sjjx_notice/sjjx_notice_webvpn_routing_test.dart`

## 2026-04-13 11:40:00

**提交哈希**: `48bc4f0`
**修改类型**: refactor
**修改范围**: lib/app/routes.dart, lib/features/campus_card/, lib/features/library/, lib/features/notice/, lib/features/second_classroom/, lib/features/service_hall/, lib/features/sjjx_notice/, lib/features/schedule/schedule_service.dart, test/features/notice/, test/features/sjjx_notice/
**修改摘要**: 调整多个校务功能入口的访问策略，弱化 WebVPN 路由依赖
**详细说明**:
- 校园卡、图书馆、服务大厅、第二课堂、校园公告与实践通知入口按新的统一认证/直连策略调整页面承载方式
- routes 与相关功能页移除不再需要的 WebVPN 保护路由分支，保持功能入口语义更清晰
- 实践通知服务改为更直接的访问链路，同时移除首页与列表页中过时的 WebVPN 路由保护判断
- 同步更新 notice 与 sjjx_notice 的路由测试断言，确保新的入口访问策略可回归验证
**关联文件**:
- `lib/app/routes.dart`
- `lib/features/campus_card/campus_card_page.dart`
- `lib/features/library/library_page.dart`
- `lib/features/notice/notice_list_page.dart`
- `lib/features/second_classroom/second_classroom_page.dart`
- `lib/features/service_hall/service_hall_page.dart`
- `lib/features/sjjx_notice/sjjx_notice_list_page.dart`
- `lib/features/sjjx_notice/sjjx_notice_service.dart`
- `lib/features/schedule/schedule_service.dart`
- `test/features/notice/notice_webvpn_routing_test.dart`
- `test/features/sjjx_notice/sjjx_notice_webvpn_routing_test.dart`


## 2026-04-13 11:50:00

**提交哈希**: `d1bd14e`
**修改类型**: docs
**修改范围**: AGENTS.md
**修改摘要**: 更新仓库协作约束与当前目录结构说明
**详细说明**:
- 删除已不再适用的双仓库模型说明与强制 Git 提交流程段落
- 同步当前项目结构、功能页元数据位置与 feature 目录清单，反映最新代码布局
- 保留逆向工程工作流、代码风格与 AGENTS 维护约束，减少过时协作规则造成的误导
**关联文件**:
- `AGENTS.md`

## 2026-04-13 12:00:00

**提交哈希**: `PENDING`
**修改类型**: chore
**修改范围**: android/app/src/main/AndroidManifest.xml, android/app/src/main/kotlin/edu/zjxu/jxu_campus_hub/MainActivity.kt
**修改摘要**: 调整 Android 应用名称并补齐当前包路径下的 FlutterActivity 入口
**详细说明**:
- AndroidManifest 中应用展示名从“智能中台”调整为“嘉兴大学”
- 在当前 Android 包路径下补齐标准 FlutterActivity MainActivity，保持入口 Activity 与工程结构一致
- 此批仅处理 Android 壳工程元数据，不涉及 Dart 业务逻辑变更
**关联文件**:
- `android/app/src/main/AndroidManifest.xml`
- `android/app/src/main/kotlin/edu/zjxu/jxu_campus_hub/MainActivity.kt`

## 2026-04-24 17:29:23

**提交哈希**: `519076e`
**修改类型**: feat
**修改范围**: app/theme, features/home, features/settings, AGENTS.md, docs/design-guidelines.md, tests
**修改摘要**: 优化主题个性化能力、首页布局与相关工程规范
**详细说明**:
- 新增应用主题控制器，支持主题种子色、首页背景、玻璃效果和文字/图标颜色偏好
- 优化首页背景层、课表摘要、校园卡、宿舍电费、服务卡片等展示结构
- 更新设置页个性化配置入口与相关测试预期
- 在 AGENTS.md 与设计规范中补充单文件规模和拆分依赖 DAG 约束
- 将本地 Gradle 缓存与 analyze.out 纳入忽略，避免误提交临时产物
**关联文件**:
- `lib/app/app_theme_controller.dart`
- `lib/app/app.dart`
- `lib/app/theme.dart`
- `lib/features/home/home_page.dart`
- `lib/features/home/widgets/home_background_layer.dart`
- `lib/features/settings/personalization_page.dart`
- `AGENTS.md`
- `docs/design-guidelines.md`

## 2026-04-24 22:46:00

**提交哈希**: `a3d7da6`
**修改类型**: fix
**修改范围**: lib/features/home/widgets/home_header_card.dart
**修改摘要**: 调整首页课表卡片毛玻璃表现
**详细说明**:
- 无首页背景图时自动禁用课表卡片毛玻璃效果，避免默认背景下出现异常半透明浅底
- 降低毛玻璃态课表卡片底色强度，修正前一版过深的问题
- 保持默认红色主题，并在莫奈取色主题下跟随当前统一主题色生成卡片渐变
**关联文件**:
- `lib/features/home/widgets/home_header_card.dart`

## 2026-06-08 21:30:22

**提交哈希**: `d279bd0`
**修改类型**: refactor
**修改范围**: 更多服务页（service_hub）、功能目录配置
**修改摘要**: 从更多服务页移除首页已有的四项功能入口
**详细说明**:
- 第二课堂、图书馆：从 placements 中移除 serviceHub，仅保留 homeLearning
- 考试安排、宿舍电费：整条从 catalog 删除（首页为硬编码卡片不受影响）
- 同步更新 feature_entry_catalog_test.dart 断言
**关联文件**:
- `lib/core/config/feature_entry_catalog.dart`
- `test/core/config/feature_entry_catalog_test.dart`
