# Flutter / Dart SDK 升级 Runbook

> 本文自仓库根目录 AGENTS.md 拆分（渐进式加载，2026-08-30）。仅在「升级 Flutter/Dart SDK、调整工具链版本基线、依赖大版本跟进」场景加载，平时不要注入上下文。同步约束见 AGENTS.md 的「AGENTS.md 维护约束」。

## 0. 基线盘点（动手前先摸清现状）

本仓库的「工程基准」是 CI pin，不是 `.metadata`（那只记录模板/迁移基线），也不一定等于本地 SDK（本地会漂移）：

1. CI pin：`.github/workflows/ci.yml` 的 `FLUTTER_VERSION` 与 `.github/workflows/candidate-build.yml` 的 `flutter-version`，两处必须始终一致。
2. Dart 约束：`pubspec.yaml` 的 `environment.sdk`。
3. 本地 SDK：`flutter --version` + `where.exe flutter`；当前开发机预期使用 `F:\Coding\vibecoding\flutter`，不要误用其他机器遗留的 Flutter 安装。
4. 全仓库旧版本字符串扫描：`grep -rnI -E "<旧版本号>" --exclude-dir=build --exclude-dir=.dart_tool --exclude-dir=.gradle --exclude-dir=android/.gradle-user-home --exclude-dir=preview .`，重点覆盖 `.github/`、`README.md`、`AGENTS.md`、`docs/`、`pubspec.yaml`。注意区分「现时陈述」（必须更新）与「带日期的历史快照」（保留，别自相矛盾——2026-08-30 那次就漏了设计文档第 36 行，被 reviewer 抓出）。

## 1. 确定目标版本

- 唯一权威来源是官方 releases JSON：`https://storage.googleapis.com/flutter_infra_release/releases/releases_windows.json`（含每个 stable 的发布日期与 `dart_sdk_version` 映射，如 3.47.0 ↔ Dart 3.13.0、3.47.2 ↔ 3.13.2）。
- 不要凭记忆、搜索结果或 `.metadata` 定版本号；顺带确认「当前最新 stable」有没有比计划目标更新 hotfix，保证本地 == CI。

## 2. 兼容性审计（改文件之前做）

1. 拉 `https://docs.flutter.dev/release/breaking-changes`，只看本次要跨越的 train（如 3.42→3.47 就是 3.44 与 3.47 两批）。
2. 对每个 breaking change 在 `lib/` `test/` `integration_test/` grep 受影响符号（排除 `*.g.dart` 等），逐项记录 HIT（file:line）或 NO HIT 证据。这一步适合派一个只读子代理（Explore）做，主 agent 不要自己重复 grep。
3. `pubspec.lock` 依赖风险清单：明显滞后于 Flutter stable 的插件（历史包袱见 `flutter_inappwebview`）、有 sdk 上限冲突的包。
4. 自定义 `shaders/*.frag` 项目要留意 Impeller 纹理方向类变更；本项目 shader 未做 Y-flip 补偿、也未绑定 `setImageSampler`，历史上不受影响，升级后重跑 `tools\render_previews.ps1` golden 作为视觉回归。

## 3. 版本 pin 修改清单（一次改齐）

| 文件 | 改什么 |
|---|---|
| `.github/workflows/ci.yml` | `FLUTTER_VERSION` |
| `.github/workflows/candidate-build.yml` | `flutter-version` |
| `pubspec.yaml` | `environment.sdk` 下限 = 目标 train `.0` 版自带的 Dart（如 `^3.13.0`），不要照抄 hotfix 的 Dart 补丁号 |
| `README.md` | Quick Start 环境要求 |
| `AGENTS.md` | Project Snapshot 的 Stack 行（维护约束 #2 依赖变更） |
| 相关设计文档 | 「当前技术基线」行；实施清单里对应条目标注完成 |

原则：**本地 == CI 一致**；**只升 Flutter，不顺手动 AGP/Gradle/Kotlin**（见 §7）。

## 4. 升级本地 SDK

- `flutter upgrade` 被拒（"local changes that would be erased"）：先 `git -C "$FLUTTER_ROOT" status --short` 看脏的是什么。常见是 SDK 自带 `pubspec.lock` 的 2 行工具副产物，确认后 `flutter upgrade --force` 安全。
- 国内网络慢：用户变量已持久配置 `HTTP_PROXY` / `HTTPS_PROXY` = `http://127.0.0.1:7890`、`NO_PROXY` = `localhost,127.0.0.1`（2026-08-30 setx 写入 HKCU\Environment）。注意 **setx 不影响已运行进程**——正在跑的下载要么等，要么停掉带 inline 环境变量重跑：`HTTP_PROXY=... HTTPS_PROXY=... flutter upgrade --force`。已完成步骤走缓存，重跑幂等（"Flutter is already up to date"）。
- 代理可用性快检：`curl -x http://127.0.0.1:7890 -s -o /dev/null -w "%{http_code} %{time_total}s" https://storage.googleapis.com/...`。

