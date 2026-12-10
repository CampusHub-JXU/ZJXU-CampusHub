# Testing Guidance

> 本文自仓库根目录 AGENTS.md 拆分（渐进式加载，2026-08-29）。同步约束见 AGENTS.md 的「AGENTS.md 维护约束」。

- Add or update tests for parsing, auth flows, and non-trivial widgets.
- Prefer unit tests for model parsing and service mapping boundaries.
- Use widget tests for state transitions (loading -> error -> content).
- Name tests in `snake_case` and end files with `_test.dart`.
- 新增 feature 时，建议同步补充 `test/features/<module>/` 下的 parser/service/widget 覆盖。
- 新增或修改路由、功能入口、日志、网络调用、文件拆分时，必须运行 `python tools/test_diagnostics.py` 或 `python tools/verify.py --profile fast`，不要只依赖 `flutter analyze`。
- 扩展排障规则时，按 `docs/test-diagnostics.md` 注册新的 `DiagnosticCheck`，先用低误报规则；历史问题先以 warning 暴露，确定会破坏构建、路由、登录、数据或安全时再升级为 error。
- 测试基线重置统一走 `test/helpers/test_setup.dart`，新增可缓存状态的 service 时补充 `debugReset()` 或等价测试钩子。
- 迭代时先跑 `python tools/test_affected.py`：按 `lib/` + `test/` 的 import / export / part 依赖图只挑传递依赖了改动文件的测试（`--base origin/main` 看整个分支，`--list` 只列出，`--` 后参数透传 `flutter test`）。`test/structure/` 仅当改动触及更新/日历/OCR/分层契约路径时才按需追加对应守卫；`test/helpers/test_setup.dart` 只为重置单例而 import 全部服务，**不作为传递中转**（仅自身改动时展开）；改 `pubspec.*` / `analysis_options.yaml` / `test/flutter_test_config.dart` 退化为全量。阶段收尾运行 `python tools/verify.py --profile full`。
- 全量测试直接 `flutter test`（默认并发，覆盖率场景追加 `--coverage`），**不再需要 `--concurrency=1`**：每个测试文件本来就是独立的 flutter_tester 进程，单例不跨进程；唯一跨进程共享的是文件系统（不少测试把 path_provider mock 成 `Directory.systemTemp.path`），`test/flutter_test_config.dart` 用全局 `IOOverrides` 给每个进程一个独立的 `Directory.systemTemp`（`jxu_test_<pid>_*`）。因此：测试里的临时文件一律放在 `Directory.systemTemp` 下（不要写死 `/tmp` 或仓库内路径）；自定义 `IOOverrides` 时须把 `getSystemTempDirectory` 委托给外层（参照 `test/helpers/in_memory_file_io.dart`），否则会退回共享的系统临时目录。云端手动全量验证使用五个确定性文件分片，覆盖率可通过本地 `--coverage` 请求。当前不使用 `--total-shards`：它按用例切分，每片仍要编译全部文件，而逐文件编译约占全量耗时一半。需要等待超时的用例用测试钩子缩短超时（如 `UnifiedAuthService.debugRequestTimeout`），不要真实等待。
- widget 测试运行在 FakeAsync 区：`PersistCookieJar` 的 `FileStorage` 读盘 future **不会完成**，请求会卡在 `CookieManager` 拦截器里（adapter 收不到请求、`pumpAndSettle` 超时，且只在部分平台/CI 复现）。`test/helpers/test_setup.dart` 已统一置 `DioClient.debugUseMemoryCookieStorage = true` 改用内存存储；widget 测试不要绕过 `resetTestEnvironment()` 自行初始化 `DioClient`，文件型 Cookie 落盘断言放 `test/core/network/dio_client_test.dart`（`test()` 而非 `testWidgets()`）。
- widget 测试里的磁盘 I/O（如 `JsonCacheStore`）同样跑在 FakeAsync 区、不会自行完成。**不要**用 `tester.runAsync` + 固定毫秒的真实等待去「赌」磁盘读写在预算内完成——机器忙（`--concurrency=8`、CI）时会偶发失败（寝室配置页 `dorm_electricity_settings_page_test.dart` 曾因此在负载下失败）。改用 `test/helpers/in_memory_file_io.dart`（`InMemoryFileIo`，`IOOverrides` 内存文件系统，仅 microtask 完成）并只用假时钟 `pump` 推进。
- 接入 `lib/core/cache/` 时至少覆盖冷启动并发、fresh 命中、stale-while-revalidate、过期回源、失败后重试与损坏文件恢复；业务测试还需证明相同查询不重复触网、不同参数不串缓存。
- 涉及 `PopupMenuButton`、对话框、平台通道等交互时，测试需先触发真实 UI 入口，再断言菜单项或回调结果，避免直接查找懒加载菜单内容。
- 变更日志、认证、WebView、网络层时，优先回归 `test/core/auth/`、`test/core/update/`、`test/shared/widgets/`、`test/features/campus_card/`、`test/features/grades/`。
- 认证基础设施测试：`test/core/auth/captcha_challenge_test.dart`（单次提交 / TTL / 身份 revision 失效）、`auth_failure_test.dart`（分类不得把 `unknown` 当密码错误）、`auth_recovery_state_store_test.dart`（两域 opt-in / 撤销 / epoch / ticket / 人工租约持久化）、`auth_operation_coordinator_test.dart`（交换锁 + ticket 校验 + 失败隔离）、`unified_auth_challenge_test.dart` / `zhengfang_auth_challenge_test.dart`（challenge 提交、迟到结果丢弃、账号 / epoch 隔离）；`test/core/captcha/captcha_recognizer_test.dart` 断言 4/6 位 ASCII 候选与「歧义 / 超时 / 平台缺失 → null」；`test/app/background_task_dispatcher_test.dart` 断言各 feature 注册与前台检查逐项失败隔离、通知磁盘 `reload` 先于网络检查。
- 0.8.2 回归：`test/core/auth/auth_refresh_regression_test.dart` 证明自动重登后的成绩/考试成功落盘与再次恢复、共享教务恢复及 receipt 版本、忙碌恢复不撤销身份、CAS 探测 epoch 稳定和两域 500 unknown；`automatic_login_test.dart` 覆盖共享交换、可靠密码错误计数与后台取消 OCR；`test/app/campus_refresh_coordinator_test.dart` 覆盖暖启动/前台门禁、恢复前台与并发补查；课表测试严格限制 receipt 恢复为两次 POST、旁路重登旧结果丢弃。
- 本地 OCR 插件是独立 package：在 `packages/campus_captcha_ocr` 目录内单独 `dart analyze`，并做 Gradle 检查（插件目录 `gradlew assembleDebug`，或整包 `flutter build apk --debug`）；插件不会被主仓 `flutter test` 覆盖。换模型 / 重编精简 ORT 时另跑 `tools/ocr_slim/ocr_eval.py`（离线对比识别结果，样本放 git 忽略的 `.ocr_work/`，不提交）与 `tools/ocr_slim/host_java_check/run.sh`（主机 JVM 跑 Java API，非设备验证）；`test/structure/ocr_r8_keep_rules_test.dart` 同时守护 keep 规则、本地 AAR 依赖与 `.ort` 资产。 `python tools/verify.py --profile apk-smoke` 时，debug 包构建后会检查三个 ABI 的精简 ORT `.so` 与 `.ort` 都已打进 APK；release workflow 的 dex 门禁另查 JNI 类、`.so` 体积上限与旧 `.onnx` 未回流。
- 一卡通/受保护 WebView 认证测试必须断言真实行为而非布尔配置：`newca.zjxu.edu.cn/cas/login` 与 WebVPN 代理形态 `webvpn.zjxu.edu.cn/.../cas/login` 都不得被导航或展示（导航回调返回 CANCEL，页面落回原生 `AuthRequiredView`/登录弹窗），且全程不得出现统一认证识别、凭据注入或「一卡通快速填充」UI（快速填充仅保留教务/正方）；资源型页面连续两次 CAS bounce 必须有界终止，且不得因此清掉全局统一认证会话。
- 体测成绩测试（`test/features/physical_test/`）覆盖 parser / model / service / page，HTML fixtures 为脱敏真实抓包（菜单身份、当前成绩、历年列表、历年明细）；必须断言身份只从菜单读取且空值/字面或 base64 `null` 拒绝、历年明细链接白名单（跨 host / 改 method / 身份不符一律拒绝）、CAS bounce 有界重试一次且不 `markLoggedOut`、同会话缓存与 `forceRefresh`、登出/换号后迟到结果被拒绝、WebVPN 按 `jkjy` host 映射重建 URL。验证范围为浏览器抓包 + 离线测试，不代表设备端到端验收已通过。
- 课表系统日历同步测试：`test/core/calendar/`（facade / DTO / ledger / 控制状态机）、`test/app/calendar_event_projector_test.dart`（投影 fail-closed、20 周展开与 businessKey 稳定性）、`test/app/calendar_sync_coordinator_test.dart`（前台协调器：默认关闭零 native 写、未确认学期 / owner 不符 / 过期快照不写、仅真正换号（已验证学号不同）才暂停、登出 / 过期 / 无 owner 只进入派生等待态不暂停、旧版落盘 `paused` 同号恢复、pending 崩溃恢复、**只删当前学期陈旧项且历史学期保留**、inactive 不写）、`test/features/settings/calendar_sync_settings_test.dart`（Android 默认关闭零原生、iOS 不展示分组、未登录 / 权限拒绝安全失败、目标日历选择、paused 重开、扫描 → 预览 → 确认全流程、清理取消只 `dismiss` 不删）、`test/features/settings/calendar_legacy_cleanup_ui_test.dart`（Issue #48：只对 `writable == true` 给删除按钮、只读 / 未知归属不给删除、不完整扫描 `complete=false` 或残留 > 0 文案为「清理未完成」而非「0 残留」、扫描过期提示重新扫描、无原始 id / opaqueId 泄漏、扫描态可重扫、只读 / 未知归属显示手动处理指引且同步保持关闭不能开启、系统返回关闭预览不删除、360 宽 / 2 倍字号 / 深色下正文整体滚动不 `RenderFlex` 溢出）。离线单测不代表设备 provider 端到端验收通过。
- v0.9.2 新增 / 调整的离线测试：`test/core/auth/zhengfang_auth_challenge_test.dart`（登录后校验 GET：被打回 → `sessionNotRetained` 且不提交；5xx / 404 / 网络失败 → 「登录结果无法确认」、失败关闭；校验期间取消 / 会话 epoch 变化 → 静默过期、不提交；自动路径下 `sessionNotRetained` 为瞬时失败、不计入身份错误）、`test/core/network/webview_direct_route_test.dart`（引用计数租约、释放幂等、平台不支持 / 抛异常 / 超时降级、`acquireIfDartDirect` 判定）、`test/core/system_surface/campus_widget_bridge_test.dart`（`requestPin(size)` 结果码映射）、`test/features/settings/desktop_background_page_test.dart`（三行固定入口）、`test/features/my/my_page_test.dart`（副标题无身份数字、小屏大字号不溢出）。原生三尺寸桌面组件、`ProxyController` 覆盖与登录校验均**未做设备验证**。
- 设备集成测试与普通 Debug 迭代采用不同运行方式；只有运行 `integration_test` / `flutter drive` 时，才查阅 [device-data-disclaimer.md](device-data-disclaimer.md) 的测试包卸载及入口影响。旧 production 数据丢失源于当时开发包与正式包未分离，现已由 `.dev` 分包解决。
- 课表日历设备 fixture：`integration_test/calendar_sync_provider_test.dart`（经用户确认保留）是**合成 provider 契约自检**，不是真实账号/真实课表的端到端验收；它不在 `flutter test` 套件内、只在设备上运行。它只走真实 `MethodChannelCalendarSyncChannel`，仅允许 `.dev` 包，要求 host 预先临时授予 `READ_CALENDAR`/`WRITE_CALENDAR`（不自动申请、不登录、未授权直接失败）；事件标题/地点为合成占位 + `Random.secure` 随机 opaqueId，清理只按 `(calendarId, opaqueId, eventId)` 精确删除，绝不删日历行或他人事件。其通过只代表 provider 契约在合成数据上成立，不代表真实账号/课表业务验收或设备 / OEM 日历可见性验收通过。
- 共享测试替身：InAppWebView 平台 fake 在 `test/helpers/fake_inappwebview.dart`（`FakeInAppWebViewPlatform`，`FakeCookieManagerMode` 三档 unsupported / acceptOnly / inMemory 刻意保持三档，因为「不提供」与「只接受写入」会让生产代码读 Cookie 时走不同分支，严格同步路径对异常 fail closed）；新 WebView 测试复用它，不要在各测试文件里重复手写 fake。课表日历 `calendar_sync` 方法的合成 handler 在 `test/helpers/fake_calendar_sync_native.dart`（`FakeCalendarSyncNative`：内存 provider + 合成 calendarId / opaqueId，覆盖写入方法与 Issue #48 只读发现；设置页关闭流程 / 遗留清理 UI 测试复用），同样不要在各测试文件重复手写 fake——它是**合成数据** handler，不代表真实 provider / 账号端到端。**手动 gate（Issue #48）**：只读 / 归属未知日历上的遗留**本应用删不掉**，App 内保持同步关闭、只给手动处理指引（系统日历 / 恢复可写权限 / 选择可写日历），需用户手动处理后**重新扫描**确认；绝不强制 OFF、绝不按标题 / 相似度删除。发布 workflow 的静态守卫是 `tools/check_release_workflow.py`（由 `tools/verify.py --profile full --suite checks` 调用）。
- 动效类断言必须同时覆盖 **push 与 pop 两个方向**：`CurvedAnimation` 的 `reverseCurve` 缺失（默认复用正向曲线）在 push 方向完全看不出来，只有返回时才会退化成「先慢后快」。`test/core/theme/app_page_transitions_test.dart` 是这类回归的模板。
- `flutter test` 卡死或报 `Unable to connect to flutter_tester process: WebSocketException: Invalid WebSocket upgrade request` 时，**先排查代理环境变量**：本机 `HTTP_PROXY`/`HTTPS_PROXY` 指向 `127.0.0.1`，flutter_tester 与本机的 WebSocket 握手会被代理劫持。改用 `env -u HTTP_PROXY -u HTTPS_PROXY -u http_proxy -u https_proxy flutter test ...` 即可恢复；这与 Flutter 缓存 lockfile 无关，不要去删 `bin/cache/lockfile`。

