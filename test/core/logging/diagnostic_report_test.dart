import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jxu_campus_hub/core/logging/app_logger.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AppLogger.instance.debugReset();
  });

  test('empty summary contains zero JSON records', () {
    final report = AppLogger.instance.formatDiagnosticReport();
    expect(report, contains('```jsonl\n```'));
  });

  test('structured fields are scrubbed before buffering and export', () {
    final logger = AppLogger.instance;
    for (final category in [LogCategory.auth, LogCategory.network]) {
      logger.log(
        LogLevel.warn,
        category,
        'warning',
        triggerSource: 'password=fixture',
        domain: 'Cookie: fixture',
        correlationId: 'ticket=fixture',
        failureStage: 'Bearer fixture',
        exceptionType: 'username=fixture',
      );
    }
    for (final entry in [...logger.entries, ...logger.authTrail]) {
      expect(
        [
          entry.triggerSource,
          entry.domain,
          entry.correlationId,
          entry.failureStage,
          entry.exceptionType,
        ].join(),
        isNot(contains('fixture')),
      );
    }
    expect(logger.formatDiagnosticReport(), isNot(contains('fixture')));
  });

  test('排障摘要输出有界、结构化、脱敏且按时间升序', () {
    for (var i = 0; i < 20; i++) {
      AppLogger.instance.network(
        LogLevel.warn,
        'synthetic-network-$i',
        correlationId: 'corr-$i',
        networkGeneration: i,
        failureStage: 'stage-$i',
      );
    }
    AppLogger.instance.auth(
      LogLevel.error,
      'synthetic-auth password=secret',
      correlationId: 'corr-auth',
      networkGeneration: 20,
      failureStage: 'auth_exchange',
      stackTrace: StackTrace.fromString('synthetic stack should be omitted'),
    );

    AppLogger.instance.loggingEnabled.value = false;
    AppLogger.instance.auth(
      LogLevel.warn,
      'synthetic-auth-muted',
      correlationId: 'corr-muted',
      networkGeneration: 21,
      failureStage: 'session_check',
    );

    final report = AppLogger.instance.formatDiagnosticReport();
    final summary = report.split('## 排障摘要（').last.split('## 认证轨迹（').first;
    final fenced = RegExp(r'```jsonl\n([\s\S]*?)\n```').firstMatch(summary);

    expect(fenced, isNotNull);
    final lines = fenced!.group(1)!.split('\n');
    expect(lines, hasLength(20));

    final records = lines
        .map((line) => jsonDecode(line) as Map<String, dynamic>)
        .toList(growable: false);
    expect(
      records.every(
        (record) => record.keys.toSet().containsAll(<String>{
          'ts',
          'level',
          'category',
          'message',
        }),
      ),
      isTrue,
    );
    expect(
      records.every((record) => DateTime.parse(record['ts'] as String).isUtc),
      isTrue,
    );
    expect(
      records.map((record) => record['level']),
      everyElement(isIn(<String>['warn', 'error'])),
    );
    expect(
      records.map((record) => record['category']),
      everyElement(isA<String>()),
    );
    expect(
      records.map((record) => record['message']),
      everyElement(isA<String>()),
    );

    for (var i = 1; i < records.length; i++) {
      final previous = DateTime.parse(records[i - 1]['ts'] as String);
      final current = DateTime.parse(records[i]['ts'] as String);
      expect(current.isBefore(previous), isFalse);
    }

    final authRecords = records
        .where(
          (record) => record['message'].toString().contains('synthetic-auth'),
        )
        .toList(growable: false);
    expect(authRecords, hasLength(2));
    expect(
      authRecords.map((record) => record['message']),
      contains('synthetic-auth-muted'),
    );
    expect(
      authRecords.singleWhere(
        (record) => record['message'] == 'synthetic-auth password=[REDACTED]',
      )['traceId'],
      'corr-auth',
    );
    expect(
      authRecords.singleWhere(
        (record) => record['message'] == 'synthetic-auth password=[REDACTED]',
      )['netGen'],
      20,
    );
    expect(
      authRecords.singleWhere(
        (record) => record['message'] == 'synthetic-auth password=[REDACTED]',
      )['failureStage'],
      'auth_exchange',
    );
    expect(summary, isNot(contains('synthetic stack should be omitted')));
    expect(summary, isNot(contains('password=secret')));
  });
}
