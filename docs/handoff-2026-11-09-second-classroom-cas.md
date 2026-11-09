# 交接：第二课堂 CAS 认证 + 主力机迁回学校 Laptop（2026-11-09）

## 1. 本次完成

| 项 | 状态 |
|---|---|
| 第二课堂 CAS 协议验证 | 已完成（脚本实测） |
| `CasService.secondClassroom` | 已加入，service 固定 `/dekt/` |
| `SecondClassroomAuth` | 已实现：CAS ticket → `SESSION` → `/mobile/index` 身份校验 |
| 第二课堂 API 会话 | 已切到 `unifiedAuthDio`，不再用正方 jar |
| 报名状态三态 | 已实现：已报名 / 未报名 / 登录后查看 |
| 登录入口 | 第二课堂页内 `showUnifiedAuthLoginModal` + 状态提示条 |
| 微信降级 | 保留；活动报名仍在微信完成 |
| 自动报名 | **未实现，禁止自动提交** |
| 单元/组件测试 | 第二课堂 53 项通过；`test_affected.py` 1028 项通过 |
| App 端到端 | 已在 `jxu_test` 通过（见 §5；测试环境经宿主 CONNECT 代理） |

认证协议、字段语义和坑的完整版见 `docs/second-classroom-cas-auth.md`。

## 2. 关键改动文件

```text
lib/core/auth/cas_auth_broker.dart
lib/features/second_classroom/second_classroom_auth.dart        （新增）
lib/features/second_classroom/second_classroom_service.dart
lib/features/second_classroom/second_classroom_model.dart
lib/features/second_classroom/second_classroom_page.dart
lib/features/second_classroom/second_classroom_widgets.dart
lib/features/second_classroom/second_classroom_background.dart
test/features/second_classroom/second_classroom_auth_test.dart  （新增）
test/features/second_classroom/second_classroom_service_test.dart
test/features/second_classroom/second_classroom_page_test.dart
test/features/second_classroom/second_classroom_detail_image_test.dart
docs/second-classroom-cas-auth.md                                （新增）
AGENTS.md / docs/agents/*.md                                     （同步认证契约）
```

## 3. 本机环境基线（当前开发机）

| 项 | 值 |
|---|---|
| Flutter | `D:\flutter`，3.47.2 |
| Dart | 3.13.2 |
| Java | 17 |
| Android SDK | `D:\Android\Sdk` |
| AVD | `jxu_test`（优先）；`cgtest` 不是本项目验收机 |
| 模拟器入口 | 仓库根 `pwsh -File .\tools\emulator_zh.ps1 -EmulatorName jxu_test` |
| 构建 | `D:\flutter\bin\flutter.bat build apk --debug --target lib/main.dart` |
| 安装 | `D:\Android\Sdk\platform-tools\adb.exe -s emulator-5554 install -r -t <apk>` |
| 包名 | debug/profile `edu.zjxu.jxucampushub.dev`；release 不变 |

注意：

- `android/local.properties` 是机器本地文件，迁到 laptop 后必须改 `sdk.dir` / `flutter.sdk`。
- Quick Boot 恢复的模拟器时钟会过期；`emulator_zh.ps1` 已做宿主时间校准。未校准会让 `*.zjxu.edu.cn` 证书被读成「尚未生效」，CAS/教务 TLS 全断。
- 如果 `jxu_test` 启动后 offline，先 `adb -s emulator-5554 emu kill` 再冷启动；不要直接跑 `flutter test integration_test/...`（会卸载并清数据）。

## 4. 迁到学校 Laptop 的步骤

1. 拉代码到 laptop，确认分支与本次提交一致。
2. 安装/对齐 Flutter 3.47.2、Dart 3.13.2、Java 17、Android SDK；改 `android/local.properties`。
3. `flutter pub get`。
4. `flutter analyze`；`flutter test --no-pub test/features/second_classroom`。
5. 启动 `jxu_test`：`pwsh -File .\tools\emulator_zh.ps1 -EmulatorName jxu_test`。
6. 构建 debug APK 并用 `adb install -r -t` 保数据安装。
7. 进入第二课堂页，按 §5 走端到端。

## 5. App 端到端验收清单

前置：先确认统一认证已登录（或页内点「登录统一认证」完成一次 CAS 登录），不要在脚本/命令里回显密码。

