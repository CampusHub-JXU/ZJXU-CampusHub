# CampusHub 集成开发基线与 Gemini Neon 交接

2026-12-10 · 本地 `master` 为后续唯一开发入口，工作区为 `F:/Coding/vibecoding/jiaxingdaxue`。`codex/campushub-integration-baseline` 保留集成结果的引用。Phase 1 继续 **No-Go**，等待独立复审与真实设备验收。

## 分支与历史

| 角色 | 引用 | 核实的 SHA |
| --- | --- | --- |
| 收敛前本地 `master` | `master` | `e07cec40546292f18bf2338a32771d0c5b81f77d` |
| 私有仓主线 | `private/master` | `de9afe00d87835085613b80d9c2f479721fc3bae` |
| CI/CD 原始工作树 | `infra/cicd-architecture-refactor` | `a0e9315208883ea857f21f128e42605bae42cb46` |
| Phase 1 原始工作树 | `refactor/phase1-native-transport-and-trace` | `83ab4a49f818ad0ac03bcd9beb3c519b66264170` |
| 公开仓候选基底 | `origin/main` | `38a681f33834dd1644ae7fe7ed39b0bf55430cbf` |
| 已验证的集成代码 | 交接文档提交的父提交 | `b5e646eeacd1e2b157477e3aefa10854f651e58d` |

- 通过 `git ls-remote` 核对两个远端。两条开发分支的实际 HEAD 与私有远端同名分支一致，公开远端两个同名分支均无匹配。两个原始工作树均无暂存、未暂存或未跟踪文件。`phase1-neon-baseline` 是先前的 detached 工作树，HEAD `1f480af9` 已包含在 Phase 1 分支历史内，另有 40 张未跟踪的预览失败 PNG，保留原地。
- 两次向远端补历史后，相关链可追溯至不同根提交 `712248dce63c79e9ee2901fce00dd585ee7b7741` 和 `13eef6b0852319f80d70c4d169c76783e174c0bb`。仓库仍有一个未被任何引用包含的浅边界 `7714c367`，两个目标 HEAD 均无法到达该边界，且 `git rev-list --objects --missing=print` 未发现相关链缺失对象。`git merge-base --all` 无输出，退出码 1。两条源链分别有 965 和 1,254 个提交，`origin/main...private/master` 为 961 / 1,250。公开 `e49d47dd` 与私有 `b226c174` 有相同标题和近似内容，树快照及 SHA 各异，因此 `e49d47dd` 仅作净差异对照。
- CI/CD 基底完整继承 `private/master` 及其四个重构提交。在其上按顺序移植公开候选和 Phase 1 四个提交。`cherry-pick -x` 记录原始 SHA，无需把两条无共同祖先的根历史接在一起。收敛前本地 `master` 和 `private/master` 都是集成结果的祖先，主工作区使用 `--ff-only` 接入。主工作区既有 143 个未跟踪文件与新增、修改路径无重叠，继续保留原地。

| 原提交 | 集成提交 | 内容 |
| --- | --- | --- |
| `38a681f3` | `d3813aea` | 公开 v1.4.1 候选，权限反馈、设置文案、宿舍历史和关联回归 |
| `655447c0` | `9ff938ce` | Android 原生传输、代际、通道及请求追踪 |
| `1a1954cc` | `99dbff64` | Phase 1 传输审计修复 |
| `1f480af9` | `a2c83700` | NetworkEpoch、只读查询重查预算、账单与公告归属 |
| `83ab4a49` | `b5e646ee` | 认证会话镜像发布、原生探测及 Neon 回归 |

## 冲突处理

