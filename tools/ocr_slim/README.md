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

---

## 结果（2026-10-02，本分支）

### 关键发现：`common_old.onnx` 本来就是 int8

`common_old.onnx` 是 ddddocr 发布的**动态 int8 量化模型**（`ConvInteger` ×21、`MatMulInteger`、`DynamicQuantizeLSTM`，权重 uint8/int8），
不是 fp32。因此「再做一次 `quantize_dynamic`」不适用；静态 QDQ 需要先反量化回 fp32 再量化，体积仍是 int8、只会引入额外误差；
fp16 反而更大。三者都**不做**。

体积大头是最后的分类层 `135_quantized`：`[1024, 8210]` uint8 = 8.4M / 13.5M 参数（62%）。App 只保留 ASCII 字母数字
（`CtcDecoder.mapAsciiAlnum`），于是把分类层裁到 **blank + 62 个字母数字类**（`make_variants.py`）：

- 分类层是**张量级**量化（标量 scale / zero point），`MatMulInteger` + 偏置 `Add` 的类别轴相互独立 ⇒ 保留类的 logits
  与原模型**逐位一致**；
- 唯一差别：原模型某帧 argmax 落在非字母数字类时，原先该帧被 `CtcDecoder` 删掉，现在落到 blank 或最佳字母数字类；
- 置信度 `meanMaxSoftmax` 的分母变小、数值略升；但 400 张样本里原模型置信度最小值是 0.904，Dart 门槛 0.5 从未触发。

### 离线评估（`ocr_eval.py`，400 张真实验证码：CAS 200 + 正方 200）

基准 = 现网 `common_old.onnx`；「随机抽查」= 随机 25+25 张人工标注，排除 3 张 `I`/`l` 肉眼无法分辨的 CAS 图后 47 张；
另外 3 张「定向」= 变体与基准结果不同的样本（只计入成对列，不计入准确率）。样本与标注在 git 忽略的 `.ocr_work/`，未提交。

| 变体 | 模型大小（原始） | 来源 | 样本 | 与基准一致率 | null 率 | 随机抽查准确率 | 基准对→变体错(非null) | 基准错→变体对 |
|---|---|---|---|---|---|---|---|---|
| 基准 `common_old.onnx` | 13.61MB | CAS / 正方 | 200 / 200 | — | 8.5% / 6.0% | 18/22 = 81.8% / 23/25 = 92.0% | — | — |
| `common_old.ort`（仅转格式） | 13.70MB | CAS / 正方 | 200 / 200 | 100% / 100% | 8.5% / 6.0% | 同基准 | 0 | 0 |
| **`common_old_alnum.ort`（上线）** | **5.32MB** | CAS / 正方 | 200 / 200 | **100% / 99.5%** | 8.5% / 6.5% | 18/22 = 81.8% / 23/25 = 92.0% | **0** | 0 |

- 400 张里只有 1 张（正方 `zf_0150`）结果不同：基准答对 `c2f8nb`，裁剪版多识别出一个 `d` → 7 位 → Dart 长度门拒绝 → `null`
  （需要重试，**不是**错误答案）。其余 399 张最终输出完全相同。
- 因为差异样本已全部人工标注，全量准确率变化可以**精确算出**：CAS 0pp，正方 −0.5pp（1/200）；「基准对→变体错且非 null」= 0，
  反方向 = 0。⇒ 满足验收（各来源 ≥ 基准 −1pp；前者不多于后者），上线裁剪版。
- 基准自身的错误（抽查 6 例）全部是 `null`（`I`/`l`/`i` 漏字、干扰线多出一个字符导致长度不符），抽查中没有出现「非 null 的错误答案」。
- 已知偏差：JPEG 用 Pillow 解码，安卓用 `BitmapFactory`，个别像素可能差 ±1 灰阶。

### 精简 ONNX Runtime

`build_ort_minimal_aar.sh`：ORT `v1.30.0` 源码，`--minimal_build --include_ops_by_config required_operators_and_types.config
--enable_reduced_operator_type_support --disable_ml_ops --no_telemetry --build_java --build_shared_lib --config MinSizeRel`，NDK 28.2，API 24。

