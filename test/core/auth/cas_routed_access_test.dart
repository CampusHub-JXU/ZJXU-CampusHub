import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/auth/auth_failure.dart';
import 'package:jxu_campus_hub/core/auth/auth_session_persistence.dart';
import 'package:jxu_campus_hub/core/auth/cas_auth_broker.dart';
import 'package:jxu_campus_hub/core/auth/cas_routed_access.dart';
import 'package:jxu_campus_hub/core/auth/connect_mode_resolver.dart';
import 'package:jxu_campus_hub/core/auth/credential_store.dart';
import 'package:jxu_campus_hub/core/auth/unified_auth.dart';
import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/core/network/campus_transport_exception.dart';
import 'package:jxu_campus_hub/core/network/campus_network_controller.dart';
import 'package:jxu_campus_hub/core/network/network_epoch.dart';
import 'package:jxu_campus_hub/core/network/dio_client.dart';
import 'package:jxu_campus_hub/core/network/route_failure.dart';

import '../../helpers/mock_http_client_adapter.dart';
import '../../helpers/test_setup.dart';

void main() {
  late int gatewayCalls;

  setUp(() async {
    await resetTestEnvironment();
    // Dio still resolves both cookie directories with in-memory storage enabled.
    // Supply virtual paths so these transports need no platform plugin.
    DioClient.instance.debugCookieDirectoryPathProvider = (folder) async =>
        'test-cookies/$folder';
    gatewayCalls = 0;
    UnifiedAuthService.instance.debugSetSession(
      active: true,
      account: 'TEST_STUDENT_0001',
    );
    UnifiedAuthService.instance.debugSessionValidator = (_) async => true;
    ConnectModeResolver.instance.targetDirectReachabilityChecker = (_) async =>
        true;
    CasRoutedAccess.debugGatewayEnsurer = (_, _) async => gatewayCalls++;
  });

  tearDown(() {
    CasRoutedAccess.debugGatewayEnsurer = null;
    DioClient.instance.debugReset();
  });

  test('直连可达：返回直连路由，不建网关，URL 原样', () async {
    final route = await CasRoutedAccess.prepare(
      service: CasService.physicalTest,
      targetUrl: 'http://jkjy.zjxu.edu.cn/weixin/main.jsp',
    );

    expect(route.mode, ZhengfangMode.direct);
    expect(gatewayCalls, 0);
    expect(
      route.url('http://jkjy.zjxu.edu.cn/weixin/main.jsp'),
      'http://jkjy.zjxu.edu.cn/weixin/main.jsp',
    );
  });

  test('直连不可达走 WebVPN：先建网关，URL 重建为代理地址，且不写全局 mode', () async {
    ConnectModeResolver.instance.targetDirectReachabilityChecker = (_) async =>
        false;
    ConnectModeResolver.instance.webVpnReachabilityChecker = () async => true;
    final globalBefore = ZhengfangAuth.instance.mode;

    final route = await CasRoutedAccess.prepare(
      service: CasService.physicalTest,
      targetUrl: 'http://jkjy.zjxu.edu.cn/weixin/main.jsp',
    );

    expect(route.mode, ZhengfangMode.webVpn);
    expect(gatewayCalls, 1);
    expect(
      Uri.parse(route.url('http://jkjy.zjxu.edu.cn/weixin/main.jsp')).host,
      'webvpn.zjxu.edu.cn',
    );
    expect(ZhengfangAuth.instance.mode, globalBefore);
  });

  test('统一认证明确失效抛 CasAuthExpiredException，未知抛 TimeoutException', () async {
    UnifiedAuthService.instance.debugSessionValidator = (_) async => false;
    await expectLater(
      CasRoutedAccess.prepare(
        service: CasService.physicalTest,
        targetUrl: 'http://jkjy.zjxu.edu.cn/weixin/main.jsp',
      ),
      throwsA(isA<CasAuthExpiredException>()),
    );

    // 明确失效已让统一认证标记登出；恢复会话后再测「校验不确定」。
    UnifiedAuthService.instance.debugSetSession(
      active: true,
      account: 'TEST_STUDENT_0001',
    );
    UnifiedAuthService.instance.debugSessionValidator = (_) async => null;
    await expectLater(
      CasRoutedAccess.prepare(
        service: CasService.physicalTest,
        targetUrl: 'http://jkjy.zjxu.edu.cn/weixin/main.jsp',
      ),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('直连与 WebVPN 都不可达：TimeoutException（不代表登录过期）', () async {
    ConnectModeResolver.instance.targetDirectReachabilityChecker = (_) async =>
        false;
    ConnectModeResolver.instance.webVpnReachabilityChecker = () async => false;

    await expectLater(
      CasRoutedAccess.prepare(
        service: CasService.physicalTest,
        targetUrl: 'http://jkjy.zjxu.edu.cn/weixin/main.jsp',
      ),
      throwsA(isA<TimeoutException>()),
    );
    expect(gatewayCalls, 0);
  });

  test('recover：WebVPN 重建网关后重验 service；直连只重验 service', () async {
    await CasRoutedAccess.recover(
      const CasRoute(ZhengfangMode.direct),
      service: CasService.physicalTest,
    );
    expect(gatewayCalls, 0);

    await CasRoutedAccess.recover(
      const CasRoute(ZhengfangMode.webVpn),
      service: CasService.physicalTest,
    );
    expect(gatewayCalls, 1);

    UnifiedAuthService.instance.debugSessionValidator = (_) async => false;
    await expectLater(
      CasRoutedAccess.recover(
        const CasRoute(ZhengfangMode.direct),
        service: CasService.physicalTest,
      ),
      throwsA(isA<CasAuthExpiredException>()),
    );
  });

  test(
    'busy gateway neither reprobes direct nor restarts on route invalidation',
    () async {
      final resolver = ConnectModeResolver.instance;
      var directProbes = 0;
      resolver.directVerdictChecker = (_) async {
        directProbes++;
        return RouteVerdict.direct;
      };
      CasRoutedAccess.debugGatewayEnsurer = (_, _) async {
        if (++gatewayCalls == 1) resolver.invalidate();
        throw DioException(
          requestOptions: RequestOptions(),
          error: const CampusTransportException(
            kind: CampusTransportErrorKind.localBackpressure,
            message: 'local queue full',
          ),
        );
      };
      await expectLater(
        CasRoutedAccess.prepare(
          service: CasService.physicalTest,
          targetUrl: 'http://jkjy.zjxu.edu.cn/weixin/main.jsp',
          preferredMode: ZhengfangMode.webVpn,
        ),
        throwsA(
          isA<DioException>().having(
            AuthFailureClassifier.fromTransport,
            'kind',
            AuthFailureKind.localBackpressure,
          ),
        ),
      );
      expect(gatewayCalls, 1);
      expect(directProbes, 0);
    },
  );

  test('网关失败只重探一次，直连确认可用后返回直连路由', () async {
    const target = 'http://jkjy.zjxu.edu.cn/weixin/main.jsp';
    var probes = 0;
    ConnectModeResolver.instance.directVerdictChecker = (_) async =>
        ++probes == 1 ? RouteVerdict.webVpnRedirected : RouteVerdict.direct;
    CasRoutedAccess.debugGatewayEnsurer = (_, _) async {
      gatewayCalls++;
      throw DioException.connectionError(
        requestOptions: RequestOptions(
          path: 'https://webvpn.zjxu.edu.cn/login',
        ),
        reason: 'fixture gateway offline',
      );
    };

    final route = await CasRoutedAccess.prepare(
      service: CasService.physicalTest,
      targetUrl: target,
    );
    expect(route.mode, ZhengfangMode.direct);
    expect(route.url(target), target);
    expect(probes, 2);
    expect(gatewayCalls, 1);
  });

  test(
    'CAS protocol failure is preserved and cannot trigger direct fallback',
    () async {
      const target = 'http://jkjy.zjxu.edu.cn/weixin/main.jsp';
      var probes = 0;
      ConnectModeResolver.instance.directVerdictChecker = (_) async {
        probes++;
        return RouteVerdict.webVpnRedirected;
      };
      final malformed = CasProtocolException('fixture malformed redirect');
      CasRoutedAccess.debugGatewayEnsurer = (_, _) async => throw malformed;
      await expectLater(
        CasRoutedAccess.prepare(targetUrl: target),
        throwsA(same(malformed)),
      );
      expect(probes, 1);
    },
  );

  test(
    'WebVPN login bounce is a gateway failure without expiring CAS',
    () async {
      CasRoutedAccess.debugGatewayEnsurer = null;
      final adapter = MockHttpClientAdapter()
        ..registerText(
          'GET',
          Uri.parse(CasService.webVpnGateway.serviceUrl).path,
          '<html><form id="fm1"></form></html>',
          statusCode: 503,
        );
      await DioClient.instance.ensureInitialized();
      DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;
      await expectLater(
        CasRoutedAccess.ensureGateway(null, null),
        throwsA(
          isA<RouteFailure>().having(
            (error) => error.reason,
            'reason',
            RouteFailureReason.webVpnGatewayFailed,
          ),
        ),
      );
      expect(UnifiedAuthService.instance.isLoggedIn, isTrue);
    },
  );

  test('gateway preparation preserves an explicit CAS expiry', () async {
    CasRoutedAccess.debugGatewayEnsurer = (_, _) async =>
        throw const CasAuthExpiredException();

    await expectLater(
      CasRoutedAccess.ensureGateway(null, null),
      throwsA(isA<CasAuthExpiredException>()),
    );
  });

  test('API 与 WebView 等同一次完整兑换，回调只发送一次', () async {
    const service = CasService.librarySso;
    const target = 'https://libapp.zjxu.edu.cn/library';
    final enteredCallback = Completer<void>();
    final finishCallback = Completer<ResponseBody>();
    final adapter = MockHttpClientAdapter()
      ..registerText(
        'GET',
        '/cas/login',
        '',
        statusCode: 302,
        headers: {
          'location': ['${service.serviceUrl}?ticket=ST-fake'],
        },
      )
      ..register('GET', Uri.parse(service.serviceUrl).path, (options) {
        enteredCallback.complete();
        return finishCallback.future;
      });
    UnifiedAuthService.instance.debugSessionValidator = null;
    await DioClient.instance.ensureInitialized();
    DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;

    final webView = CasSession.ensure(
      service.serviceUrl,
      syncWebViewCookies: false,
    );
    final api = CasRoutedAccess.prepare(service: service, targetUrl: target);
    var webViewReady = false;
    unawaited(webView.then((_) => webViewReady = true));
    await enteredCallback.future;
    await Future<void>.delayed(Duration.zero);
    expect(webViewReady, isFalse);
    finishCallback.complete(
      ResponseBody.fromString(
        'ready',
        200,
        headers: {
          'set-cookie': ['business_session=fake; Path=/; HttpOnly'],
        },
      ),
    );

    expect(await webView, CasSessionStatus.active);
    expect((await api).url(target), target);
    expect(adapter.requestLog, [
      'GET /cas/login',
      'GET ${Uri.parse(service.serviceUrl).path}',
    ]);
  });

  test('CAS 票据只能发往已注册的 origin 和回调路径', () async {
    final service = Uri.parse(CasService.librarySso.serviceUrl);
    var sinkHits = 0;
    final adapter = MockHttpClientAdapter();
    for (final path in [service.path, '/sink']) {
      adapter.register('GET', path, (_) async {
        sinkHits++;
        return ResponseBody.fromString('unexpected destination', 200);
      });
    }
    UnifiedAuthService.instance.debugSessionValidator = null;
    await DioClient.instance.ensureInitialized();
    DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;

    final redirects = [
      service.replace(host: 'sink.invalid'),
      service.replace(path: '/sink'),
      service.replace(port: 8443),
      service.replace(scheme: 'http'),
      service.replace(userInfo: 'sink'),
      Uri.https('webvpn.zjxu.edu.cn', '/https/unrelated/sink'),
    ];
    for (final sink in redirects) {
      adapter.registerText(
        'GET',
        '/cas/login',
        '',
        statusCode: 302,
        headers: {
          'location': [
            sink.replace(queryParameters: {'ticket': 'ST-fake'}).toString(),
          ],
        },
      );
      expect(
        await CasSession.ensure(service.toString()),
        CasSessionStatus.unknown,
      );
    }
    expect(sinkHits, 0);
    expect(adapter.requestLog, List.filled(redirects.length, 'GET /cas/login'));
  });

  test('允许注册的旧 HTTP 回调和由网关映射生成的精确回调', () async {
    const service = CasService.physicalTest;
    final expected = Uri.parse(service.serviceUrl);
    final wrapped = Uri.parse(
      const CasRoute(ZhengfangMode.webVpn).url(service.serviceUrl),
    );
    final adapter = MockHttpClientAdapter();
    UnifiedAuthService.instance.debugSessionValidator = null;
    await DioClient.instance.ensureInitialized();
    DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;

    for (final callback in [expected, wrapped]) {
      adapter.registerText(
        'GET',
        '/cas/login',
        '',
        statusCode: 302,
        headers: {
          'location': [
            callback.replace(queryParameters: {'ticket': 'ST-fake'}).toString(),
          ],
        },
      );
      adapter.register('GET', callback.path, (options) async {
        expect(options.uri.origin, callback.origin);
        return ResponseBody.fromString(
          'ready',
          200,
          headers: {
            'set-cookie': ['business_session=fake; Path=/; HttpOnly'],
          },
        );
      });
      expect(
        await CasSession.ensure(service.serviceUrl, syncWebViewCookies: false),
        CasSessionStatus.active,
      );
    }
  });

  test('可达或只有废弃 Cookie 的回调不能证明业务会话', () async {
    const service = CasService.librarySso;
    final callback = Uri.parse(service.serviceUrl).path;
    final adapter = MockHttpClientAdapter()
      ..registerText(
        'GET',
        '/cas/login',
        '',
        statusCode: 302,
        headers: {
          'location': ['${service.serviceUrl}?ticket=ST-fake'],
        },
      )
      ..registerText('GET', callback, 'maintenance');
    UnifiedAuthService.instance.debugSessionValidator = null;
    await DioClient.instance.ensureInitialized();
    DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;

    expect(
      await CasSession.ensure(service.serviceUrl),
      CasSessionStatus.unknown,
    );
    adapter.registerText(
      'GET',
      callback,
      '',
      statusCode: 204,
      headers: {
        'set-cookie': ['business_session=discarded; Max-Age=0; Path=/'],
      },
    );
    expect(
      await CasSession.ensure(service.serviceUrl),
      CasSessionStatus.unknown,
    );
    expect(UnifiedAuthService.instance.isLoggedIn, isTrue);
  });

  test('网关并发准备共享兑换，忽略网关记忆的旧业务票据', () async {
    CasRoutedAccess.debugGatewayEnsurer = null;
    final callbackStarted = Completer<void>();
    final callbackResponse = Completer<ResponseBody>();
    final service = Uri.parse(CasService.webVpnGateway.serviceUrl);
    final casLogin = Uri.https('newca.zjxu.edu.cn', '/cas/login', {
      'service': service.toString(),
    });
    final adapter = MockHttpClientAdapter()
      ..register('GET', service.path, (request) async {
        if (request.uri.queryParameters['ticket'] != null) {
          callbackStarted.complete();
          return callbackResponse.future;
        }
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': [casLogin.toString()],
          },
        );
      })
      ..registerText(
        'GET',
        '/cas/login',
        '',
        statusCode: 302,
        headers: {
          'location': ['${service.toString()}&ticket=ST-gateway-fake'],
        },
      );
    await DioClient.instance.ensureInitialized();
    DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;

    final token = CancelToken();
    final first = CasRoutedAccess.ensureGateway(token, null);
    final second = CasRoutedAccess.ensureGateway(null, null);
    final cancelled = expectLater(first, throwsA(isA<DioException>()));
    await callbackStarted.future;
    await Future<void>.delayed(Duration.zero);
    token.cancel();
    await cancelled;
    callbackResponse.complete(
      ResponseBody.fromString(
        '',
        302,
        headers: {
          'set-cookie': ['wengine_vpn_ticket=fake; Path=/; Secure'],
          'location': [
            'https://webvpn.zjxu.edu.cn/http/example/entry?ticket=ST-old-fake',
          ],
        },
      ),
    );
    await second;

    expect(adapter.requestLog, [
      'GET ${service.path}',
      'GET /cas/login',
      'GET ${service.path}',
    ]);
  });

  test('网关兑换拒绝 CAS 把网关票据重定向到其他 origin', () async {
    CasRoutedAccess.debugGatewayEnsurer = null;
    final gateway = Uri.parse(CasService.webVpnGateway.serviceUrl);
    final casLogin = Uri.https('newca.zjxu.edu.cn', '/cas/login', {
      'service': gateway.toString(),
    });
    var sinkHits = 0;
    final adapter = MockHttpClientAdapter()
      ..register('GET', gateway.path, (request) async {
        if (request.uri.host != gateway.host) {
          sinkHits++;
          return ResponseBody.fromString('unexpected destination', 200);
        }
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': [casLogin.toString()],
          },
        );
      })
      ..registerText(
        'GET',
        '/cas/login',
        '',
        statusCode: 302,
        headers: {
          'location': [
            'https://sink.invalid/login?cas_login=true&ticket=ST-fake',
          ],
        },
      );
    await DioClient.instance.ensureInitialized();
    DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;

    await expectLater(
      CasRoutedAccess.ensureGateway(null, null),
      throwsA(isA<CasProtocolException>()),
    );
    expect(sinkHits, 0);
    expect(adapter.requestLog, ['GET ${gateway.path}', 'GET /cas/login']);
  });

  test('兑换回调失败或重定向回同一票据时拒绝就绪', () async {
    const service = CasService.librarySso;
    final callback = Uri.parse(service.serviceUrl).path;
    final ticketUrl = '${service.serviceUrl}?ticket=ST-fake';
    final adapter = MockHttpClientAdapter()
      ..registerText(
        'GET',
        '/cas/login',
        '',
        statusCode: 302,
        headers: {
          'location': [ticketUrl],
        },
      )
      ..registerText('GET', callback, 'downstream error', statusCode: 500);
    UnifiedAuthService.instance.debugSessionValidator = null;
    await DioClient.instance.ensureInitialized();
    DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;

    expect(
      await CasSession.ensure(service.serviceUrl),
      CasSessionStatus.unknown,
    );
    adapter.registerText(
      'GET',
      callback,
      '',
      statusCode: 302,
      headers: {
        'location': [ticketUrl],
      },
    );
    expect(
      await CasSession.ensure(service.serviceUrl),
      CasSessionStatus.unknown,
    );
    expect(adapter.requestLog, [
      'GET /cas/login',
      'GET $callback',
      'GET /cas/login',
      'GET $callback',
    ]);
    expect(UnifiedAuthService.instance.isLoggedIn, isTrue);
  });

  test('持久 epoch 或网络代次变化后拒绝旧兑换并开启新 flight', () async {
    final auth = UnifiedAuthService.instance;
    final store = AuthSessionPersistence.instance;
    final controller = CampusNetworkController.instance;
    addTearDown(controller.debugReset);
    const domain = CredentialSessionDomain.unified;
    for (final changeEpoch in [true, false]) {
      final firstStarted = Completer<void>();
      final firstResult = Completer<bool>();
      var validations = 0;
      auth.debugSessionValidator = (_) {
        if (++validations == 1) {
          firstStarted.complete();
          return firstResult.future;
        }
        return Future.value(true);
      };
      Future<CasSessionStatus> ensure() => CasSession.ensure(
        CasService.ydd.serviceUrl,
        syncWebViewCookies: false,
        restoreFromStore: false,
      );

      final oldFlight = ensure();
      await firstStarted.future;
      if (changeEpoch) {
        await store.commit(
          domain,
          account: auth.verifiedAccount!,
          expectedEpoch: await store.readEpoch(domain),
        );
      } else {
        controller.debugApplySnapshot(
          CampusNetworkSnapshot.fromMap({
            'generation': controller.generation + 1,
            'hasPhysicalNetwork': true,
          }),
          notifyRateLimiter: false,
        );
      }
      final oldResult = changeEpoch
          ? expectLater(oldFlight, completion(CasSessionStatus.unknown))
          : expectLater(oldFlight, throwsA(isA<NetworkEpochChanged>()));
      expect(await ensure(), CasSessionStatus.active);
      firstResult.complete(true);
      await oldResult;
      expect(validations, 2);
    }
  });
}