- [x] 第二课堂页首次加载：CAS 已登录时静默建立 `SESSION`，不显示登录条（2026-11-09 `jxu_test`）。
- [x] 打开活动 `2895`（生涯嘉年华·经济学院）详情：显示「审核通过」标签（2026-11-09）。
- [x] 打开未报名活动「长三角人才流动与智力共享对接交流会」：报名状态显示「未报名」（2026-11-09）。
- [x] 杀进程冷启动：已登录 CAS 时重新进入第二课堂无登录条，`2895` 仍显示「审核通过」（2026-11-09）。
- [ ] 未登录时显示「登录后查看报名状态」+「登录统一认证」（组件测试覆盖，未做设备登录门实走）。
- [ ] 清除第二课堂 `SESSION` 后详情显示「登录后查看」而非「未报名」（协议 + 解析测试覆盖，未做设备过期实走）。
- [ ] 微信入口仍可打开活动详情（保留代码，未在本次设备上点微信链路）。
- [x] 活动列表、搜索、筛选不回归（列表 / 全部 528 条 / 详情打开）。
- [ ] 退出统一认证后第二课堂会话被清除（监听逻辑有单测，未做设备登出实走）。

**测试环境网络说明**：该 `jxu_test` 实例直连 `twdekt` 时 Chrome/Dart 均 `ERR_CONNECTION_RESET`（宿主直连正常），因此本次 E2E 在宿主临时启动只做 CONNECT 转发的 Python 代理（`10.0.2.2:8888`），并把 App 的 `ignore_system_proxy` 临时改为 `false`、模拟器全局代理指向该端口。**这是测试环境 workaround，不是产品代码改动**；生产默认仍 `ignoreSystemProxy=true` 直连。代理脚本在 `D:\_agent\tmp\connect_proxy.py`，未进仓库。测试结束后应恢复 App 的 `ignore_system_proxy=true` 并清空模拟器 `http_proxy`。

## 6. OpenChamber / 中继 / SSH

- 中继已搭在 qtnas；迁移后按现有 qtnas 配置重新配对即可，不需要改 App 代码。
- OpenChamber 重新配：扫码/配对即可；不影响 Flutter 构建与第二课堂认证。
- SSH 用 Netcatty（`netcatty-external` 工具 / 本机 Netcatty 客户端）；远端条目按 qtnas 现有配置重建，不把私钥或密码写进仓库。
- **本机不再跑 GitHub Actions runner**；发版构建迁到 Laptop 的 WSL2。重建步骤见 `docs/local-github-runner.md`，runner 名 `jxu-laptop-wsl`、标签 `jxu-release`。桌面上的旧 `jxu-runner` WSL 保留但不再启动/注册。
- 这些属于环境迁移，不阻塞第二课堂 CAS 代码；先保证 Flutter/Android 工具链与 `jxu_test` 可用。

## 7. 安全与凭据

- 仓库不保存明文账号/密码；App 仍通过 `CredentialStore`（`flutter_secure_storage` + AES）保存统一认证凭据。
- 本次诊断使用的临时 secret 文件在 `C:\Users\25588\.config\openchamber\secrets\`，24 小时后自动删除；**不要复制进仓库或交接文档**。
- 诊断脚本在 `D:\_agent\tmp\`，不是产品代码；迁机时不要带走真实 Cookie / 密码。
- 第二课堂 `SESSION` 是 host-only Cookie；清理只删 `twdekt.zjxu.edu.cn`，不得清统一认证或正方 CookieJar。
- 失败时不撤销统一认证身份、不 `markLoggedOut`、不绕过 TLS。

## 8. 已知未完成 / 风险

| 项 | 说明 |
|---|---|
| 真实报名提交 | 未实现；`mobile/bm` 等写接口未验证。所有报名必须用户在微信中显式确认 |
| 列表报名徽标 | `mobile/search.sfbm` 不可信；尚未接 `mobile/wdhd` 批量标记 |
| 后台监控 | 只读复用统一认证 jar；跨 isolate Cookie 竞争未消除；不后台登录第二课堂 |
| Cookie 隔离 | 当前复用统一认证 jar（host-only 不污染正方）；若要完全独立 jar，可后续加 `second_classroom` 专用 `PersistCookieJar` |
| 真机 / ARM | 未验证 arm64、MIUI、真实校园网出口切换 |
| 登录过期 | App 端到端过期路径未实测；脚本只验证了协议与错误分支 |
| OpenChamber / 中继 | 迁机后待重新配对；中继在 qtnas，SSH 用 Netcatty |

## 9. 建议的下一批改动

1. 用 `mobile/wdhd` 批量拉取本人报名活动 ID，接入列表「已报名」徽标（只读）。
2. 逆向并验证报名写接口（`mobile/bm` 等），但必须保留用户确认；先做协议文档，不直接提交。
3. 若需要严格会话隔离，给第二课堂加独立 `PersistCookieJar`，同时评估后台 WorkManager 的跨 isolate 读取。
4. 真机/ARM 验收：CAS 登录、第二课堂 ticket、详情 `sfbm`、微信降级、退出清理。
