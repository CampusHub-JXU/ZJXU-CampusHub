import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/auth/auth_failure.dart';
import 'package:jxu_campus_hub/core/auth/auth_operation_coordinator.dart';
import 'package:jxu_campus_hub/core/auth/auth_recovery_state_store.dart';
import 'package:jxu_campus_hub/core/auth/captcha_challenge.dart';
import 'package:jxu_campus_hub/core/auth/unified_auth.dart';
import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/core/network/dio_client.dart';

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

  setUp(() async {
    await resetTestEnvironment();
    DioClient.instance.debugCookieDirectoryPathProvider = (folderName) async {
      final dir = await Directory.systemTemp.createTemp('zf_storm_');
      return '${dir.path}/$folderName/';
    };
    await DioClient.instance.ensureInitialized();
  });

  tearDown(() {
    ZhengfangAuth.instance.debugReset();
    UnifiedAuthService.instance.debugReset();
  });

  test(
    '302 /login storm is bounded by cooldown and preserves CAS cookies',
    () async {
      var physicalRequests = 0;
      final adapter = _FnAdapter((options) async {
        physicalRequests++;
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': ['https://newca.zjxu.edu.cn/cas/login?service=x'],
          },
        );
      });
      DioClient.instance.dio.httpClientAdapter = adapter;

      final casUri = Uri.parse('https://newca.zjxu.edu.cn/');
      await DioClient.instance.unifiedAuthCookieJar.saveFromResponse(casUri, [
        Cookie('TGC', 'valid-cas-cookie')..domain = 'newca.zjxu.edu.cn',
      ]);

      await expectLater(
        ZhengfangAuth.instance.prepareCaptchaChallenge(
          mode: ZhengfangMode.direct,
          automatic: true,
        ),
        throwsA(
          isA<CaptchaException>().having(
            (error) => error.failureKind,
            'failureKind',
            AuthFailureKind.casSessionExpired,
          ),
        ),
      );
      expect(physicalRequests, 1);

      // CAS cookie must remain untouched by academic auth failure.
      expect(
        await DioClient.instance.unifiedAuthCookieJar.loadForRequest(casUri),
        isNotEmpty,
      );

      // Next 20 rapid automatic retries within cooldown make ZERO additional HTTP requests.
      for (var i = 0; i < 20; i++) {
        await expectLater(
          ZhengfangAuth.instance.prepareCaptchaChallenge(
            mode: ZhengfangMode.direct,
            automatic: true,
          ),
          throwsA(isA<AuthRateLimitException>()),
        );
      }
      expect(physicalRequests, 1);

      // Manual attempts bypass this client cooldown; the response is still a CAS bounce.
      await expectLater(
        ZhengfangAuth.instance.prepareCaptchaChallenge(),
        throwsA(
          isA<CaptchaException>().having(
            (error) => error.failureKind,
            'failureKind',
            AuthFailureKind.casSessionExpired,
          ),
        ),
      );
      expect(physicalRequests, 2);
    },
  );

  test('coordinated academic CAS bounce is counted once', () async {
    final dir = await Directory.systemTemp.createTemp('zf_bounce_state_');
    final store = AuthRecoveryStateStore.instance;
    store.debugDirectoryProvider = () async => dir;
    addTearDown(() async {
      store.debugReset();
      await dir.delete(recursive: true);
    });
    const domain = AuthRecoveryDomain.academic;
    const account = 'test-owner';
    await store.enable(domain, account: account, credentialRevision: 0);
    var requests = 0;
    DioClient.instance.dio.httpClientAdapter = _FnAdapter((_) async {
      requests++;
      return ResponseBody.fromString(
        '',
        302,
        headers: {
          'location': ['https://newca.zjxu.edu.cn/cas/login'],
        },
      );
    });
    final outcome = await AuthOperationCoordinator.instance
        .runAutomatic<CaptchaChallenge>(
          domain: domain,
          account: account,
          exchange: (ticket, token) =>
              ZhengfangAuth.instance.prepareCaptchaChallenge(
                automatic: true,
                account: account,
                recoveryTicket: ticket,
                cancelToken: token,
              ),
          receiptOf: (_) => null,
        );
    expect(outcome.decision, AuthRecoveryDecision.exchangeFailed);
    expect(requests, 1);
    final cooldown = AuthRateLimiter.instance.buildException(
      domain,
      account: account,
      reason: 'test',
    );
    expect(cooldown.attempt, 1);
    expect(cooldown.failureKind, AuthFailureKind.casSessionExpired);
    expect((await store.read(domain)).failureCount, 0);
  });

  test(
    'HTTP 429 with Retry-After enforces server cooldown in academic challenge',
    () async {
      var physicalRequests = 0;
      DioClient.instance.dio.httpClientAdapter = _FnAdapter((options) async {
        physicalRequests++;
        return ResponseBody.fromString(
          'Too Many Requests',
          429,
          headers: {
            'retry-after': ['42'],
          },
        );
      });

      await expectLater(
        ZhengfangAuth.instance.prepareCaptchaChallenge(
          mode: ZhengfangMode.direct,
        ),
        throwsA(
          isA<AuthRateLimitException>().having(
            (e) => e.remaining.inSeconds,
            'remaining',
            greaterThanOrEqualTo(40),
          ),
        ),
      );
      expect(physicalRequests, 1);

      await expectLater(
        ZhengfangAuth.instance.prepareCaptchaChallenge(
          mode: ZhengfangMode.direct,
        ),
        throwsA(isA<AuthRateLimitException>()),
      );
      expect(physicalRequests, 1);
    },
  );

  test(
    'HTTP 503 with Retry-After enforces cooldown in UnifiedAuth challenge',
    () async {
      var physicalRequests = 0;
      DioClient.instance.unifiedAuthDio.httpClientAdapter = _FnAdapter((
        options,
      ) async {
        physicalRequests++;
        return ResponseBody.fromString(
          'Service Unavailable',
          503,
          headers: {
            'retry-after': ['25'],
          },
        );
      });

      await expectLater(
        UnifiedAuthService.instance.prepareCaptchaChallenge(),
        throwsA(
          isA<AuthRateLimitException>().having(
            (e) => e.remaining.inSeconds,
            'remaining',
            greaterThanOrEqualTo(20),
          ),
        ),
      );
      expect(physicalRequests, 1);

      await expectLater(
        UnifiedAuthService.instance.prepareCaptchaChallenge(),
        throwsA(isA<AuthRateLimitException>()),
      );
      expect(physicalRequests, 1);
    },
  );

  test('manual direct challenge succeeds on Zhengfang HTML with CAS button even when automatic breaker is open', () async {
    // Trip 5-minute automatic circuit breaker first.
    for (var i = 0; i < 5; i++) {
      await AuthRateLimiter.instance.recordFailure(
        AuthRecoveryDomain.academic,
        reason: 'auto_fail_$i',
        origin: AuthRequestOrigin.automatic,
      );
    }
    expect(
      AuthRateLimiter.instance.remainingFor(
        AuthRecoveryDomain.academic,
        origin: AuthRequestOrigin.automatic,
      ),
      greaterThan(const Duration(minutes: 4)),
    );

    final tinyPng = Uint8List.fromList(const [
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

    DioClient.instance.dio.httpClientAdapter = _FnAdapter((options) async {
      final url = options.uri.toString();
      if (url.contains('/xtgl/login_slogin.html')) {
        return ResponseBody.fromString(
          '''
<!doctype html>
<html>
<head><title>教学管理信息服务平台</title></head>
<body>
<form action="/jwglxt/xtgl/login_slogin.html" method="post">
  <input type="hidden" id="csrftoken" name="csrftoken" value="csrf-live" />
  <h5>用户登录</h5>
  <input type="text" id="yhm" name="yhm" />
  <input type="text" id="mm" name="mm" />
  <input type="text" id="yzm" name="yzm" />
  <button type="button" id="dl">登 录</button>
  <a class="btn btn-primary btn-block" href="https://newca.zjxu.edu.cn/cas/login?service=https://newca.zjxu.edu.cn/casClient/login/jw?xtgl/index_initMenu.html=">统一身份认证登录</a>
</form>
</body>
</html>
''',
          200,
          headers: {
            'content-type': ['text/html; charset=utf-8'],
          },
        );
      }
      return ResponseBody.fromBytes(
        tinyPng,
        200,
        headers: {
          'content-type': ['image/png'],
        },
      );
    });

    final challenge = await ZhengfangAuth.instance.prepareCaptchaChallenge(
      mode: ZhengfangMode.direct,
      automatic: false,
    );
    expect(challenge.bytes, isNotEmpty);
    // Preparing a manual challenge is never blocked by the automatic breaker,
    // and arming a captcha must NOT prematurely clear the automatic breaker.
    expect(
      AuthRateLimiter.instance.remainingFor(
        AuthRecoveryDomain.academic,
        origin: AuthRequestOrigin.manual,
      ),
      Duration.zero,
    );
    expect(
      AuthRateLimiter.instance.remainingFor(
        AuthRecoveryDomain.academic,
        origin: AuthRequestOrigin.automatic,
      ),
      greaterThan(const Duration(minutes: 4)),
    );
  });
}
