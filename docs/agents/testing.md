# Testing Guidance

> 本文自仓库根目录 AGENTS.md 拆分（渐进式加载，2026-08-29）。同步约束见 AGENTS.md 的「AGENTS.md 维护约束」。

- Add or update tests for parsing, auth flows, and non-trivial widgets.
- Prefer unit tests for model parsing and service mapping boundaries.
- Use widget tests for state transitions (loading -> error -> content).
- Name tests in `snake_case` and end files with `_test.dart`.
- 新增 feature 时，应同步补充 `test/features/<module>/` 下的 parser/service/widget 覆盖；暂未覆盖会被 `feature_test_presence` 诊断为 warning。
- 新增或修改路由、功能入口、日志、网络调用、文件拆分时，必须运行 `python tools/test_diagnostics.py` 或 `.\tools\ci_test.ps1 -SkipFullTest`，不要只依赖 `flutter analyze`。
- 扩展排障规则时，按 `docs/test-diagnostics.md` 注册新的 `DiagnosticCheck`，先用低误报规则；历史问题先以 warning 暴露，确定会破坏构建、路由、登录、数据或安全时再升级为 error。
- 测试基线重置统一走 `test/helpers/test_setup.dart`，新增可缓存状态的 service 时补充 `debugReset()` 或等价测试钩子。
- 全量测试统一使用 `flutter test --concurrency=1`（覆盖率场景追加 `--coverage`）；认证、网络单例和文件型 CookieJar 会跨套件竞争外部状态，并行全量测试不能作为发布门禁。
- widget 测试运行在 FakeAsync 区：`PersistCookieJar` 的 `FileStorage` 读盘 future **不会完成**，请求会卡在 `CookieManager` 拦截器里（adapter 收不到请求、`pumpAndSettle` 超时，且只在部分平台/CI 复现）。`test/helpers/test_setup.dart` 已统一置 `DioClient.debugUseMemoryCookieStorage = true` 改用内存存储；widget 测试不要绕过 `resetTestEnvironment()` 自行初始化 `DioClient`，文件型 Cookie 落盘断言放 `test/core/network/dio_client_test.dart`（`test()` 而非 `testWidgets()`）。
- 接入 `lib/core/cache/` 时至少覆盖冷启动并发、fresh 命中、stale-while-revalidate、过期回源、失败后重试与损坏文件恢复；业务测试还需证明相同查询不重复触网、不同参数不串缓存。
- 涉及 `PopupMenuButton`、对话框、平台通道等交互时，测试需先触发真实 UI 入口，再断言菜单项或回调结果，避免直接查找懒加载菜单内容。
- 变更日志、认证、WebView、网络层时，优先回归 `test/core/auth/`、`test/core/update/`、`test/shared/widgets/`、`test/features/campus_card/`、`test/features/grades/`。
- 认证基础设施测试：`test/core/auth/captcha_challenge_test.dart`（单次提交 / TTL / 身份 revision 失效）、`auth_failure_test.dart`（分类不得把 `unknown` 当密码错误）、`auth_recovery_state_store_test.dart`（两域 opt-in / 撤销 / epoch / ticket / 人工租约持久化）、`auth_operation_coordinator_test.dart`（交换锁 + ticket 校验 + 失败隔离）、`unified_auth_challenge_test.dart` / `zhengfang_auth_challenge_test.dart`（challenge 提交、迟到结果丢弃、账号 / epoch 隔离）；`test/core/captcha/captcha_recognizer_test.dart` 断言 4/6 位 ASCII 候选与「歧义 / 超时 / 平台缺失 → null」；`test/app/background_task_dispatcher_test.dart` 断言各 feature 注册与前台检查逐项失败隔离、通知磁盘 `reload` 先于网络检查。
- 0.8.2 回归：`test/core/auth/auth_refresh_regression_test.dart` 证明自动重登后的成绩/考试成功落盘与再次恢复、共享教务恢复及 receipt 版本、忙碌恢复不撤销身份、CAS 探测 epoch 稳定和两域 500 unknown；`automatic_login_test.dart` 覆盖共享交换、可靠密码错误计数与后台取消 OCR；`test/app/campus_refresh_coordinator_test.dart` 覆盖暖启动/前台门禁、恢复前台与并发补查；课表测试严格限制 receipt 恢复为两次 POST、旁路重登旧结果丢弃。
- 本地 OCR 插件是独立 package：在 `packages/campus_captcha_ocr` 目录内单独 `dart analyze`，并做 Gradle 检查（插件目录 `gradlew assembleDebug`，或整包 `flutter build apk --debug`）；插件不会被主仓 `flutter test` 覆盖。
- 一卡通/受保护 WebView 认证测试必须断言真实行为而非布尔配置：`newca.zjxu.edu.cn/cas/login` 与 WebVPN 代理形态 `webvpn.zjxu.edu.cn/.../cas/login` 都不得被导航或展示（导航回调返回 CANCEL，页面落回原生 `AuthRequiredView`/登录弹窗），且全程不得出现统一认证识别、凭据注入或「一卡通快速填充」UI（快速填充仅保留教务/正方）；资源型页面连续两次 CAS bounce 必须有界终止，且不得因此清掉全局统一认证会话。
- 体测成绩测试（`test/features/physical_test/`）覆盖 parser / model / service / page，HTML fixtures 为脱敏真实抓包（菜单身份、当前成绩、历年列表、历年明细）；必须断言身份只从菜单读取且空值/字面或 base64 `null` 拒绝、历年明细链接白名单（跨 host / 改 method / 身份不符一律拒绝）、CAS bounce 有界重试一次且不 `markLoggedOut`、同会话缓存与 `forceRefresh`、登出/换号后迟到结果被拒绝、WebVPN 按 `jkjy` host 映射重建 URL。验证范围为浏览器抓包 + 离线测试，不代表设备端到端验收已通过。
- 课表系统日历同步测试：`test/core/calendar/`（facade / DTO / ledger / 控制状态机）、`test/app/calendar_event_projector_test.dart`（投影 fail-closed、20 周展开与 businessKey 稳定性）、`test/app/calendar_sync_coordinator_test.dart`（前台协调器：默认关闭零 native 写、未确认学期 / owner 不符 / 过期快照不写、身份切换暂停与同号重登、pending 崩溃恢复、**只删当前学期陈旧项且历史学期保留**、inactive 不写）、`test/features/settings/calendar_sync_settings_test.dart`（Android 默认关闭零原生、iOS 不展示分组、未登录 / 权限拒绝安全失败、目标日历选择、paused 重开、清理取消不删、残留数量与原因展示及重试）。离线单测不代表设备 provider 端到端验收通过。
- 设备集成测试纪律（破坏性）：`flutter test integration_test/<file>_test.dart` 默认在结束时**卸载被测应用**（test finalizer 的 `uninstall` flag 默认 true；Flutter 3.47.2 源码：`packages/flutter_tools/lib/src/commands/test.dart` + `lib/src/test/integration_test_device.dart`），该包私有数据随之清空。`--no-uninstall` **只是必要条件**：它只阻止 test finalizer，不覆盖安装失败回退——`lib/src/android/android_device.dart` 的 `installApp()` 在 `adb install -t -r` 失败且旧包存在时会先卸载再重装（签名不匹配等场景）。`flutter drive` 默认也停止并卸载应用（`lib/src/drive/drive_service.dart` 的 `stop()`；`--keep-app-running` 可避开该清理路径，但属工具版本行为，使用前须核对源码）。因此设备集成测试只在**专用、可丢弃的 AVD** 上运行，绝不在需要保数据的设备上跑；`.dev` 与 release 并存**不构成** `.dev` 数据保护：`.dev` 私有数据已被一次默认集成测试运行清空，同签名重装只会得到全新安装，不能恢复旧私有状态。
- `--no-uninstall` 还可能把**测试入口 APK 留在设备上**：实测 `.dev` 包启动后停在黑屏/加载态，直接读 Dart VM `getIsolate` 得到 `rootLib = flutter_test_listener/listener.dart` 且无 `lib/main.dart`，即该包只能跑测试监听器、无法渲染正常 UI。集成测试运行还会覆盖 `build/app/outputs/flutter-apk/app-debug.apk`，该产物可能已是测试入口而非 App。手动验收前必须显式重建正常入口包（`flutter build apk --debug --target lib/main.dart`），先在**专用可丢弃 AVD** 上验证启动正常，再装到目标设备；修复保数据设备时不要用 `flutter run`（其安装失败回退可能先卸载、清空数据），改用 `adb -s <device> install -r -t`（签名一致时失败即停、无回退；`-t` 为 test 包安装许可）。
- 课表日历设备 fixture：`integration_test/calendar_sync_provider_test.dart`（经用户确认保留）是**合成 provider 契约自检**，不是真实账号/真实课表的端到端验收；它不在 `flutter test` 套件内、只在设备上运行。它只走真实 `MethodChannelCalendarSyncChannel`，仅允许 `.dev` 包，要求 host 预先临时授予 `READ_CALENDAR`/`WRITE_CALENDAR`（不自动申请、不登录、未授权直接失败）；事件标题/地点为合成占位 + `Random.secure` 随机 opaqueId，清理只按 `(calendarId, opaqueId, eventId)` 精确删除，绝不删日历行或他人事件。其通过只代表 provider 契约在合成数据上成立，不代表真实账号/课表业务验收或设备 / OEM 日历可见性验收通过。
- 共享测试替身：InAppWebView 平台 fake 在 `test/helpers/fake_inappwebview.dart`（`FakeInAppWebViewPlatform`，`FakeCookieManagerMode` 三档 unsupported / acceptOnly / inMemory 刻意保持三档，因为「不提供」与「只接受写入」会让生产代码读 Cookie 时走不同分支，严格同步路径对异常 fail closed）；新 WebView 测试复用它，不要在各测试文件里重复手写 fake。发布 workflow 的静态守卫是 `tools/check_release_workflow.py`（`ci.yml` 的 `workflow-smoke` 与 `tools/ci_test.ps1` 共同调用，改 `.github/workflows/release-to-public-github.yml` 后须能通过）。
- 设计棘轮：`test/structure/design_ratchet_test.dart` 按文件统计绕开设计系统的写法（写死字号 / `Color(0x…)`、直接 `showSnackBar` / `showDialog` / `showModalBottomSheet`、裸 `Card(`），只许减少。基线在 `test/helpers/design_ratchet_baseline.dart`，**不要手改**：迁移页面把数量降下来后运行 `dart run tools/architecture/check_design_ratchet.dart --write` 重新生成（数量下降但未更新基线也会失败）。新文件上限为 0；统一入口 `app_feedback.dart`、`glass_dialog_route.dart` 豁免。
- 动效类断言必须同时覆盖 **push 与 pop 两个方向**：`CurvedAnimation` 的 `reverseCurve` 缺失（默认复用正向曲线）在 push 方向完全看不出来，只有返回时才会退化成「先慢后快」。`test/core/theme/app_page_transitions_test.dart` 是这类回归的模板。
- `flutter test` 卡死或报 `Unable to connect to flutter_tester process: WebSocketException: Invalid WebSocket upgrade request` 时，**先排查代理环境变量**：本机 `HTTP_PROXY`/`HTTPS_PROXY` 指向 `127.0.0.1`，flutter_tester 与本机的 WebSocket 握手会被代理劫持。改用 `env -u HTTP_PROXY -u HTTPS_PROXY -u http_proxy -u https_proxy flutter test ...` 即可恢复；这与 Flutter 缓存 lockfile 无关，不要去删 `bin/cache/lockfile`。

## 相关文档

- 构建 / 测试命令：`@docs/agents/build-and-run.md`
- 日志与错误处理约定：`@docs/agents/logging-errors.md`
