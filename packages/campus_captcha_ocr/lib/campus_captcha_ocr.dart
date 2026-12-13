/// 本地（离线）CAPTCHA OCR 平台插件。
///
/// 原生实现：Android `android/src/main/kotlin/edu/zjxu/campus_captcha_ocr/`、
/// iOS `ios/campus_captcha_ocr/`（Swift Package），方法通道均为
/// [campusCaptchaOcrChannelName]。两边同引擎（ddddocr `common_old` 字母数字裁剪版，
/// `.ort`）、同解码与预处理；模型与字符集以 `android/src/main/assets/captcha_ocr/`
/// 为准，iOS 资源包是逐字节相同的副本（CI 比对）。运行时版本两侧见各自构建文件里的
/// 说明（iOS 目前受限于可下载的官方二进制，与 Android 不完全同版）。Dart 侧门面在应用内
/// `lib/core/captcha/captcha_recognizer.dart`，本库只暴露通道契约常量，不含业务逻辑，因此也不触网、不持有凭据。
library;

/// 插件注册的方法通道名。
const String campusCaptchaOcrChannelName = 'edu.zjxu.jxucampushub/captcha_ocr';
