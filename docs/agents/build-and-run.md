# Build / Lint / Test Commands

模拟器性能采集另见 [emulator-performance-workflow.md](../emulator-performance-workflow.md)：真正冷启动首三秒与「我的→设置」固定 push/pop 窗口，使用 VM Timeline；保留数据的模拟器只用 `adb install -r -t` 安装正常 profile 入口，禁止集成测试卸载回退。

> 本文自仓库根目录 AGENTS.md 拆分（渐进式加载，2026-08-29）。同步约束见 AGENTS.md 的「AGENTS.md 维护约束」。

Run commands at repo root: `<repository-root>`

> **Shell 环境提醒**：Windows 下运行本仓库的 `.ps1` 脚本（如 `tools\ci_test.ps1`、`tools\flutter_run_clean.ps1`）时，必须使用 **PowerShell 7（`pwsh`）**，不要使用系统自带的 Windows PowerShell 5.1（`powershell.exe`），两者在编码、语法与模块兼容性上存在差异。
>
> ```bash
> pwsh -File .\tools\ci_test.ps1 -SkipFullTest
> pwsh -File .\tools\flutter_run_clean.ps1 -OnlyAppLogs
> ```

### Setup
```bash
flutter pub get
```

### Current Windows Development Machine (PC id `LAPTOP-9GGN3PJU`, Lenovo Legion 83LV)

- Flutter `3.47.2` at `F:\Coding\vibecoding\flutter`
- Dart `3.13.2` (bundled with that Flutter SDK)
- Android SDK at `C:\Users\FHfanshu\AppData\Local\Android\sdk`
- Current AVD: `Pixel_9`
- Java `17`

Prior baseline machine was `DESKTOP-3090` (Flutter `D:\flutter`, Android SDK
`D:\Android\Sdk`, AVD `jxu_test`).

`android/local.properties` is machine-local. On a new computer, update its
`flutter.sdk` and `sdk.dir` values instead of copying these paths blindly. If
`flutter` is not found in a new PowerShell session, add the SDK for the current
session before running the project:

```powershell
$env:Path = "F:\Coding\vibecoding\flutter\bin;$env:Path"
flutter --version
dart --version
flutter doctor -v
```

校园网连通性（2026-09 更新）：此前「本机不连校园网、完全不能做校园验证」的绝对说法已过期。
用户本次已在本机模拟器实测可连校园网，并能取得 CAS 与正方（教务）验证码。
但「验证码可获取」不代表全部校园服务可用：CAS/教务业务、校园卡、电费与后台同步等受保护流程
仍须**逐目标确认连通性**，不要据此推断整体校园网可用。设备/后台端到端验收仍建议在校园网或
VPN 机器复核；离线 UI 与单测始终可在本机运行。

> **模拟器时钟必须先校准**：Quick Boot 会从快照恢复陈旧 guest 时钟，而脚本已关闭 `auto_time`，
> 时钟落后会使 `*.zjxu.edu.cn` 证书读作「尚未生效」，令 CAS/教务 TLS 全部失败。启动统一走
> `pwsh -File .\tools\emulator_zh.ps1`，由脚本对比 host 并重写 guest epoch（阈值 120s）；
> 手动恢复见下方「Android Emulator Setup」。

### Run
Windows Flutter 包装脚本共用 `tools/flutter_env.ps1`，按 `FLUTTER_ROOT`、`android/local.properties`、PATH、旧机兜底 `D:\flutter` 顺序寻找 SDK（本机 `android/local.properties` 指向 `F:\Coding\vibecoding\flutter`）；不要直接执行这个内部辅助脚本。

```bash
flutter run
```
For local Android debugging with less platform log noise:
```powershell
.\tools\flutter_run_clean.ps1
.\tools\flutter_run_clean.ps1 -OnlyAppLogs
```

### Sync Bundled Shuati PWA
```powershell
.\tools\sync_shuati_pwa.ps1              # builds ..\shuatipwa and syncs dist into assets/shuatipwa
.\tools\sync_shuati_pwa.ps1 -SkipBuild   # syncs an already-built dist
.\tools\sync_shuati_pwa.ps1 -Install     # runs npm install/ci before build
.\tools\flutter_with_shuati_pwa.ps1 run --release
```
`assets/shuatipwa/` is the committed app-bundled copy. Do not manually copy `dist`; use the script so `embed_manifest.json` records the PWA package version, source commit, dirty flag, file count, and dist hash.
When actively editing the PWA source locally, use `tools/flutter_with_shuati_pwa.ps1` instead of raw `flutter run --release`; it builds/syncs the sibling `..\shuatipwa` project before invoking Flutter. If the app is already installed/running, rebuild/reinstall through the wrapper after PWA source changes because the bundled WebView reads installed Flutter assets, not the live source tree. The release workflow and optional CI APK smoke test checkout `FHfanshu/shuatipwa`, build it, and sync it before `flutter build`; set `shuati_pwa_ref` for a branch/tag/commit, and add `SHUATI_PWA_REPO_TOKEN` if that repo is private.

