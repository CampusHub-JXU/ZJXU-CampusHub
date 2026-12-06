import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/auth/auth_recovery_state_store.dart';
import 'package:jxu_campus_hub/core/auth/connect_mode_resolver.dart';
import 'package:jxu_campus_hub/core/auth/unified_auth.dart';
import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/core/network/dio_client.dart';
import 'package:jxu_campus_hub/core/network/webvpn_compat.dart';
import 'package:jxu_campus_hub/shared/widgets/login_widget.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/test_setup.dart';

class _FnAdapter implements HttpClientAdapter {
  _FnAdapter(this._handler);
  final Future<ResponseBody> Function(RequestOptions options) _handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => _handler(options);

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Uint8List tinyPng() => Uint8List.fromList(const [
    0x89,
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
    0x00,
    0x00,
    0x00,
    0x0D,
    0x49,
    0x48,
    0x44,
    0x52,
    0x00,
    0x00,
    0x00,
    0x01,
    0x00,
    0x00,
    0x00,
    0x01,
    0x08,
    0x06,
    0x00,
    0x00,
    0x00,
    0x1F,
    0x15,
    0xC4,
    0x89,
    0x00,
    0x00,
    0x00,
    0x0A,
    0x49,
    0x44,
    0x41,
    0x54,
    0x78,
    0x9C,
    0x63,
    0x00,
    0x01,
    0x00,
    0x00,
    0x05,
    0x00,
    0x01,
    0x0D,
    0x0A,
    0x2D,
    0xB4,
    0x00,
    0x00,
    0x00,
    0x00,
    0x49,
    0x45,
    0x4E,
    0x44,
    0xAE,
    0x42,
    0x60,
    0x82,
  ]);

  setUp(() async {
    await resetTestEnvironment();
    DioClient.instance.debugCookieDirectoryPathProvider = (folderName) async =>
        '${Directory.systemTemp.path}${Platform.pathSeparator}$folderName/';
    await DioClient.instance.ensureInitialized();
  });

  tearDown(() {
    ZhengfangAuth.instance.debugReset();
    UnifiedAuthService.instance.debugReset();
  });

