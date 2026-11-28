import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/auth/cas_auth_broker.dart';
import 'package:jxu_campus_hub/core/auth/cas_routed_access.dart';
import 'package:jxu_campus_hub/core/auth/connect_mode_resolver.dart';
import 'package:jxu_campus_hub/core/auth/unified_auth.dart';
import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/core/network/dio_client.dart';
import 'package:jxu_campus_hub/core/network/route_failure.dart';

import '../../helpers/mock_http_client_adapter.dart';
import '../../helpers/test_setup.dart';

void main() {
  late int gatewayCalls;

  setUp(() async {
    await resetTestEnvironment();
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

  test('网关失败只重探一次，直连确认可用后返回直连路由', () async {
    const target = 'http://jkjy.zjxu.edu.cn/weixin/main.jsp';
    var probes = 0;
    ConnectModeResolver.instance.directVerdictChecker = (_) async =>
        ++probes == 1 ? RouteVerdict.webVpnRedirected : RouteVerdict.direct;
    CasRoutedAccess.debugGatewayEnsurer = (_, _) async {
      gatewayCalls++;
      throw TimeoutException('mock gateway timeout');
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

  test('网关失败且直连仍被改道时保留网关错误', () async {
    const target = 'http://jkjy.zjxu.edu.cn/weixin/main.jsp';
    ConnectModeResolver.instance.directVerdictChecker = (_) async =>
        RouteVerdict.webVpnRedirected;
    CasRoutedAccess.debugGatewayEnsurer = (_, _) async =>
        throw StateError('mock malformed redirect');
    await expectLater(
      CasRoutedAccess.prepare(
        service: CasService.physicalTest,
        targetUrl: target,
      ),
      throwsA(
        isA<RouteFailure>().having(
          (error) => error.reason,
          'reason',
          RouteFailureReason.webVpnGatewayFailed,
        ),
      ),
    );
  });

  group('ensureGateway real CasAuthBroker flow', () {
    const proxiedCasPath =
        '/http/77726476706e69737468656265737421fef2569f267e725a661dc7a99c406d362a/cas/login';
    const rememberedBizPath =
        '/http/77726476706e69737468656265737421fafc4b85692a62486b468ca88d1b203b/weixin/login.jsp?ticket=ST-stale';

    setUp(() {
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => Directory.systemTemp.path,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    });

    test('completes CAS exchange across /http/.../cas/login then stops before remembered business redirect', () async {
      CasRoutedAccess.debugGatewayEnsurer = null;
      await DioClient.instance.ensureInitialized();
      final adapter = MockHttpClientAdapter();
      DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;

      adapter.register('GET', '/login', (options) async {
        final ticket = options.uri.queryParameters['ticket'];
        if (ticket == null) {
          return ResponseBody.fromString(
            '',
            302,
            headers: {
              'location': [
                '$proxiedCasPath?service=https%3A%2F%2Fwebvpn.zjxu.edu.cn%2Flogin%3Fcas_login%3Dtrue',
              ],
            },
          );
        }
        expect(ticket, 'ST-gateway');
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'set-cookie': [
              'wengine_vpn_ticketwebvpn_zjxu_edu_cn=vpn-ready; Path=/; HttpOnly',
            ],
            'location': [rememberedBizPath],
          },
        );
      });
      adapter.register('GET', '/cas/login', (options) async {
        expect(options.uri.host, 'newca.zjxu.edu.cn');
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': [
              'https://webvpn.zjxu.edu.cn/login?cas_login=true&ticket=ST-gateway',
            ],
          },
        );
      });

      await CasRoutedAccess.ensureGateway(null, null);

      expect(adapter.requestLog, [
        'GET /login',
        'GET /cas/login',
        'GET /login',
      ]);
      final cookies = await DioClient.instance.unifiedAuthCookieJar
          .loadForRequest(Uri.parse('https://webvpn.zjxu.edu.cn/'));
      expect(
        cookies.any(
          (c) =>
              c.name == 'wengine_vpn_ticketwebvpn_zjxu_edu_cn' &&
              c.value == 'vpn-ready',
        ),
        isTrue,
      );
    });

    test('throws CasAuthExpiredException when newca CAS login form is returned', () async {
      CasRoutedAccess.debugGatewayEnsurer = null;
      await DioClient.instance.ensureInitialized();
      final adapter = MockHttpClientAdapter()
        ..registerText(
          'GET',
          '/login',
          '',
          statusCode: 302,
          headers: {
            'location': [
              '$proxiedCasPath?service=https%3A%2F%2Fwebvpn.zjxu.edu.cn%2Flogin%3Fcas_login%3Dtrue',
            ],
          },
        )
        ..registerText('GET', '/cas/login', '<form id="fm1"></form>');
      DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;

      await expectLater(
        CasRoutedAccess.ensureGateway(null, null),
        throwsA(isA<CasAuthExpiredException>()),
      );
      expect(adapter.requestLog, ['GET /login', 'GET /cas/login']);
    });
  });
}