- 性能诊断（Issue #49，离线帧时仪器化）测试：`test/core/perf/` 下 `frame_timing_stats_test.dart`（分位数定义 / 极值 / 空集 / 预算回退）、`frame_timing_collector_test.dart`（显式开始 / 上限 / 时长 / 后台停止 / 迟到批次与 epoch / 不请求帧 / 开关守卫，含源码守卫）、`frame_timing_report_test.dart`（JSON/CSV 白名单 / 隐私 / 转义 / 有界轮转 / 无网络）；`test/features/settings/performance_diagnostics_page_test.dart`（交互 / 离开页面继续采集 / ≤1Hz 节流 / 复制与导出 / 采集中禁用导出且停止后导出的是当前运行 / 失败提示 / 360dp + 2× 字号）、`test/features/settings/about_diagnostic_entry_test.dart`（入口与编译期开关一致）、`test/app/performance_diagnostics_route_test.dart`（路由注册 + 默认 fail closed）。入口 / 页面「已启用」分支需以 `flutter test --dart-define=JXU_PERF_DIAGNOSTICS=true` 复跑一次（默认运行断言入口不存在，启用运行断言入口存在）。帧时测试替身放在 `test/helpers/perf_frame_timing_support.dart`（`test/` 下非测试 Dart 只能放 `test/helpers/`，由 `test_diagnostics.py` 的 `test_file_naming` 强制）。

