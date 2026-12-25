import 'dart:io';
import 'dart:typed_data';

import 'package:prism_ui/campus.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/auth/academic_cas_sso_adapter.dart';
import 'package:jxu_campus_hub/core/auth/auth_failure.dart';
import 'package:jxu_campus_hub/core/auth/auth_recovery_state_store.dart';
import 'package:jxu_campus_hub/core/auth/unified_auth.dart';
import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/core/network/dio_client.dart';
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
    'expired CAS session moves once to CAS login without looping back to auto-SSO',
    (tester) async {
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '2025001',
      );
      var ssoCalls = 0;
      VoidCallback? triggerCasSuccess;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: LoginWidget(
                onLoginSuccess: () {},
                casSsoHandler: ({cancelToken}) async {
                  ssoCalls++;
                  return const AcademicCasSsoFailure(
                    '一卡通会话已过期，请重新登录统一认证',
                    kind: AuthFailureKind.casSessionExpired,
                  );
                },
                unifiedAuthStageBuilder: (context, onSuccess) {
                  triggerCasSuccess = onSuccess;
                  return const Text('MOCK_CAS_LOGIN_STAGE');
                },
              ),
            ),
          ),
        ),
      );

      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(ssoCalls, 1);
      expect(find.text('MOCK_CAS_LOGIN_STAGE'), findsOneWidget);
      expect(find.widgetWithText(CampusButton, '登录教务系统'), findsNothing);

      triggerCasSuccess!();
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(ssoCalls, 2);
      expect(find.text('MOCK_CAS_LOGIN_STAGE'), findsOneWidget);
    },
  );

  testWidgets(
    'non-expired CAS SSO failure settles in stable retry view without storming',
    (tester) async {
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '2025001',
      );
      var ssoCalls = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: LoginWidget(
                onLoginSuccess: () {},
                casSsoHandler: ({cancelToken}) async {
                  ssoCalls++;
                  return const AcademicCasSsoFailure(
                    '教务系统暂时不可达',
                    kind: AuthFailureKind.networkUnavailable,
                  );
                },
              ),
            ),
          ),
        ),
      );

      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(ssoCalls, 1);
      expect(find.text('重试一卡通一键登录'), findsOneWidget);
      expect(find.text('教务系统暂时不可达'), findsOneWidget);
      expect(find.text('使用学号密码登录（兼容模式）'), findsOneWidget);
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
                initialLegacyMode: true,
                credentialLoader: () async => ('20250001', 'pw'),
              ),
            ),
          ),
        ),
      );

      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.widgetWithText(CampusButton, '登录教务系统'), findsOneWidget);
      expect(find.textContaining('保护性熔断'), findsNothing);
    },
  );
}