| 文件 | 处理 |
| --- | --- |
| `android/app/src/main/kotlin/edu/zjxu/jxucampushub/platform/network/CampusDirectHttpClient.kt` | 采用 Phase 1 的原生发送证据、代际拒绝和禁止写请求自动重发实现。Fake-IP 只在发送请求头前标记为可回退。 |
| `android/app/src/test/kotlin/edu/zjxu/jxucampushub/platform/network/CampusDirectHttpClientTest.kt` | 保留零发送的 Fake-IP 测试和发送后的拒绝测试，另保留带请求体及无请求体 POST 遇 503 都不重发的覆盖。 |
| `lib/core/network/android_direct_http_adapter.dart` | 只接受 `requestHeadersStarted == false` 的原生 Fake-IP 证据，回退复用原请求体，同时检查代际、取消、关闭及强更门禁。 |
| `test/core/network/android_direct_http_adapter_test.dart` | 保留原样重放二进制与空请求体、取消/门禁/关闭负例，加入旧代际响应拒绝及回退期间取消的覆盖。 |

网络说明文档自动合并后，补记当前 Fake-IP 约束及统一验证入口。移植完成时公开候选及 Phase 1 改动涉及的 125 个路径与源 HEAD 比对，123 个文件逐字节一致，其余两个是吸收私有版内容的网络说明文档。移植前后 CI 工作流、验证工具实现与 Android 构建配置均保持与 CI/CD HEAD 一致。交接提交只有文档改动。

## 架构现状

| 领域 | 当前行为 |
| --- | --- |
| Android 传输 | `CampusNetworkSelector` 持有物理代际，`CampusDirectTransportChannelHandler` 与 `CampusDirectHttpClient` 按代际准入和回包。校园请求绑定非 VPN 网络，不做进程级网络绑定。探测使用同一适配入口。 |
| 路由与业务 | `CampusNetworkController` 退休旧 `NetworkEpoch`。`CampusQueryOperation` 对声明为只读的教务操作提供 25 秒总预算及最多一次换代重查。真实 HTTP 302 和教务 901 保留各自语义。 |
| 认证、缓存与诊断 | CAS-first，统一认证与教务 Cookie 域隔离。`AuthSessionImage` 发布 Cookie 与身份信封，原生代际围栏阻止旧任务提交。账单、公告和缓存按代际及身份修订隔离，诊断保留脱敏后的结构化字段。 |
| CI/CD | `tools/verify.py` 是本地及手动云端入口。`ci.yml` 校验所选 SHA，Flutter 分五片。候选构建、签名、推广及策略发布使用各自的工作流。预览渲染位于 `tools/previews/`，通知列表行为测试留在 `test/`。 |

详见 [NetworkEpoch ADR](phase1-network-epoch-adr.md)、[Neon 独立复审矩阵](phase1-neon-rework.md)、[CI 架构与迁移](../ci-full-refactor.md)、[发布链路](../release-architecture.md)。

## 本地验证

报告绑定 `b5e646eeacd1e2b157477e3aefa10854f651e58d` 的干净工作树。交接提交仅修改 Markdown，代码与验证时一致。

| 入口 | 实测结果 |
| --- | --- |
| `python tools/verify.py --profile full --suite checks --expected-sha <SHA>` | 五个工作流 YAML 解析成功，Python 契约测试 52 项通过，诊断 0 错误、2 个既有警告，835 个 Dart 文件格式符合，Flutter 主项目和 OCR 插件分析均无问题。 |
| `python tools/verify.py --profile network-fault --expected-sha <SHA>` | Flutter 网络、认证、成绩、考试和课表 1,021 项通过。Android 校园网络 JVM 33 项通过。失败、跳过、未运行均为 0。 |
| `tools/verify.py` 的 `flutter_tests` 定向执行十个文件 | 113 项通过，覆盖权限反馈、桌面组件、宿舍历史、账单、公告、通知列表与体测，无失败或跳过。确切文件清单见 `integration-flutter.json`。 |
| `python tools/verify.py --profile apk-smoke --expected-sha <SHA>` | 本地 Debug APK 构建和三个 ABI 的精简 ORT 库、OCR 资产检查通过。 |
| Git | 原始源 SHA 核验、两套差异审计与 `git diff --check` 通过。 |

## 剩余缺陷与未验收项