## 运行时 UI 验证与发布级验收

日常 Flutter UI 开发优先执行 [agentic-flutter.md](agentic-flutter.md) 的 Debug Session → Hot Reload → Phone Use → 截图/日志闭环，**不要**每个 UI 改动都 build APK、安装与跑全套 CI。

- **开发阶段**：在模拟器或真机的独立 `.dev` 包上使用 `flutter run` Debug 持续迭代；Widget Preview 用于局部视觉验证，真实 App 路径用 Phone Use/ADB 操作，记下实际观察结果。
- **原生代码、Android 系统交互和正式发布**：需要验证正常入口 APK、对应原生行为和必要的设备路径。发行链路仍使用 build-and-run.md 的签名、更新安装、R8 检查和相关 E2E。
- **有数据的设备**：普通 `.dev` Debug 会话可以继续运行和热重载。只在执行可能卸载测试包的 `integration_test` / `flutter drive` 或操作正式包时，才参考 [device-data-disclaimer.md](device-data-disclaimer.md)；设备 serial 按实际查询。
- **报告**：说明本次改动实际在何种设备上执行了什么操作和观察到什么。如果环境无法验证，明确列出限制；只在已经具备真实设备证据时声称完成设备验收。
- **数据及高风险业务边界**：集中见 [device-data-disclaimer.md](device-data-disclaimer.md)，不扩散到日常 UI 任务。

应用内更新链路仍可用 pwsh -File .\\tools\\update_e2e\\run_e2e.ps1 进行专项目标测试；只有改动涉及更新流程时才运行。

## 相关文档

- 构建 / 测试命令：`@docs/agents/build-and-run.md`
- 日志与错误处理约定：`@docs/agents/logging-errors.md`
