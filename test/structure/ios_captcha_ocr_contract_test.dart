import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Tripwire for the iOS side of the captcha OCR plugin.
///
/// Android and iOS must run the *same* model with the *same* decoder, or the
/// silent auto-login answers one platform can produce stop matching the other.
/// These checks keep both platforms wired to one model file, one ORT version and
/// one channel contract, and fail loudly when the iOS implementation drifts
/// (missing plugin registration, model copy drift, softened input gates).
void main() {
  const packageRoot = 'packages/campus_captcha_ocr';
  const androidAssets = '$packageRoot/android/src/main/assets/captcha_ocr';
  const iosPackage = '$packageRoot/ios/campus_captcha_ocr';
  const iosSources = '$iosPackage/Sources/campus_captcha_ocr';
  const iosResources = '$iosSources/Resources';

  String read(String path) => File(path).readAsStringSync();

  /// 返回第一处不同的下标；完全相同返回 null。
  int? firstDifference(List<int> left, List<int> right) {
    final length = left.length < right.length ? left.length : right.length;
    for (var index = 0; index < length; index++) {
      if (left[index] != right[index]) return index;
    }
    return left.length == right.length ? null : length;
  }

  test('captcha OCR plugin registers the iOS implementation', () {
    final pubspec = read('$packageRoot/pubspec.yaml');
    expect(
      pubspec,
      isNot(contains('Android-only')),
      reason: 'The package is no longer Android-only.',
    );
    expect(
      RegExp(r'ios:\s*\n\s*pluginClass: CampusCaptchaOcrPlugin')
          .hasMatch(pubspec),
      isTrue,
      reason: 'Missing the ios plugin entry in pubspec.yaml.',
    );
    expect(
      File('$iosSources/CampusCaptchaOcrPlugin.swift').existsSync(),
      isTrue,
    );
  });

  test('iOS ships as a Swift Package managed by Flutter', () {
    // Flutter 3.50 has Swift Package Manager on by default and looks for
    // ios/<plugin_name>/Package.swift; a podspec would put the plugin back on
    // CocoaPods, where onnxruntime-c/onnxruntime-objc currently cannot install.
    final manifest = File('$iosPackage/Package.swift');
    expect(manifest.existsSync(), isTrue);
    final podspecs = Directory('$packageRoot/ios')
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith('.podspec'));
    expect(
      podspecs,
      isEmpty,
      reason: 'A leftover podspec would resurrect the dead CocoaPods path.',
    );

    final source = manifest.readAsStringSync();
    // flutter_tools builds a dependency on the dasherized product name.
    expect(source, contains('name: "campus-captcha-ocr"'));
    expect(source, contains('platforms:'));
    expect(source, contains('.iOS("15.5")'));
    expect(source, contains('resources:'));
    expect(source, contains('.process("Resources")'));
    // .ort is not guaranteed to be readable across ORT versions; pin exactly.
    expect(
      source,
      contains(
        'url: "https://github.com/masicai/onnxruntime-swift-package-manager"',
      ),
    );
    expect(source, contains('exact: "1.28.1"'));
    expect(source, contains('name: "onnxruntime"'));
  });

  test('iOS ships a byte-identical copy of the Android model and charset', () {
    // Single logical source of truth: the Android asset directory. The iOS
    // package needs its own copy because SwiftPM cannot reference files outside
    // its package root, so parity is enforced here (and by SHA-256 in CI).
    for (final name in ['common_old_alnum.ort', 'charset_alnum.txt']) {
      final android = File('$androidAssets/$name');
      final ios = File('$iosResources/$name');
      expect(android.existsSync(), isTrue, reason: 'Missing $android.path.');
      expect(ios.existsSync(), isTrue, reason: 'Missing $ios.path.');
      expect(
        ios.lengthSync(),
        android.lengthSync(),
        reason: '$name drifted: iOS copy has a different size.',
      );
      expect(
        firstDifference(ios.readAsBytesSync(), android.readAsBytesSync()),
        isNull,
        reason: '$name drifted: iOS copy is not byte-identical to Android.',
      );
    }
    final model = File('$iosResources/common_old_alnum.ort').readAsBytesSync();
    expect(String.fromCharCodes(model.sublist(4, 8)), 'ORTM');
    expect(File('$iosResources/LICENSE-ddddocr.txt').existsSync(), isTrue);
    expect(
      File('$iosResources/THIRD_PARTY_NOTICES-onnxruntime.txt').existsSync(),
      isTrue,
      reason: 'ONNX Runtime third-party notices must ship with the model.',
    );
  });

  test('iOS engine mirrors the Android channel contract and gates', () {
    final plugin = read('$iosSources/CampusCaptchaOcrPlugin.swift');
    expect(plugin, contains('edu.zjxu.jxucampushub/captcha_ocr'));
    expect(
      plugin,
      contains('private static let methodRecognize = "recognize"'),
    );
    // Same wire argument names as Android: the Dart facade is platform-blind.
    expect(plugin, contains('private static let argBytes = "bytes"'));
    expect(
      plugin,
      contains('private static let argExpectedLength = "expectedLength"'),
    );
    expect(plugin, contains('private static let maxInputBytes = 512 * 1024'));
    expect(
      plugin,
      contains('private static let supportedLengths: Set<Int> = [4, 6]'),
    );
    // Same error codes: the Dart facade maps them to "degrade to null".
    for (final code in [
      'invalid_args',
      'image_too_large',
      'decode_failed',
      'inference_failed',
      'not_attached',
      'busy',
    ]) {
      expect(plugin, contains('"$code"'), reason: 'Missing error code $code.');
    }

    final engine = read('$iosSources/DdddocrEngine.swift');
    expect(engine, contains('import OnnxRuntimeBindings'));
    expect(engine, contains('private static let expectedCharsetSize = 63'));
    expect(
      engine,
      contains('"\\u{0}"'),
      reason: 'blank must stay class index 0.',
    );
    expect(
      plugin,
      contains('private static let modelResource = "common_old_alnum"'),
    );
    expect(
      plugin,
      contains('private static let charsetResource = "charset_alnum"'),
    );
  });

  test('Swift core keeps the pure-Swift self-test wired', () {
    final workflow = read('.github/workflows/ios-darwin-checks.yml');
    final selftest = read('tool/captcha_ocr_selftest/main.swift');
    expect(
      workflow,
      contains('IOS_SOURCES: $iosSources'),
      reason:
          'The workflow must compile the package sources at their real path.',
    );
    for (final source in [
      'CtcDecoder.swift',
      'OcrSizeBudget.swift',
      'DdddocrPreprocessor.swift',
    ]) {
      expect(File('$iosSources/$source').existsSync(), isTrue);
      expect(
        workflow,
        contains('"\$IOS_SOURCES/$source"'),
        reason: '$source must be compiled by the self-test workflow.',
      );
    }
    expect(
      workflow,
      contains('shasum -a 256'),
      reason: 'CI must compare the Android and iOS copies of the model.',
    );
    expect(selftest, contains('"AbZ"'));
    expect(selftest, contains('preprocessor rejects oversized input'));
  });
}
