# OCR 瘦身（perf/ocr-slim）转交说明

目标：把本地验证码 OCR 带来的 APK 膨胀压下去，**识别效果不得退化**。本目录放可复现脚本；
中间产物放仓库根 `.ocr_work/`（已 git 忽略，不提交）。

## 现状（2026-10-02 实测 v0.9.3 arm64-v8a 正式包，72.9MB）

| 条目 | APK 内大小 | 说明 |
|---|---|---|
| `lib/arm64-v8a/libonnxruntime.so` | 31.46MB（不压缩存储） | `com.microsoft.onnxruntime:onnxruntime-android:1.30.0` 全量算子 |
| `assets/captcha_ocr/common_old.onnx` | 6.51MB（原始 12.98MB） | ddddocr fp32，输出 8210 类（含 blank） |
| `libflutter.so` / `libapp.so` / `libbarhopper_v3.so` | 11.2 / 10.8 / 4.7MB | 与 v0.7.2 基本一致，不在本次范围 |

v0.7.2（无 OCR）为 30.8MB，v0.8.0 引入 OCR 后跳到 69.3MB，此后不变 ⇒ 膨胀约 38MB 全部来自 OCR。

## 要做的两件事

1. **精简版 ONNX Runtime**：用 ORT 1.30.0 源码 `--minimal_build --include_ops_by_config`（+ `--enable_reduced_operator_type_support`，`--build_java`）编出自用 AAR，ABI：`arm64-v8a`、`armeabi-v7a`（release 用 `--split-per-abi --target-platform android-arm64,android-arm`），外加 `x86_64`（模拟器 debug 用）。
   - minimal build **只能加载 `.ort` 格式**：模型须用 `python -m onnxruntime.tools.convert_onnx_models_to_ort` 转换，并据此生成 `required_operators.config`。插件里 `DdddocrEngine.kt` 的 `MODEL_ASSET` 要改成 `.ort`。
   - Android 侧当前用 `OptLevel.ALL_OPT`；`.ort` 是离线优化过的，确认 minimal build 下的优化级别设置不报错。
   - `--disable_exceptions` / `--disable_rtti` 只有在 Java API 仍正常时才用，必须验证，不能猜。
   - AAR 怎么进仓库（直接放 `packages/campus_captcha_ocr/android/libs/` 还是其它方式）由你决定，在 PR 里说明；同时提交可复现编译脚本（建议 `tools/ocr_slim/build_ort_minimal_aar.sh`，固定版本号）。
2. **int8 量化**：`quantize_dynamic`（QInt8，能 per-channel 就 per-channel），条件允许再试静态 QDQ（用样本做校准）、fp16 做对照。先看计算图：最后那层 8210 类分类器可能占了模型体积的大头。
   - 可选思路（需自行论证）：验证码只有字母数字，可以把分类器裁到只保留 blank + 字母数字。要先看 `CtcDecoder.kt` 怎么处理非字母数字的 argmax，确认裁剪后输出与原模型等价或更好。

## 评估（必须先做，决定用哪个模型）

- 写 `tools/ocr_slim/ocr_eval.py`，**逐行对照**移植 Android 管线：`packages/campus_captcha_ocr/android/src/main/kotlin/edu/zjxu/campus_captcha_ocr/` 下的 `DdddocrPreprocessor.kt`（缩放、灰度、归一化）、`DdddocrEngine.kt`（张量布局）、`CtcDecoder.kt`、`OcrSizeBudget.kt`、`RecognitionAdmission.kt`，以及 Dart 门面 `lib/core/captcha/captcha_recognizer.dart`（期望长度：CAS 4 位，正方 6 位；歧义、超时一律返回 null，不猜）。
- 样本：`collect_captchas.py` 只发 GET，不提交任何登录信息，每次请求间隔至少 0.7s。
  - CAS：`https://newca.zjxu.edu.cn/cas/captcha.html?t=<ms>`
  - 正方：`https://jwzx.zjxu.edu.cn/jwglxt/kaptcha?time=<ms>`
  - 用户本机已采集一批（CAS 100+，正方若干），放在本机 `.ocr_work/samples/`，**未上传**；云端需要的话请用户提供，或者自己试一下这两个地址能不能访问。
- 标注很费额度，按以下方式省：
  - 以 fp32 的识别结果为基准，算各变体与 fp32 的**一致率**；
  - 另外人工抽查约 50 张作为准确率的锚点；
  - 不对全部样本做逐张人工标注。
- 验收：
  - 各来源准确率不低于 fp32 减 1 个百分点；
  - 「fp32 答对、变体答错且返回了非 null 结果」的情况，不能多于反方向的情况；
  - 达不到就只上 fp32 `.ort` 配精简 ORT，不量化。

## 硬约束（来自 AGENTS.md / 项目文档，勿破坏）

- **R8 keep 规则必须保留**：`packages/campus_captcha_ocr/android/consumer-rules.pro` 中的 `-keep class ai.onnxruntime.** { *; }`。精简 AAR 的 Java 包名必须仍是 `ai.onnxruntime.*`。v0.8.0 曾因 R8 裁掉 `TensorInfo` 导致闪退。受以下两处保护：
  - `test/structure/ocr_r8_keep_rules_test.dart`；
  - release workflow 的 dex 门禁（`.github/workflows/release-to-public-github.yml`，配套检查脚本 `tools/check_release_workflow.py`）。门禁要相应更新，但不能放松。
- 离线、内存解码、不落盘、不记录图片或答案；minSdk 24；Gradle 9.3.1 / AGP 9.1.0 / Kotlin 2.4.0。
- 许可证：更新以下文件，写明自编 ORT 的来源与编译参数：
  - `packages/campus_captcha_ocr/THIRD_PARTY_NOTICES.md`；
  - `assets/captcha_ocr/` 下的 `LICENSE-*` 和 `THIRD_PARTY_NOTICES-*`。
- 同步文档：`AGENTS.md`（Local CAPTCHA OCR 一条、关键依赖速记）、`docs/agents/platform-channels.md`、`docs/agents/build-and-run.md`、`docs/agents/project-structure.md`。属于依赖变更，按「AGENTS.md 维护约束」处理。
- 设备集成测试会卸载应用、清空数据，只能在可丢弃的 AVD 上跑（见 `docs/agents/testing.md`）。

## 交付

一个 PR（base `master`），内容包括：
- 精简 AAR 及其编译脚本；
- `.ort` 模型（量化与否由评估结论决定）；
- 插件改动；
- 评估脚本与评估结果表：各变体的大小、一致率、准确率、null 率；
- 新旧 arm64 / armv7 release APK 大小对比；
- 文档同步。

PR 中要如实写明哪些做过设备验证、哪些没有。
