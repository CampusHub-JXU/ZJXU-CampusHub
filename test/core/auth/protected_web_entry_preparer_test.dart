import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/auth/auth_rate_limiter.dart';
import 'package:jxu_campus_hub/core/auth/cas_auth_broker.dart';
import 'package:jxu_campus_hub/core/auth/cas_routed_access.dart';
import 'package:jxu_campus_hub/core/auth/connect_mode_resolver.dart';
import 'package:jxu_campus_hub/core/auth/protected_web_entry_preparer.dart';
import 'package:jxu_campus_hub/core/auth/unified_auth.dart';
import 'package:jxu_campus_hub/core/network/dio_client.dart';
import 'package:jxu_campus_hub/core/network/route_gate.dart';
import 'package:jxu_campus_hub/core/network/webvpn_compat.dart';

import '../../helpers/test_setup.dart';

void main() {
  const libraryUrl = 'https://libapp.zjxu.edu.cn/';
  const hallUrl = 'https://mobilehall.zjxu.edu.cn/mportal/start/index.html';
  const webVpnRoot = '${WebVpnCompat.webVpnBase}/';
  final gatewayService = CasService.webVpnGateway.serviceUrl;
  final auth = UnifiedAuthService.instance;
  final resolver = ConnectModeResolver.instance;
  late List<String> events;

  setUp(() async {
    await resetTestEnvironment();
    DioClient.instance.debugCookieDirectoryPathProvider = (folder) async =>
        'test-cookies-protected-web-entry/$folder';
    RouteGate.instance.invalidateAll();
    events = [];
    auth.debugSetSession(active: true, account: '2025000001');
    auth.debugSyncCookiesToWebViewForUrlOverride = (url) async {
      events.add('sync $url');
    };
    resolver.targetDirectReachabilityChecker = (_) async {
      events.add('direct probe');
      return true;
    };
  });

  tearDown(() {
    CasRoutedAccess.debugGatewayEnsurer = null;
    CasAuthBroker.debugGetResourceOverride = null;
    DioClient.instance.debugReset();
  });

  test('forceWebVpn 网关失败时不回退至可达的图书馆直连地址', () async {
    CasRoutedAccess.debugGatewayEnsurer = (_, _) async {
      events.add('gateway');
      throw TimeoutException('offline');
    };

    await expectLater(
      ProtectedWebEntryPreparer.prepare(
        targetUrl: libraryUrl,
        serviceUrl: gatewayService,
        forceWebVpn: true,
        gatewayTimeoutMessage: '图书馆网关暂时无法连接',
      ),
      throwsA(
        isA<TimeoutException>().having(
          (error) => error.message,
          'message',
          '图书馆网关暂时无法连接',
        ),
      ),
    );
    expect(events, ['gateway']);
  });

  test('ensureGateway 透传原始 CasAuthExpiredException', () async {
    final expired = CasAuthExpiredException();
    CasAuthBroker.debugGetResourceOverride =
        (url, {dio, needsLogin, cancelToken, timeout, deadline}) async {
          expect(url, gatewayService);
          throw expired;
        };

    await expectLater(
      CasRoutedAccess.ensureGateway(null, null, rethrowAuthExpired: true),
      throwsA(same(expired)),
    );
  });

  test('WebVPN 网关 service 只换票一次并同步网关及代理入口 Cookie', () async {
    CasAuthBroker.debugGetResourceOverride =
        (url, {dio, needsLogin, cancelToken, timeout, deadline}) async {
          events.add(url);
          return Response<List<int>>(requestOptions: RequestOptions(path: url));
        };
    final proxyUrl = WebVpnCompat.instance.buildProxyUrl(libraryUrl);

    final url = await ProtectedWebEntryPreparer.prepare(
      targetUrl: libraryUrl,
      serviceUrl: gatewayService,
      forceWebVpn: true,
    );

    expect(url, proxyUrl);
    expect(events, [gatewayService, 'sync $webVpnRoot', 'sync $proxyUrl']);
  });

  test('直连业务换票失败后重建 WebVPN 网关并重试一次', () async {
    CasRoutedAccess.debugGatewayEnsurer = (_, _) async {
      events.add('gateway');
    };
    var serviceCalls = 0;
    auth.debugSessionValidator = (url) async {
      expect(url, CasService.ydd.serviceUrl);
      events.add('service');
      if (++serviceCalls == 1) throw StateError('直连回调链异常');
      return true;
    };
    final proxyUrl = WebVpnCompat.instance.buildProxyUrl(hallUrl);

    final url = await ProtectedWebEntryPreparer.prepare(
      targetUrl: hallUrl,
      serviceUrl: CasService.ydd.serviceUrl,
    );

    expect(url, proxyUrl);
    expect(events, [
      'direct probe',
      'service',
      'gateway',
      'service',
      'sync $webVpnRoot',
      'sync $proxyUrl',
    ]);
  });

  for (final error in [
    CasAuthExpiredException(),
    AuthRateLimitException(
      remaining: const Duration(seconds: 30),
      reason: 'test_rate_limit',
      attempt: 1,
      circuitOpen: false,
    ),
  ]) {
    test('直连业务换票抛出 ${error.runtimeType} 时原样上抛，不切换至 WebVPN', () async {
      CasRoutedAccess.debugGatewayEnsurer = (_, _) async {
        events.add('gateway');
      };
      auth.debugSessionValidator = (_) async {
        events.add('service');
        throw error;
      };

      await expectLater(
        ProtectedWebEntryPreparer.prepare(
          targetUrl: hallUrl,
          serviceUrl: CasService.ydd.serviceUrl,
        ),
        throwsA(same(error)),
      );
      expect(events, ['direct probe', 'service']);
    });
  }
}