| 状态 | 项目 | Neon 接手时需要的证据或决策 |
| --- | --- | --- |
| OPEN | 会话发布和撤销边界 | Dart 检查与原生 rename 之间仍有取消窗口。审计 Keystore 重置、显式登出及并发撤销、断电恢复与文件锁超龄。 |
| OPEN | 路由与查询预算 | `RouteGate` 的网关准备证明仍有独立 TTL。复审调课多跳、嵌套截止时间与取消预算，以及独立后台进程的追踪归并。 |
| NOT_RUN | Android 设备 D1–D8 | ADB 无已连接设备，DTD 无运行应用。仍需验证 Wi-Fi 与蜂窝双向切换、VPN lockdown 和 Fake-IP、服务端 302/901、真实账号业务、WebView/Chromium、WorkManager 自建 Engine、账单并发和公告去重。 |
| OPEN | 既有检查债务 | 静态诊断报 LibraryService 和 FeedbackService 自行构造 Dio 两处警告。Gradle 仍报告 AGP 旧 DSL 与插件弃用。视觉预览的历史缺图及像素差异未复跑。 |
| NOT_RUN | 全量 Flutter、云端 Verify 和发布验收 | 本轮的 Debug APK 与离线结果仅用于开发基线。集成 SHA 还没有云端 exact-SHA 回执、签名候选或真实设备业务数据。 |

Phase 2 仍未启动。真实账号、设备日志、私有签名候选和 APK 不属于可直接交给网页端的源码材料。交接时以当前 `master` SHA、本文与下列 Git 清单为准。

## 完整变更清单

以下以收敛前本地 `master` 为基准，包含补齐的六个私有主线提交、CI/CD 改造、公开候选、Phase 1 及交接文档。可在最终提交上复算 `git diff --find-renames --name-status e07cec40546292f18bf2338a32771d0c5b81f77d master`。需要仅看本轮新增开发内容时，将基准换为 `de9afe00d87835085613b80d9c2f479721fc3bae`。每个来源的完整补丁可用 `git show <SHA>` 查阅。