- 没用 `--disable_exceptions`：Java 绑定靠 C++ 异常把原生错误转成 `OrtException`（build.py 在该选项下不支持 Java）。
- AAR 不经 AGP 组装（ORT 自带的 `build-android.gradle` 固定 AGP 7.4.2，需要 Google Maven），内容与上游 AAR 布局一致；
  放在 `packages/campus_captcha_ocr/android/maven-repo/` 的本地 Maven 制品里（坐标 `edu.zjxu.campus_captcha_ocr:onnxruntime-android-minimal:1.30.0`，AGP 9 不接受库模块的 `files(*.aar)`，见「第二轮转交」第 2 步结果），Java 包名仍是 `ai.onnxruntime`，
  `consumer-rules.pro` 照常生效。
- 编译环境访问不到 GitHub 的 archive 下载地址，`mirror_ort_deps.py` 用 git 按 `deps.txt` 固定的同一 commit / tag 克隆依赖后重新打包。

### 体积

| 条目 | v0.9.3（官方全量 ORT + `.onnx`） | 本分支（精简 ORT + `.ort`） |
|---|---|---|
| `lib/arm64-v8a/libonnxruntime.so`（不压缩存储） | 32,990,472 B | **3,054,048 B** |
| `lib/armeabi-v7a/libonnxruntime.so` | 23,311,308 B | **1,655,764 B** |
| `lib/x86_64/libonnxruntime.so`（仅 debug / 模拟器包） | — | 2,865,696 B |
| `libonnxruntime4j_jni.so` arm64 / armv7 | 83,224 / 54,896 B | 107,568 / 79,468 B |
| 模型 asset（原始 / APK 内压缩后） | 13,606,051 / 6,826,669 B | **5,324,080 / 3,702,935 B** |
| 字符集 asset（原始） | 24,407 B | 62 B |
| 插件 AAR | Maven `onnxruntime-android:1.30.0`（含 4 个 ABI） | `maven-repo/…/onnxruntime-android-minimal-1.30.0.aar` 3,437,385 B（3 个 ABI） |
| **arm64-v8a release APK** | **72,889,803 B** | **39,916,260 B（实测，−33.0MB，−45%）** |
| **armeabi-v7a release APK** | **59,371,585 B** | **34,721,114 B（实测，−24.6MB，−42%）** |

APK 两行已替换为本地 `flutter build apk --release --split-per-abi` 的**实测值**（2026-10-02，临时自签 keystore；估算值 39,868,317 / 34,637,705 B，偏差约 +48KB / +83KB，估算可信）。下面是当初估算方法（`repack_apk_size.py`）：
把公开发布的 v0.9.3 release APK 原样取出，只替换 ORT 两个 `.so`、换掉模型 / 字符集、去掉 1DS 遥测许可文件，按原存储方式
（`.so` 不压缩、16KiB 对齐，asset deflate）重新打包。校准：不做替换直接重打包，与原 APK 相差 −6.9KB（arm64）/ −18.8KB（armv7），
主要是签名块。dex 未重新生成（ORT Java API 是同一份上游源码，官方 AAR 里的遥测桥类会消失，只会更小）。正式数字以下次 release
workflow 的产物为准。精简 `.so` 的 LOAD 段按 16KiB 对齐，静态链接 libc++。

### 验证情况（如实）

