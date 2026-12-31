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
import 'package:jxu_campus_hub/core/network/campus_network_controller.dart';
import 'package:jxu_campus_hub/core/network/campus_query_operation.dart';
import 'package:jxu_campus_hub/core/network/dio_client.dart';
import 'package:jxu_campus_hub/core/network/network_settings.dart';

import '../../helpers/mock_http_client_adapter.dart';

import 'package:jxu_campus_hub/core/auth/academic_auth_guard.dart';
import 'package:jxu_campus_hub/core/auth/cas_routed_access.dart';
import 'package:jxu_campus_hub/core/network/webvpn_compat.dart';
import 'package:jxu_campus_hub/core/network/webvpn_routes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late io.Directory tempDir;

  test('仅在教务直连 302/307 跳到学校 HTTPS 网关时改道', () {
    final direct = Uri.parse('https://jwzx.zjxu.edu.cn/jwglxt/');
    const observed =
        'https://webvpn.zjxu.edu.cn/https/'
        '77726476706e69737468656265737421fae05b84692a62486b468ca88d1b203b'
        '//jwglxt/xtgl/index_initMenu.html?jsdm=xs';
    expect(WebVpnCompat.isAcademicProxy(Uri.parse(observed)), isTrue);
    expect(
      WebVpnCompat.instance.buildProxyUrl(
        'https://jwzx.zjxu.edu.cn/jwglxt/xtgl/index_initMenu.html?jsdm=xs',
      ),
      startsWith(
        'https://webvpn.zjxu.edu.cn/https/'
        '77726476706e69737468656265737421fae05b84692a62486b468ca88d1b203b/',
      ),
    );
    expect(WebVpnRoutes.isProxyUrlForOrigin(direct, observed), isTrue);
    for (final code in [301, 302, 303, 307, 308]) {
      expect(
        WebVpnCompat.requiresAcademicProxy(direct, code, observed),
        code == 302 || code == 307,
      );
    }
    expect(
      WebVpnCompat.requiresAcademicProxy(
        direct,
        302,
        'https://webvpn.zjxu.edu.cn.example/login',
      ),
      isFalse,
    );
    expect(
      WebVpnCompat.requiresAcademicProxy(Uri.parse(observed), 302, observed),
      isFalse,
    );
  });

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
    AcademicAuthGuard.clearRouteStickiness();
    AcademicAuthGuard.debugNow = DateTime.now;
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

  test('直连回调 302 后重新换票，原生查询同代次粘性复用代理并在切网或清除粘性后恢复直连', () async {
    await seedActiveCas();
    final client = DioClient.instance;
    const callback = 'https://jwzx.zjxu.edu.cn/jwglxt/zfssologin';
    final proxy = Uri.parse(WebVpnCompat.instance.buildProxyUrl(callback));
    var tickets = 0;
    var gateways = 0;
    CasRoutedAccess.debugGatewayEnsurer = (_, _) async {
      gateways++;
      await client.unifiedAuthCookieJar.saveFromResponse(proxy, [
        io.Cookie('gateway', 'active')..path = '/',
      ]);
    };
    addTearDown(() => CasRoutedAccess.debugGatewayEnsurer = null);
    client.dio.httpClientAdapter = MockHttpClientAdapter()
      ..registerText(
        'GET',
        '/jwglxt/zfssologin',
        '',
        statusCode: 302,
        headers: {
          'location': [proxy.toString()],
        },
      );
    client.unifiedAuthDio.httpClientAdapter = MockHttpClientAdapter()
      ..register(
        'GET',
        '/cas/login',
        (_) async => ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': ['$callback?verify=v${++tickets}&userName=20250001'],
          },
        ),
      )
      ..register('GET', proxy.path, (options) async {
        expect(options.headers['cookie'], contains('gateway=active'));
        expect(options.headers['cookie'], isNot(contains('CASTGC')));
        return ResponseBody.fromString(
          '<input id="xh" value="20250001"><a href="/xtgl/index_initMenu.html">',
          200,
        );
      });
    final success =
        await AcademicCasSsoAdapter.instance.establishAcademicSession(
          syncWebViewCookies: false,
        ) as AcademicCasSsoSuccess;
    expect(success.selectedMode, ZhengfangMode.webVpn);
    expect(tickets, 2);
    final modes = <ZhengfangMode>[];
    var policy = true;
    Future<Response<String>> query(ZhengfangMode mode) async {
      modes.add(mode);
      final redirect = policy && mode == ZhengfangMode.direct;
      return Response(
        requestOptions: RequestOptions(path: CasRoute(mode).url(callback)),
        statusCode: redirect ? 307 : 200,
        headers: Headers.fromMap({
          'location': [proxy.toString()],
        }),
      );
    }

    Future<void> run() async {
      final result = await AcademicAuthGuard.guardRoutedQuery(
        owner: success.studentId,
        request: query,
        authExpiredException: StateError('expired'),
      );
      expect(result.response.statusCode, 200);
    }

    await run();
    policy = false;
    await run();
    expect(modes, [
      ZhengfangMode.direct,
      ZhengfangMode.webVpn,
      ZhengfangMode.webVpn,
    ]);
    expect(gateways, 1);
    expect(AcademicCasSsoAdapter.instance.hasVerifiedProxySession, isTrue);
    final controller = CampusNetworkController.instance;
    final previous = controller.generation;
    addTearDown(controller.debugReset);
    controller.observeNativeGeneration(previous + 1);
    expect(AcademicCasSsoAdapter.instance.networkGeneration, previous + 1);
    expect(AcademicCasSsoAdapter.instance.hasVerifiedProxySession, isFalse);
    // Restore the test fixture before the existing injected-generation scenario.
    controller.debugReset();
    // 新网络代次丢弃旧代理会话并清除直连改道粘性，原生查询独立重建，但保留现有教务身份版本。
    AcademicCasSsoAdapter.instance.networkGenerationProvider = () => 1;
    policy = true;
    final revision = ZhengfangAuth.instance.sessionRevision;
    await run();
    expect(gateways, 2);
    expect(tickets, 3);
    expect(modes, [
      ZhengfangMode.direct,
      ZhengfangMode.webVpn,
      ZhengfangMode.webVpn,
      ZhengfangMode.direct,
      ZhengfangMode.webVpn,
    ]);
    // 手动清除粘性后，若直连恢复可达则可立即切回直连。
    AcademicAuthGuard.clearRouteStickiness();
    policy = false;
    await run();
    expect(modes.last, ZhengfangMode.direct);
    expect(ZhengfangAuth.instance.sessionRevision, revision);
    expect(UnifiedAuthService.instance.isLoggedIn, isTrue);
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

  test('CAS 登录落到强制学生评教页时仍正向验证学号并提交', () async {
    await seedActiveCas(casAccount: 'ECARD888');
    final casAdapter = MockHttpClientAdapter()
      ..register('GET', '/cas/login', (options) async {
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': [
              'https://newca.zjxu.edu.cn/casClient/login/jw?ticket=ST-EVAL',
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
                  '?verify=eval&userName=2025000123',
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
            'location': [
              '/jwglxt/xspjgl/xspj_cxXspjIndex.html?gnmkdm=index&layout=default',
            ],
          },
        );
      })
      ..register('GET', '/jwglxt/xspjgl/xspj_cxXspjIndex.html', (
        options,
      ) async {
        return ResponseBody.fromString(
          '<html><head><title>&nbsp;</title></head><body>'
          '<form id="requestMap">'
          '<input type="hidden" id="sessionUserKey" value="2025000123" />'
          '<input type="hidden" id="gnmkdmKey" value="N105515" />'
          '</form>'
          '<script>window.location.href="/jwglxt/xspjgl/xspj_cxXspjIndex.html";</script>'
          '</body></html>',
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

    expect(result, isA<AcademicCasSsoSuccess>());
    expect((result as AcademicCasSsoSuccess).studentId, '2025000123');
    expect(ZhengfangAuth.instance.verifiedStudentId, '2025000123');
    expect(ZhengfangAuth.instance.studentEvaluationRequired, isTrue);
    expect(
      ZhengfangAuth.instance.studentEvaluationUrl,
      contains('xspj_cxXspjIndex.html'),
    );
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

  test('本地身份仍 active 时，CASTGC 缺失后的 CAS 登录页也判为过期', () async {
    await seedActiveCas();
    await DioClient.instance.unifiedAuthCookieJar.delete(
      Uri.parse('https://newca.zjxu.edu.cn/cas/login'),
    );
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

  test('single-flight 合并 100 个并发请求且只执行一次底层换票', () async {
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

    final flights = List.generate(
      100,
      (_) => AcademicCasSsoAdapter.instance.establishAcademicSession(
        syncWebViewCookies: false,
      ),
    );
    gate.complete();
    final results = await Future.wait(flights);
    expect(casHits, 1);
    expect(bridgeHits, 1);
    expect(callbackHits, 1);
    for (final result in results) {
      expect(result, isA<AcademicCasSsoSuccess>());
    }
    final firstReceipt = (results.first as AcademicCasSsoSuccess).receipt;
    for (final result in results) {
      expect((result as AcademicCasSsoSuccess).receipt, same(firstReceipt));
    }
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

  test('expired operation budget after gateway emits no SSO HTTP', () async {
    await seedActiveCas();
    final cas = MockHttpClientAdapter();
    final academic = MockHttpClientAdapter();
    DioClient.instance.unifiedAuthDio.httpClientAdapter = cas;
    DioClient.instance.dio.httpClientAdapter = academic;
    var now = DateTime.now();
    CasRoutedAccess.debugGatewayEnsurer = (_, _) async {
      now = now.add(const Duration(seconds: 26));
    };
    addTearDown(() => CasRoutedAccess.debugGatewayEnsurer = null);
    await expectLater(
      CampusQueryOperation.read(
        () => AcademicCasSsoAdapter.instance.establishAcademicSession(
          useWebVpn: true,
          syncWebViewCookies: false,
        ),
        clock: () => now,
      ),
      throwsA(isA<TimeoutException>()),
    );
    expect(cas.requestLog, isEmpty);
    expect(academic.requestLog, isEmpty);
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
    final failure = result as AcademicCasSsoFailure;
    expect(failure.kind, AuthFailureKind.serverRateLimited);
    expect(failure.rateLimit?.retryAfter, const Duration(seconds: 45));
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