### Android Release Safety

- Release tags must use `vX.Y.Z` and exactly match the `versionName` portion of `pubspec.yaml` (`version: X.Y.Z+buildNumber`).
- Android release builds require the production keystore and all signing inputs. Missing signing material is a hard failure; release builds never fall back to the debug key.
- The release workflow verifies every split APK with `apksigner` against the established production certificate before upload. A signer mismatch must stop the release.
- Existing users should install the matching official APK directly over the old version so application data is retained. Do not advise uninstalling first; an overwrite rejection indicates a package/signature/version problem that must be investigated.
- Release builds run R8 (the Flutter Gradle plugin sets `isMinifyEnabled = true` for the release build type; app-level rules live in `android/app/proguard-rules.pro`, which the Flutter Gradle plugin picks up automatically for release builds; it currently holds the Gson `TypeToken` rules for `flutter_local_notifications`: `-keepattributes Signature` plus keep rules for `com.google.gson.reflect.TypeToken` and its subclasses — without them R8 strips the generic signature and notification schedule/cancel calls fail with "TypeToken must be created with a type argument", observed in the `v0.8.2` release bugreport — guarded by `test/structure/notification_r8_keep_rules_test.dart`). Any dependency whose classes are looked up by literal name from JNI/native code must ship its own consumer keep rules. The bundled ONNX Runtime captcha OCR is the known case: `v0.8.0` shipped a release dex with `ai.onnxruntime.TensorInfo` (and `MapInfo`/`SequenceInfo`/`OnnxJavaType`/`OrtException`) stripped, so `GetMethodID(null, …)` made ART `abort()` (SIGABRT) on every OCR call. The release workflow now fails the build when that class is missing from the release dex — do not remove that gate or `packages/campus_captcha_ocr/android/consumer-rules.pro`. Detail: R8 is enabled by default in `FlutterPlugin.kt` (`isMinifyEnabled = true`); `OrtSession`/`OnnxTensor` survive because they carry native methods (default keep rules), so checking only "is the class still there" misleads; ORT's AAR `proguard.txt` keeps only telemetry classes and is not enough for JNI by-name lookups. v0.8.0 symptom: after the Zhengfang session expired, re-login / cold start crashed within ~1.5 s (18 tombstones; the published dex was measured missing `ai/onnxruntime/TensorInfo;`). The rule is `-keep class ai.onnxruntime.** { *; }` (matches ORT's official docs), distributed via the plugin's `consumerProguardFiles`; guarded by the workflow dex gate + `test/structure/ocr_r8_keep_rules_test.dart`. Incident record: `docs/releases/v0.8.1.md`.

### Release Automation Workflow (agent-driven)

