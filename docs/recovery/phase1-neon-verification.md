# Phase 1 Neon 返工验证记录

审计基线 `1f480af9bd85ad4f80720356131c459acf1635d6`。本文件所在提交为候选。原始日志与 APK 随复审材料交付。Phase 1 保持 No-Go。

| 实际命令 | 结果 |
|---|---|
| 基线 `flutter test --no-pub --reporter json` | 4,377 通过，2 失败，108 跳过。失败为 CAS 调用方取消断言和持久 epoch／网络代次变化的后续 flight。 |
| 候选 `flutter test --no-pub --reporter json` | 4,393 通过，0 失败，108 跳过。 |
| `flutter test --no-pub --reporter expanded` 加历史 54 项的五个文件 | 54 通过。文件列表见下。 |
| 在 `android` 执行 `gradlew.bat :app:testDebugUnitTest --offline --rerun` | 50 通过，0 失败，0 跳过。原生校园网络 33 项，微信启动解析 17 项。 |
| `dart analyze` 加全部改动 Dart 文件 | No issues found。 |
| `JXU_PREVIEW_RENDER=1`，`flutter test --no-pub --concurrency=1 --reporter expanded test/preview` | 候选 85 通过、19 失败。基线用相同的 75 张本机 PNG 为 61 通过、43 失败。候选的 19 项在基线均失败，原因含缺少截图和像素差异。此目录执行了 104 项，不能作为默认 skip 统计的 108 项通过证明。 |
| `flutter build apk --profile --split-per-abi --target-platform android-arm64 --no-pub` | 已核验签名、AOT 内容、应用 ID `edu.zjxu.jxucampushub.dev`、版本 `1.4.1 (4078)` 和设备 ABI。 |
| `git diff --check` | 通过。 |

测试包 SHA-256 为 `19aca4bd896ed2c622b07cc6eeab05c7d08be6d9754f3efdd5b3e9d4e477cbb1`，签名证书 SHA-256 为 `751c630b940bc6f4657e8d03ed412c390c9e117661ecee469fa19005c13c1980`，与旧包一致。

历史 54 项文件清单。

- `test/core/network/android_direct_http_adapter_test.dart`
- `test/core/network/campus_network_controller_test.dart`
- `test/core/network/campus_network_diagnostics_test.dart`
- `test/core/auth/ws1_p0_regression_test.dart`
- `test/core/auth/p0_acceptance_matrix_test.dart`

新增与修改测试。

- `neon_audit_regression_test.dart` 共 10 项，覆盖 native-first、生产探测 302、WebVPN 异常传播、发布切网/取消、磁盘故障、子进程退出、外部取消与无原生快照。子进程测试模拟经过已知的锁超龄时间，并验证恢复实际文件。
- `auth_refresh_regression_test.dart` 新增真调用链考试切网，HTTP 与刷新方法接到假 MethodChannel，认证交换与路由使用真实组件。
- `schedule_service_test.dart` 新增主课表＋实验附表切网，`grades_service_test.dart` 新增成绩详情重放及缓存，`connect_mode_resolver_test.dart` 新增教务 901 可达。
- `CampusNetworkSelectorTest.kt` 增加退役代际发布失败，补充 VPN 阻断快照推送断言。
- `cas_resource_test.dart` 和 `cas_routed_access_test.dart` 修订测试令牌和切网事件夹具。`android_direct_http_adapter_test.dart` 和 `network_epoch_regression_test.dart` 隔离控制器状态，避免后续测试继承旧代际。

修复前失败对照。

| 反例 | `1f480af9` | 候选 |
|---|---|---|
| 原生返回先到 | 旧句柄仍可用 | 旧句柄立即退休，新快照未就绪 |
| 实际考试入口换票时切网 | 选路/换票失败，请求终止 | 新快照到达后一次重查，保留两域身份 |
| 直连探测使用系统网络 | 被注入失败，判断 unreachable | campus channel 返回原始 302 |
| Cookie 合并后信封落盘故障 | 新 Cookie 已留在磁盘 | 仍读到原 Cookie 和身份 |
| 非 Android 无法读取替代快照 | 耗尽 25 秒 | 立即保留网络变更语义 |
| 实验附表期间切网 | 整体刷新失败 | 主表和附表同代际重取 |
| 成绩明细迟到 | 查询失败 | 新结果返回且缓存只含新代际 |
| 教务 HTTP 901 路由探测 | 归为不可达 | 确认原服务可达 |

最终 APK 安装、真实校园账号、物理出口、Android 系统 WebView 和 WorkManager 调度的人工复测为 `NOT_RUN`。独立复审保留 [逐项矩阵与未收敛风险](phase1-neon-rework.md)。
