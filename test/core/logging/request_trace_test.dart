import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jxu_campus_hub/core/logging/app_logger.dart';
import 'package:jxu_campus_hub/core/logging/request_trace.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AppLogger.instance.debugReset();
    TraceContext.debugReset();
  });

  TraceContext trace(String id) => TraceContext(
    requestId: id,
    generation: 7,
    method: 'get',
    uri: Uri.parse('https://jwzx.zjxu.edu.cn/jwglxt/?ticket=fixture'),
  );

  test('each attempt has a UTC timestamp and preserves native fields', () {
    const id = 'cd-f0ab1234-12-34';
    final context = trace(id);
    final start = DateTime.now().toUtc();
    context.record(channelMs: 5, errorCode: 'timeout');
    context.record(
      channelMs: 9,
      envelope: {
        'networkGeneration': 8,
        'statusCode': 200,
        't_native_net_ms': 6,
      },
    );
    final end = DateTime.now().toUtc();
    final rows = TraceContext.formatRecent()
        .split('\n')
        .map(jsonDecode)
        .toList();
    expect(rows, hasLength(2));
    for (final row in rows) {
      expect(row['ts'], isA<String>());
      final ts = DateTime.parse(row['ts'] as String);
      expect(ts.isUtc, isTrue);
      expect(ts.toIso8601String(), row['ts']);
      expect(ts.isBefore(start) || ts.isAfter(end), isFalse);
      expect(row['requestId'], id);
      expect(row['traceId'], id);
      expect(row['target'], 'jwzx.zjxu.edu.cn/jwglxt/');
      expect(row['method'], 'GET');
      expect(row['expectedEpochId'], 7);
    }
    expect(rows.first['errorCode'], 'timeout');
    expect(rows.last['epochId'], 8);
    expect(rows.last['epochSource'], 'native');
    expect(rows.last['statusCode'], 200);
    expect(rows.last['t_channel_ms'], 9);
    expect(rows.last['t_native_net_ms'], 6);
  });

  test('unsafe IDs cannot leak through requestId or fallback traceId', () {
    for (final id in [
      'https://example.org/login?ticket=ST-fixture',
      'Bearer fixture',
      'password=fixture',
      'ST-123-fixture',
      'cd-ab-1-2?token=fixture',
    ]) {
      trace(id).record(channelMs: 1);
      final row = jsonDecode(TraceContext.formatRecent().split('\n').last);
      expect(row['requestId'], '<redacted>');
      expect(row['traceId'], '<redacted>');
    }
    TraceContext.run(() {
      trace('Cookie: fixture').record(channelMs: 2);
      final row = jsonDecode(TraceContext.formatRecent().split('\n').last);
      expect(row['traceId'], TraceContext.currentId);
      expect(row['requestId'], '<redacted>');
    });
    expect(TraceContext.formatRecent(), isNot(contains('fixture')));
  });

  test('debugReset clears recent attempts without leaving the trace scope', () {
    TraceContext.run(() {
      final parent = TraceContext.currentId;
      trace('cd-0-1-1').record(channelMs: 1);
      expect(TraceContext.formatRecent(), isNotEmpty);
      TraceContext.debugReset();
      expect(TraceContext.formatRecent(), isEmpty);
      expect(TraceContext.currentId, parent);
    });
  });

  test('async stages and nested scopes keep one parent trace id', () async {
    expect(TraceContext.currentId, isNull);

    final ids = await TraceContext.run(() async {
      final beforeAwait = TraceContext.currentId;
      await Future<void>.delayed(Duration.zero);
      final afterAwait = TraceContext.currentId;
      final nested = TraceContext.run(() => TraceContext.currentId);
      return (beforeAwait, afterAwait, nested);
    });

    expect(ids.$1, isNotNull);
    expect(ids.$2, ids.$1);
    expect(ids.$3, ids.$1);
    expect(TraceContext.currentId, isNull);
  });

  test('events persist only allowlisted correlation fields', () async {
    final tempDir = Directory.systemTemp.createTempSync('request_trace_');
    addTearDown(() async {
      await AppLogger.instance.flushMinimalDiagnostics();
      AppLogger.instance.debugReset();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });
    AppLogger.instance.debugDirectoryProvider = () async => tempDir;
    await AppLogger.instance.init();

    const sensitiveValue = 'fixture-secret';
    const rawStatus = 'success password=$sensitiveValue';
    final traceId = await TraceContext.run(() async {
      final id = TraceContext.currentId!;
      TraceContext.event('auto_login_start');
      await Future<void>.delayed(Duration.zero);
      TraceContext.event('auto_login_end', status: rawStatus, generation: 17);
      return id;
    });
    await AppLogger.instance.flushMinimalDiagnostics();

    final trail = await AppLogger.instance.readMinimalDiagnosticTrail();
    expect(
      trail,
      contains('event=campus_trace stage=auto_login_start cid=$traceId'),
    );
    expect(
      trail,
      contains(
        'event=campus_trace stage=auto_login_end cid=$traceId netGen=17',
      ),
    );
    expect(trail, isNot(contains(sensitiveValue)));
  });
}
