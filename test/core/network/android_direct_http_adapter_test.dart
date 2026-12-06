import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/auth/auth_failure.dart';
import 'package:jxu_campus_hub/core/network/android_direct_http_adapter.dart';
import 'package:jxu_campus_hub/core/network/campus_transport_exception.dart';

import '../../helpers/mock_http_client_adapter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('routes only *.zjxu.edu.cn on Android via native channel', () {
    expect(
      AndroidDirectHttpAdapter.isCampusUri(
        Uri.parse('https://jwzx.zjxu.edu.cn/jwglxt/'),
      ),
      isTrue,
    );
    expect(
      AndroidDirectHttpAdapter.isCampusUri(
        Uri.parse('https://newca.zjxu.edu.cn/cas/login'),
      ),
      isTrue,
    );
    expect(
      AndroidDirectHttpAdapter.isCampusUri(
        Uri.parse('https://api.huitu.zhishulib.com/book/detail'),
      ),
      isFalse,
    );
    expect(
      AndroidDirectHttpAdapter.isCampusUri(
        Uri.parse('https://api.openai.com/v1/models'),
      ),
      isFalse,
    );
  });

  test(
    'non-campus hosts and non-Android platform bypass native channel',
    () async {
      var nativeCalls = 0;
      final fallback = MockHttpClientAdapter()
        ..registerText('GET', '/book/detail', '{"ok":true}')
        ..registerText('GET', '/cas/login', 'fallback-cas');

      final adapter = AndroidDirectHttpAdapter(
        fallbackAdapter: fallback,
        isAndroidProvider: () => true,
        channelInvoker: (method, args) async {
          nativeCalls++;
          throw StateError('should not invoke native');
        },
      );

      final dio = Dio()..httpClientAdapter = adapter;
      final libResp = await dio.get<String>(
        'https://api.huitu.zhishulib.com/book/detail',
      );
      expect(libResp.data, '{"ok":true}');
      expect(nativeCalls, 0);

      final desktopAdapter = AndroidDirectHttpAdapter(
        fallbackAdapter: fallback,
        isAndroidProvider: () => false,
        channelInvoker: (method, args) async {
          nativeCalls++;
          throw StateError('should not invoke native on non-Android');
        },
      );
      final desktopDio = Dio()..httpClientAdapter = desktopAdapter;
      final casResp = await desktopDio.get<String>(
        'https://newca.zjxu.edu.cn/cas/login',
      );
      expect(casResp.data, 'fallback-cas');
      expect(nativeCalls, 0);
    },
  );

  test(
    'preserves multiple Set-Cookie headers and body bytes from native channel',
    () async {
      final adapter = AndroidDirectHttpAdapter(
        isAndroidProvider: () => true,
        channelInvoker: (method, args) async {
          expect(method, 'send');
          final payload = args as Map<Object?, Object?>;
          expect(payload['url'], 'https://newca.zjxu.edu.cn/cas/login');
          return <String, Object?>{
            'statusCode': 302,
            'headers': <String, Object?>{
              'set-cookie': <String>[
                'TGC=secret1; Path=/cas; HttpOnly',
                'route=r2; Path=/',
              ],
              'location': <String>['https://jwzx.zjxu.edu.cn/jwglxt/'],
            },
            'body': Uint8List.fromList(utf8.encode('moved')),
            'networkGeneration': 3,
            'transportType': 'cellular',
            'fakeIpDetected': false,
          };
        },
      );

      final dio = Dio(
        BaseOptions(
          followRedirects: false,
          validateStatus: (s) => s != null && s < 400,
        ),
      )..httpClientAdapter = adapter;

      final response = await dio.get<String>(
        'https://newca.zjxu.edu.cn/cas/login',
      );
      expect(response.statusCode, 302);
      expect(response.headers['set-cookie'], [
        'TGC=secret1; Path=/cas; HttpOnly',
        'route=r2; Path=/',
      ]);
      expect(response.data, 'moved');
    },
  );

  test('maps PlatformException error codes to CampusTransportException & AuthFailureKind', () async {
    final cases =
        <(String code, CampusTransportErrorKind kind, AuthFailureKind auth)>[
          (
            'vpn_policy_blocked',
            CampusTransportErrorKind.vpnPolicyBlocked,
            AuthFailureKind.vpnRouteFailed,
          ),
          (
            'fake_ip_detected',
            CampusTransportErrorKind.fakeIpDetected,
            AuthFailureKind.dnsOrConnectionFailed,
          ),
          (
            'dns_failed',
            CampusTransportErrorKind.dnsFailed,
            AuthFailureKind.dnsOrConnectionFailed,
          ),
          (
            'network_unavailable',
            CampusTransportErrorKind.networkUnavailable,
            AuthFailureKind.networkUnavailable,
          ),
          (
            'tls_failed',
            CampusTransportErrorKind.tlsFailed,
            AuthFailureKind.networkUnavailable,
          ),
          (
            'timeout',
            CampusTransportErrorKind.timeout,
            AuthFailureKind.timeout,
          ),
          (
            'generation_changed',
            CampusTransportErrorKind.networkChanged,
            AuthFailureKind.staleOperation,
          ),
          (
            'cleartext_blocked',
            CampusTransportErrorKind.cleartextBlocked,
            AuthFailureKind.transportPolicyBlocked,
          ),
        ];

    for (final (code, expectedKind, expectedAuthKind) in cases) {
      final adapter = AndroidDirectHttpAdapter(
        isAndroidProvider: () => true,
        channelInvoker: (_, _) async => throw PlatformException(
          code: code,
          message: 'error $code',
          details: const <String, Object?>{
            'generation': 5,
            'transportType': 'wifi',
          },
        ),
      );
      final dio = Dio()..httpClientAdapter = adapter;
      late DioException caught;
      try {
        await dio.get<String>('https://jwzx.zjxu.edu.cn/jwglxt/');
        fail('Expected DioException for $code');
      } on DioException catch (e) {
        caught = e;
      }
      final inner = caught.error as CampusTransportException;
      expect(inner.kind, expectedKind);
      expect(inner.networkGeneration, 5);
      expect(inner.routeMode, 'wifi');
      expect(AuthFailureClassifier.fromTransport(caught), expectedAuthKind);
    }
  });

  test('forwards cancellation to native cancel and preserves body on MissingPluginException', () async {
    final cancelledIds = <String>[];
    final sendStarted = Completer<void>();
    final cancelCalled = Completer<void>();
    final sendCompleter = Completer<Object?>();
    final cancelingAdapter = AndroidDirectHttpAdapter(
      isAndroidProvider: () => true,
      channelInvoker: (method, args) {
        if (method == 'send') {
          if (!sendStarted.isCompleted) sendStarted.complete();
          return sendCompleter.future;
        }
        if (method == 'cancel') {
          cancelledIds.add((args as Map)['requestId'] as String);
          if (!cancelCalled.isCompleted) cancelCalled.complete();
          if (!sendCompleter.isCompleted) {
            sendCompleter.completeError(
              PlatformException(code: 'cancelled', message: 'cancelled'),
            );
          }
        }
        return Future.value(null);
      },
    );
    final dio = Dio()..httpClientAdapter = cancelingAdapter;
    final token = CancelToken();
    final pending = dio.get<String>(
      'https://jwzx.zjxu.edu.cn/jwglxt/',
      cancelToken: token,
    );
    await sendStarted.future;
    token.cancel('user');
    await expectLater(pending, throwsA(isA<DioException>()));
    await cancelCalled.future.timeout(const Duration(seconds: 2));
    expect(cancelledIds, hasLength(1));

    // MissingPluginException 回落并保留请求流字节体。
    final fallback = MockHttpClientAdapter()
      ..register('POST', '/jwglxt/test', (options) async {
        expect(options.data, 'hello=world');
        return ResponseBody.fromString('ok', 200);
      });
    final missingAdapter = AndroidDirectHttpAdapter(
      fallbackAdapter: fallback,
      isAndroidProvider: () => true,
      channelInvoker: (_, _) async => throw MissingPluginException('none'),
    );
    final postDio = Dio()..httpClientAdapter = missingAdapter;
    final postResp = await postDio.post<String>(
      'https://jwzx.zjxu.edu.cn/jwglxt/test',
      data: 'hello=world',
    );
    expect(postResp.data, 'ok');
    expect(missingAdapter.debugPluginMissing, isTrue);
  });
}
