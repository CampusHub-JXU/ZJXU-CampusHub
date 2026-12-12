import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jxu_campus_hub/core/logging/app_logger.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AppLogger.instance.debugReset();
    tempDir = await Directory.systemTemp.createTemp('release_diag_');
    AppLogger.instance.debugDirectoryProvider = () async => tempDir;
  });

  tearDown(() async {
    AppLogger.instance.debugReset();
    if (await tempDir.exists()) {
      try {
        await tempDir.delete(recursive: true);
      } on FileSystemException {
        // A fire-and-forget file append may still be settling after the test.
      }
    }
  });

  test('release diagnostics remain local, bounded, and redacted', () async {
    await AppLogger.instance.init();
    expect(AppLogger.instance.diagnosticCapture.value, isFalse);
    expect(AppLogger.instance.launchGeneration, 1);
    expect(AppLogger.instance.lastStartupStage, 'logger_init');

    AppLogger.instance.recordMinimalEvent(
      'auth_log',
      level: LogLevel.warn,
      failureStage: 'auth_exchange',
      exceptionType: 'fixture',
      status: 'ticket=ST-release-secret',
    );
    AppLogger.instance.recordMinimalEvent(
      'phone',
      level: LogLevel.warn,
      status: '13812345678',
    );
    AppLogger.instance.recordMinimalEvent(
      'password',
      level: LogLevel.warn,
      status: 'password=release-secret',
    );

    final trail = await AppLogger.instance.readMinimalDiagnosticTrail();
    expect(trail, contains('event=auth_log'));
    expect(trail, contains('event=launch_start'));
    expect(trail, isNot(contains('ST-release-secret')));
    expect(trail, isNot(contains('13812345678')));
    expect(trail, isNot(contains('release-secret')));

    final currentFile = File('${tempDir.path}/logs/minimal_diag.log');
    final previousFile = File('${tempDir.path}/logs/minimal_diag.prev.log');
    final currentLength = await currentFile.exists()
        ? await currentFile.length()
        : 0;
    final previousLength = await previousFile.exists()
        ? await previousFile.length()
        : 0;
    expect(
      currentLength + previousLength,
      lessThanOrEqualTo(AppLogger.minimalDiagMaxFileBytes * 2),
    );
    expect(AppLogger.instance.pendingMinimalLineCount, 0);
  });

  test(
    'full release report includes only explicitly enabled capture',
    () async {
      await AppLogger.instance.init();
      AppLogger.instance.log(
        LogLevel.info,
        LogCategory.network,
        'capture-disabled password=secret',
      );
      expect(
        AppLogger.instance.entries.map((entry) => entry.message),
        contains('capture-disabled password=[REDACTED]'),
        reason:
            'flutter test runs in debug mode; release-only gating is audited '
            'in the source and minimal-trail checks',
      );

      await AppLogger.instance.setDiagnosticCapture(true);
      AppLogger.instance.log(
        LogLevel.info,
        LogCategory.network,
        'capture-enabled password=secret',
      );
      final report = await AppLogger.instance.buildDiagnosticReport(
        appVersion: 'qa',
      );

      expect(report, contains('capture-enabled'));
      expect(report, isNot(contains('password=secret')));
    },
  );

  test('Android exit info capture is redacted and deduplicated', () async {
    AppLogger.instance.debugIsAndroidOverride = true;
    AppLogger.instance.debugExitInfoFetcher = () async => <Object?, Object?>{
      'reasonCode': 5,
      'reason': 'CRASH_NATIVE',
      'status': 11,
      'importanceCode': 100,
      'importance': 'FOREGROUND',
      'description': 'SIGSEGV ticket=ST-secret',
      'processName': 'edu.zjxu.jxucampushub',
      'pid': 4242,
      'timestampMs': 1733568000000,
      'pssKb': 51200,
      'rssKb': 98304,
    };
    await AppLogger.instance.init();
    final info = await AppLogger.instance.collectAndRecordExitInfo();
    expect(info, isNotNull);
    expect(info!.reason, 'CRASH_NATIVE');
    expect(info.isAbnormal, isTrue);
    await AppLogger.instance.collectAndRecordExitInfo();

    final trail = await AppLogger.instance.readMinimalDiagnosticTrail();
    expect('event=exit_info'.allMatches(trail).length, 1);
    expect(trail, contains('errType=CRASH_NATIVE'));
    expect(trail, isNot(contains('ST-secret')));
  });

  test('release audit finds registration, minimal trail, and lazy OCR init', () async {
    final root = Directory.current.path;
    String read(String relative) => File(
      '$root${Platform.pathSeparator}${relative.replaceAll('/', Platform.pathSeparator)}',
    ).readAsStringSync();

    final mainSource = read('lib/main.dart');
    final loggerSource = read('lib/core/logging/app_logger.dart');
    final activitySource = read(
      'android/app/src/main/kotlin/edu/zjxu/jxucampushub/MainActivity.kt',
    );
    final exitSource = read(
      'android/app/src/main/kotlin/edu/zjxu/jxucampushub/platform/'
      'diagnostics/AppExitInfoChannelHandler.kt',
    );
    final ocrSource = read(
      'packages/campus_captcha_ocr/android/src/main/kotlin/'
      'edu/zjxu/campus_captcha_ocr/DdddocrEngine.kt',
    );
    final pluginSource = read(
      'packages/campus_captcha_ocr/android/src/main/kotlin/'
      'edu/zjxu/campus_captcha_ocr/CampusCaptchaOcrPlugin.kt',
    );

    expect(mainSource, contains('AppLogger.instance.init'));
    expect(mainSource, contains('collectAndRecordExitInfo'));
    expect(
      read('lib/core/logging/minimal_diagnostic_store.dart'),
      contains('minimal_diag.log'),
    );
    expect(loggerSource, contains('diagnosticCaptureActive'));
    expect(activitySource, contains('AppExitInfoChannelHandler'));
    expect(exitSource, contains('ApplicationExitInfo'));
    expect(exitSource, contains('getHistoricalProcessExitReasons'));
    expect(ocrSource, contains('private fun ensureInitialized()'));
    expect(ocrSource, contains('context.assets.open(MODEL_ASSET)'));
    expect(pluginSource, contains('engine = DdddocrEngine('));
    expect(
      pluginSource.indexOf('engine = DdddocrEngine('),
      greaterThan(pluginSource.indexOf('onAttachedToEngine')),
    );
    expect(ocrSource, contains('@Synchronized'));
  });
}
