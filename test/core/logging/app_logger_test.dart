import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jxu_campus_hub/core/logging/app_logger.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AppLogger.instance.debugReset();
  });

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

  test('scrubs CAS ticket and tokenId query values', () {
    AppLogger.instance.log(
      LogLevel.info,
      LogCategory.auth,
      'GET /login?ticket=ST-1-abc&tokenId=9f8e7d6c5b4a&x=1 tokenid=zzz',
      force: true,
    );

    final message = AppLogger.instance.entries.single.message;
    expect(message, contains('ticket=[REDACTED]'));
    expect(message, contains('tokenId=[REDACTED]&x=1'));
    expect(message, isNot(contains('9f8e7d6c5b4a')));
    expect(message, isNot(contains('zzz')));
  });

  test('scrubs sensitive query keys but preserves diagnostic params', () {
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
      'GET https://newca.zjxu.edu.cn/cas/login?service=https%3A%2F%2Fportal.example%2Fcallback',
      force: true,
    );
    AppLogger.instance.log(
      LogLevel.info,
      LogCategory.network,
      'GET https://jwzx.zjxu.edu.cn/jwglxt/xtgl/index_initMenu.html'
      '?jsdm=xs&page=2&kkxq=2024-1&ticket=ST-9&tokenId=tok123'
      '&wengine_vpn_ticket=vpn-secret',
      force: true,
    );

    final text = AppLogger.instance.entries
        .map((entry) => entry.message)
        .join('\n');
    // 敏感键脱敏
    expect(text, contains('cas_login=[REDACTED]'));
    expect(text, contains('ticket=[REDACTED]'));
    expect(text, contains('token=[REDACTED]'));
    expect(text, contains('service=[REDACTED]'));
    expect(text, contains('tokenId=[REDACTED]'));
    expect(text, contains('wengine_vpn_ticket=[REDACTED]'));
    expect(text, isNot(contains(token)));
    expect(text, isNot(contains('vpn-secret')));
    expect(text, isNot(contains('tok123')));
    // 无害诊断参数原样保留
    expect(text, contains('jsdm=xs'));
    expect(text, contains('page=2'));
    expect(text, contains('kkxq=2024-1'));
  });

  test('scrubs additional sensitive keys case-insensitively', () {
    AppLogger.instance.log(
      LogLevel.info,
      LogCategory.network,
      'GET https://example.com/cb?CODE=abc123&State=st-9&access_token=atok'
      '&sysDate=2024-01-01&vpn-extra=v1&sid=sess1&yhm=user1',
      force: true,
    );

    final message = AppLogger.instance.entries.single.message;
    expect(message, contains('CODE=[REDACTED]'));
    expect(message, contains('State=[REDACTED]'));
    expect(message, contains('access_token=[REDACTED]'));
    expect(message, contains('sysDate=[REDACTED]'));
    expect(message, contains('vpn-extra=[REDACTED]'));
    expect(message, contains('sid=[REDACTED]'));
    expect(message, contains('yhm=[REDACTED]'));
    expect(message, isNot(contains('abc123')));
    expect(message, isNot(contains('sess1')));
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
}
