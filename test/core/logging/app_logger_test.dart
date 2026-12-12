import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jxu_campus_hub/core/logging/app_logger.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AppLogger.instance.debugReset();
  });

  test(
    'background initialization preserves the last foreground launch',
    () async {
      final dir = Directory.systemTemp.createTempSync('background-logger-');
      final logger = AppLogger.instance;
      addTearDown(() async {
        await logger.flushMinimalDiagnostics();
        logger.debugReset();
        await dir.delete(recursive: true);
      });
      logger.debugDirectoryProvider = () async => dir;
      await logger.init();
      await logger.recordStartupStage('run_app_started');
      await logger.flushMinimalDiagnostics();
      logger.debugReset();
      logger.debugDirectoryProvider = () async => dir;
      await logger.init(background: true);
      final trail = await logger.readMinimalDiagnosticTrail();
      expect(trail, contains('event=background_init'));
      expect('event=launch_start'.allMatches(trail), hasLength(1));
      logger.debugReset();
      logger.debugDirectoryProvider = () async => dir;
      await logger.init();
      expect(logger.launchGeneration, 2);
      expect(logger.previousStartupStage, 'run_app_started');
    },
  );

  test('scrubs session password phone and student id', () {
    AppLogger.instance.log(
      LogLevel.info,
      LogCategory.auth,
      'sid=2025000123 password=secret mm=token JSESSIONID=abcdef 13812345678',
      force: true,
    );

    final entry = AppLogger.instance.entries.single;
    expect(entry.message, contains('password=[REDACTED]'));
    expect(entry.message, contains('mm=[REDACTED]'));
    expect(entry.message, contains('JSESSIONID=[REDACTED]'));
    expect(entry.message, isNot(contains('13812345678')));
    expect(entry.message, isNot(contains('2025000123')));
  });

  test('scrubs all query values, including CAS ticket and tokenId', () {
    AppLogger.instance.log(
      LogLevel.info,
      LogCategory.auth,
      'GET /login?ticket=ST-1-abc&tokenId=9f8e7d6c5b4a&x=1 tokenid=zzz',
      force: true,
    );

    final message = AppLogger.instance.entries.single.message;
    expect(message, contains('ticket=[REDACTED]'));
    expect(message, contains('tokenId=[REDACTED]&x=[REDACTED]'));
    expect(message, isNot(contains('9f8e7d6c5b4a')));
    expect(message, isNot(contains('zzz')));
  });

  test('scrubs WebVPN token and nested SSO query values', () {
    const token = 'one-time-webvpn-token-4c3b2a1f';
    AppLogger.instance.log(
      LogLevel.info,
      LogCategory.network,
      '302 GET https://webvpn.zjxu.edu.cn/login?cas_login=true&ticket=ST-1-abc '
      '→ /wengine-vpn-token-login?token=$token',
      force: true,
    );
    AppLogger.instance.log(
      LogLevel.info,
      LogCategory.network,
      'GET https://newca.zjxu.edu.cn/cas/login?service='
      'https%3A%2F%2Fportal.example%2Fcallback%3Fstate%3Done-time-state',
      force: true,
    );

    final text = AppLogger.instance.entries
        .map((entry) => entry.message)
        .join('\n');
    expect(text, contains('cas_login=[REDACTED]'));
    expect(text, contains('ticket=[REDACTED]'));
    expect(text, contains('token=[REDACTED]'));
    expect(text, contains('service=[REDACTED]'));
    expect(text, isNot(contains(token)));
    expect(text, isNot(contains('one-time-state')));
  });

  test('formats entries with app prefix for filtering', () {
    AppLogger.instance.log(
      LogLevel.info,
      LogCategory.network,
      'hello',
      force: true,
    );

    final entry = AppLogger.instance.entries.single;
    expect(entry.formatted, startsWith('[JXU] ['));
    expect(entry.formatted, contains(' [INFO] [network] hello'));
  });

  test('defaults keep noisy diagnostics opt-in', () {
    const defaults = LogConfig.defaults();

    expect(defaults.minimumLevel, LogLevel.info);
    expect(defaults.webviewLifecycleEnabled, isFalse);
    expect(defaults.webviewConsoleEnabled, isFalse);
    expect(defaults.networkVerboseEnabled, isFalse);
  });

  test('respects minimum level and category unless forced', () {
    AppLogger.instance.config.value = const LogConfig.defaults().copyWith(
      minimumLevel: LogLevel.warn,
      enabledCategories: {LogCategory.network},
    );

    AppLogger.instance.log(LogLevel.info, LogCategory.network, 'skip me');
    AppLogger.instance.log(LogLevel.warn, LogCategory.ui, 'skip category');
    AppLogger.instance.log(LogLevel.warn, LogCategory.network, 'keep me');
    AppLogger.instance.log(
      LogLevel.info,
      LogCategory.ui,
      'forced',
      force: true,
    );

    expect(AppLogger.instance.entries.map((entry) => entry.message), [
      'keep me',
      'forced',
    ]);
  });

  test('always keeps error logs even when category disabled', () {
    AppLogger.instance.config.value = const LogConfig.defaults().copyWith(
      minimumLevel: LogLevel.error,
      enabledCategories: {LogCategory.network},
    );

    AppLogger.instance.log(LogLevel.error, LogCategory.ui, 'must keep');

    expect(AppLogger.instance.entries.single.message, 'must keep');
  });

  test('evicts oldest entries when buffer exceeds capacity', () {
    for (var index = 0; index < 505; index++) {
      AppLogger.instance.log(
        LogLevel.info,
        LogCategory.general,
        'entry-$index',
        force: true,
      );
    }

    expect(AppLogger.instance.entries, hasLength(500));
    expect(AppLogger.instance.entries.first.message, 'entry-5');
    expect(AppLogger.instance.entries.last.message, 'entry-504');
  });

  test('auth trail records auth info+ even when logging is disabled', () {
    AppLogger.instance.loggingEnabled.value = false;
    AppLogger.instance.auth(LogLevel.debug, 'too-verbose');
    AppLogger.instance.auth(
      LogLevel.warn,
      '教务登录失败 sid=2025000123 mm=secret',
      error: 'password=pw',
    );
    AppLogger.instance.network(LogLevel.error, 'not-auth');

    final trail = AppLogger.instance.authTrail;
    expect(trail, hasLength(1));
    expect(trail.single.message, isNot(contains('2025000123')));
    expect(trail.single.message, contains('mm=[REDACTED]'));
    expect(trail.single.error, 'password=[REDACTED]');
    expect(AppLogger.instance.entries, isEmpty);
    expect(AppLogger.instance.formatAuthTrail(), contains('[auth]'));
    final report = AppLogger.instance.formatDiagnosticReport();
    expect(report, contains('## 排障摘要（最近告警/错误 1 条）'));
    expect(report, contains('教务登录失败'));
  });

  test('auth trail evicts oldest entries beyond capacity', () {
    for (var i = 0; i < AppLogger.authTrailCapacity + 3; i++) {
      AppLogger.instance.auth(LogLevel.info, 'trail-$i');
    }
    final trail = AppLogger.instance.authTrail;
    expect(trail, hasLength(AppLogger.authTrailCapacity));
    expect(trail.first.message, 'trail-3');
  });

  test('diagnostic report includes metadata, auth trail and non-auth logs', () {
    AppLogger.instance.auth(LogLevel.info, 'auth-line password=secret');
    AppLogger.instance.log(
      LogLevel.warn,
      LogCategory.network,
      'network-line sid=2025000123',
      force: true,
    );

    final report = AppLogger.instance.formatDiagnosticReport(
      appVersion: '1.2.3+4',
    );

    expect(report, contains('# JXU 完整诊断日志'));
    expect(report, contains('- 应用：1.2.3+4'));
    expect(report, contains('## 认证轨迹（1 条）'));
    expect(report, contains('auth-line'));
    expect(report, contains('## 最近日志（非认证，1 条）'));
    expect(report, contains('network-line'));
    expect(report, isNot(contains('password=secret')));
    expect(report, isNot(contains('2025000123')));
    // 认证条目只出现在 AUTH TRAIL，不在非认证区重复。
    expect('auth-line'.allMatches(report).length, 1);
  });

  test('buildDiagnosticReport falls back to the in-memory report', () async {
    AppLogger.instance.auth(LogLevel.info, 'async-report-line');

    final report = await AppLogger.instance.buildDiagnosticReport(
      appVersion: '9.9.9+1',
    );

    expect(report, contains('- 应用：9.9.9+1'));
    expect(report, contains('async-report-line'));
  });

  test('diagnostic capture switch persists in shared preferences', () async {
    expect(AppLogger.instance.diagnosticCapture.value, isFalse);

    await AppLogger.instance.setDiagnosticCapture(true);
    expect(AppLogger.instance.diagnosticCapture.value, isTrue);
    expect(
      (await SharedPreferences.getInstance()).getBool(
        'app_logger_diagnostic_capture',
      ),
      isTrue,
    );

    await AppLogger.instance.setDiagnosticCapture(false);
    expect(AppLogger.instance.diagnosticCapture.value, isFalse);
    expect(
      (await SharedPreferences.getInstance()).getBool(
        'app_logger_diagnostic_capture',
      ),
      isFalse,
    );
  });

  test('redacts cookies, CAS/WebVPN tickets, passwords, and payment codes', () {
    AppLogger.instance.log(
      LogLevel.info,
      LogCategory.auth,
      'Cookie: JSESSIONID=s1; wengine_vpn_ticketwebvpn_zjxu_edu_cn=wvptok123; CASTGC=TGT-99-xyz | '
      'Set-Cookie: TGC=TGC-88-abc; Path=/ | '
      'ST-12345-ticketbody Authorization: Bearer jwt.tok.val | '
      'Bearer raw.bearer.tok '
      'paymentCode=281234567890123456 payCode=987654321098765432 '
      'standalone=281234567890123456 passwd=mysecret '
      '{"password":"p1","paymentCode":"289999999999999999"}',
      force: true,
    );

    final message = AppLogger.instance.entries.single.message;
    expect(message, contains('Cookie: [REDACTED]'));
    expect(message, contains('Set-Cookie: [REDACTED]'));
    expect(message, contains('Authorization: [REDACTED]'));
    expect(message, contains('Bearer [REDACTED]'));
    expect(message, contains('paymentCode=[REDACTED]'));
    expect(message, contains('payCode=[REDACTED]'));
    expect(message, contains('passwd=[REDACTED]'));
    expect(message, contains('"password":"[REDACTED]"'));
    expect(message, contains('"paymentCode":"[REDACTED]"'));
    expect(message, isNot(contains('wvptok123')));
    expect(message, isNot(contains('TGT-99-xyz')));
    expect(message, isNot(contains('TGC-88-abc')));
    expect(message, isNot(contains('ST-12345-ticketbody')));
    expect(message, isNot(contains('jwt.tok.val')));
    expect(message, isNot(contains('raw.bearer.tok')));
    expect(message, isNot(contains('281234567890123456')));
    expect(message, isNot(contains('987654321098765432')));
    expect(message, isNot(contains('mysecret')));
    expect(message, isNot(contains('p1')));
    expect(message, isNot(contains('289999999999999999')));
  });

  test('redacts full Authorization header values including Basic scheme', () {
    AppLogger.instance.log(
      LogLevel.info,
      LogCategory.network,
      'Authorization: Basic YWxpY2U6c3VwZXJzZWNyZXQ= | '
      'Authorization: Digest username="bob", realm="acc", '
      'nonce="abc123", response="deadbeef" | '
      'Cookie: JSESSIONID=abc',
      force: true,
    );

    final message = AppLogger.instance.entries.single.message;
    expect(message, contains('Authorization: [REDACTED]'));
    expect(message, contains('Cookie: [REDACTED]'));
    // Basic / Digest 凭证体不得残留。
    expect(message, isNot(contains('YWxpY2U6c3VwZXJzZWNyZXQ=')));
    expect(message, isNot(contains('bob')));
    expect(message, isNot(contains('abc123')));
    expect(message, isNot(contains('deadbeef')));
    expect('Authorization: [REDACTED]'.allMatches(message).length, 2);
  });

  test(
    'minimal trail is allowlist-only: no error text, prose or stack',
    () async {
      final tempDir = Directory.systemTemp.createTempSync('app_logger_allow_');
      addTearDown(() async {
        await AppLogger.instance.flushMinimalDiagnostics();
        AppLogger.instance.debugReset();
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      AppLogger.instance.debugDirectoryProvider = () async => tempDir;
      await AppLogger.instance.init();

      AppLogger.instance.log(
        LogLevel.error,
        LogCategory.network,
        '服务器返回任意散文 serverProseToken=***',
        error: StateError('server prose sessionToken=deadbeefcafe'),
        stackTrace: StackTrace.current,
        force: true,
        triggerSource: 'test',
        failureStage: 'network',
        exceptionType: 'StateError',
      );
      AppLogger.instance.recordAuthTransition(
        domain: 'cas',
        state: 'logged_out',
        revision: 2,
      );

      final trail = await AppLogger.instance.readMinimalDiagnosticTrail();
      // 允许字段仍在。
      expect(trail, contains('event=critical_log'));
      expect(trail, contains('failStage=network'));
      expect(trail, contains('errType=StateError'));
      expect(trail, contains('event=auth_transition'));
      expect(trail, contains('status=logged_out'));
      expect(trail, contains('revision=2'));
      // message / error.toString() / 堆栈 / 任意散文一律不落盘。
      expect(trail, isNot(contains('serverProseToken')));
      expect(trail, isNot(contains('server prose')));
      expect(trail, isNot(contains('deadbeefcafe')));
      expect(trail, isNot(contains('sessionToken')));
      expect(trail, isNot(contains('#0')));
      expect(trail, isNot(contains('detail=')));
    },
  );

  test('minimal write queue is bounded and overflow counts as dropped', () {
    // 不刷盘、不配置目录：400 个互异事件应只保留最近 300 行，
    // 溢出丢弃计入 droppedMinimalEvents。
    for (var i = 0; i < 400; i++) {
      AppLogger.instance.recordMinimalEvent('evt_$i');
    }

    expect(
      AppLogger.instance.pendingMinimalLineCount,
      AppLogger.maxPendingMinimalLines,
    );
    expect(AppLogger.instance.droppedMinimalEvents, 100);
  });

  test(
    'consecutive duplicate errors coalesce into one line plus marker',
    () async {
      final tempDir = Directory.systemTemp.createTempSync('app_logger_coal_');
      addTearDown(() async {
        await AppLogger.instance.flushMinimalDiagnostics();
        AppLogger.instance.debugReset();
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      AppLogger.instance.debugDirectoryProvider = () async => tempDir;
      await AppLogger.instance.init();

      for (var i = 0; i < 5; i++) {
        AppLogger.instance.recordMinimalEvent(
          'network_failure',
          level: LogLevel.error,
          domain: 'academic',
          failureStage: 'login',
          exceptionType: 'DioError',
        );
      }
      // 连续重复 error 合并为一条，其余计入丢弃计数。
      expect(AppLogger.instance.droppedMinimalEvents, greaterThanOrEqualTo(4));

      await AppLogger.instance.flushMinimalDiagnostics();
      expect(AppLogger.instance.pendingMinimalLineCount, 0);

      final trail = await AppLogger.instance.readMinimalDiagnosticTrail();
      final failureLines = 'event=network_failure'.allMatches(trail).length;
      expect(failureLines, 1);
      expect(trail, contains('event=minimal_events_dropped'));
    },
  );

  test('persists minimal diagnostic trail when diagnosticCapture is false and rotates at 2x64KB', () async {
    final tempDir = Directory.systemTemp.createTempSync('app_logger_min_');
    addTearDown(() async {
      await AppLogger.instance.flushMinimalDiagnostics();
      AppLogger.instance.debugReset();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    AppLogger.instance.debugDirectoryProvider = () async => tempDir;
    await AppLogger.instance.init();
    expect(AppLogger.instance.diagnosticCapture.value, isFalse);
    expect(AppLogger.instance.launchGeneration, 1);

    await AppLogger.instance.recordStartupStage('first_frame_prepared');
    AppLogger.instance.recordAuthTransition(
      domain: 'cas',
      state: 'logged_in',
      revision: 3,
      triggerSource: 'silent_auto',
      correlationId: 'cid-42',
      networkGeneration: 7,
      retryCount: 1,
      failureStage: 'none',
    );
    AppLogger.instance.log(
      LogLevel.error,
      LogCategory.general,
      'PlatformDispatcher 未捕获异常',
      error: StateError('boom password=secret'),
      force: true,
      triggerSource: 'uncaught_platform_error',
      failureStage: 'platform_dispatcher',
      exceptionType: 'StateError',
    );

    final trail = await AppLogger.instance.readMinimalDiagnosticTrail();
    expect(trail, contains('event=launch_start'));
    expect(trail, contains('stage=first_frame_prepared'));
    expect(trail, contains('event=auth_transition'));
    expect(trail, contains('domain=cas'));
    expect(trail, contains('trigger=silent_auto'));
    expect(trail, contains('cid=cid-42'));
    expect(trail, contains('netGen=7'));
    expect(trail, contains('retry=1'));
    expect(trail, contains('errType=StateError'));
    expect(trail, contains('failStage=platform_dispatcher'));
    expect(trail, contains('status=logged_in'));
    expect(trail, contains('revision=3'));
    expect(trail, isNot(contains('281234567890123456')));
    expect(trail, isNot(contains('ST-1-secret')));
    expect(trail, isNot(contains('password=secret')));

    final report = await AppLogger.instance.buildDiagnosticReport(
      appVersion: '1.3.1+1',
    );
    expect(report, contains('## 持久化最小诊断轨迹'));
    expect(report, contains('stage=first_frame_prepared'));

    // Exceed 64KB to force rotation into minimal_diag.prev.log + minimal_diag.log.
    // 最小轨迹只写允许字段，用长 correlationId 撑满单行（每行截断于 1024 字符）。
    final payload = 'c' * 900;
    for (var i = 0; i < 160; i++) {
      AppLogger.instance.recordMinimalEvent(
        'rotation_probe',
        correlationId: '${i}_$payload',
      );
    }
    await AppLogger.instance.flushMinimalDiagnostics();

    final logsDir = Directory('${tempDir.path}/logs');
    final currentFile = File('${logsDir.path}/minimal_diag.log');
    final prevFile = File('${logsDir.path}/minimal_diag.prev.log');
    expect(currentFile.existsSync(), isTrue);
    expect(prevFile.existsSync(), isTrue);
    expect(
      currentFile.lengthSync(),
      lessThanOrEqualTo(AppLogger.minimalDiagMaxFileBytes),
    );
    expect(
      prevFile.lengthSync(),
      lessThanOrEqualTo(AppLogger.minimalDiagMaxFileBytes),
    );
    expect(
      currentFile.lengthSync() + prevFile.lengthSync(),
      lessThanOrEqualTo(AppLogger.minimalDiagMaxFileBytes * 2),
    );
  });

  test(
    'tracks launch generation, previous startup stage, and ApplicationExitInfo',
    () async {
      final tempDir = Directory.systemTemp.createTempSync('app_logger_exit_');
      addTearDown(() async {
        await AppLogger.instance.flushMinimalDiagnostics();
        AppLogger.instance.debugReset();
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      // Launch 1
      AppLogger.instance.debugDirectoryProvider = () async => tempDir;
      await AppLogger.instance.init();
      expect(AppLogger.instance.launchGeneration, 1);
      await AppLogger.instance.recordStartupStage('run_app_started');
      await AppLogger.instance.flushMinimalDiagnostics();

      // Simulate cold restart -> Launch 2
      AppLogger.instance.debugReset();
      AppLogger.instance.debugDirectoryProvider = () async => tempDir;
      AppLogger.instance.debugIsAndroidOverride = true;
      AppLogger.instance.debugExitInfoFetcher = () async => <Object?, Object?>{
        'reasonCode': 5,
        'reason': 'CRASH_NATIVE',
        'status': 11,
        'importanceCode': 100,
        'importance': 'FOREGROUND',
        'description': 'SIGSEGV in libonnxruntime.so ticket=ST-abc-123',
        'processName': 'edu.zjxu.jxucampushub',
        'pid': 4242,
        'timestampMs': 1733568000000,
        'pssKb': 51200,
        'rssKb': 98304,
      };

      await AppLogger.instance.init();
      expect(AppLogger.instance.launchGeneration, 2);
      expect(AppLogger.instance.previousLaunchGeneration, 1);
      expect(AppLogger.instance.previousStartupStage, 'run_app_started');

      final exitInfo = await AppLogger.instance.collectAndRecordExitInfo();
      expect(exitInfo, isNotNull);
      expect(exitInfo!.reason, 'CRASH_NATIVE');
      expect(exitInfo.isAbnormal, isTrue);

      final trailAfterSecondLaunch = await AppLogger.instance
          .readMinimalDiagnosticTrail();
      expect(trailAfterSecondLaunch, contains('event=launch_start'));
      expect(trailAfterSecondLaunch, contains('event=exit_info'));
      expect(trailAfterSecondLaunch, contains('errType=CRASH_NATIVE'));
      expect(trailAfterSecondLaunch, isNot(contains('ST-abc-123')));
      // 上次代际/阶段在诊断报告环境区仍可见。
      final report = AppLogger.instance.formatDiagnosticReport(appVersion: 't');
      expect(report, contains('上次=1'));
      expect(report, contains('上次阶段=run_app_started'));

      // Calling again with the same exit record should not duplicate exit_info lines.
      await AppLogger.instance.collectAndRecordExitInfo();
      final trailAfterDedup = await AppLogger.instance
          .readMinimalDiagnosticTrail();
      expect('event=exit_info'.allMatches(trailAfterDedup).length, 1);
    },
  );
}