| 项目 | 状态 |
|---|---|
| 离线评估（Python ORT 1.30.0 + 逐行移植的安卓管线，400 张真实样本，50 张人工抽查） | ✅ 做了 |
| 主机 JVM：同配置编一份 Linux x86_64 精简 ORT，经 Java API + `DdddocrEngine.kt` 同款 session 选项加载 `.ort`，400 张样本与 Python ORT 对比（`host_java_check/run.sh`） | ✅ 做了：Java API 正常加载 `.ort`（`load_model_format=ORT` + `ALL_OPT` 不报错），解码文本 400/400 一致；logits 最大绝对差 2.93（两边 int8 GEMM 内核路径不同所致，未影响任何 argmax 结果；未进一步定位） |
| 插件 Kotlin 源码用 kotlinc 2.4.0 对 android-36 + 新 AAR `classes.jar` + Flutter embedding 编译；插件 JVM 单测 41/41 | ✅ 做了 |
| release workflow 新门禁脚本：对估算 APK 通过、对 v0.9.3 APK（缺 `.ort`）与「全量 `.so` + `.ort`」APK 均正确失败 | ✅ 本地跑过 |
| AGP / Gradle 实际打包（`flutter build apk` debug + release split）、R8 | ✅ 本地做了。**首次构建失败**：AGP 9 拒绝库模块的 `implementation files(*.aar)`，已改为插件内本地 Maven 仓库（见「第二轮结果」）；之后 debug / release 都构建成功，release 门禁脚本对实测 APK 通过 |
| 设备验证：**x86_64 模拟器**（Android 15），debug 与 release(R8) 两种构建都加载精简 `.so`，400 张样本经真实插件识别，与 Python 参考 400/400 一致、0 次 `inference_failed` | ✅ 做了 |
| 设备验证：**arm64 真机**（ARM 内核、冷启动、教务重登） | ❌ **没有做**（本机没有 arm64 设备；x86_64 不能代替 ARM 内核验证） |
| 在线 CAS / 正方验证码端到端自动登录 | ❌ 没有做（需要真实账号凭据；模拟器里的 App 已登录，没有动它） |

---

## 第二轮转交：交给本地 Windows（2026-10-02）

云端会话已完成的内容见上文「结果」，代码在分支 `claude/ocr-slim-optimization-x79mva`（基于 `perf/ocr-slim`，未开 PR）。
云端环境的限制：连不上 Google Maven（跑不了 AGP / `flutter build apk`），没有 KVM（没有模拟器），也没有真机。
下面这些只能在本机做，按顺序来：

1. **拉分支**：`git fetch origin claude/ocr-slim-optimization-x79mva` 后切过去。
   如果想用 `perf/ocr-slim` 这个分支名，就把这些提交合进去再推。
2. **真实构建**：`flutter build apk --debug`，再按 release 签名构建 `flutter build apk --release --split-per-abi --target-platform android-arm64,android-arm`。
   - 第一个风险点：插件用 `implementation files("libs/onnxruntime-android-minimal-1.30.0.aar")` 引用本地 AAR。
     要确认 AGP 9 能编过，并且 APK 里有 `lib/<abi>/libonnxruntime.so`、`libonnxruntime4j_jni.so`、`assets/captcha_ocr/common_old_alnum.ort`。
     可以用 `unzip -l` 或 Android Studio 的 APK Analyzer 查看。
     如果 AGP 报 local AAR 不支持，改成插件内的本地 maven 仓库，同时同步 `test/structure/ocr_r8_keep_rules_test.dart`。
   - 记录真实 APK 大小，替换上文「体积」表里的 ≈ 估算值。
   - release 包上跑一遍门禁：把 `.github/workflows/release-to-public-github.yml` 里「Verify ONNX Runtime JNI classes survive R8」那一步拿出来，在 Git Bash 里执行（需要 `unzip`）。
3. **设备验证**（AGENTS.md 纪律：集成测试只在**可丢弃 AVD** 上跑；保数据的设备用 `adb install -r -t`，不要 `flutter run`）：
   - x86_64 AVD：debug 包触发 CAS 和教务验证码自动识别，确认没有 `inference_failed`，识别正常。
   - arm64 真机：release 包重复上面的检查。这一项最关键：ARM 内核和 R8 只有在这里才算真正验证过。
     冷启动以及教务重登都要试，v0.8.0 的闪退就发生在这两个场景。
   - 有条件的话对比单次识别耗时，原版和精简版应在同一量级。
4. **开 PR**（base `master`，不合并、不打 tag）：正文用上文「结果」里的评估表、体积表、验证情况表，把第 2、3 步的实测结果补进去。
   如实写明哪些做过设备验证，哪些没有。
5. 可选：主机 JVM 检查里 logits 最大差 2.93（文本 400/400 一致），原因没有定位。设备上要是识别正常，可以只在 PR 里记一笔。

本机重新跑脚本的注意事项：
- `ocr_eval.py` 和 `make_variants.py` 在 Windows 上可以直接跑：`pip install onnxruntime==1.30.0 onnx pillow numpy`，样本放在 `.ocr_work/{cas,zf}/`。
- `build_ort_minimal_aar.sh` 和 `host_java_check/run.sh` 是 Linux / bash 脚本，在 Windows 上要用 WSL2。AAR 已经提交，不换模型就不用重新编译。