  testWidgets(
    'WebVPN 302 /login with active CAS session does NOT ping-pong or storm requests',
    (tester) async {
      var zhengfangHttpCount = 0;
      var casHttpCount = 0;

      // Simulate active CAS session + WebVPN gateway initially reporting ready,
      // while jwzx via WebVPN bounces 302 /login (the exact high-speed-rail bug!).
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '20250001',
      );
      UnifiedAuthService.instance.debugSessionValidator = (_) async => true;
      ConnectModeResolver.instance.directReachabilityChecker = () async =>
          false;
      ConnectModeResolver.instance.webVpnReachabilityChecker = () async => true;

      DioClient.instance.unifiedAuthDio.httpClientAdapter = _FnAdapter((
        options,
      ) async {
        final url = options.uri.toString();
        if (url.contains('/jwglxt/xtgl/login_slogin.html')) {
          zhengfangHttpCount++;
          return ResponseBody.fromString(
            '',
            302,
            headers: {
              'location': ['/login'],
            },
          );
        }
        if (url.contains('/cas/login')) {
          casHttpCount++;
          return ResponseBody.fromString(
            '<form id="fm1" action="/cas/login">'
            '<input name="lt" value="LT-1"/>'
            '<input name="execution" value="e1s1"/>'
            '</form>',
            200,
            headers: {
              'content-type': ['text/html; charset=utf-8'],
            },
          );
        }
        if (url.contains('/cas/captcha.html')) {
          casHttpCount++;
          return ResponseBody.fromBytes(
            tinyPng(),
            200,
            headers: {
              'content-type': ['image/png'],
            },
          );
        }
        // WebVPN gateway portal check returns 200 portal on initial probe,
        // then login bounce afterwards.
        return ResponseBody.fromString(
          '<html><body>WebVPN OK</body></html>',
          200,
          headers: {
            'content-type': ['text/html; charset=utf-8'],
          },
        );
      });

      var loginSucceeded = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: LoginWidget(
                onLoginSuccess: () => loginSucceeded = true,
                directReachabilityChecker: () async => false,
                webVpnReachabilityChecker: () async => true,
                gatewaySessionEnsurer: () async => true,
                credentialLoader: () async => ('20250001', 'pw'),
              ),
            ),
          ),
        ),
      );

      // Pump enough frames for async stages to settle.
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(loginSucceeded, isFalse);
      // Should have landed stably on step 1 (UnifiedAuthLoginWidget) WITHOUT
      // bouncing back to step 2 (academic), even though CAS isLoggedIn == true!
      expect(find.text('第 1 步：一卡通认证'), findsOneWidget);
      expect(find.text('一卡通账号'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, '登录教务系统'), findsNothing);
      expect(zhengfangHttpCount, 1);
      expect(casHttpCount, lessThanOrEqualTo(2));
      expect(WebVpnCompat.instance.isGatewayLoggedIn, isFalse);
    },
  );

  testWidgets(
    'bounded single fallback: second WebVPN bounce enters stable unavailable state instead of looping',
    (tester) async {
      VoidCallback? triggerUnifiedSuccess;
      var challengeCalls = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: LoginWidget(
                onLoginSuccess: () {},
                directReachabilityChecker: () async => false,
                webVpnReachabilityChecker: () async => true,
                gatewaySessionEnsurer: () async => true,
                credentialLoader: () async => ('20250001', 'pw'),
                challengeLoader: ({cancelToken}) async {
                  challengeCalls++;
                  throw CaptchaException('WebVPN 认证已过期，请重新登录');
                },
                unifiedAuthStageBuilder: (context, onSuccess) {
                  triggerUnifiedSuccess = onSuccess;
                  return const Text('MOCK_UNIFIED_STAGE');
                },
              ),
            ),
          ),
        ),
      );

      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      // First bounce moves once to unifiedAuth.
      expect(find.text('MOCK_UNIFIED_STAGE'), findsOneWidget);
      expect(challengeCalls, 1);

      // User completes unified auth; returning to academic bounces again.
      triggerUnifiedSuccess!();
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      // Must settle in stable unavailable state, NOT bounce back to unifiedAuth!
      expect(find.text('MOCK_UNIFIED_STAGE'), findsNothing);
      expect(find.text('重新检测'), findsOneWidget);
      expect(find.text('WebVPN 会话校验连续失败，请稍后重新检测或切换登录方式'), findsOneWidget);
      expect(challengeCalls, 2);
    },
  );

  testWidgets(
    'manual LoginWidget renders academic form even when automatic breaker is open',
    (tester) async {
      for (var i = 0; i < 5; i++) {
        await AuthRateLimiter.instance.recordFailure(
          AuthRecoveryDomain.academic,
          reason: 'auto_fail_$i',
          origin: AuthRequestOrigin.automatic,
        );
      }

      DioClient.instance.dio.httpClientAdapter = _FnAdapter((options) async {
        if (options.uri.toString().contains('/xtgl/login_slogin.html')) {
          return ResponseBody.fromString(
            '<form action="/jwglxt/xtgl/login_slogin.html">'
            '<input type="hidden" id="csrftoken" name="csrftoken" value="t1" />'
            '<input id="yhm" name="yhm" /><input id="mm" name="mm" />'
            '<input id="yzm" name="yzm" /><button id="dl">登 录</button>'
            '<a href="https://newca.zjxu.edu.cn/cas/login">统一身份认证登录</a>'
            '</form>',
            200,
            headers: {
              'content-type': ['text/html; charset=utf-8'],
            },
          );
        }
        return ResponseBody.fromBytes(
          tinyPng(),
          200,
          headers: {
            'content-type': ['image/png'],
          },
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: LoginWidget(
                onLoginSuccess: () {},
                directReachabilityChecker: () async => true,
                credentialLoader: () async => ('20250001', 'pw'),
              ),
            ),
          ),
        ),
      );

      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.widgetWithText(FilledButton, '登录教务系统'), findsOneWidget);
      expect(find.textContaining('保护性熔断'), findsNothing);
    },
  );
}
