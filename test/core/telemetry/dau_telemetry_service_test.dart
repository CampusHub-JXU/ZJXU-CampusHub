import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jxu_campus_hub/core/telemetry/dau_telemetry_service.dart';

class _RecordingAdapter implements HttpClientAdapter {
  final List<RequestOptions> requests = <RequestOptions>[];
  int nextStatusCode = 200;
  bool shouldThrow = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (shouldThrow) {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
      );
    }
    return ResponseBody.fromString(
      jsonEncode(<String, Object?>{'ok': true, 'counted': true}),
      nextStatusCode,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('无偏好时默认开启并发送一次匿名统计', () async {
    final adapter = _RecordingAdapter();
    final dio = Dio()..httpClientAdapter = adapter;
    final service = DauTelemetryService(
      dio: dio,
      endpointUrl: 'https://telemetry.fhfanshu.xyz/api/v1/dau',
      clock: () => DateTime.utc(2026, 12, 5, 14, 0),
      versionProvider: () async => '1.2.0',
    );

    await service.init();
    await service.reportIfNeeded();

    expect(service.enabled, isTrue);
    expect(adapter.requests, hasLength(1));
  });

  test('开启后按 Asia/Shanghai 自然日每天最多成功上报一次，次日轮换令牌', () async {
    final adapter = _RecordingAdapter();
    final dio = Dio()..httpClientAdapter = adapter;
    // 2026-12-05 16:30 UTC == 2026-12-06 00:30 Asia/Shanghai
    var nowUtc = DateTime.utc(2026, 12, 5, 16, 30);
    final service = DauTelemetryService(
      dio: dio,
      endpointUrl: 'https://telemetry.fhfanshu.xyz/api/v1/dau',
      clock: () => nowUtc,
      versionProvider: () async => '1.2.0',
    );

    await service.init();
    await service.setEnabled(true);
    await service.reportIfNeeded();

    expect(adapter.requests, hasLength(1));
    final firstBody = adapter.requests.first.data as Map<String, Object?>;
    expect(firstBody['day'], '2026-12-06');
    expect(firstBody['appVersion'], '1.2.0');
    expect(adapter.requests.first.headers['X-App-Client'], 'jxu-campushub');
    final token1 = firstBody['dailyToken'] as String;
    expect(RegExp(r'^[0-9a-f]{64}$').hasMatch(token1), isTrue);

    // 同一天内再次触发不上报
    nowUtc = DateTime.utc(2026, 12, 6, 10, 0);
    await service.reportIfNeeded();
    expect(adapter.requests, hasLength(1));

    // 次日（UTC+8 为 2026-12-07）触发新的上报且令牌变化
    nowUtc = DateTime.utc(2026, 12, 6, 16, 5);
    await service.reportIfNeeded();
    expect(adapter.requests, hasLength(2));
    final secondBody = adapter.requests[1].data as Map<String, Object?>;
    expect(secondBody['day'], '2026-12-07');
    expect(secondBody['dailyToken'], isNot(token1));
  });

  test('网络失败不记录已上报，恢复后可重试；关闭授权立即清除本地密钥', () async {
    final adapter = _RecordingAdapter()..shouldThrow = true;
    final dio = Dio()..httpClientAdapter = adapter;
    final service = DauTelemetryService(
      dio: dio,
      endpointUrl: 'https://telemetry.fhfanshu.xyz/api/v1/dau',
      clock: () => DateTime.utc(2026, 12, 5, 12, 0),
      versionProvider: () async => '1.2.0',
    );

    await service.init();
    await service.setEnabled(true);
    await service.reportIfNeeded();

    expect(adapter.requests, hasLength(1));
    expect(service.lastReportedDay, isNull);

    adapter.shouldThrow = false;
    await service.reportIfNeeded();
    expect(adapter.requests, hasLength(2));
    expect(service.lastReportedDay, '2026-12-05');

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(DauTelemetryService.secretStorageKey), isNotEmpty);

    await service.setEnabled(false);
    expect(service.enabled, isFalse);
    expect(service.lastReportedDay, isNull);
    expect(prefs.getString(DauTelemetryService.secretStorageKey), isNull);
    expect(prefs.getString(DauTelemetryService.lastDayStorageKey), isNull);
  });

  test('默认开启，主动关闭后重启仍关闭，允许后可上报', () async {
    final adapter = _RecordingAdapter();
    final dio = Dio()..httpClientAdapter = adapter;
    final service = DauTelemetryService(
      dio: dio,
      endpointUrl: 'https://telemetry.fhfanshu.xyz/api/v1/dau',
      clock: () => DateTime.utc(2026, 12, 5, 12, 0),
      versionProvider: () async => '1.2.0',
    );

    await service.init();
    expect(service.shouldShowConsentPrompt, isFalse);

    await service.respondToConsentPrompt(false);
    expect(service.shouldShowConsentPrompt, isFalse);
    expect(service.enabled, isFalse);
    expect(adapter.requests, isEmpty);

    // 重新 init 也不会再弹窗
    final reloaded = DauTelemetryService(
      dio: dio,
      endpointUrl: 'https://telemetry.fhfanshu.xyz/api/v1/dau',
      clock: () => DateTime.utc(2026, 12, 5, 12, 0),
      versionProvider: () async => '1.2.0',
    );
    await reloaded.init();
    expect(reloaded.shouldShowConsentPrompt, isFalse);
    expect(reloaded.enabled, isFalse);
    await reloaded.reportIfNeeded();
    expect(adapter.requests, isEmpty);

    // 清空后选择允许统计
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final allowService = DauTelemetryService(
      dio: dio,
      endpointUrl: 'https://telemetry.fhfanshu.xyz/api/v1/dau',
      clock: () => DateTime.utc(2026, 12, 5, 12, 0),
      versionProvider: () async => '1.2.0',
    );
    await allowService.init();
    expect(allowService.shouldShowConsentPrompt, isFalse);
    await allowService.respondToConsentPrompt(true);
    await allowService.reportIfNeeded();
    expect(allowService.shouldShowConsentPrompt, isFalse);
    expect(allowService.enabled, isTrue);
    expect(adapter.requests, hasLength(1));
  });
}
