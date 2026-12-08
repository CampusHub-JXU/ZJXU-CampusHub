import 'dart:async';
import 'dart:io' as io;

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/auth/academic_auth_guard.dart';
import 'package:jxu_campus_hub/core/auth/academic_cas_sso_adapter.dart';
import 'package:jxu_campus_hub/core/auth/auth_session_persistence.dart';
import 'package:jxu_campus_hub/core/auth/cas_auth_broker.dart';
import 'package:jxu_campus_hub/core/auth/cas_routed_access.dart';
import 'package:jxu_campus_hub/core/auth/connect_mode_resolver.dart';
import 'package:jxu_campus_hub/core/auth/credential_store.dart';
import 'package:jxu_campus_hub/core/auth/unified_auth.dart';
import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/core/network/dio_client.dart';
import 'package:jxu_campus_hub/core/network/route_failure.dart';
import 'package:jxu_campus_hub/core/network/webvpn_compat.dart';

import '../../helpers/mock_http_client_adapter.dart';
import '../../helpers/test_setup.dart';

void main() {
  setUp(() async {
    await resetTestEnvironment();
    DioClient.instance.debugCookieDirectoryPathProvider = (folder) async =>
        'test-cookies-ws1/$folder';
    AcademicAuthGuard.clearRouteStickiness();
    AcademicAuthGuard.debugNow = DateTime.now;
    AcademicCasSsoAdapter.instance.debugReset();
    UnifiedAuthService.instance.debugSetSession(
      active: true,
      account: '2025000001',
    );
    UnifiedAuthService.instance.debugSessionValidator = null;
    ConnectModeResolver.instance.targetDirectReachabilityChecker = (_) async =>
        true;
    ConnectModeResolver.instance.webVpnReachabilityChecker = () async => true;
    CasRoutedAccess.debugGatewayEnsurer = null;
  });

  tearDown(() {
    AcademicAuthGuard.clearRouteStickiness();
    AcademicAuthGuard.debugNow = DateTime.now;
    AcademicCasSsoAdapter.instance.debugReset();
    CasRoutedAccess.debugGatewayEnsurer = null;
    DioClient.instance.debugReset();
  });

  test('(a) concurrent academic queries share route and SSO but return their own data', () async {
    const owner = '2025000001';
    final client = DioClient.instance;
    await client.ensureInitialized();
    ZhengfangAuth.instance.debugSetSession(active: true, studentId: owner);
    final epoch = await AuthSessionPersistence.instance.readEpoch(
      CredentialSessionDomain.academic,
    );
    await AuthSessionPersistence.instance.commit(
      CredentialSessionDomain.academic,
      account: owner,
      expectedEpoch: epoch,
    );

    var now = DateTime(2026, 12, 7, 10, 0, 0);
    AcademicAuthGuard.debugNow = () => now;
    var generation = 0;
    AcademicCasSsoAdapter.instance.networkGenerationProvider = () => generation;

    const callback = 'https://jwzx.zjxu.edu.cn/jwglxt/zfssologin';
    final proxy = Uri.parse(WebVpnCompat.instance.buildProxyUrl(callback));
    CasRoutedAccess.debugGatewayEnsurer = (_, _) async {
      await client.unifiedAuthCookieJar.saveFromResponse(proxy, [
        io.Cookie('gateway', 'active')..path = '/',
      ]);
    };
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
      ..registerText(
        'GET',
        '/cas/login',
        '',
        statusCode: 302,
        headers: {
          'location': ['$callback?verify=v1&userName=$owner'],
        },
      )
      ..registerText(
        'GET',
        proxy.path,
        '<input id="xh" value="$owner"><a href="/xtgl/index_initMenu.html">',
      );

    var directHits = 0;
    var webVpnHits = 0;
    var directStillRedirects = true;
    Future<Response<String>> query(ZhengfangMode mode) async {
      if (mode == ZhengfangMode.direct) {
        directHits++;
        return Response(
          requestOptions: RequestOptions(
            path: 'https://jwzx.zjxu.edu.cn/jwglxt/xsxy/xsxyqk_cxXsxyqk.html',
          ),
          statusCode: directStillRedirects ? 302 : 200,
          headers: directStillRedirects
              ? Headers.fromMap({
                  'location': [
                    WebVpnCompat.instance.buildProxyUrl(
                      'https://jwzx.zjxu.edu.cn/jwglxt/xsxy/xsxyqk_cxXsxyqk.html',
                    ),
                  ],
                })
              : Headers(),
        );
      }
      webVpnHits++;
      return Response(
        requestOptions: RequestOptions(
          path: WebVpnCompat.instance.buildProxyUrl(
            'https://jwzx.zjxu.edu.cn/jwglxt/xsxy/xsxyqk_cxXsxyqk.html',
          ),
        ),
        statusCode: 200,
        data: 'ok',
      );
    }

    final directStarted = Completer<void>();
    final allowRedirect = Completer<void>();
    final batch = List.generate(
      6,
      (i) => AcademicAuthGuard.queryDirectFirst<String>((mode) async {
        if (mode == ZhengfangMode.direct) {
          if (!directStarted.isCompleted) directStarted.complete();
          await allowRedirect.future;
        }
        final response = await query(mode);
        if (mode == ZhengfangMode.webVpn) response.data = 'query-$i';
        return response;
      }, StateError('expired')),
    );
    await directStarted.future;
    allowRedirect.complete();
    expect(
      (await Future.wait(batch)).map((r) => r.data),
      List.generate(6, (i) => 'query-$i'),
    );
    expect(
      (client.unifiedAuthDio.httpClientAdapter as MockHttpClientAdapter)
          .requestLog
          .where((r) => r == 'GET /cas/login'),
      hasLength(1),
    );

    expect(directHits, 1, reason: '同一网络代次和 TTL 内应跳过重复直连请求');
    expect(webVpnHits, 6);

    // TTL 过期后应恢复直连探测；若直连恢复可达，不再继续走 WebVPN。
    now = now.add(const Duration(minutes: 4));
    directStillRedirects = false;
    await AcademicAuthGuard.guardRoutedQuery(
      owner: owner,
      request: query,
      authExpiredException: StateError('expired'),
    );
    expect(directHits, 2);
    expect(webVpnHits, 6);

    // 重新触发粘性后，网络代次切换应立即清除粘性并恢复直连优先。
    directStillRedirects = true;
    await AcademicAuthGuard.guardRoutedQuery(
      owner: owner,
      request: query,
      authExpiredException: StateError('expired'),
    );
    expect(directHits, 3);
    expect(webVpnHits, 7);

    generation = 1;
    directStillRedirects = false;
    await AcademicAuthGuard.guardRoutedQuery(
      owner: owner,
      request: query,
      authExpiredException: StateError('expired'),
    );
    expect(directHits, 4);
    expect(webVpnHits, 7);
  });

  for (final status in [429, 503, null]) {
    test(
      'queued academic reads share the first route failure ($status)',
      () async {
        var sends = 0;
        final release = Completer<void>();
        Future<int?> query() async {
          try {
            final response = await AcademicAuthGuard.queryDirectFirst<String>((
              _,
            ) async {
              sends++;
              await release.future;
              final options = RequestOptions(
                path: 'https://jwzx.zjxu.edu.cn/jwglxt/',
              );
              if (status == null) {
                throw DioException.connectionTimeout(
                  timeout: Duration.zero,
                  requestOptions: options,
                );
              }
              return Response<String>(
                requestOptions: options,
                statusCode: status,
              );
            }, StateError('expired'));
            return response.statusCode;
          } on RouteFailure {
            return -1;
          } on DioException {
            return null;
          }
        }

        final reads = List.generate(12, (_) => query());
        release.complete();
        final results = await Future.wait(reads);
        expect(sends, 1);
        expect(results.first, status);
        expect(results.skip(1), everyElement(-1));
      },
    );
  }

  test(
    '(b) 100 concurrent CasSession.ensure requests share 1 CAS exchange',
    () async {
      await DioClient.instance.ensureInitialized();
      const service = CasService.librarySso;
      final callbackPath = Uri.parse(service.serviceUrl).path;
      final casStarted = Completer<void>();
      final gate = Completer<void>();
      var casHits = 0;
      var callbackHits = 0;

      final adapter = MockHttpClientAdapter()
        ..register('GET', '/cas/login', (request) async {
          casHits++;
          if (!casStarted.isCompleted) casStarted.complete();
          await gate.future;
          return ResponseBody.fromString(
            '',
            302,
            headers: {
              'location': ['${service.serviceUrl}?ticket=ST-concurrent-1'],
            },
          );
        })
        ..register('GET', callbackPath, (request) async {
          callbackHits++;
          return ResponseBody.fromString(
            'ok',
            200,
            headers: {
              'set-cookie': ['LIB_SESSION=ready; Path=/; HttpOnly'],
            },
          );
        });
      DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;

      final futures = List.generate(
        100,
        (_) => CasSession.ensure(
          service.serviceUrl,
          restoreFromStore: false,
          syncWebViewCookies: false,
        ),
      );
      await casStarted.future;
      expect(casHits, 1);
      gate.complete();

      final results = await Future.wait(futures);
      expect(results, everyElement(CasSessionStatus.active));
      expect(casHits, 1);
      expect(callbackHits, 1);
    },
  );

  test('(c) physicalTest and changxing validate their own CAS service directly without ydd', () async {
    await DioClient.instance.ensureInitialized();
    final requestedServices = <String>[];

    final adapter = MockHttpClientAdapter()
      ..register('GET', '/cas/login', (request) async {
        final service = request.uri.queryParameters['service']!;
        requestedServices.add(service);
        if (service == CasService.ydd.serviceUrl) {
          return ResponseBody.fromString('ydd must not be required', 500);
        }
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': ['$service?ticket=ST-$service'],
          },
        );
      })
      ..register('GET', '/weixin/login.jsp', (request) async {
        return ResponseBody.fromString(
          'ok',
          200,
          headers: {
            'set-cookie': ['JSESSIONID=pt-1; Path=/; HttpOnly'],
          },
        );
      })
      ..register('GET', '/api/wap/cas_login_back', (request) async {
        return ResponseBody.fromString(
          'ok',
          200,
          headers: {
            'set-cookie': ['ZHX_SESSION=cx-1; Path=/; HttpOnly'],
          },
        );
      });
    DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;

    await CasRoutedAccess.prepare(
      service: CasService.physicalTest,
      targetUrl: 'http://jkjy.zjxu.edu.cn/weixin/main.jsp',
    );
    await CasRoutedAccess.prepare(
      service: CasService.changxing,
      targetUrl: 'http://zhx.zjxu.edu.cn:8443/api/cas_wap_login',
    );
    expect(requestedServices, isEmpty);

    await CasRoutedAccess.recover(
      const CasRoute(ZhengfangMode.direct),
      service: CasService.physicalTest,
    );
    expect(requestedServices, [CasService.physicalTest.serviceUrl]);
    expect(requestedServices, isNot(contains(CasService.ydd.serviceUrl)));
  });

  test(
    'CAS Retry-After blocks sequential exchanges across different services',
    () async {
      await DioClient.instance.ensureInitialized();
      final adapter = MockHttpClientAdapter()
        ..registerText(
          'GET',
          '/cas/login',
          '',
          statusCode: 429,
          headers: {
            'retry-after': ['30'],
          },
        );
      DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;

      for (final service in [CasService.ydd, CasService.campusCardStatus]) {
        final result = await CasSession.ensureDetailed(
          service.serviceUrl,
          restoreFromStore: false,
          syncWebViewCookies: false,
        );
        expect(result.status, CasSessionStatus.unknown);
        expect(
          result.error,
          isA<AuthRateLimitException>().having(
            (error) => error.serverRateLimited,
            'server rate limited',
            true,
          ),
        );
      }
      expect(adapter.requestLog, ['GET /cas/login']);
      expect(UnifiedAuthService.instance.isLoggedIn, isTrue);
    },
  );

  group(
    '(d) MobileHall SSO (casClient/login/ydd -> ssoLogin.html, WebVPN, 403)',
    () {
      test(
        'direct ssoLogin.html is handed to WebView without an HTTP replay',
        () async {
          await DioClient.instance.ensureInitialized();
          final adapter = MockHttpClientAdapter()
            ..registerText(
              'GET',
              '/cas/login',
              '',
              statusCode: 302,
              headers: {
                'location': ['${CasService.ydd.serviceUrl}?ticket=ST-ydd-1'],
              },
            )
            ..registerText(
              'GET',
              '/casClient/login/ydd',
              '',
              statusCode: 302,
              headers: {
                'location': [
                  'https://mobilehall.zjxu.edu.cn/mportal/start/ssoLogin.html'
                      '?username=fixture&sysDate=20261207&verify=fixture-proof&services=ydd',
                ],
              },
            )
            ..registerText(
              'GET',
              '/mportal/start/ssoLogin.html',
              '<html><body>mobilehall spa</body></html>',
              statusCode: 200,
            );
          DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;

          final result = await CasSession.ensureDetailed(
            CasService.ydd.serviceUrl,
            restoreFromStore: false,
            syncWebViewCookies: false,
          );
          expect(result.status, CasSessionStatus.unknown);
          expect(result.error, isA<MobileHallWebViewSsoRequiredException>());
          expect(adapter.requestLog, [
            'GET /cas/login',
            'GET /casClient/login/ydd',
          ]);
        },
      );

      test(
        'WebVPN-wrapped SSO remains a WebView handoff before the root 403',
        () async {
          await DioClient.instance.ensureInitialized();
          final wrappedSso = WebVpnCompat.instance.buildProxyUrl(
            'https://mobilehall.zjxu.edu.cn/mportal/start/ssoLogin.html?username=fixture&sysDate=20261207&verify=fixture-proof&services=ydd&device=android',
          );
          final wrappedRoot = WebVpnCompat.instance.buildProxyUrl(
            'https://mobilehall.zjxu.edu.cn/',
          );
          final adapter = MockHttpClientAdapter()
            ..registerText(
              'GET',
              '/cas/login',
              '',
              statusCode: 302,
              headers: {
                'location': ['${CasService.ydd.serviceUrl}?ticket=ST-ydd-2'],
              },
            )
            ..registerText(
              'GET',
              '/casClient/login/ydd',
              '',
              statusCode: 302,
              headers: {
                'location': [wrappedSso],
              },
            )
            ..registerText(
              'GET',
              Uri.parse(wrappedSso).path,
              '',
              statusCode: 302,
              headers: {
                'location': [wrappedRoot],
              },
            )
            ..registerText(
              'GET',
              Uri.parse(wrappedRoot).path,
              'Forbidden',
              statusCode: 403,
            );
          DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;

          final result = await CasSession.ensureDetailed(
            CasService.ydd.serviceUrl,
            restoreFromStore: false,
            syncWebViewCookies: false,
          );
          expect(result.status, CasSessionStatus.unknown);
          expect(result.error, isA<MobileHallWebViewSsoRequiredException>());
        },
      );

      test(
        'CAS callback cookie and root 403 do not activate a business session',
        () async {
          await DioClient.instance.ensureInitialized();
          final adapter = MockHttpClientAdapter()
            ..registerText(
              'GET',
              '/cas/login',
              '',
              statusCode: 302,
              headers: {
                'location': ['${CasService.ydd.serviceUrl}?ticket=ST-ydd-3'],
              },
            )
            ..register(
              'GET',
              '/casClient/login/ydd',
              (_) async => ResponseBody.fromString(
                '',
                302,
                headers: {
                  'set-cookie': ['YDD_SESSION=ok; Path=/; HttpOnly'],
                  'location': ['https://mobilehall.zjxu.edu.cn/'],
                },
              ),
            )
            ..registerText('GET', '/', 'Forbidden', statusCode: 403);
          DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;

          final result = await CasSession.ensureDetailed(
            CasService.ydd.serviceUrl,
            restoreFromStore: false,
            syncWebViewCookies: false,
          );
          expect(result.status, CasSessionStatus.unknown);
          expect(
            result.error,
            isA<DioException>().having(
              (error) => error.response?.statusCode,
              'status',
              403,
            ),
          );
        },
      );

      test(
        'MobileHall static index 200 and cookies do not imply an API session',
        () async {
          await DioClient.instance.ensureInitialized();
          final adapter = MockHttpClientAdapter()
            ..registerText(
              'GET',
              '/cas/login',
              '',
              statusCode: 302,
              headers: {
                'location': ['${CasService.ydd.serviceUrl}?ticket=ST-static'],
              },
            )
            ..registerText(
              'GET',
              '/casClient/login/ydd',
              '',
              statusCode: 302,
              headers: {
                'location': [
                  'https://mobilehall.zjxu.edu.cn/mportal/start/index.html',
                ],
              },
            )
            ..registerText(
              'GET',
              '/mportal/start/index.html',
              '<html>SPA shell</html>',
              headers: {
                'set-cookie': ['portalPreference=fixture; Path=/; Secure'],
              },
            );
          DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;

          final result = await CasSession.ensureDetailed(
            CasService.ydd.serviceUrl,
            restoreFromStore: false,
            syncWebViewCookies: false,
          );
          expect(result.status, CasSessionStatus.unknown);
          expect(result.error, isA<StateError>());
          expect(adapter.requestLog.last, 'GET /mportal/start/index.html');
        },
      );

      test(
        'rejects CAS login bounce and ticket replay on MobileHall flow',
        () async {
          await DioClient.instance.ensureInitialized();
          final bounceAdapter = MockHttpClientAdapter()
            ..registerText(
              'GET',
              '/cas/login',
              '',
              statusCode: 302,
              headers: {
                'location': ['${CasService.ydd.serviceUrl}?ticket=ST-ydd-4'],
              },
            )
            ..registerText(
              'GET',
              '/casClient/login/ydd',
              '',
              statusCode: 302,
              headers: {
                'location': ['https://newca.zjxu.edu.cn/cas/login?service=x'],
              },
            );
          DioClient.instance.unifiedAuthDio.httpClientAdapter = bounceAdapter;

          final bounced = await CasSession.ensureDetailed(
            CasService.ydd.serviceUrl,
            restoreFromStore: false,
            syncWebViewCookies: false,
          );
          expect(bounced.status, CasSessionStatus.unknown);
          expect(bounced.error, isA<StateError>());

          final replayAdapter = MockHttpClientAdapter()
            ..registerText(
              'GET',
              '/cas/login',
              '',
              statusCode: 302,
              headers: {
                'location': ['${CasService.ydd.serviceUrl}?ticket=ST-replay'],
              },
            )
            ..registerText(
              'GET',
              '/casClient/login/ydd',
              '',
              statusCode: 302,
              headers: {
                'location': [
                  'https://mobilehall.zjxu.edu.cn/mportal/start/ssoLogin.html'
                      '?ticket=ST-replay',
                ],
              },
            );
          DioClient.instance.unifiedAuthDio.httpClientAdapter = replayAdapter;

          final replayed = await CasSession.ensureDetailed(
            CasService.ydd.serviceUrl,
            restoreFromStore: false,
            syncWebViewCookies: false,
          );
          expect(replayed.status, CasSessionStatus.unknown);
          expect(replayed.error, isA<StateError>());
        },
      );
    },
  );

  group('(e) preserves non-Timeout exceptions instead of collapsing to TimeoutException', () {
    test(
      'CasSession.ensureDetailed and CasRoutedAccess preserve StateError',
      () async {
        await DioClient.instance.ensureInitialized();
        final adapter = MockHttpClientAdapter()
          ..registerText(
            'GET',
            '/cas/login',
            '',
            statusCode: 302,
            headers: {
              'location': ['https://evil.invalid/callback?ticket=ST-bad'],
            },
          );
        DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;

        final detailed = await CasSession.ensureDetailed(
          CasService.librarySso.serviceUrl,
          restoreFromStore: false,
          syncWebViewCookies: false,
        );
        expect(detailed.status, CasSessionStatus.unknown);
        expect(detailed.error, isA<StateError>());
        expect(detailed.stage, 'service_exchange');

        await expectLater(
          CasRoutedAccess.recover(
            const CasRoute(ZhengfangMode.direct),
            service: CasService.librarySso,
          ),
          throwsA(isA<StateError>()),
        );
      },
    );

    test('CasSession.ensureDetailed and CasRoutedAccess preserve AuthRateLimitException and FormatException', () async {
      UnifiedAuthService.instance.debugSessionValidator = (_) async =>
          throw AuthRateLimitException(
            remaining: const Duration(seconds: 30),
            reason: 'test_rate_limit',
            attempt: 2,
            circuitOpen: false,
          );

      final rlResult = await CasSession.ensureDetailed(
        CasService.librarySso.serviceUrl,
        restoreFromStore: false,
        syncWebViewCookies: false,
      );
      expect(rlResult.status, CasSessionStatus.unknown);
      expect(rlResult.error, isA<AuthRateLimitException>());

      await expectLater(
        CasRoutedAccess.prepare(
          service: CasService.librarySso,
          targetUrl: 'https://libapp.zjxu.edu.cn/home',
        ),
        throwsA(isA<AuthRateLimitException>()),
      );

      UnifiedAuthService.instance.debugSessionValidator = (_) async =>
          throw const FormatException('bad payload');

      final fmtResult = await CasSession.ensureDetailed(
        CasService.librarySso.serviceUrl,
        restoreFromStore: false,
        syncWebViewCookies: false,
      );
      expect(fmtResult.status, CasSessionStatus.unknown);
      expect(fmtResult.error, isA<FormatException>());

      await expectLater(
        CasRoutedAccess.prepare(
          service: CasService.librarySso,
          targetUrl: 'https://libapp.zjxu.edu.cn/home',
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('Astra Critic H2/M2/H3/M1 regressions', () {
    test('(H2/M2) MobileHall rejects HTTP, non-default port, arbitrary ssologin.html, empty ticket, and 403 without evidence', () async {
      await DioClient.instance.ensureInitialized();
      final badTargets = <String>[
        'http://mobilehall.zjxu.edu.cn/mportal/start/ssoLogin.html?ticket=T1',
        'https://mobilehall.zjxu.edu.cn:8443/mportal/start/ssoLogin.html?ticket=T1',
        'https://mobilehall.zjxu.edu.cn/other/ssologin.html?ticket=T1',
        'https://mobilehall.zjxu.edu.cn/mportal/start/ssoLogin.html?ticket=',
        'https://mobilehall.zjxu.edu.cn/mportal/start/ssoLogin.html?token=fixture',
        'https://mobilehall.zjxu.edu.cn/mportal/start/ssoLogin.html?verify=fixture',
        'https://mobilehall.zjxu.edu.cn/mportal/start/ssoLogin.html'
            '?username=fixture&sysDate=20261207&services=ydd&verify=a&verify=b',
      ];

      for (var i = 0; i < badTargets.length; i++) {
        final target = badTargets[i];
        final adapter = MockHttpClientAdapter()
          ..registerText(
            'GET',
            '/cas/login',
            '',
            statusCode: 302,
            headers: {
              'location': [
                'https://newca.zjxu.edu.cn/casClient/login/ydd?ticket=ST-bad-$i',
              ],
            },
          )
          ..registerText(
            'GET',
            '/casClient/login/ydd',
            '',
            statusCode: 302,
            headers: {
              'location': [target],
            },
          )
          ..registerText(
            'GET',
            '/mportal/start/ssoLogin.html',
            '<html>ok</html>',
            statusCode: 200,
          )
          ..registerText(
            'GET',
            '/other/ssologin.html',
            '<html>ok</html>',
            statusCode: 200,
          );
        DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;
        final result = await CasSession.ensureDetailed(
          CasService.ydd.serviceUrl,
          restoreFromStore: false,
          syncWebViewCookies: false,
        );
        expect(result.status, CasSessionStatus.unknown);
        expect(result.error, isA<StateError>(), reason: target);
        expect(adapter.requestLog, [
          'GET /cas/login',
          'GET /casClient/login/ydd',
        ]);
      }

      // M2: 403 on mobilehall root without earlier Set-Cookie or validated handoff
      final noEvidenceAdapter = MockHttpClientAdapter()
        ..registerText(
          'GET',
          '/cas/login',
          '',
          statusCode: 302,
          headers: {
            'location': [
              'https://newca.zjxu.edu.cn/casClient/login/ydd?ticket=ST-no-ev',
            ],
          },
        )
        ..registerText(
          'GET',
          '/casClient/login/ydd',
          '',
          statusCode: 302,
          headers: {
            'location': ['https://mobilehall.zjxu.edu.cn/'],
          },
        )
        ..registerText('GET', '/', 'Forbidden', statusCode: 403);
      DioClient.instance.unifiedAuthDio.httpClientAdapter = noEvidenceAdapter;
      final noEvidence = await CasSession.ensureDetailed(
        CasService.ydd.serviceUrl,
        restoreFromStore: false,
        syncWebViewCookies: false,
      );
      expect(noEvidence.status, isNot(CasSessionStatus.active));
    });

    test('(H3) CasRoutedAccess.prepare acquires WebVPN route without pre-redeeming direct physicalTest/changxing callback', () async {
      await DioClient.instance.ensureInitialized();
      final adapter = MockHttpClientAdapter()
        ..registerText('GET', '/cas/login', 'unreachable', statusCode: 503);
      DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;
      ConnectModeResolver.instance.targetDirectReachabilityChecker = (
        _,
      ) async => false;
      ConnectModeResolver.instance.webVpnReachabilityChecker = () async => true;
      CasRoutedAccess.debugGatewayEnsurer = (cancelToken, deadline) async {};

      final route = await CasRoutedAccess.prepare(
        service: CasService.changxing,
        targetUrl: 'http://zhx.zjxu.edu.cn:8443/api/cas_wap_login',
      );
      expect(route.isWebVpn, isTrue);
      expect(adapter.requestLog, isEmpty);
    });

    test('(M1) in-flight direct->WebVPN sticky hint is not applied across network generation change', () async {
      final client = DioClient.instance;
      await client.ensureInitialized();
      const owner = '2025000001';
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: owner);
      final epoch = await AuthSessionPersistence.instance.readEpoch(
        CredentialSessionDomain.academic,
      );
      await AuthSessionPersistence.instance.commit(
        CredentialSessionDomain.academic,
        account: owner,
        expectedEpoch: epoch,
      );

      var generation = 0;
      var directHits = 0;
      final firstDirectStarted = Completer<void>();
      final allowFirstDirectToRedirect = Completer<void>();
      AcademicCasSsoAdapter.instance.networkGenerationProvider = () =>
          generation;

      const callback = 'https://jwzx.zjxu.edu.cn/jwglxt/zfssologin';
      final callbackProxy = Uri.parse(
        WebVpnCompat.instance.buildProxyUrl(callback),
      );
      CasRoutedAccess.debugGatewayEnsurer = (_, _) async {
        await client.unifiedAuthCookieJar.saveFromResponse(callbackProxy, [
          io.Cookie('gateway', 'active')..path = '/',
        ]);
      };
      client.dio.httpClientAdapter = MockHttpClientAdapter()
        ..registerText(
          'GET',
          '/jwglxt/zfssologin',
          '',
          statusCode: 302,
          headers: {
            'location': [callbackProxy.toString()],
          },
        );
      client.unifiedAuthDio.httpClientAdapter = MockHttpClientAdapter()
        ..registerText(
          'GET',
          '/cas/login',
          '',
          statusCode: 302,
          headers: {
            'location': ['$callback?verify=v1&userName=$owner'],
          },
        )
        ..registerText(
          'GET',
          callbackProxy.path,
          '<input id="xh" value="$owner"><a href="/xtgl/index_initMenu.html">',
        );

      const targetUrl =
          'https://jwzx.zjxu.edu.cn/jwglxt/xsxy/xsxyqk_cxXsxyqk.html';
      final proxyUrl = WebVpnCompat.instance.buildProxyUrl(targetUrl);

      final inFlight = AcademicAuthGuard.guardRoutedQuery<String>(
        owner: owner,
        authExpiredException: StateError('expired'),
        request: (mode) async {
          if (mode == ZhengfangMode.direct) {
            directHits++;
            if (directHits == 1) {
              firstDirectStarted.complete();
              await allowFirstDirectToRedirect.future;
              return Response<String>(
                requestOptions: RequestOptions(path: targetUrl),
                statusCode: 302,
                headers: Headers.fromMap({
                  'location': [proxyUrl],
                }),
              );
            }
          }
          return Response<String>(
            requestOptions: RequestOptions(path: targetUrl),
            statusCode: 200,
            data: 'ok',
          );
        },
      );

      await firstDirectStarted.future;
      generation = 1;
      allowFirstDirectToRedirect.complete();
      await expectLater(inFlight, throwsStateError);

      final hitsBeforeNext = directHits;
      await AcademicAuthGuard.guardRoutedQuery<String>(
        owner: owner,
        authExpiredException: StateError('expired'),
        request: (mode) async {
          if (mode == ZhengfangMode.direct) directHits++;
          return Response<String>(
            requestOptions: RequestOptions(path: targetUrl),
            statusCode: 200,
            data: 'ok',
          );
        },
      );
      expect(directHits, hitsBeforeNext + 1);
    });

    test('MobileHall ssoLogin.html with username/sysDate/verify/services requires WebView', () async {
      await DioClient.instance.ensureInitialized();
      final adapter = MockHttpClientAdapter()
        ..registerText(
          'GET',
          '/cas/login',
          '',
          statusCode: 302,
          headers: {
            'location': [
              'https://newca.zjxu.edu.cn/casClient/login/ydd?ticket=ST-ydd-verify-1',
            ],
          },
        )
        ..registerText(
          'GET',
          '/casClient/login/ydd',
          '',
          statusCode: 302,
          headers: {
            'location': [
              'https://mobilehall.zjxu.edu.cn/mportal/start/ssoLogin.html?username=2025000001&sysDate=20261207&verify=verify-hmac-123&services=ydd&device=android&key=fixture-key',
            ],
          },
        )
        ..registerText(
          'GET',
          '/mportal/start/ssoLogin.html',
          '<html>ok</html>',
        );
      DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;
      final result = await CasSession.ensureDetailed(
        CasService.ydd.serviceUrl,
        restoreFromStore: false,
        syncWebViewCookies: false,
      );
      expect(result.status, CasSessionStatus.unknown);
      expect(result.error, isA<MobileHallWebViewSsoRequiredException>());
      final handoff =
          (result.error as MobileHallWebViewSsoRequiredException).handoff;
      expect(handoff.queryParameters['device'], 'android');
      expect(handoff.queryParameters['key'], 'fixture-key');
    });
  });
}
