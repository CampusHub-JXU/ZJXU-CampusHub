import 'dart:async';
import 'dart:io' as io;

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jxu_campus_hub/core/auth/academic_cas_sso_adapter.dart';
import 'package:jxu_campus_hub/core/auth/auth_failure.dart';
import 'package:jxu_campus_hub/core/auth/auth_operation_coordinator.dart';
import 'package:jxu_campus_hub/core/auth/auth_recovery_state_store.dart';
import 'package:jxu_campus_hub/core/auth/auth_session_persistence.dart';
import 'package:jxu_campus_hub/core/auth/credential_store.dart';
import 'package:jxu_campus_hub/core/auth/unified_auth.dart';
import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/core/network/dio_client.dart';
import 'package:jxu_campus_hub/core/network/network_settings.dart';

import '../../helpers/mock_http_client_adapter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late io.Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    tempDir = await io.Directory.systemTemp.createTemp('cas_sso_adapter_test_');
    NetworkSettings.instance.debugReset();
    DioClient.instance.debugReset();
    DioClient.instance.debugUseMemoryCookieStorage = true;
    DioClient.instance.debugCookieDirectoryPathProvider = (folder) async =>
        '${tempDir.path}/$folder/';
    UnifiedAuthService.instance.debugReset();
    ZhengfangAuth.instance.debugReset();
    AcademicCasSsoAdapter.instance.debugReset();
    AuthOperationCoordinator.instance.debugReset();
    AuthRecoveryStateStore.instance
      ..debugReset()
      ..debugDirectoryProvider = () async => tempDir;
    AuthSessionPersistence.instance
      ..debugReset()
      ..debugDisableFileLock = true
      ..debugDirectoryProvider = () async => tempDir;
    AuthRateLimiter.instance
      ..debugReset()
      ..debugDisableFilePersistence = true;
    await DioClient.instance.ensureInitialized();
  });

  tearDown(() async {
    AcademicCasSsoAdapter.instance.debugReset();
    UnifiedAuthService.instance.debugReset();
    ZhengfangAuth.instance.debugReset();
    AuthOperationCoordinator.instance.debugReset();
    AuthRecoveryStateStore.instance.debugReset();
    AuthSessionPersistence.instance.debugReset();
    AuthRateLimiter.instance.debugReset();
    DioClient.instance.debugReset();
    NetworkSettings.instance.debugReset();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<void> seedActiveCas({String casAccount = '30001234'}) async {
    final epoch = await AuthSessionPersistence.instance.readEpoch(
      CredentialSessionDomain.unified,
    );
    await AuthSessionPersistence.instance.commit(
      CredentialSessionDomain.unified,
      account: casAccount,
      expectedEpoch: epoch,
    );
    await DioClient.instance.unifiedAuthCookieJar.saveFromResponse(
      Uri.parse('https://newca.zjxu.edu.cn/cas/login'),
      [
        io.Cookie('CASTGC', 'TGT-secret-token')
          ..domain = 'newca.zjxu.edu.cn'
          ..path = '/cas',
      ],
    );
    UnifiedAuthService.instance.debugSetSession(
      active: true,
      account: casAccount,
    );
  }

  test('CAS未登录时立即返回 casSessionExpired 且不发请求', () async {
    final casAdapter = MockHttpClientAdapter();
    DioClient.instance.unifiedAuthDio.httpClientAdapter = casAdapter;
    final result = await AcademicCasSsoAdapter.instance
        .establishAcademicSession(syncWebViewCookies: false);
    expect(result, isA<AcademicCasSsoFailure>());
    expect(
      (result as AcademicCasSsoFailure).kind,
      AuthFailureKind.casSessionExpired,
    );
    expect(casAdapter.requestLog, isEmpty);
  });

  test('happy path: 升级 zfssologin 为 https、隔离双 CookieJar、正向验证学号并提交', () async {
    await seedActiveCas(casAccount: 'ECARD888');

    final seenAcademicHeaders = <Map<String, dynamic>>[];
    final sentSchemes = <String>[];

    final casAdapter = MockHttpClientAdapter()
      ..register('GET', '/cas/login', (options) async {
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': [
              'https://newca.zjxu.edu.cn/casClient/login/jw'
                  '?xtgl/index_initMenu.html=&ticket=ST-999-test',
            ],
          },
        );
      })
      ..register('GET', '/casClient/login/jw', (options) async {
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': [
              'http://jwzx.zjxu.edu.cn/jwglxt/zfssologin'
                  '?verify=deadbeef&userName=2025000123&jsName=student',
            ],
          },
        );
      });

    final academicAdapter = MockHttpClientAdapter()
      ..register('GET', '/jwglxt/zfssologin', (options) async {
        sentSchemes.add(options.uri.scheme);
        seenAcademicHeaders.add(Map<String, dynamic>.from(options.headers));
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': ['/jwglxt/xtgl/index_initMenu.html?jsdm=xs'],
            'set-cookie': ['JSESSIONID=zf-session-1; Path=/jwglxt; HttpOnly'],
          },
        );
      })
      ..register('GET', '/jwglxt/xtgl/index_initMenu.html', (options) async {
        sentSchemes.add(options.uri.scheme);
        seenAcademicHeaders.add(Map<String, dynamic>.from(options.headers));
        return ResponseBody.fromString(
          '<html><body>'
          '<input type="hidden" id="sessionUserKey" value="2025000123" />'
          '<a href="/kbcx/xskbcx_cxXskbcxIndex.html">课表查询</a>'
          '</body></html>',
          200,
          headers: {
            Headers.contentTypeHeader: ['text/html; charset=utf-8'],
          },
        );
      });

    DioClient.instance.unifiedAuthDio.httpClientAdapter = casAdapter;
    DioClient.instance.dio.httpClientAdapter = academicAdapter;

    final result = await AcademicCasSsoAdapter.instance
        .establishAcademicSession(syncWebViewCookies: false);

    expect(result, isA<AcademicCasSsoSuccess>());
    final success = result as AcademicCasSsoSuccess;
    expect(success.studentId, '2025000123');
    expect(success.candidateStudentId, '2025000123');
    expect(success.receipt.account, '2025000123');
    expect(ZhengfangAuth.instance.verifiedStudentId, '2025000123');
    expect(UnifiedAuthService.instance.currentAccount, 'ECARD888');
    expect(sentSchemes, everyElement('https'));
    for (final headers in seenAcademicHeaders) {
      final cookie = headers[io.HttpHeaders.cookieHeader]?.toString() ?? '';
      expect(cookie, isNot(contains('CASTGC')));
    }
    final zfCookies = await DioClient.instance.zhengfangCookieJar
        .loadForRequest(Uri.parse('https://jwzx.zjxu.edu.cn/jwglxt/'));
    expect(zfCookies.map((c) => c.name), contains('JSESSIONID'));
  });

  test('CAS 会话已过期（返回 200 登录表单）时返回 casSessionExpired', () async {
    await seedActiveCas();
    final casAdapter = MockHttpClientAdapter()
      ..register('GET', '/cas/login', (options) async {
        return ResponseBody.fromString(
          '<form id="fm1" action="/cas/login">'
          '<input name="username"/><input name="password"/>'
          '<input name="lt" value="L1"/></form>',
          200,
          headers: {
            Headers.contentTypeHeader: ['text/html; charset=utf-8'],
          },
        );
      });
    DioClient.instance.unifiedAuthDio.httpClientAdapter = casAdapter;

    final result = await AcademicCasSsoAdapter.instance
        .establishAcademicSession(syncWebViewCookies: false);
    expect(result, isA<AcademicCasSsoFailure>());
    expect(
      (result as AcademicCasSsoFailure).kind,
      AuthFailureKind.casSessionExpired,
    );
    expect(ZhengfangAuth.instance.isLoggedIn, isFalse);
  });

  test('拒绝非受信重定向域且不提交会话', () async {
    await seedActiveCas();
    final casAdapter = MockHttpClientAdapter()
      ..register('GET', '/cas/login', (options) async {
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': ['https://evil.example.com/steal?ticket=ST-1'],
          },
        );
      });
    DioClient.instance.unifiedAuthDio.httpClientAdapter = casAdapter;

    final result = await AcademicCasSsoAdapter.instance
        .establishAcademicSession(syncWebViewCookies: false);
    expect(result, isA<AcademicCasSsoFailure>());
    expect(
      (result as AcademicCasSsoFailure).kind,
      AuthFailureKind.protocolParseError,
    );
  });

  test('候选 userName 与正向校验学号不一致时不提交', () async {
    await seedActiveCas(casAccount: 'ECARD001');
    final casAdapter = MockHttpClientAdapter()
      ..register('GET', '/cas/login', (options) async {
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': [
              'https://newca.zjxu.edu.cn/casClient/login/jw?ticket=ST-1',
            ],
          },
        );
      })
      ..register('GET', '/casClient/login/jw', (options) async {
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': [
              'https://jwzx.zjxu.edu.cn/jwglxt/zfssologin'
                  '?verify=abcd&userName=2025000001',
            ],
          },
        );
      });
    final academicAdapter = MockHttpClientAdapter()
      ..register('GET', '/jwglxt/zfssologin', (options) async {
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': ['/jwglxt/xtgl/index_initMenu.html?jsdm=xs'],
          },
        );
      })
      ..register('GET', '/jwglxt/xtgl/index_initMenu.html', (options) async {
        return ResponseBody.fromString(
          '<input id="sessionUserKey" value="2025999999" />'
          '<a href="/kbcx/xskbcx_cxXskbcxIndex.html">课表查询</a>',
          200,
        );
      });
    DioClient.instance.unifiedAuthDio.httpClientAdapter = casAdapter;
    DioClient.instance.dio.httpClientAdapter = academicAdapter;

    final result = await AcademicCasSsoAdapter.instance
        .establishAcademicSession(syncWebViewCookies: false);
    expect(result, isA<AcademicCasSsoFailure>());
    expect(
      (result as AcademicCasSsoFailure).kind,
      AuthFailureKind.protocolParseError,
    );
    expect(ZhengfangAuth.instance.isLoggedIn, isFalse);
  });

  test('无法正向提取学号时绝不用 CAS 一卡通号替代，直接失败不提交', () async {
    await seedActiveCas(casAccount: 'ECARD001');
    final casAdapter = MockHttpClientAdapter()
      ..register('GET', '/cas/login', (options) async {
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': [
              'https://newca.zjxu.edu.cn/casClient/login/jw?ticket=ST-2',
            ],
          },
        );
      })
      ..register('GET', '/casClient/login/jw', (options) async {
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': ['https://jwzx.zjxu.edu.cn/jwglxt/zfssologin?verify=x'],
          },
        );
      });
    final academicAdapter = MockHttpClientAdapter()
      ..register('GET', '/jwglxt/zfssologin', (options) async {
        return ResponseBody.fromString(
          '<html>ok without student id</html>',
          200,
        );
      })
      ..register('GET', '/jwglxt/xtgl/index_initMenu.html', (options) async {
        return ResponseBody.fromString('<html>no user key</html>', 200);
      })
      ..register('GET', '/jwglxt/xtgl/index_cxYhxxIndex.html', (options) async {
        return ResponseBody.fromString('<html>no xh</html>', 200);
      });
    DioClient.instance.unifiedAuthDio.httpClientAdapter = casAdapter;
    DioClient.instance.dio.httpClientAdapter = academicAdapter;

    final result = await AcademicCasSsoAdapter.instance
        .establishAcademicSession(syncWebViewCookies: false);
    expect(result, isA<AcademicCasSsoFailure>());
    expect(ZhengfangAuth.instance.isLoggedIn, isFalse);
  });

  test('重复 ticket 与超过最大跳数会被拦截', () async {
    await seedActiveCas();
    final casAdapter = MockHttpClientAdapter()
      ..register('GET', '/cas/login', (options) async {
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': [
              'https://newca.zjxu.edu.cn/casClient/login/jw?ticket=ST-DUP',
            ],
          },
        );
      })
      ..register('GET', '/casClient/login/jw', (options) async {
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': [
              'https://newca.zjxu.edu.cn/casClient/login/jw?ticket=ST-DUP',
            ],
          },
        );
      });
    DioClient.instance.unifiedAuthDio.httpClientAdapter = casAdapter;

    final result = await AcademicCasSsoAdapter.instance
        .establishAcademicSession(syncWebViewCookies: false);
    expect(result, isA<AcademicCasSsoFailure>());
    expect(
      (result as AcademicCasSsoFailure).kind,
      AuthFailureKind.protocolParseError,
    );
  });

  test('single-flight 合并并发请求且只执行一次底层换票', () async {
    await seedActiveCas();
    final gate = Completer<void>();
    var casHits = 0;
    var bridgeHits = 0;
    var callbackHits = 0;
    final casAdapter = MockHttpClientAdapter()
      ..register('GET', '/cas/login', (options) async {
        casHits++;
        await gate.future;
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': [
              'https://newca.zjxu.edu.cn/casClient/login/jw?ticket=ST-SF',
            ],
          },
        );
      })
      ..register('GET', '/casClient/login/jw', (options) async {
        bridgeHits++;
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': [
              'https://jwzx.zjxu.edu.cn/jwglxt/zfssologin?verify=ok&userName=2025000555',
            ],
          },
        );
      });
    final academicAdapter = MockHttpClientAdapter()
      ..register('GET', '/jwglxt/zfssologin', (options) async {
        callbackHits++;
        return ResponseBody.fromString(
          '<input id="sessionUserKey" value="2025000555" />'
          '<a href="/kbcx/xskbcx_cxXskbcxIndex.html">课表</a>',
          200,
        );
      });
    DioClient.instance.unifiedAuthDio.httpClientAdapter = casAdapter;
    DioClient.instance.dio.httpClientAdapter = academicAdapter;

    final f1 = AcademicCasSsoAdapter.instance.establishAcademicSession(
      syncWebViewCookies: false,
    );
    final f2 = AcademicCasSsoAdapter.instance.establishAcademicSession(
      syncWebViewCookies: false,
    );
    gate.complete();
    final results = await Future.wait([f1, f2]);
    expect(casHits, 1);
    expect(bridgeHits, 1);
    expect(callbackHits, 1);
    expect(results[0], isA<AcademicCasSsoSuccess>());
    expect(results[1], isA<AcademicCasSsoSuccess>());
    expect(
      (results[0] as AcademicCasSsoSuccess).receipt,
      same((results[1] as AcademicCasSsoSuccess).receipt),
    );
  });

  test('CAS 签票期间切网，旧 flight 停在桥接之前', () async {
    await seedActiveCas();
    final adapter = AcademicCasSsoAdapter.instance;
    final reachedCas = Completer<void>();
    final casResponse = Completer<ResponseBody>();
    var generation = 1;
    adapter.networkGenerationProvider = () => generation;
    final casTransport = MockHttpClientAdapter()
      ..register('GET', '/cas/login', (_) {
        reachedCas.complete();
        return casResponse.future;
      });
    DioClient.instance.unifiedAuthDio.httpClientAdapter = casTransport;
    final academicTransport = MockHttpClientAdapter();
    DioClient.instance.dio.httpClientAdapter = academicTransport;

    final flight = adapter.establishAcademicSession(syncWebViewCookies: false);
    await reachedCas.future;
    generation++;
    casResponse.complete(
      ResponseBody.fromString(
        '',
        302,
        headers: {
          'location': [
            'https://newca.zjxu.edu.cn/casClient/login/jw?ticket=ST-fake',
          ],
        },
      ),
    );

    expect(
      await flight,
      isA<AcademicCasSsoFailure>().having(
        (result) => result.kind,
        'kind',
        AuthFailureKind.staleOperation,
      ),
    );
    expect(casTransport.requestLog, ['GET /cas/login']);
    expect(academicTransport.requestLog, isEmpty);
  });

  test('HTTP 429 遵循 Retry-After 且不误杀 CAS 会话', () async {
    await seedActiveCas();
    final casAdapter = MockHttpClientAdapter()
      ..register('GET', '/cas/login', (options) async {
        return ResponseBody.fromString(
          'Too many requests',
          429,
          headers: {
            'retry-after': ['45'],
          },
        );
      });
    DioClient.instance.unifiedAuthDio.httpClientAdapter = casAdapter;

    final result = await AcademicCasSsoAdapter.instance
        .establishAcademicSession(syncWebViewCookies: false);
    expect(result, isA<AcademicCasSsoFailure>());
    expect(
      (result as AcademicCasSsoFailure).kind,
      AuthFailureKind.serverRateLimited,
    );
    expect(UnifiedAuthService.instance.isLoggedIn, isTrue);
    expect(
      AuthRateLimiter.instance.remainingFor(
        AuthRecoveryDomain.cas,
        account: '30001234',
        origin: AuthRequestOrigin.manual,
      ),
      greaterThan(const Duration(seconds: 30)),
    );
  });
}
