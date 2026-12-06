import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/core/logging/app_logger.dart';
import 'package:jxu_campus_hub/core/network/dio_client.dart';

import '../../helpers/test_setup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ZhengfangAuth auth;

  setUp(() async {
    await resetTestEnvironment();
    DioClient.instance.debugCookieDirectoryPathProvider = (folderName) async {
      final dir = await Directory.systemTemp.createTemp('zhengfang_trace_');
      return '${dir.path}/$folderName/';
    };
    auth = ZhengfangAuth.instance;
  });

  tearDown(() async {
    auth.setMode(ZhengfangMode.direct);
    auth.debugReset();
    DioClient.instance.debugReset();
    await resetTestEnvironment();
  });

  final traceIdPattern = RegExp(r'traceId=(t[a-f0-9]{8}x[a-f0-9]{8})');

  List<String> traceLines({Set<String> excluding = const {}}) => AppLogger
      .instance
      .authTrail
      .map((entry) => entry.message)
      .where((message) => message.startsWith('academic_login_trace '))
      .where((message) {
        final traceId = traceIdPattern.firstMatch(message)?.group(1);
        return traceId != null && !excluding.contains(traceId);
      })
      .toList();

  Set<String> existingTraceIds() => AppLogger.instance.authTrail
      .map((entry) => traceIdPattern.firstMatch(entry.message)?.group(1))
      .whereType<String>()
      .toSet();

  group('academic_login_trace', () {
    test(
      'emits consistent traceId across all stages without leaking secrets',
      () async {
        final baseline = existingTraceIds();
        await DioClient.instance.ensureInitialized();
        auth.setMode(ZhengfangMode.direct);

        final adapter = _ZhengfangTraceAdapter();
        DioClient.instance.dio.httpClientAdapter = adapter;

        await auth.fetchCaptcha();
        final result = await auth.login('2024001', 'password123', '2468');

        expect(result, isA<LoginSuccess>());

        final lines = traceLines(excluding: baseline);
        expect(lines, isNotEmpty);
        final stages = lines
            .map(
              (line) =>
                  RegExp(r'requestStage=([^ ]+)').firstMatch(line)?.group(1),
            )
            .whereType<String>()
            .toSet();
        expect(
          stages,
          containsAll({
            'login_page',
            'login_page_parse',
            'captcha',
            'challenge_armed',
            'challenge_consumed',
            'public_key',
            'login_submit',
            'session_verify',
            'session_verify_result',
            'session_commit',
            'login_result',
          }),
        );
        final traceIds = lines
            .map((line) => traceIdPattern.firstMatch(line)?.group(1))
            .whereType<String>()
            .toSet();
        expect(traceIds, hasLength(1));

        final traceText = lines.join('\n');
        expect(traceText, contains('buildMode=debug'));
        expect(traceText, contains('authMode=direct'));
        expect(traceText, contains('cookieFingerprint='));
        expect(traceText, contains('csrfFingerprint='));
        expect(traceText, contains('setCookieNames='));
        expect(traceText, contains('requestDurationMs='));
        // 不泄露凭据 / CSRF 原文 / challengeId 原文。
        expect(traceText, isNot(contains('2024001')));
        expect(traceText, isNot(contains('password123')));
        expect(traceText, isNot(contains('2468')));
        expect(traceText, isNot(contains('csrf-token-123')));
      },
    );

    test('failed captcha login still emits login_result stage', () async {
      final baseline = existingTraceIds();
      await DioClient.instance.ensureInitialized();
      auth.setMode(ZhengfangMode.direct);

      final adapter = _ZhengfangTraceAdapter(forceCaptchaFailure: true);
      DioClient.instance.dio.httpClientAdapter = adapter;

      await auth.fetchCaptcha();
      final result = await auth.login('2024001', 'password123', '2468');

      expect(result, isA<LoginFailure>());
      final lines = traceLines(excluding: baseline);
      final stages = lines
          .map(
            (line) =>
                RegExp(r'requestStage=([^ ]+)').firstMatch(line)?.group(1),
          )
          .whereType<String>()
          .toSet();
      expect(stages, containsAll({'login_submit', 'login_result'}));
    });
  });

  group('webvpn auth-expired detection', () {
    test('cas login redirect during captcha preparation reports unified auth expired', () async {
      await DioClient.instance.ensureInitialized();
      auth.setMode(ZhengfangMode.webVpn);

      final adapter = _ZhengfangTraceAdapter(
        loginPageRedirect: 'https://webvpn.zjxu.edu.cn/https/77726476706e697374686562657321fef2569f267e725a661dc7a99c406d362a/cas/login?service=x',
      );
      DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;

      await expectLater(
        auth.fetchCaptcha(),
        throwsA(
          isA<CaptchaException>().having(
            (e) => e.message,
            'message',
            '统一认证会话已过期，请重新登录',
          ),
        ),
      );
    });

    test('webvpn portal redirect during captcha preparation reports webvpn expired', () async {
      await DioClient.instance.ensureInitialized();
      auth.setMode(ZhengfangMode.webVpn);

      final adapter = _ZhengfangTraceAdapter(
        loginPageRedirect: 'https://webvpn.zjxu.edu.cn/m/portal',
      );
      DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;

      await expectLater(
        auth.fetchCaptcha(),
        throwsA(
          isA<CaptchaException>().having(
            (e) => e.message,
            'message',
            'WebVPN 认证已过期，请重新登录',
          ),
        ),
      );
    });

    test(
      'cas login redirect on login POST reports unified auth expired',
      () async {
        await DioClient.instance.ensureInitialized();
        auth.setMode(ZhengfangMode.webVpn);

        final adapter = _ZhengfangTraceAdapter(
          loginPostRedirect: 'https://webvpn.zjxu.edu.cn/https/77726476706e697374686562657321fef2569f267e725a661dc7a99c406d362a/cas/login?service=x',
        );
        DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;

        await auth.fetchCaptcha();
        final result = await auth.login('2024001', 'password123', '2468');

        expect(result, isA<LoginFailure>());
        expect((result as LoginFailure).message, '统一认证会话已过期，请重新登录');
      },
    );

    test(
      'webvpn portal redirect on login POST reports webvpn expired',
      () async {
        await DioClient.instance.ensureInitialized();
        auth.setMode(ZhengfangMode.webVpn);

        final adapter = _ZhengfangTraceAdapter(
          loginPostRedirect: 'https://webvpn.zjxu.edu.cn/m/portal',
        );
        DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;

        await auth.fetchCaptcha();
        final result = await auth.login('2024001', 'password123', '2468');

        expect(result, isA<LoginFailure>());
        expect((result as LoginFailure).message, 'WebVPN 认证已过期，请重新登录');
      },
    );

    test(
      'cas login redirect on public key request reports unified auth expired',
      () async {
        await DioClient.instance.ensureInitialized();
        auth.setMode(ZhengfangMode.webVpn);

        final adapter = _ZhengfangTraceAdapter(
          publicKeyRedirect: 'https://webvpn.zjxu.edu.cn/https/77726476706e697374686562657321fef2569f267e725a661dc7a99c406d362a/cas/login',
        );
        DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;

        await auth.fetchCaptcha();
        final result = await auth.login('2024001', 'password123', '2468');

        expect(result, isA<LoginFailure>());
        expect((result as LoginFailure).message, '统一认证会话已过期，请重新登录');
      },
    );
  });
}