**自托管发版 runner（2026-11-09 在 Laptop 上重建并跑通 dry-run；重建步骤见 `docs/local-github-runner.md`）**：**默认走托管 `ubuntu-latest`**，本机 runner 只作 Actions 分钟数耗尽后的 fallback——那时把仓库变量 `RELEASE_SELF_HOSTED` 置 `true`，release workflow 改跑 WSL 发行版 `jxu-runner`（`C:\WSL\jxu-runner`，root，runner 在 `/opt/actions-runner`，名称 `jxu-laptop-wsl`、标签 `jxu-release`；旧机为 `D:\WSL\jxu-runner` / `jxu-wsl`），跑完置回 `false`。机器依赖：apt 的 git / jq / zip / unzip / openjdk-17、gh、pwsh、AWS CLI v2、`/opt/android-sdk`（cmdline-tools + build-tools 36）；`/opt/actions-runner/.env` 提供 `ANDROID_SDK_ROOT` 与代理，`/root/.gradle/gradle.properties` 配 Gradle 代理。网络：本机 mirrored 模式起不来（`0x8007054f`，非管理员 + Tailscale/TUN），实际用 NAT + 宿主网关代理——`/usr/local/bin/jxu-net.sh` 开机把网关写入 `/etc/hosts` 的 `winhost` 并生成 `winhost:7890` 代理变量，`.env` 与 Gradle 都用 `winhost`（NAT 直连 GitHub 只有十几 KB/s）。WSL 在最后一个客户端断开后会回收发行版，故用 systemd 服务 `jxu-actions-runner.service`（`/etc/wsl.conf` 的 `[boot] systemd=true`，`ExecStartPre` 重跑 `jxu-net.sh`）加 Windows 计划任务 `JXU Actions Runner`（`wsl -d jxu-runner -u root -- bash -c "systemctl start jxu-actions-runner; exec sleep infinity"`）保活；只有临时调试才前台 `./run.sh`。job 结束时 `Remove decoded keystore` 步骤删除解出的签名文件。另需 runner 本机配置（不进仓库）：root 的 `git config --global safe.directory '*'`（否则 Flutter SDK 目录属主不同，`flutter pub get` 报 dubious ownership）；`/root/.gradle/init.d/mirror.gradle` 把 Google / Maven Central / Gradle 插件门户换成阿里云镜像并在 `gradle.properties` 用 `nonProxyHosts` 直连 `*.aliyun.com`（经代理并发下载时 TLS 握手常被中断，Gradle 不重试这类错误）。PWA 步骤的 `npm ci` 走代理会 `ECONNRESET`，runner 的 `/root/.npmrc` 固定 `registry=https://registry.npmmirror.com/` + `fetch-retries=6`、60s 超时、`maxsockets=4`（只在本机，不进仓库）。自托管时 `setup-java` / `flutter-action` / `setup-node` 的缓存关闭，避免收尾把 Flutter SDK 上传到 GitHub 缓存（家宽上行要十几分钟）。

完整发版闭环（代理可自动执行的顺序，2026-09-08 沉淀）：

1. **提交前审查**：`git status` + `git diff`（按 `lib/`、`test/`、docs/workflows 分组读 diff，确认改动意图与本次发布相符）。
2. **跑测试**：`flutter analyze`，然后 `.\tools\ci_test.ps1 -SkipFullTest`（结构性改动跑 `python tools\test_diagnostics.py`）；发布级回归用 `-WithCoverage`。
3. **原子化 commit**：按改动主题拆分 commit（feat/fix/refactor/docs/chore 分开），一条主题一个 commit，不要把功能改动和版本 bump 混在一个 commit 里。
4. **push**：先 push 功能 commit，确认远端与 CI（若触发）通过后再发版。
5. **bump version**：改 `pubspec.yaml` 的 `version: X.Y.Z+<buildNumber+1>`，`chore(release): bump version to X.Y.Z+B` 单独 commit；同步更新 AGENTS.md 顶部 Version 快照。
6. **打 tag**：`git tag vX.Y.Z`（tag 名必须与 `versionName` 一致，见上方 Release Safety），单独 push：`git push && git push origin vX.Y.Z`。
7. **触发 release workflow**：push tag 即触发 `.github/workflows/release-to-public-github.yml`（构建 + apksigner 验签 + 上传 GitHub Release）。
8. **监控直到 APK 产出**：用 `gh run list --workflow=release-to-public-github.yml` / `gh run watch <run-id>` 跟踪到 completion；失败时看 `gh run view <run-id> --log-failed`。成功后 `gh release view vX.Y.Z` 确认 APK 资产已挂上，用户手机端（应用内更新检查 / Release 页）可见新版本才算闭环。

### Lint / Analyze
```bash
flutter analyze
```
Lint config is inherited from `package:flutter_lints/flutter.yaml` via `analysis_options.yaml`.

### Local CAPTCHA OCR Plugin (`packages/campus_captcha_ocr`)

独立 Flutter 插件（仅 Android，bundled ddddocr `common_old_alnum.ort` + 自编精简 ONNX Runtime `1.30.0` 本地 AAR
`android/maven-repo/` 下的本地 Maven 制品 `edu.zjxu.campus_captcha_ocr:onnxruntime-android-minimal:1.30.0`，`pubspec.yaml` path 依赖）。AGP 9 对库模块的 `implementation files("x.aar")` 直接报错（`bundleDebugAar` 失败「Direct local .aar file dependencies are not supported」），所以 AAR 必须走 Maven 制品形式；插件 `build.gradle` 通过 `rootProject.allprojects { repositories { maven {...} } }` 把仓库注册给宿主（解析发生在宿主 App 上）。
改动插件后分别验证：

