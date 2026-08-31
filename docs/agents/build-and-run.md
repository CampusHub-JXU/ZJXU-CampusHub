# Build / Lint / Test Commands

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

### Run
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

### Lint / Analyze
```bash
flutter analyze
```
Lint config is inherited from `package:flutter_lints/flutter.yaml` via `analysis_options.yaml`.

### Tests
```bash
flutter test
flutter test test/path/to/file_test.dart
flutter test --plain-name "case name substring" test/path/to/file_test.dart
```

### Visual Preview Rendering
```powershell
.\tools\render_previews.ps1                     # 渲染全部视觉预览场景到 preview/render/
.\tools\render_previews.ps1 -Filter page_home   # 只渲染名字匹配的场景（省编译后的渲染时间）
```
`test/preview/preview_render_test.dart` 是视觉预览场景集（共用组件画廊、关键页面离线真实状态、玻璃材质/顶栏毛玻璃诊断场景）。普通 `flutter test` 下这些场景整体 skip；仅当 `JXU_PREVIEW_RENDER=1`（由脚本设置）配合 `--update-goldens` 时输出 PNG 到 `preview/render/`（已 gitignore）。玻璃/视觉相关改动后应重渲染并检查产物，作为跨页面视觉一致性的验收基准。预览环境垫片（本机中文字体注册、外发网络屏蔽、按钮主题字体补丁）在 `test/helpers/preview_support.dart`——注意 FontLoader 依赖真实事件循环，只能在 `setUpAll` 中调用，不能放进 `testWidgets`（FakeAsync 区会永久挂起）。

### Local CI / Diagnostics
```powershell
.\tools\ci_test.ps1 -SkipFullTest       # 快速回归：workflow、排障、格式、analyze、重点测试
.\tools\ci_test.ps1 -WithCoverage       # 完整本地 CI：含串行 flutter test --coverage
python tools\test_diagnostics.py        # 结构性排障报告
python tools\test_diagnostics.py --list-checks
```
`tools/test_diagnostics.py` 会输出 `build/test_diagnostics/test_diagnostics.md` 与 `.json`，并覆盖路由/功能入口一致性、命名、超大文件、feature 测试缺口、feature 层直接 `Dio()`、绕过 `AppLogger` 等结构性风险。CI 默认 `--fail-on error`，warning 用于集中暴露待治理风险，不应被忽略。

### Build
```bash
flutter build apk
flutter build ios
```

## Android Emulator Setup

When working with the Android emulator for this China-focused app:

### Recommended: Use the provided script
```powershell
# Requires PowerShell 7: C:\Program Files\PowerShell\7\pwsh.exe
.\tools\emulator_zh.ps1
```

Guard logic (non-interactive, also used by the `.vscode` F5 `preLaunchTask`):
if a physical device is online the script exits without booting the emulator;
if an emulator is already online it wakes the screen (avoids the black-screen
off-state) and exits; otherwise it boots `Pixel_9` with host-GPU/quick-boot and
sets the timezone to GMT+8.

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