## 5. 验证链（必须全跑，顺序执行）

```bash
python tools/verify.py --profile full --coverage
python tools/verify.py --profile apk-smoke
```

- **pwsh 坑**：PowerShell 7 装在 `C:\Program Files\PowerShell\7\` 但不在 Git Bash PATH，裸敲 `pwsh` 会 exit 127，用全路径 `"/c/Program Files/PowerShell/7/pwsh.exe"`。不要退回 Windows PowerShell 5.1（编码/语法不兼容，见 build-and-run.md 提醒）。
- 该脚本镜像 CI 全部红线：YAML 校验 → 排障诊断 → **`dart format --set-exit-if-changed`**（新 Dart 格式器可能出新规则；3.12→3.13 本仓库零变化，但不能假设每次都这么幸运，挂了就 `dart format lib test integration_test` 重格式化并单独说明）→ analyze → 全量测试 → APK 冒烟。
- APK 冒烟不能省：它验证 AGP/Gradle 与新 engine 的实际组合。期间会出现插件包的 Kotlin/Java warning（file_picker、mobile_scanner 等），是噪音不是失败；Kotlin `Daemon compilation failed: null` 会自动回退重试。
- analyze 若出新增 lint：先 `dart fix --dry-run` 盘点，只机械应用风格类修复并展示 diff，不做语义改写。

## 6. 依赖跟进（SDK 升级后做一轮）

1. `flutter pub outdated` 盘点 → `flutter pub upgrade` 刷新约束内版本 → `flutter analyze` + `flutter test` 全量回归。
2. 大版本（major）升级单独立项，不与 SDK 升级混在一个 changeset。
3. 历史包袱快照（2026-08-30，go_router 已升 18）：约束内依赖已全部刷新。大版本待单独立项：`flutter_local_notifications` 18→22、`flutter_secure_storage` 9→11（注意存量凭据数据迁移）、`file_picker` 10→12、`mobile_scanner` 6→7、`connectivity_plus` 6→7、`package_info_plus` 8→10、`pointycastle` 3→4（教务加密在用，风险最高，动前必须验证登录加解密）。`flutter_inappwebview` 6.1.5 已是发布最新版（跟进 Flutter stable 慢，但无更新版本可升）。
4. `material_ui` / `cupertino_ui` 是 3.47 起的可选解耦包；3.50 起 `package:flutter/material.dart` 被官方标 deprecated。**本仓库已全量迁移 `lib/`+`test/` → `package:material_ui`（2026-11-18，含 `MaterialUiCompatibilityBridge` 包根层兼容桥接，见 `lib/app/app.dart`）**，新代码直接 `import 'package:material_ui/material_ui.dart'`，不要再 import `package:flutter/material.dart`。

## 7. Android 工具链策略

- 默认只升 Flutter；Android 工具链（Gradle / AGP / Kotlin）单独立项，三者必须一起动，目标取当前 Flutter 模板组合（`packages/flutter_tools/lib/src/android/gradle_utils.dart` 的 `templateDefaultGradleVersion` / `templateAndroidGradlePluginVersion` / `templateKotlinGradlePluginVersion`），告警/报错阈值在 `gradle/src/main/kotlin/DependencyVersionChecker.kt`。
- 当前基线：Gradle `9.5.0` / AGP `9.3.1` / Kotlin `2.4.20`（2026-11-18 随 Flutter 3.50 模板升级）。改动点：`android/gradle/wrapper/gradle-wrapper.properties`、`android/settings.gradle.kts`、`packages/campus_captcha_ocr/android/build.gradle`、`packages/campus_widget_store/android/build.gradle`（lockstep）。
- 仍是 **AGP 9 + KGP 兼容路线**，不是 built-in Kotlin：`android/gradle.properties` 保留 `android.builtInKotlin=false` / `android.newDsl=false`。App 与本地插件已去掉显式 `kotlin-android`（由 Flutter Gradle 插件代为 apply），`kotlinOptions` 改为 `kotlin { compilerOptions { jvmTarget } }`。
- **AGP 9.3 坑（2026-11-18 实踩）**：`applicationIdSuffix` 写在 app 的 DSL build type 上，会被 Flutter `PluginHandler.copyAppBuildTypesToPlugin` 的 `initWith` 复制到所有库插件模块，AGP 9.3 起在库模块上直接报 `Library projects cannot set applicationIdSuffix`（`:connectivity_plus` 等 pub-cache 插件先炸）。生效解法（远端 `android/build.gradle.kts`）：`pluginManager.withPlugin("com.android.library")` 给每个库模块**预创建 `profile` buildType**（`initWith(getByName("debug"))`），Flutter 只复制不存在的类型，故跳过——app 的 `applicationIdSuffix = ".dev"` 写法保持不动，库模块上也不会出现该属性。
- 为未迁移的第三方插件保留的**临时兼容**（对应插件升级后移除）：
  1. `android.r8.proguardAndroidTxt.disallowed=false`：`flutter_inappwebview_android` 1.1.3（最新稳定版）仍用 `getDefaultProguardFile('proguard-android.txt')`，AGP 9 默认直接报错。
  2. `kotlin.incremental=false`：pub cache（C:）与构建目录（D:）跨 Windows 盘符时 Kotlin 增量缓存报 `this and base files have different roots`，KGP 2.4 下从「自动回退」变成构建失败。
  3. `android/build.gradle.kts` 对 `:workmanager_android` 手动 apply KGP 并把 Kotlin `jvmTarget` 设为 1.8：`workmanager_android` 0.9.3 在 AGP 9 下假定 built-in Kotlin 而跳过 `kotlin-android`，在 `builtInKotlin=false` 时其 Kotlin 源码不会被编译（`GeneratedPluginRegistrant` 找不到 `WorkmanagerPlugin`）。
- 构建时 Flutter 仍会提示 `file_picker` / `mobile_scanner` / `package_info_plus` / `workmanager_android` 自行 apply KGP、未来版本会失败：真正切到 built-in Kotlin 之前需先完成这些插件的大版本升级（见 §6.3 的待办清单）。
- 3.44 起 targetSdk Android 17+ 的大屏设备会忽略 orientation/aspect 锁——本仓库 Manifest 无锁、无 `setPreferredOrientations`，不受影响，但新增页面时别引入。

## 8. 升级历史

| 日期 | 变更 | 备注 |
|---|---|---|
| 2026-11-18 | Gradle 9.3.1 → 9.5.0，AGP 9.1.0 → 9.3.1，Kotlin 2.4.0 → 2.4.20 | Flutter 3.50 强制要求（AGP error 下限 9.1.1、Gradle 告警下限 9.5.0、KGP 告警 2.4.20），模板组合即目标值；**AGP 9.3 把 `applicationIdSuffix` 设为库模块 buildType 上的硬错误**，解法 = 库模块预建 `profile` buildType 阻断 Flutter initWith 复制（§7 坑条）；`campus_widget_store` buildscript classpath 补齐 lockstep；debug/profile APK 冒烟通过，`.dev` 包名经 aapt 验证 |
| 2026-11-18 | Flutter 3.47.2 → 3.50.0，Dart ^3.13.0 → ^3.14.0（DESKTOP-3090 本机 `D:\flutter`） | 传统 symbol 审计零命中；3.50 起 `package:flutter/material.dart` 被标 deprecated（迁移到 `package:material_ui`，Flutter 通过传递依赖拉入 `material_ui 1.11.1`），**另一台机器已完成全量迁移（lib+test 零残留，`MaterialUiCompatibilityBridge` 兼容桥接）**，`analysis_options.yaml` 曾短暂屏蔽 `deprecated_member_use`、迁移落地后移除；`pub get` 零冲突（vm_service 15.3.0 pin 与 material_color_utilities ^0.13.0 均未触发）；compileSdk/targetSdk 仍 36、NDK 仍 28.2.13676358、minSdk 仍 24；CI pin ci.yml + release workflow 同步；全量 flutter test 3321 全过 |
| 2026-08-30 | Flutter 3.41.6 → 3.47.2，Dart ^3.11.0 → ^3.13.0（本地实际从 3.44.4 起） | breaking changes 零源码命中；`dart fix` 仅 1 处 `prefer_initializing_formals`；CI 十步全绿；AGP 8.11.1 / Gradle 8.14 / Kotlin 2.2.20 未动 |
| 2026-08-30 | 约束内依赖刷新 47 项（dio 5.11.0 等） | dio 5.11 新增 `DioExceptionType.transformTimeout`，修复 `network_error_toast.dart` switch 穷尽性（归入 network 类）；analyze 零问题、463 测试全过 |
| 2026-09-30 | Gradle 8.14 → 9.3.1，AGP 8.11.1 → 9.1.0，Kotlin 2.2.20 → 2.4.0 | 消除 Flutter 3.47.2 的三条「support will soon be dropped」告警；保留 KGP 兼容路线与三处第三方插件临时兼容（§7）；验证见当次提交说明 |
| 2026-08-30 | go_router 14.8.1 → 18.0.0 | 零代码改动：用到的 API 全部存活；唯一行为变更 v17 Shell 内导航默认通知 observers，唯一消费方 CampusCardPaymentPage 在根导航且 RouteAware 按 Route 对象过滤，不受影响；v15 URL 大小写敏感化对本项目无影响（无外部深链） |