```powershell
# Dart 侧静态检查（在插件目录内运行，根工程 analyze 不覆盖它）
Push-Location packages\campus_captcha_ocr; dart analyze; Pop-Location
# Gradle / 原生编译检查
Push-Location packages\campus_captcha_ocr\android; .\gradlew assembleDebug; Pop-Location
```

`android/build.gradle` 的 AGP/Kotlin classpath 与根工程 `android/settings.gradle.kts`
保持 **lockstep**（当前 AGP `9.1.0` / Kotlin `2.4.0`，Gradle wrapper `9.3.1`），升级需同步。插件不再显式
apply `kotlin-android`：AGP 9 下由宿主 App 的 Flutter Gradle 插件代为 apply（`android.builtInKotlin=false`）。minSdk 基线为 `24`：
Flutter 3.47.2 的 `FlutterExtension.minSdkVersion = 24`，App 用 `flutter.minSdkVersion`，插件显式
`minSdk = 24`。不要假定 manifest 合并会静默抬高 minSdk——依赖要求高于 `24` 时通常在构建期
直接失败，需显式升级基线（升级流程见 `@docs/agents/sdk-upgrade.md`）。

**R8 / release 构建（v0.8.0 事故后新增约束）**：插件必须通过 `android/consumer-rules.pro` +
`consumerProguardFiles` 分发 `-keep class ai.onnxruntime.** { *; }`。release 走 R8，而 ONNX Runtime
的 JNI 是按字面类名 `FindClass("ai/onnxruntime/TensorInfo")` 查找类的，规则缺失时 `TensorInfo`
会被裁掉、`GetMethodID(null, …)` 触发 ART `abort()`（`SIGABRT`）；ORT 的 AAR 自带 `proguard.txt`
只保留 telemetry 类，不能替代。改动插件后除上面的 `dart analyze` / `gradlew assembleDebug` 外，
release 侧由 `test/structure/ocr_r8_keep_rules_test.dart` 与 release workflow 的 dex 门禁双重把关，
事故记录见 `docs/releases/v0.8.1.md`。

**精简 ONNX Runtime / `.ort` 模型（`tools/ocr_slim/`，详见其 README）**：

- 精简 ORT 是 `--minimal_build --include_ops_by_config`，**只能加载 ORT 格式**且只含当前模型用到的算子 / 类型；
  换模型（或改模型结构）后必须先跑 `make_variants.py` 重新生成 `required_operators_and_types.config`，
  再跑 `build_ort_minimal_aar.sh` 重编 AAR，否则 `createSession` 会因缺算子失败（Dart 侧降级为 `null`，不会闪退，但 OCR 全部失效）。
- 换模型前用 `ocr_eval.py`（逐行移植 Android 预处理 / CTC / Dart 门面）对比旧模型，验收口径见 README。
- 重编需要 NDK `28.2.13676358` + `platforms;android-34` + cmake ≥ 3.28 + ninja；`ANDROID_HOME=... tools/ocr_slim/build_ort_minimal_aar.sh`，
  产物复制到 `packages/campus_captcha_ocr/android/maven-repo/edu/zjxu/campus_captcha_ocr/onnxruntime-android-minimal/1.30.0/`（同目录 `.pom` 保持不变）。`tools/ocr_slim/host_java_check/run.sh` 在 Linux 主机上用同配置编一份
  host 版 ORT，经 Java API + `DdddocrEngine.kt` 同款 session 选项跑 `.ort`，与 Python ORT 的 logits 对比（**不是设备验证**）。

### Tests
```bash
flutter test
flutter test test/path/to/file_test.dart
flutter test --plain-name "case name substring" test/path/to/file_test.dart
python tools/test_affected.py                    # 只跑受当前改动影响的测试（迭代首选）
python tools/test_affected.py --base origin/main # 整个分支相对 main 的改动
```
全量 `flutter test` 用默认并发即可（`test/flutter_test_config.dart` 按进程隔离临时目录），不要再加 `--concurrency=1`：串行时每个文件的编译与运行都排队，是「改代码 1 分钟、跑测试半小时」的主要来源。

### Device Integration Tests (destructive: dedicated disposable AVD only)

