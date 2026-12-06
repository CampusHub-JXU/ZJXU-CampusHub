import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/update/mandatory_update_controller.dart';
import 'package:jxu_campus_hub/core/update/mandatory_update_service.dart';
import 'package:jxu_campus_hub/core/update/mandatory_update_store.dart';
import 'package:jxu_campus_hub/core/update/update_model.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/mock_http_client_adapter.dart';

AppRelease _dummyRelease() => AppRelease(
  version: '1.2.3',
  changelog: 'critical fix',
  downloadUrl: 'https://example.com/app.apk',
  releaseUrl: 'https://example.com/release',
  publishedAt: DateTime.utc(2026, 12, 6),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('server error or corrupt policy never blocks normal version', () async {
    final adapter = MockHttpClientAdapter();
    adapter.register(
      'GET',
      '/update-policy.json',
      (_) async => ResponseBody.fromString('server error', 503),
    );
    final dio = Dio()..httpClientAdapter = adapter;
    final controller = MandatoryUpdateController.test(
      store: MandatoryUpdateStore(),
      service: MandatoryUpdateService(
        dio: dio,
        policyUrls: const <String>[
          'https://download.fhfanshu.xyz/update-policy.json',
        ],
      ),
      buildIdentityProvider: () async =>
          const InstalledBuildIdentity(versionCode: 4072, abi: 'arm64-v8a'),
      latestReleaseLoader: () async => _dummyRelease(),
    );

    final blocked = await controller.ensureEvaluatedBeforeNetwork();
    expect(blocked, isFalse);
    expect(controller.isBlocked, isFalse);
    expect(await controller.shouldBlockBackgroundWork(), isFalse);
  });

  test('confirmed blocked version remains blocked offline, unblocks on upgrade or rollback', () async {
    final adapter = MockHttpClientAdapter();
    adapter.registerJson('GET', '/update-policy.json', <String, dynamic>{
      'schemaVersion': 1,
      'minSupportedVersionCode': 2075,
      'minSupportedVersionCodeByAbi': <String, dynamic>{'arm64-v8a': 4075},
      'updatedAt': '2026-12-06T01:00:00Z',
      'message': '存在严重问题，请升级。',
    });
    final dio = Dio()..httpClientAdapter = adapter;
    final store = MandatoryUpdateStore();
    var currentCode = 4072;

    MandatoryUpdateController buildController(Dio activeDio) =>
        MandatoryUpdateController.test(
          store: store,
          service: MandatoryUpdateService(
            dio: activeDio,
            policyUrls: const <String>[
              'https://download.fhfanshu.xyz/update-policy.json',
            ],
          ),
          buildIdentityProvider: () async => InstalledBuildIdentity(
            versionCode: currentCode,
            abi: 'arm64-v8a',
          ),
          latestReleaseLoader: () async => _dummyRelease(),
        );

    final onlineController = buildController(dio);
    expect(await onlineController.ensureEvaluatedBeforeNetwork(), isTrue);
    expect(onlineController.isBlocked, isTrue);

    // Offline restart on the same obsolete version must remain blocked,
    // and background isolate worker must also refuse execution.
    final offlineAdapter = MockHttpClientAdapter();
    offlineAdapter.register(
      'GET',
      '/update-policy.json',
      (_) async => ResponseBody.fromString('offline', 503),
    );
    final offlineController = buildController(
      Dio()..httpClientAdapter = offlineAdapter,
    );
    expect(await offlineController.evaluateCacheOnly(), isTrue);
    expect(await offlineController.ensureEvaluatedBeforeNetwork(), isTrue);
    expect(await offlineController.shouldBlockBackgroundWork(), isTrue);

    // Maintainer rollback policy (newer updatedAt, lowered threshold) unblocks.
    final rollbackAdapter = MockHttpClientAdapter();
    rollbackAdapter.registerJson(
      'GET',
      '/update-policy.json',
      <String, dynamic>{
        'schemaVersion': 1,
        'minSupportedVersionCode': 2072,
        'minSupportedVersionCodeByAbi': <String, dynamic>{'arm64-v8a': 4072},
        'updatedAt': '2026-12-06T02:00:00Z',
      },
    );
    final rollbackController = buildController(
      Dio()..httpClientAdapter = rollbackAdapter,
    );
    expect(
      await rollbackController.ensureEvaluatedBeforeNetwork(forceRefresh: true),
      isFalse,
    );
    expect(await rollbackController.shouldBlockBackgroundWork(), isFalse);

    // Re-lock and verify upgrading installed versionCode clears the latch.
    final relockAdapter = MockHttpClientAdapter();
    relockAdapter.registerJson('GET', '/update-policy.json', <String, dynamic>{
      'schemaVersion': 1,
      'minSupportedVersionCode': 2075,
      'minSupportedVersionCodeByAbi': <String, dynamic>{'arm64-v8a': 4075},
      'updatedAt': '2026-12-06T03:00:00Z',
      'message': '存在严重问题，请升级。',
    });
    final relockController = buildController(
      Dio()..httpClientAdapter = relockAdapter,
    );
    expect(
      await relockController.ensureEvaluatedBeforeNetwork(forceRefresh: true),
      isTrue,
    );
    currentCode = 4075;
    final upgradedController = buildController(
      Dio()..httpClientAdapter = offlineAdapter,
    );
    expect(await upgradedController.evaluateCacheOnly(), isFalse);
    expect(upgradedController.isBlocked, isFalse);
  });
}
