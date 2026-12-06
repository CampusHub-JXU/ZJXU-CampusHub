import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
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

  test('302 /login storm is bounded by cooldown and invalidates gateway cookies', () async {
    var physicalRequests = 0;
    final adapter = _FnAdapter((options) async {
      physicalRequests++;
      return ResponseBody.fromString(
        '',
        302,
        headers: {
          'location': ['/login'],
        },
      );
    });
    DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;
    ZhengfangAuth.instance.setMode(ZhengfangMode.webVpn);
    ZhengfangAuth.instance.markWebVpnLoggedIn();

    // Seed a stale WebVPN cookie and verify it gets cleared on 302 /login.
    final webVpnUri = Uri.parse('https://webvpn.zjxu.edu.cn/');
    await DioClient.instance.unifiedAuthCookieJar.saveFromResponse(webVpnUri, [
      Cookie('wengine_vpn_ticket', 'stale-ticket')
        ..domain = 'webvpn.zjxu.edu.cn',
    ]);
    final casUri = Uri.parse('https://newca.zjxu.edu.cn/');
    await DioClient.instance.unifiedAuthCookieJar.saveFromResponse(casUri, [
      Cookie('TGC', 'valid-cas-cookie')..domain = 'newca.zjxu.edu.cn',
    ]);

    await expectLater(
      ZhengfangAuth.instance.prepareCaptchaChallenge(
        mode: ZhengfangMode.webVpn,
      ),
      throwsA(isA<CaptchaException>()),
    );
    expect(physicalRequests, 1);
    expect(ZhengfangAuth.instance.isWebVpnLoggedIn, isFalse);

    // WebVPN cookie was cleared, CAS cookie was preserved.
    expect(
      await DioClient.instance.unifiedAuthCookieJar.loadForRequest(webVpnUri),
      isEmpty,
    );
    expect(
      await DioClient.instance.unifiedAuthCookieJar.loadForRequest(casUri),
      isNotEmpty,
    );

    // Next 20 rapid retries within cooldown make ZERO additional HTTP requests.
    for (var i = 0; i < 20; i++) {
      await expectLater(
        ZhengfangAuth.instance.prepareCaptchaChallenge(
          mode: ZhengfangMode.webVpn,
        ),
        throwsA(isA<AuthRateLimitException>()),
      );
    }
    expect(physicalRequests, 1);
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
      ZhengfangAuth.instance.setMode(ZhengfangMode.direct);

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
}