`flutter test integration_test/<file>_test.dart -d <device>` uninstalls the tested app when the run
finishes: the integration-test finalizer defaults to `--uninstall` (Flutter 3.47.2 source:
`flutter_tools` `lib/src/commands/test.dart` + `lib/src/test/integration_test_device.dart`), which
clears that package's private data. `--no-uninstall` only disables that finalizer and does **not**
cover the install-failure fallback, where `lib/src/android/android_device.dart` `installApp()`
uninstalls an existing package before reinstalling it (e.g. signature mismatch). `flutter drive`
also stops and uninstalls the app by default (`lib/src/drive/drive_service.dart` `stop()`;
`--keep-app-running` avoids that cleanup path, but verify the tool source before relying on it).

- Run device integration tests only on a dedicated, disposable AVD; never on a device whose app data
  must be preserved (including a local dev AVD such as `Pixel_9` if it carries debug data).
- Do not assume `.dev` vs release separation protects `.dev` data: debug/profile share the same
  `.dev` package, and its private data was already cleared once by a default integration-test run.
  Reinstalling the same-signature build yields a fresh install and cannot restore the old private
  state.
- `--no-uninstall` can also leave the **test-entrypoint APK installed** over the `.dev` package, which
  then launches to a persistent black/loading screen: a direct Dart VM `getIsolate` read showed
  `rootLib = flutter_test_listener/listener.dart` with no `lib/main.dart`, so the installed package can
  only run the test listener and cannot render normal UI. An integration-test run also overwrites
  `build/app/outputs/flutter-apk/app-debug.apk`, so that artifact may be the test entrypoint rather than
  the app. Before manual app testing, rebuild the normal entrypoint explicitly
  (`flutter build apk --debug --target lib/main.dart`), smoke-test it on a dedicated disposable AVD,
  and only then install it on a data-preserving device with `adb -s <device> install -r -t`
  (matching signer; on failure it stops without the uninstall fallback; `-t` grants the test-package
  install permission).
  Do not use `flutter run` to repair such a device — its install path can fall back to
  uninstall/reinstall and clear private data.
- `integration_test/calendar_sync_provider_test.dart` is a synthetic provider contract self-check
  (`.dev` only, synthetic course title/location + random opaqueId, cleanup by
  `(calendarId, opaqueId, eventId)`), not a real-account/real-schedule E2E; see
  `docs/agents/testing.md` for the full discipline.

### Visual Preview Rendering
```powershell
.\tools\render_previews.ps1                     # 渲染全部视觉预览场景到 preview/render/
.\tools\render_previews.ps1 -Filter page_home   # 只渲染名字匹配的场景（省编译后的渲染时间）
```
`test/preview/preview_render_test.dart` 是视觉预览场景集（共用组件画廊、关键页面离线真实状态、玻璃材质/顶栏毛玻璃诊断场景）。普通 `flutter test` 下这些场景整体 skip；仅当 `JXU_PREVIEW_RENDER=1`（由脚本设置）配合 `--update-goldens` 时输出 PNG 到 `preview/render/`（已 gitignore）。玻璃/视觉相关改动后应重渲染并检查产物，作为跨页面视觉一致性的验收基准。预览环境垫片（本机中文字体注册、外发网络屏蔽、按钮主题字体补丁）在 `test/helpers/preview_support.dart`——注意 FontLoader 依赖真实事件循环，只能在 `setUpAll` 中调用，不能放进 `testWidgets`（FakeAsync 区会永久挂起）。

### Local CI / Diagnostics
```powershell
.\tools\ci_test.ps1 -SkipFullTest       # 快速回归：workflow、排障、格式、analyze、重点测试
.\tools\ci_test.ps1 -WithCoverage       # 完整本地 CI：含 flutter test --coverage（默认并发）
python tools\test_diagnostics.py        # 结构性排障报告
python tools\test_diagnostics.py --list-checks
python tools\check_release_workflow.py   # 发布 workflow 静态守卫（单一来源；ci.yml 的 workflow-smoke 与 ci_test.ps1 共同调用）
```
`tools/test_diagnostics.py` 会输出 `build/test_diagnostics/test_diagnostics.md` 与 `.json`，并覆盖路由/功能入口一致性、命名、超大文件、feature 测试缺口、feature 层直接 `Dio()`、绕过 `AppLogger` 等结构性风险。CI 默认 `--fail-on error`，warning 用于集中暴露待治理风险，不应被忽略。