```text
A	.github/workflows/candidate-build.yml
M	.github/workflows/ci.yml
M	.github/workflows/publish-update-policy.yml
R059	.github/workflows/release-to-public-github.yml	.github/workflows/release-promote.yml
A	.github/workflows/sign-candidate.yml
M	.gitignore
M	android/app/build.gradle.kts
M	android/app/src/main/AndroidManifest.xml
M	android/app/src/main/kotlin/edu/zjxu/jxucampushub/MainActivity.kt
M	android/app/src/main/kotlin/edu/zjxu/jxucampushub/platform/PinRequestSupport.kt
M	android/app/src/main/kotlin/edu/zjxu/jxucampushub/platform/network/CampusDirectHttpClient.kt
M	android/app/src/main/kotlin/edu/zjxu/jxucampushub/platform/network/CampusDirectTransportChannelHandler.kt
M	android/app/src/main/kotlin/edu/zjxu/jxucampushub/platform/network/CampusNetworkSelector.kt
M	android/app/src/main/kotlin/edu/zjxu/jxucampushub/platform/widget/WidgetChannelHandler.kt
M	android/app/src/test/kotlin/edu/zjxu/jxucampushub/platform/network/CampusDirectHttpClientTest.kt
A	android/app/src/test/kotlin/edu/zjxu/jxucampushub/platform/network/CampusDirectTransportChannelHandlerTest.kt
M	android/app/src/test/kotlin/edu/zjxu/jxucampushub/platform/network/CampusNetworkSelectorTest.kt
A	assets/academic/elective.css
A	assets/academic/elective.js
M	docs/agents/agentic-flutter.md
M	docs/agents/build-and-run.md
M	docs/agents/features.md
M	docs/agents/networking-auth-security.md
M	docs/agents/platform-channels.md
M	docs/agents/sdk-upgrade.md
M	docs/agents/testing.md
M	docs/calendar-legacy-cleanup-ui.md
M	docs/changxing-dashboard-layout.md
A	docs/ci-full-refactor.md
A	docs/core-overhaul-acceptance.md
M	docs/design-guidelines.md
M	docs/library-login-ux.md
M	docs/local-github-runner.md
M	docs/mandatory-update-policy.md
M	docs/network-architecture.md
M	docs/notice-sync-prd.md
M	docs/notice-wide-list-layout.md
M	docs/page-redesign-async-plan.md
M	docs/performance-diagnostics.md
M	docs/physical-test-layout.md
M	docs/r2-apk-distribution.md
A	docs/recovery/phase1-neon-rework.md
A	docs/recovery/phase1-neon-verification.md
A	docs/recovery/phase1-network-epoch-adr.md
M	docs/release-architecture.md
M	docs/segmented-control-style.md
M	docs/service-hub-redesign-prd.md
M	docs/sparse-acrylic-grain.md
M	docs/test-diagnostics.md
M	lib/app/ai_export_sources.dart
M	lib/app/background_task_dispatcher.dart
M	lib/app/campus_background_maintenance.dart
M	lib/app/campus_refresh_coordinator.dart
M	lib/app/routes.dart
M	lib/core/academic/zhengfang_query_post.dart
M	lib/core/auth/academic_auth_guard.dart
M	lib/core/auth/academic_cas_sso_adapter.dart
M	lib/core/auth/auth_failure.dart
M	lib/core/auth/auth_file_lock.dart
M	lib/core/auth/auth_operation_coordinator.dart
M	lib/core/auth/auth_rate_limiter.dart
A	lib/core/auth/auth_session_image.dart
M	lib/core/auth/auth_session_persistence.dart
M	lib/core/auth/automatic_login.dart
M	lib/core/auth/background_session_gate.dart
M	lib/core/auth/cas_auth_broker.dart
M	lib/core/auth/cas_routed_access.dart
M	lib/core/auth/connect_mode_resolver.dart
M	lib/core/auth/credential_store.dart
M	lib/core/auth/isolated_auth_session.dart
M	lib/core/auth/protected_web_entry_preparer.dart
M	lib/core/auth/unified_auth_challenge.dart
M	lib/core/auth/zhengfang_auth.dart
M	lib/core/auth/zhengfang_auth_challenge.dart
M	lib/core/auth/zhengfang_auth_direct.dart
M	lib/core/auth/zhengfang_auth_webvpn.dart
M	lib/core/cache/cache_policy.dart
M	lib/core/cache/private_cache_store.dart
M	lib/core/cache/private_owner_cache.dart
M	lib/core/calendar/course_reminder_control.dart
M	lib/core/epay100/epay100_gateway.dart
M	lib/core/logging/app_logger.dart
A	lib/core/logging/request_trace.dart
M	lib/core/network/android_direct_http_adapter.dart
A	lib/core/network/campus_epoch_interceptor.dart
M	lib/core/network/campus_network_controller.dart
M	lib/core/network/campus_network_diagnostics.dart
A	lib/core/network/campus_query_operation.dart
M	lib/core/network/campus_transport_exception.dart
M	lib/core/network/cookie_interceptor.dart
M	lib/core/network/dio_client.dart
A	lib/core/network/network_epoch.dart
M	lib/core/network/proxy_fallback.dart
M	lib/core/network/proxy_mode.dart
M	lib/core/network/route_gate.dart
A	lib/core/network/shared_persist_cookie_jar.dart
M	lib/core/network/webview_direct_route.dart
M	lib/core/network/webvpn_compat.dart
M	lib/core/notice/notice_fetch_service.dart
M	lib/core/notice/notice_model.dart
M	lib/core/notice/notice_sync_service.dart
M	lib/core/notice/notice_sync_store.dart
M	lib/core/notification/app_notification_service.dart
M	lib/core/storage/atomic_json_file.dart
M	lib/core/system_surface/campus_widget_bridge.dart
M	lib/features/campus_card/campus_card_bill_gateway.dart
M	lib/features/campus_card/campus_card_bill_page.dart
M	lib/features/campus_card/campus_card_consumption.dart
M	lib/features/campus_card/campus_card_page.dart
M	lib/features/campus_card/campus_card_service.dart
M	lib/features/dorm_electricity/dorm_electricity_background.dart
M	lib/features/dorm_electricity/dorm_electricity_settings_page.dart
M	lib/features/dorm_electricity/dorm_usage_background.dart
M	lib/features/dorm_electricity/dorm_usage_chart.dart
M	lib/features/dorm_electricity/dorm_usage_history.dart
M	lib/features/exam/exam_page.dart
M	lib/features/exam/exam_service.dart
A	lib/features/grades/grade_release_notifications.dart
M	lib/features/grades/grades_page.dart
M	lib/features/grades/grades_service.dart
M	lib/features/grades/progress/academic_progress_service.dart
A	lib/features/grades/progress/elective_web_overlay.dart
M	lib/features/notification_center/notification_center_page.dart
M	lib/features/physical_test/physical_test_calculator_view.dart
M	lib/features/physical_test/physical_test_model.dart
M	lib/features/physical_test/physical_test_page.dart
M	lib/features/physical_test/physical_test_service.dart
M	lib/features/schedule/schedule_remote_source.dart
M	lib/features/schedule/schedule_service_lab.dart
A	lib/features/second_classroom/second_classroom_notification_feedback.dart
M	lib/features/second_classroom/second_classroom_page.dart
M	lib/features/second_classroom/second_classroom_rules_page.dart
M	lib/features/second_classroom/second_classroom_service.dart
A	lib/features/service_hall/service_hall_card_records_page.dart
M	lib/features/service_hall/service_hall_page.dart
M	lib/features/settings/desktop_background_page.dart
M	lib/features/settings/permissions_page.dart
M	lib/features/settings/settings_page.dart
M	lib/features/settings/settings_search_index.dart
M	lib/features/settings/widgets/theme_settings_sections.dart
M	lib/features/update/mandatory_update_page.dart
A	lib/features/update/startup_recovery_page.dart
M	lib/features/welcome/welcome_page.dart
M	lib/main.dart
M	lib/shared/widgets/academic_web_entry_page.dart
M	lib/shared/widgets/detail_readout.dart
M	lib/shared/widgets/login_parts.dart
M	lib/shared/widgets/network_error_toast.dart
M	lib/shared/widgets/unified_auth_protected_webview_page.dart
M	lib/shared/widgets/webview_page.dart
M	lib/shared/widgets/webview_page_helpers.dart
M	pubspec.yaml
M	test/app/campus_background_maintenance_test.dart
M	test/app/campus_refresh_coordinator_test.dart
M	test/app/course_reminder_migration_test.dart
M	test/core/auth/academic_auth_guard_test.dart
M	test/core/auth/auth_operation_coordinator_test.dart
M	test/core/auth/auth_rate_limiter_test.dart
M	test/core/auth/auth_recovery_state_store_test.dart
M	test/core/auth/auth_refresh_regression_test.dart
M	test/core/auth/auth_session_persistence_test.dart
M	test/core/auth/automatic_login_test.dart
M	test/core/auth/background_session_gate_test.dart
M	test/core/auth/cas_resource_test.dart
M	test/core/auth/cas_routed_access_test.dart
M	test/core/auth/connect_mode_resolver_test.dart
M	test/core/auth/p0_acceptance_matrix_test.dart
M	test/core/auth/unified_auth_test.dart
M	test/core/auth/ws1_p0_regression_test.dart
M	test/core/auth/zhengfang_auth_gateway_test.dart
M	test/core/auth/zhengfang_auth_login_test.dart
M	test/core/cache/private_owner_cache_contract_test.dart
M	test/core/network/android_direct_http_adapter_test.dart
M	test/core/network/campus_network_controller_test.dart
M	test/core/network/cookie_reload_test.dart
A	test/core/network/neon_audit_regression_test.dart
A	test/core/network/network_epoch_regression_test.dart
A	test/core/network/shared_persist_cookie_jar_test.dart
M	test/core/notice/notice_fetch_service_test.dart
M	test/core/notice/notice_sync_store_test.dart
M	test/core/notification/app_notification_service_test.dart
M	test/core/system_surface/campus_widget_bridge_test.dart
M	test/features/campus_card/campus_card_bill_page_test.dart
M	test/features/campus_card/campus_card_consumption_test.dart
M	test/features/campus_card/campus_card_page_test.dart
M	test/features/campus_card/campus_card_service_test.dart
M	test/features/dorm_electricity/dorm_electricity_background_test.dart
M	test/features/dorm_electricity/dorm_usage_background_test.dart
M	test/features/dorm_electricity/dorm_usage_history_test.dart
M	test/features/grades/grades_service_test.dart
A	test/features/grades/progress/elective_web_overlay_test.dart
R062	test/preview/notice_wide_list_preview_test.dart	test/features/notification_center/notice_wide_list_layout_test.dart
M	test/features/physical_test/physical_test_page_test.dart
M	test/features/physical_test/physical_test_service_test.dart
M	test/features/schedule/schedule_service_test.dart
M	test/features/second_classroom/second_classroom_service_test.dart
M	test/features/service_hall/service_hall_page_test.dart
M	test/features/settings/course_reminder_settings_test.dart
M	test/features/settings/desktop_background_page_test.dart
M	test/features/settings/permissions_page_test.dart
M	test/features/settings/theme_material_page_test.dart
A	test/features/update/startup_recovery_test.dart
M	test/features/welcome/welcome_page_test.dart
M	test/flutter_test_config.dart
M	test/shared/widgets/detail_readout_test.dart
A	test/shared/widgets/unified_auth_protected_webview_vpn_notice_test.dart
M	test/shared/widgets/webview_cas_navigation_test.dart
A	tool/live_business_check.dart
M	tools/check_release_workflow.py
A	tools/ci/plan_flutter_shards.py
A	tools/ci/requirements.txt
A	tools/ci/test_plan_flutter_shards.py
A	tools/ci/test_verify.py
A	tools/ci/verification_evidence.py
A	tools/ci/verify_ort_apks.sh
A	tools/ci/verify_release_signatures.sh
D	tools/ci_test.ps1
A	tools/elective-tailwind.css
R090	test/preview/academic_progress_preview_test.dart	tools/previews/academic_progress_preview_test.dart
R088	test/preview/calendar_legacy_cleanup_preview_test.dart	tools/previews/calendar_legacy_cleanup_preview_test.dart
R090	test/preview/decorative_dividers_preview_test.dart	tools/previews/decorative_dividers_preview_test.dart
A	tools/previews/flutter_test_config.dart
R081	test/preview/library_login_help_preview_test.dart	tools/previews/library_login_help_preview_test.dart
A	tools/previews/notice_wide_list_preview_test.dart
R082	test/preview/performance_diagnostics_preview_test.dart	tools/previews/performance_diagnostics_preview_test.dart
R091	test/features/physical_test/physical_test_preview_test.dart	tools/previews/physical_test_preview_test.dart
R098	test/preview/preview_render_test.dart	tools/previews/preview_render_test.dart
R093	test/preview/segmented_actual_pages_preview_test.dart	tools/previews/segmented_actual_pages_preview_test.dart
R097	test/preview/sparse_acrylic_preview_test.dart	tools/previews/sparse_acrylic_preview_test.dart
R091	test/preview/update_dialog_preview_test.dart	tools/previews/update_dialog_preview_test.dart
A	tools/release_contract.py
M	tools/render_previews.ps1
M	tools/sync_update_policy.sh
M	tools/test_affected.py
M	tools/test_check_release_workflow.py
M	tools/test_diagnostics.py
A	tools/test_release_contract.py
A	tools/verify.py
A	docs/recovery/campushub-integration-baseline.md
```
