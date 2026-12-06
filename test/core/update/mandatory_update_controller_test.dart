import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/update/mandatory_update_controller.dart';
import 'package:jxu_campus_hub/core/update/mandatory_update_lifecycle_gate.dart';
import 'package:jxu_campus_hub/core/update/mandatory_update_policy.dart';
import 'package:jxu_campus_hub/core/update/mandatory_update_service.dart';
import 'package:jxu_campus_hub/core/update/mandatory_update_store.dart';
import 'package:jxu_campus_hub/core/update/update_model.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/mock_http_client_adapter.dart';

class _HangingMandatoryUpdateService extends MandatoryUpdateService {
  _HangingMandatoryUpdateService(this.completer) : super(dio: Dio());

  final Completer<MandatoryUpdatePolicy> completer;

  @override
  Future<MandatoryUpdatePolicy> fetchPolicy({
    int maxAttemptsPerUrl = 1,
    Duration baseBackoff = const Duration(milliseconds: 500),
  }) {
    return completer.future;
  }
}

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

  test('shouldBlockBackgroundWork refreshes stale policy remotely and fails open offline', () async {
    var now = DateTime.utc(2026, 12, 6, 1, 0, 0);
    final adapter = MockHttpClientAdapter();
    var policyCalls = 0;
    var blockVersion = false;
    adapter.register('GET', '/update-policy.json', (_) async {
      policyCalls++;
      if (!blockVersion) {
        return ResponseBody.fromString(
          '{"schemaVersion":1,"minSupportedVersionCode":2000,"minSupportedVersionCodeByAbi":{"arm64-v8a":4000},"updatedAt":"2026-12-06T01:00:00Z"}',
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      }
      return ResponseBody.fromString(
        '{"schemaVersion":1,"minSupportedVersionCode":2099,"minSupportedVersionCodeByAbi":{"arm64-v8a":4099},"updatedAt":"2026-12-06T08:00:00Z","message":"请更新"}',
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    });
    final store = MandatoryUpdateStore();
    final controller = MandatoryUpdateController.test(
      store: store,
      service: MandatoryUpdateService(
        dio: Dio()..httpClientAdapter = adapter,
        policyUrls: const <String>[
          'https://download.fhfanshu.xyz/update-policy.json',
        ],
      ),
      buildIdentityProvider: () async =>
          const InstalledBuildIdentity(versionCode: 4072, abi: 'arm64-v8a'),
      latestReleaseLoader: () async => _dummyRelease(),
    )..nowProvider = () => now;

    // First background check has no cache -> fetches once -> allowed.
    expect(await controller.shouldBlockBackgroundWork(), isFalse);
    expect(policyCalls, 1);

    // Within 6h TTL -> cache hit, no remote fetch.
    now = now.add(const Duration(hours: 2));
    expect(await controller.shouldBlockBackgroundWork(), isFalse);
    expect(policyCalls, 1);

    // Past 6h TTL -> refreshes remotely, sees newly blocking policy.
    blockVersion = true;
    now = now.add(const Duration(hours: 5));
    expect(await controller.shouldBlockBackgroundWork(), isTrue);
    expect(policyCalls, 2);

    // Fresh unblocked cache offline -> remains fail-open when server errors.
    SharedPreferences.setMockInitialValues({});
    final offlineAdapter = MockHttpClientAdapter()
      ..register(
        'GET',
        '/update-policy.json',
        (_) async => ResponseBody.fromString('err', 503),
      );
    final offlineController = MandatoryUpdateController.test(
      store: MandatoryUpdateStore(),
      service: MandatoryUpdateService(
        dio: Dio()..httpClientAdapter = offlineAdapter,
        policyUrls: const <String>[
          'https://download.fhfanshu.xyz/update-policy.json',
        ],
      ),
      buildIdentityProvider: () async =>
          const InstalledBuildIdentity(versionCode: 4072, abi: 'arm64-v8a'),
      latestReleaseLoader: () async => _dummyRelease(),
    )..nowProvider = () => now;
    expect(await offlineController.shouldBlockBackgroundWork(), isFalse);
  });

  test('lifecycle gate: cold-start blocked -> policy rollback starts normal services once', () async {
    var returnBlocked = true;
    final adapter = MockHttpClientAdapter()
      ..register('GET', '/update-policy.json', (_) async {
        if (returnBlocked) {
          return ResponseBody.fromString(
            '{"schemaVersion":1,"minSupportedVersionCode":2099,"minSupportedVersionCodeByAbi":{"arm64-v8a":4099},"updatedAt":"2026-12-06T01:00:00Z"}',
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        return ResponseBody.fromString(
          '{"schemaVersion":1,"minSupportedVersionCode":2000,"minSupportedVersionCodeByAbi":{"arm64-v8a":4000},"updatedAt":"2026-12-06T02:00:00Z"}',
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      });
    final controller = MandatoryUpdateController.test(
      store: MandatoryUpdateStore(),
      service: MandatoryUpdateService(
        dio: Dio()..httpClientAdapter = adapter,
        policyUrls: const <String>[
          'https://download.fhfanshu.xyz/update-policy.json',
        ],
      ),
      buildIdentityProvider: () async =>
          const InstalledBuildIdentity(versionCode: 4072, abi: 'arm64-v8a'),
      latestReleaseLoader: () async => _dummyRelease(),
    );

    var startCalls = 0;
    var suspendCalls = 0;
    final gate = MandatoryUpdateLifecycleGate(
      controller: controller,
      startNormalServices: () async {
        startCalls++;
      },
      suspendBackgroundTasks: () async {
        suspendCalls++;
      },
    );
    addTearDown(gate.dispose);

    expect(await controller.ensureEvaluatedBeforeNetwork(), isTrue);
    gate.attach();
    await gate.startNormalServicesIfAllowed();
    expect(startCalls, 0);
    expect(suspendCalls, 1);

    // Policy rollback unblocks -> listener triggers startup exactly once.
    returnBlocked = false;
    await controller.retryFromMandatoryPage();
    await Future<void>.delayed(Duration.zero);
    expect(controller.isBlocked, isFalse);
    expect(startCalls, 1);

    // Subsequent calls remain strictly idempotent.
    await gate.startNormalServicesIfAllowed();
    expect(startCalls, 1);
  });

  test('lifecycle gate: warm resume to blocked runs update check before foreground session work and suspends background', () async {
    var now = DateTime.utc(2026, 12, 6, 1, 0, 0);
    var returnBlocked = false;
    final events = <String>[];
    final adapter = MockHttpClientAdapter()
      ..register('GET', '/update-policy.json', (_) async {
        events.add('policy_fetch');
        if (!returnBlocked) {
          return ResponseBody.fromString(
            '{"schemaVersion":1,"minSupportedVersionCode":2000,"minSupportedVersionCodeByAbi":{"arm64-v8a":4000},"updatedAt":"2026-12-06T01:00:00Z"}',
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        return ResponseBody.fromString(
          '{"schemaVersion":1,"minSupportedVersionCode":2099,"minSupportedVersionCodeByAbi":{"arm64-v8a":4099},"updatedAt":"2026-12-06T08:00:00Z"}',
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      });
    final controller = MandatoryUpdateController.test(
      store: MandatoryUpdateStore(),
      service: MandatoryUpdateService(
        dio: Dio()..httpClientAdapter = adapter,
        policyUrls: const <String>[
          'https://download.fhfanshu.xyz/update-policy.json',
        ],
      ),
      buildIdentityProvider: () async =>
          const InstalledBuildIdentity(versionCode: 4072, abi: 'arm64-v8a'),
      latestReleaseLoader: () async => _dummyRelease(),
    )..nowProvider = () => now;

    final gate = MandatoryUpdateLifecycleGate(
      controller: controller,
      startNormalServices: () async {
        events.add('start_normal');
      },
      suspendBackgroundTasks: () async {
        events.add('suspend_bg');
      },
    );
    addTearDown(gate.dispose);

    // Cold start allowed.
    expect(await controller.ensureEvaluatedBeforeNetwork(), isFalse);
    gate.attach();
    await gate.startNormalServicesIfAllowed();
    expect(events, ['policy_fetch', 'start_normal']);
    events.clear();

    // Advance past 6h TTL and flip server to blocked before warm resume.
    now = now.add(const Duration(hours: 7));
    returnBlocked = true;
    var generation = 1;
    final blockedOnResume = await gate.handleAppResumed(
      generation: 1,
      currentGeneration: () => generation,
      onAllowedForegroundWork: () async {
        events.add('foreground_session_work');
      },
    );

    expect(blockedOnResume, isTrue);
    expect(events, contains('policy_fetch'));
    expect(events, contains('suspend_bg'));
    expect(events, isNot(contains('foreground_session_work')));
  });

  test('fail-open: identity provider throws -> no rethrow, falls back to fail-open false', () async {
    final adapter = MockHttpClientAdapter();
    adapter.register(
      'GET',
      '/update-policy.json',
      (_) async => ResponseBody.fromString('unreachable', 503),
    );
    final controller = MandatoryUpdateController.test(
      store: MandatoryUpdateStore(),
      service: MandatoryUpdateService(
        dio: Dio()..httpClientAdapter = adapter,
        policyUrls: const <String>[
          'https://download.fhfanshu.xyz/update-policy.json',
        ],
      ),
      buildIdentityProvider: () async =>
          throw StateError('platform channel unavailable'),
      latestReleaseLoader: () async => _dummyRelease(),
    );

    expect(await controller.ensureEvaluatedBeforeNetwork(), isFalse);
    expect(controller.isBlocked, isFalse);
    expect(await controller.evaluateCacheOnly(), isFalse);
    expect(await controller.shouldBlockBackgroundWork(), isFalse);
  });

  test(
    'fail-open: store load throws -> no rethrow, falls back to fail-open false',
    () async {
      final adapter = MockHttpClientAdapter();
      adapter.register(
        'GET',
        '/update-policy.json',
        (_) async => ResponseBody.fromString('unreachable', 503),
      );
      final controller = MandatoryUpdateController.test(
        store: MandatoryUpdateStore(
          prefsProvider: () async => throw StateError('prefs broken'),
        ),
        service: MandatoryUpdateService(
          dio: Dio()..httpClientAdapter = adapter,
          policyUrls: const <String>[
            'https://download.fhfanshu.xyz/update-policy.json',
          ],
        ),
        buildIdentityProvider: () async =>
            const InstalledBuildIdentity(versionCode: 4072, abi: 'arm64-v8a'),
        latestReleaseLoader: () async => _dummyRelease(),
      );

      expect(await controller.ensureEvaluatedBeforeNetwork(), isFalse);
      expect(controller.isBlocked, isFalse);
      expect(await controller.evaluateCacheOnly(), isFalse);
    },
  );

  test('latched block survives throwing identity provider', () async {
    var throwIdentity = false;
    final adapter = MockHttpClientAdapter();
    adapter.registerJson('GET', '/update-policy.json', <String, dynamic>{
      'schemaVersion': 1,
      'minSupportedVersionCode': 2099,
      'minSupportedVersionCodeByAbi': <String, dynamic>{'arm64-v8a': 4099},
      'updatedAt': '2026-12-06T01:00:00Z',
      'message': '存在严重问题，请升级。',
    });
    final controller = MandatoryUpdateController.test(
      store: MandatoryUpdateStore(),
      service: MandatoryUpdateService(
        dio: Dio()..httpClientAdapter = adapter,
        policyUrls: const <String>[
          'https://download.fhfanshu.xyz/update-policy.json',
        ],
      ),
      buildIdentityProvider: () async {
        if (throwIdentity) {
          throw StateError('platform channel unavailable');
        }
        return const InstalledBuildIdentity(
          versionCode: 4072,
          abi: 'arm64-v8a',
        );
      },
      latestReleaseLoader: () async => _dummyRelease(),
    );

    expect(await controller.ensureEvaluatedBeforeNetwork(), isTrue);
    expect(controller.isBlocked, isTrue);

    // Platform channel dies on restart: the latched/cached blocked state must
    // be preserved instead of flipping open or crashing startup.
    throwIdentity = true;
    expect(
      await controller.ensureEvaluatedBeforeNetwork(forceRefresh: true),
      isTrue,
    );
    expect(controller.isBlocked, isTrue);
    expect(await controller.evaluateCacheOnly(), isTrue);
  });

  test(
    'hanging remote fetch is bounded by pre-frame budget and fails open',
    () async {
      final completer = Completer<MandatoryUpdatePolicy>();
      final controller = MandatoryUpdateController.test(
        store: MandatoryUpdateStore(),
        service: _HangingMandatoryUpdateService(completer),
        buildIdentityProvider: () async =>
            const InstalledBuildIdentity(versionCode: 4072, abi: 'arm64-v8a'),
        latestReleaseLoader: () async => _dummyRelease(),
      )..evaluationBudget = const Duration(milliseconds: 50);

      final sw = Stopwatch()..start();
      final blocked = await controller.ensureEvaluatedBeforeNetwork(
        forceRefresh: true,
      );
      sw.stop();

      // Times out into fail-open instead of hanging forever; in-flight
      // evaluation keeps running in the background without crashing.
      expect(blocked, isFalse);
      expect(sw.elapsed, lessThan(const Duration(seconds: 3)));
      expect(controller.isBlocked, isFalse);

      // A force-refresh retry re-evaluates instead of being pinned to the
      // still-hanging in-flight future.
      final second = await controller
          .ensureEvaluatedBeforeNetwork(forceRefresh: true)
          .timeout(const Duration(seconds: 3));
      expect(second, isFalse);
    },
  );
}