GitHub CI（`.github/workflows/ci.yml`）的 job：`checks`（格式 / analyze / 排障）、`test`（3 个 runner 按文件轮流分片并行跑全量测试）、`update-native-tests`（「Update Native Host Tests」：先用 `tools/update_native_tests/ci/` 把 Kotlin 编译器 jar 拉进 Gradle 缓存，再跑 `tools/update_native_tests/run.py`）、`flutter-test`（沿用旧名「Flutter Analyze And Test」，汇总 `checks` / `test` / `update-native-tests` 结果，供分支保护引用）、`workflow-smoke`。push / PR 不收集覆盖率（`--coverage` 实测慢约 75%）；需要 lcov 时手动触发 workflow 勾选 `with_coverage`，每个分片上传 `coverage-lcov-shard-N`。

### Build
```bash
flutter build apk
flutter build ios
```

### Dev APK (真机联调，与正式版共存)

```powershell
# profile 构建（AOT，体积远小于 debug），arm64-v8a，包名 .dev，debug 签名可直接安装
flutter build apk --profile --split-per-abi --target-platform android-arm64
# 产物：build\app\outputs\flutter-apk\app-arm64-v8a-profile.apk
```

- `debug` 与 `profile` buildType 均设 `applicationIdSuffix = ".dev"`（`android/app/build.gradle.kts`），可与正式版 `edu.zjxu.jxucampushub` 共存。flutter 不在 PATH 时用 `F:\Coding\vibecoding\flutter\bin\flutter.bat`。
- dev 图标覆盖（蓝色 `ic_launcher_background`）放在 `android/app/src/dev/res/`，由 `sourceSets` 同时挂给 `debug` 与 `profile`；不要再放到 `src/debug/res/`，否则 `--profile` 包会回落成正式版酒红图标。
- 不要用 `--debug` 做真机包体积对比：debug 是 JIT，`kernel_blob.bin` 单文件约 116MB，整包 120MB+；profile/release 才是 AOT（profile 约 45MB）。
- 必须带 `--split-per-abi`：只加 `--target-platform android-arm64` 时，第三方 / 自编 AAR（如插件内精简 ONNX Runtime，三个 ABI 都带 `.so`）仍会带上 v7a/x86_64 的 `.so`。

## Android Emulator Setup

When working with the Android emulator for this China-focused app:

### Recommended: Use the provided script
```powershell
# Requires PowerShell 7: C:\Program Files\PowerShell\7\pwsh.exe
.\tools\emulator_zh.ps1
```

Guard logic (non-interactive):
if a physical device is online the script exits without booting the emulator;
if an emulator is already online it wakes the screen (avoids the black-screen
off-state), re-calibrates the guest clock, and exits; otherwise it boots the
first local AVD, restores the native Windows `- □ X` caption buttons, sets the
timezone to GMT+8, and calibrates the guest clock. Pass `-EmulatorName` when
more than one AVD is installed.

> **Clock skew breaks every `*.zjxu.edu.cn` HTTPS request.** Quick Boot restores
> the guest clock from the snapshot, and the script disables `auto_time`, so the
> emulator clock can silently lag the host by days. When it lags past a newly
> issued certificate's `notBefore`, every CAS / 教务 / campus-card request fails
> with `CERTIFICATE_VERIFY_FAILED: certificate is not yet valid` (surfacing as
> 「无法连接统一认证，请检查系统代理、VPN 或网络证书环境后重试」and an empty
> captcha). The script now compares the guest epoch to the host and rewrites it
> when the skew exceeds 120s. Manual recovery:
> `adb root && adb shell date <MMddhhmmYYYY.ss>` (China Standard Time).

After the script reports that the emulator is ready:

```powershell
flutter devices
flutter run
```

To select a specific AVD:

```powershell
pwsh -File .\tools\emulator_zh.ps1 -EmulatorName "Pixel_9"
```

If the emulator is visible but Android system commands stop responding after a
Quick Boot restore, restart once with a full cold boot. This keeps app data:

```powershell
pwsh -File .\tools\emulator_zh.ps1 -EmulatorName "Pixel_9" -ColdBoot
```

### Manual timezone setup (if needed)
```bash
# Set timezone to GMT+8 (China Standard Time)
adb shell settings put global time_zone GMT+8
adb shell settings put global auto_time 0
adb shell settings put global auto_time_zone 0

# Verify
adb shell date
adb shell settings get global time_zone  # Should output: GMT+8
```

### Launch from command line with timezone
```bash
emulator -avd <emulator_name> -timezone Asia/Shanghai
```