### 第二轮结果（本地 Windows，2026-10-02）

1. **分支**：本地 `perf/ocr-slim` 已快进到 PR 分支 `claude/ocr-slim-optimization-x79mva`（PR 已是 `FHfanshu/JXU-CampusHub#31`）。
2. **构建踩到了「最大风险点」**：`flutter build apk --debug` 在 `:campus_captcha_ocr:bundleDebugAar` 失败 ——
   `Direct local .aar file dependencies are not supported when building an AAR`。AGP 9 不允许库模块直接依赖本地 AAR。
   - 修法（README 预案）：AAR 放进插件内本地 Maven 仓库 `packages/campus_captcha_ocr/android/maven-repo/edu/zjxu/campus_captcha_ocr/onnxruntime-android-minimal/1.30.0/`（AAR 文件原样 `git mv`，SHA-256 不变，另加一个最小 `.pom`），
     依赖改为 `implementation "edu.zjxu.campus_captcha_ocr:onnxruntime-android-minimal:1.30.0"`。
   - 坑：仓库必须注册给**所有项目**（`rootProject.allprojects { repositories { maven { url = localMavenRepo } } }`），因为依赖是在宿主 App 上解析的；而且 `url` 要在闭包外先取好插件目录，闭包里的 `projectDir` 指向的是各个项目自己。
   - 同步：`test/structure/ocr_r8_keep_rules_test.dart`（现在断言 Maven 坐标 + `maven-repo` 存在 + 不得回到 `files("libs/`）、AGENTS.md 与 `docs/agents/*`、`THIRD_PARTY_NOTICES.md`、`ci.yml` 注释、`build_ort_minimal_aar.sh` 的拷贝提示。
3. **构建结果**：debug APK 含 3 个 ABI 的 `libonnxruntime.so` / `libonnxruntime4j_jni.so` 与 `common_old_alnum.ort`；
   release split（`--target-platform android-arm64,android-arm`，**临时自签 keystore**，本机没有生产 keystore，所以包**不能**覆盖安装正式版）：
   arm64-v8a 39,916,260 B、armeabi-v7a 34,721,114 B；`.so` 经 AGP strip 后 arm64 3,054,040 B / armv7 1,655,728 B。
   release workflow「Verify ONNX Runtime JNI classes survive R8」整段在 Git Bash 里对这两个 APK 跑过，通过。
4. **设备验证（x86_64 模拟器）**：在**专门新建、验证后已删除**的 AVD（`ocr_verify`，Android 15 google_apis x86_64）上跑。
   用临时（未提交）的集成测试 / 临时入口，把 `.ocr_work/samples` 的 400 张真实样本逐张送进真实插件通道（`MethodChannelCaptchaRecognizer`，含 Dart 门面的长度 / 字符集 / 置信度判定），与 `ocr_eval.py` 对同一 `.ort` 的 Python 结果逐张比对：

   | 构建 | 一致 | `PlatformException`（含 `inference_failed`） | null | 单次识别耗时（含通道往返）中位 / p95 / 最大 |
   |---|---|---|---|---|
   | debug（JIT） | 400/400 | 0 | 30（7.5%，与 Python 一致） | 32.0 / 35.9 / 48.7 ms |
   | release（R8，`--target-platform android-x64`） | 400/400 | 0 | 30 | 15.6 / 18.9 / 20.6 ms |

   release 构建的 dex 里 `Lai/onnxruntime/TensorInfo;` 仍在，OCR 未崩溃。未与旧版（全量 ORT）做同机耗时对比，只确认了量级在几十毫秒以内。
   - 在开发用的 `jxu_test` 模拟器上只做了 `adb install -r -t` 覆盖安装 debug 包并冷启动：首页正常渲染，`libonnxruntime4j_jni.so` 加载成功，无崩溃；没有在它上面跑集成测试，也没有登出 / 动凭据。
5. **没做**：arm64 真机（ARM 内核、冷启动 / 教务重登）；在线 CAS / 正方验证码的端到端自动登录；logits 差 2.93 的原因（x86_64 上文本 400/400 一致，未再深究）。
   这两项仍需要有 arm64 设备和真实校园网账号的人来做，PR 保持 Draft。
