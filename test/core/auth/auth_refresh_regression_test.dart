import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/auth/academic_auth_guard.dart';
import 'package:jxu_campus_hub/core/auth/auth_session_persistence.dart';
import 'package:jxu_campus_hub/core/auth/automatic_login.dart';
import 'package:jxu_campus_hub/core/auth/connect_mode_resolver.dart';
import 'package:jxu_campus_hub/core/auth/credential_store.dart';
import 'package:jxu_campus_hub/core/auth/unified_auth.dart';
import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/core/cache/private_cache_store.dart';
import 'package:jxu_campus_hub/core/network/campus_network_controller.dart';
import 'package:jxu_campus_hub/core/network/campus_query_operation.dart';
import 'package:jxu_campus_hub/core/network/network_epoch.dart';
import 'package:jxu_campus_hub/core/network/dio_client.dart';
import 'package:jxu_campus_hub/features/grades/grades_service.dart';
import 'package:jxu_campus_hub/features/exam/exam_service.dart';

import '../../helpers/mock_http_client_adapter.dart';
import '../../helpers/test_setup.dart';
import '../../helpers/credential_store_test_ext.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => Directory.systemTemp.path,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await resetTestEnvironment();
    await DioClient.instance.ensureInitialized();
    ConnectModeResolver.instance.directReachabilityChecker = () async => true;
    ConnectModeResolver.instance.webVpnReachabilityChecker = () async => false;
    ZhengfangAuth.instance.debugSetSession(active: true, studentId: 'AUDIT_A');
    await CredentialStore.instance.saveZhengfangSession('AUDIT_A');
  });
  tearDown(() {
    AcademicAuthGuard.debugAutomaticLoginReceiptOverride = null;
  });

  Future<AutomaticLoginAttemptResult> commitRecovery() async {
    final epoch = await AuthSessionPersistence.instance.readEpoch(
      CredentialSessionDomain.academic,
    );
    final receipt = await AuthSessionPersistence.instance.commit(
      CredentialSessionDomain.academic,
      account: 'AUDIT_A',
      expectedEpoch: epoch,
    );
    ZhengfangAuth.instance.debugSetSession(
      active: true,
      studentId: 'AUDIT_A',
      forceRevision: true,
    );
    return AutomaticLoginAttemptResult(
      outcome: AutomaticLoginOutcome.committed,
      receipt: receipt,
    );
  }

  test('concurrent academic expiry shares one recovery and each receipt-bound retry', () async {
    var recoveryCalls = 0;
    final entered = Completer<void>();
    final commitGate = Completer<void>();
    AcademicAuthGuard.debugAutomaticLoginReceiptOverride =
        (domain, {expectedAccount}) async {
          recoveryCalls++;
          entered.complete();
          await commitGate.future;
          return commitRecovery();
        };
    Future<AcademicGuardedResponse<dynamic>> query() {
      var requests = 0;
      return AcademicAuthGuard.guardWithSession<dynamic>(
        request: () async {
          requests++;
          return Response<dynamic>(
            requestOptions: RequestOptions(path: '/read-only'),
            statusCode: requests == 1 ? 901 : 200,
          );
        },
      );
    }

    final first = query();
    final second = query();
    await entered.future;
    await Future<void>.delayed(Duration.zero);
    expect(recoveryCalls, 1);
    commitGate.complete();
    final responses = await Future.wait([first, second]);
    for (final result in responses) {
      expect(result.response.statusCode, 200);
      expect(result.account, 'AUDIT_A');
      expect(result.revision, ZhengfangAuth.instance.sessionRevision);
      expect(
        result.epoch,
        await AuthSessionPersistence.instance.readEpoch(
          CredentialSessionDomain.academic,
        ),
      );
    }
    expect(recoveryCalls, 1);
  });

  test('grades recovery persists the successful retry and restores it on warm start', () async {
    var posts = 0;
    var recoveries = 0;
    final adapter = MockHttpClientAdapter();
    adapter.register('POST', '/jwglxt/cjcx/cjcx_cxDgXscj.html', (_) async {
      posts++;
      return ResponseBody.fromString(
        posts == 1 ? '{}' : '{"items":[{"kcmc":"Audit Course","cj":"90","jd":"4.0","xf":"2"}]}',
        posts == 1 ? 901 : 200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    });
    DioClient.instance.dio.httpClientAdapter = adapter;
    AcademicAuthGuard.debugAutomaticLoginReceiptOverride =
        (domain, {expectedAccount}) async {
          recoveries++;
          return commitRecovery();
        };
    final grades = await GradesService.instance.fetchGrades(
      'AUDIT_A',
      forceRefresh: true,
    );
    expect(grades, hasLength(1));
    expect(posts, 2);
    expect(recoveries, 1);
    expect(ZhengfangAuth.instance.isLoggedIn, isTrue);
    expect(
      (await SharedPreferencesPrivateCacheStore(
        GradesService.cacheKey,
      ).read())?.owner,
      'AUDIT_A',
    );
    GradesService.instance.debugReset();
    expect(await GradesService.instance.restoreCache(), isTrue);
    expect(GradesService.instance.cachedGrades, isNotNull);
  });

  test(
    'exam recovery persists the successful retry and restores it on warm start',
    () async {
      var posts = 0;
      final adapter = MockHttpClientAdapter();
      adapter.register('POST', '/jwglxt/kwgl/kscx_cxXsksxxIndex.html', (
        _,
      ) async {
        posts++;
        return ResponseBody.fromString(
          '{"items":[]}',
          posts == 1 ? 901 : 200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      });
      DioClient.instance.dio.httpClientAdapter = adapter;
      AcademicAuthGuard.debugAutomaticLoginReceiptOverride = (
        domain, {
        expectedAccount,
      }) => commitRecovery();
      expect(
        await ExamService.instance.fetchExams(forceRefresh: true),
        isEmpty,
      );
      expect(posts, 2);
      expect(ZhengfangAuth.instance.isLoggedIn, isTrue);
      expect(
        (await SharedPreferencesPrivateCacheStore(
          ExamService.cacheKey,
        ).read())?.owner,
        'AUDIT_A',
      );
      ExamService.instance.debugReset();
      expect(await ExamService.instance.restoreCache(), isTrue);
      expect(ExamService.instance.cachedExams, isNotNull);
    },
  );

  test(
    'exam route and real CAS exchange preserve native-first retirement',
    () async {
      final network = CampusNetworkController.instance;
      network.debugIsAndroidOverride = true;
      addTearDown(network.debugReset);
      CampusQueryOperation.debugReset();
      final snapshot = <String, Object>{
        'generation': 7,
        'transportType': 'cellular',
        'hasPhysicalNetwork': true,
      };
      network.debugApplySnapshot(CampusNetworkSnapshot.fromMap(snapshot));
      ConnectModeResolver.instance.debugReset();
      DioClient.instance.applyProxyMode();
      AuthRateLimiter.instance.debugDisableFilePersistence = true;
      addTearDown(AuthRateLimiter.instance.debugReset);
      final auth = UnifiedAuthService.instance;
      auth.debugSetSession(active: true, account: 'AUDIT_A');
      await CredentialStore.instance.saveUnifiedAuthSession('AUDIT_A');
      final before = await AuthSessionPersistence.instance.readEpoch(
        CredentialSessionDomain.unified,
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel(CampusNetworkController.channelName);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final sent = <(int, String)>[];
      var retiredBeforeSnapshot = false;
      var authHops = 0;
      final old = network.epoch;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getNetworkSnapshot') {
          retiredBeforeSnapshot =
              !old.isCurrent && network.snapshot.value == null;
          return {...snapshot, 'generation': 8, 'transportType': 'wifi'};
        }
        if (call.method == 'cancel') return true;
        expect(call.method, 'send');
        final args = call.arguments as Map;
        final uri = Uri.parse(args['url'] as String);
        final generation = args['expectedGeneration'] as int;
        if (uri.path == '/jwglxt/kbcx/xskbcx_cxXskbcxIndex.html') {
          return {
            'statusCode': 200,
            'networkGeneration': generation,
            'body': Uint8List(0),
          };
        }
        sent.add((generation, uri.host));
        if (uri.host == 'webvpn.zjxu.edu.cn' ||
            uri.host == 'newca.zjxu.edu.cn') {
          authHops++;
          throw PlatformException(
            code: 'generation_changed',
            details: {
              'attemptedGeneration': 7,
              'generation': 8,
              'requestHeadersStarted': true,
            },
          );
        }
        expect(uri.path, '/jwglxt/kwgl/kscx_cxXsksxxIndex.html');
        return {
          'statusCode': generation == 7 ? 302 : 200,
          'networkGeneration': generation,
          'headers': generation == 7
              ? {
                  'location': ['https://webvpn.zjxu.edu.cn/login'],
                }
              : {
                  'content-type': ['application/json'],
                },
          'body': Uint8List.fromList('{"items":[]}'.codeUnits),
        };
      });
      final result = await ExamService.instance.fetchExams(forceRefresh: true);
      expect(result, isEmpty);
      expect(retiredBeforeSnapshot, isTrue);
      expect(authHops, 1);
      expect(sent.first, (7, 'jwzx.zjxu.edu.cn'));
      expect(sent.last, (8, 'jwzx.zjxu.edu.cn'));
      expect(sent, hasLength(3));
      expect(auth.isLoggedIn, isTrue);
      expect(ZhengfangAuth.instance.isLoggedIn, isTrue);
      expect(
        await AuthSessionPersistence.instance.readEpoch(
          CredentialSessionDomain.unified,
        ),
        before,
      );
    },
  );

  test(
    'exam real entry discards late success and commits the replacement epoch',
    () async {
      final network = CampusNetworkController.instance;
      addTearDown(network.debugReset);
      CampusQueryOperation.debugReset();
      void select(int generation, String type) => network.debugApplySnapshot(
        CampusNetworkSnapshot.fromMap({
          'generation': generation,
          'transportType': type,
          'hasPhysicalNetwork': true,
        }),
        notifyRateLimiter: false,
      );
      select(7, 'cellular');
      final requestEntered = Completer<void>();
      final oldResponse = Completer<ResponseBody>();
      final attempts = <int>[];
      DioClient.instance.dio.httpClientAdapter = MockHttpClientAdapter()
        ..register('POST', '/jwglxt/kwgl/kscx_cxXsksxxIndex.html', (
          options,
        ) async {
          final epoch = options.extra[NetworkEpoch.requestKey] as NetworkEpoch;
          attempts.add(epoch.id);
          if (epoch.id == 7) {
            requestEntered.complete();
            return oldResponse.future;
          }
          return ResponseBody.fromString(
            '{"items":[]}',
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        });
      var recoveries = 0;
      AcademicAuthGuard.debugAutomaticLoginReceiptOverride =
          (domain, {expectedAccount}) {
            recoveries++;
            return commitRecovery();
          };
      final service = ExamService.instance;
      final result = service.fetchExams(forceRefresh: true);
      await requestEntered.future;
      select(8, 'wifi');
      oldResponse.complete(
        ResponseBody.fromString(
          '{"items":[{"kcmc":"Old epoch"}]}',
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        ),
      );
      expect(await result, isEmpty);
      expect(service.cachedExams, isEmpty);
      expect(
        (await SharedPreferencesPrivateCacheStore(
          ExamService.cacheKey,
        ).read())?.payload,
        isEmpty,
      );
      expect(attempts, [7, 8]);
      expect(recoveries, 0);
      expect(ZhengfangAuth.instance.isLoggedIn, isTrue);
    },
  );

  test('academic server 500 is unknown and preserves the identity', () async {
    final adapter = MockHttpClientAdapter()
      ..registerText(
        'GET',
        '/jwglxt/xtgl/index_initMenu.html',
        'Server error',
        statusCode: 500,
      );
    DioClient.instance.dio.httpClientAdapter = adapter;
    expect(
      await ZhengfangAuth.instance.validateSession(revokeOnInvalid: false),
      isNull,
    );
  });

  test('busy recovery preserves both memory and durable identity', () async {
    AcademicAuthGuard.debugAutomaticLoginReceiptOverride =
        (domain, {expectedAccount}) async => const AutomaticLoginAttemptResult(
          outcome: AutomaticLoginOutcome.busy,
        );
    await expectLater(
      AcademicAuthGuard.guardRequest<dynamic>(
        request: () async => Response<dynamic>(
          requestOptions: RequestOptions(path: '/audit'),
          statusCode: 901,
        ),
      ),
      throwsA(isA<AcademicAuthExpiredException>()),
    );
    expect(ZhengfangAuth.instance.isLoggedIn, isTrue);
    expect(
      (await AuthSessionPersistence.instance.read(
        CredentialSessionDomain.academic,
      )).active,
      isTrue,
    );
  });

  test('CAS validation preserves the durable epoch without a login exchange', () async {
    UnifiedAuthService.instance.debugSetSession(
      active: true,
      account: 'AUDIT_CAS',
    );
    await CredentialStore.instance.saveUnifiedAuthSession('AUDIT_CAS');
    final before = await AuthSessionPersistence.instance.readEpoch(
      CredentialSessionDomain.unified,
    );
    final revision = UnifiedAuthService.instance.sessionRevision;
    DioClient
        .instance
        .unifiedAuthDio
        .httpClientAdapter = MockHttpClientAdapter()
      ..registerText(
        'GET',
        '/cas/login',
        '',
        statusCode: 302,
        headers: const {
          'location': [
            'https://webvpn.zjxu.edu.cn/login?cas_login=true&ticket=ST-valid-1',
          ],
        },
      )
      ..registerText('GET', '/login', '<html><body>webvpn ok</body></html>');
    expect(
      await UnifiedAuthService.instance.validateSession(
        syncWebViewCookies: false,
      ),
      isTrue,
    );
    expect(
      await AuthSessionPersistence.instance.readEpoch(
        CredentialSessionDomain.unified,
      ),
      before,
    );
    expect(UnifiedAuthService.instance.sessionRevision, revision);
  });

  test(
    'confirmed probe has one bounded retry; a second expiry terminates',
    () async {
      ConnectModeResolver.instance.directReachabilityChecker = () async => true;
      DioClient.instance.dio.httpClientAdapter = MockHttpClientAdapter()
        ..registerText(
          'GET',
          '/jwglxt/xtgl/index_initMenu.html',
          '<html>/xtgl/index_initMenu.html</html>',
        );
      var attempts = 0;
      var requests = 0;
      AcademicAuthGuard.debugAutomaticLoginReceiptOverride =
          (domain, {expectedAccount}) async {
            attempts++;
            return commitRecovery();
          };
      await expectLater(
        AcademicAuthGuard.guardRequest<dynamic>(
          request: () async {
            requests++;
            return Response<dynamic>(
              requestOptions: RequestOptions(path: '/audit'),
              statusCode: 901,
            );
          },
        ),
        throwsA(isA<AcademicAuthExpiredException>()),
      );
      expect(requests, 2);
      expect(attempts, 0);
      expect(ZhengfangAuth.instance.isLoggedIn, isFalse);
    },
  );

  test(
    'CAS server 500 is unknown and preserves the durable identity',
    () async {
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: 'AUDIT_CAS',
      );
      await CredentialStore.instance.saveUnifiedAuthSession('AUDIT_CAS');
      DioClient.instance.unifiedAuthDio.httpClientAdapter =
          MockHttpClientAdapter()..registerText(
            'GET',
            '/cas/login',
            'Server error',
            statusCode: 500,
          );
      expect(
        await UnifiedAuthService.instance.validateSession(
          syncWebViewCookies: false,
        ),
        isNull,
      );
      expect(UnifiedAuthService.instance.isLoggedIn, isTrue);
      expect(
        (await AuthSessionPersistence.instance.read(
          CredentialSessionDomain.unified,
        )).active,
        isTrue,
      );
    },
  );
}
