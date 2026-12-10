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