/// Records requests and plays back a scripted zhengfang login exchange.
///
/// Supports both direct (`/jwglxt/...`) and WebVPN (prefix before `/jwglxt`)
/// paths; redirects can be injected per stage to simulate CAS / WebVPN portal
/// bounces.
class _ZhengfangTraceAdapter implements HttpClientAdapter {
  _ZhengfangTraceAdapter({
    this.forceCaptchaFailure = false,
    this.loginPageRedirect,
    this.publicKeyRedirect,
    this.loginPostRedirect,
  });

  static const _modulus =
      '18vI4XcZMDybHwuQYgp+fxR8kAgAQWPnKFNLVDoTopVtDgtb1PlyJAmV85T1TVUmTVCGqw1adAmVgdDm3MaAO+CrS6bsfywyqMqT8yTNadF79hkFqf3DW0PUCWk59/vfc8QRnPyJBAIN6pNmukJxdL2Z4WLuQ4e63VivUoacFeE=';
  static const _exponent = 'AQAB';
  static const _loginPageHtml =
      '<html><input type="hidden" id="csrftoken" name="csrftoken" value="csrf-token-123" /></html>';

  final bool forceCaptchaFailure;
  final String? loginPageRedirect;
  final String? publicKeyRedirect;
  final String? loginPostRedirect;
  final List<String> requestLog = <String>[];

  ResponseBody _redirect(String location) => ResponseBody.fromString(
    '',
    302,
    isRedirect: true,
    headers: <String, List<String>>{
      'location': <String>[location],
    },
  );

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    requestLog.add('${options.method} $path');

    if (path.endsWith('/xtgl/login_slogin.html') && options.method == 'GET') {
      if (loginPageRedirect != null) return _redirect(loginPageRedirect!);
      return ResponseBody.fromString(
        _loginPageHtml,
        200,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>['text/html; charset=utf-8'],
        },
      );
    }

    if (path.endsWith('/xtgl/login_getPublicKey.html')) {
      if (publicKeyRedirect != null) return _redirect(publicKeyRedirect!);
      return ResponseBody.fromString(
        jsonEncode(<String, String>{
          'modulus': _modulus,
          'exponent': _exponent,
        }),
        200,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>['application/json'],
        },
      );
    }

    if (path.endsWith('/kaptcha')) {
      return ResponseBody.fromBytes(
        Uint8List.fromList(<int>[
          0x89,
          0x50,
          0x4E,
          0x47,
          0x0D,
          0x0A,
          0x1A,
          0x0A,
        ]),
        200,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>['image/png'],
        },
      );
    }

    if (path.endsWith('/xtgl/index_initMenu.html') && options.method == 'GET') {
      return ResponseBody.fromString(
        '<html><script>var sessionUserKey="x";</script>'
        '<a href="/jwglxt/kbcx/xskbcx_cxXskbcxIndex.html">课表</a></html>',
        200,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>['text/html; charset=utf-8'],
        },
      );
    }

    if (path.endsWith('/xtgl/login_logoutAccount.html')) {
      return ResponseBody.fromString('', 200);
    }

    if (path.endsWith('/xtgl/login_slogin.html') && options.method == 'POST') {
      if (loginPostRedirect != null) return _redirect(loginPostRedirect!);
      if (forceCaptchaFailure) {
        return ResponseBody.fromString(
          '<html><div id="tips">验证码错误或已过期</div></html>',
          200,
          headers: <String, List<String>>{
            Headers.contentTypeHeader: <String>['text/html; charset=utf-8'],
          },
        );
      }
      return ResponseBody.fromString(
        '',
        302,
        isRedirect: true,
        headers: <String, List<String>>{
          'location': <String>['/jwglxt/xtgl/index_initMenu.html?jsdm=xs'],
        },
      );
    }

    throw UnsupportedError(
      'Unhandled request: ${options.method} ${options.uri}',
    );
  }

  @override
  void close({bool force = false}) {}
}
