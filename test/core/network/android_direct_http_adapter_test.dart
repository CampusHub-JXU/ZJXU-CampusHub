import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/auth/auth_failure.dart';
import 'package:jxu_campus_hub/core/logging/request_trace.dart';
import 'package:jxu_campus_hub/core/network/android_direct_http_adapter.dart';
import 'package:jxu_campus_hub/core/network/campus_network_controller.dart';
import 'package:jxu_campus_hub/core/network/campus_transport_exception.dart';
import 'package:jxu_campus_hub/core/update/mandatory_update_controller.dart';

import '../../helpers/mock_http_client_adapter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(CampusNetworkController.instance.debugReset);

  final cancelled = throwsA(
    isA<DioException>().having((e) => e.type, 'type', DioExceptionType.cancel),
  );

  test(
    'force close while buffering cancels the stream before native registration',
    () async {
      final listening = Completer<void>();
      final stopped = Completer<void>();
      final body = StreamController<Uint8List>(
        onListen: listening.complete,
        onCancel: stopped.complete,
      );
      final methods = <String>[];
      final adapter = AndroidDirectHttpAdapter(
        forceNativeChannelOnTests: true,
        channelInvoker: (method, _) async => methods.add(method),
      );
      final result = expectLater(
        adapter.fetch(
          RequestOptions(path: 'https://jwzx.zjxu.edu.cn/', method: 'POST'),
          body.stream,
          null,
        ),
        cancelled,
      );
      await listening.future;
      adapter.close(force: true);
      await stopped.future;
      await result;
      await body.close();
      expect(methods, isEmpty);
    },
  );

  test(
    'graceful close drains a native response and blocks new requests',
    () async {
      final reply = Completer<Object?>();
      final calls = <String>[];
      final adapter = AndroidDirectHttpAdapter(
        forceNativeChannelOnTests: true,
        channelInvoker: (method, _) {
          calls.add(method);
          return reply.future;
        },
      );
      final options = RequestOptions(path: 'https://jwzx.zjxu.edu.cn/');
      final admitted = adapter.fetch(options, null, null);
      adapter.close();
      await expectLater(adapter.fetch(options, null, null), cancelled);
      reply.complete({'statusCode': 200});
      expect((await admitted).statusCode, 200);
      expect(calls, ['send']);
    },
  );

  test('cancelling active Fake-IP fallback closes a late response', () async {
    final fallbackStarted = Completer<void>();
    final lateReply = Completer<ResponseBody>();
    final fallback = _RecordingFallbackAdapter((_, _) {
      fallbackStarted.complete();
      return lateReply.future;
    });
    final adapter = AndroidDirectHttpAdapter(
      forceNativeChannelOnTests: true,
      fakeIpFallbackAdapter: fallback,
      channelInvoker: (_, _) async => throw _preSendFakeIp(),
    );
    addTearDown(adapter.close);
    final token = CancelToken();
    final result = expectLater(
      adapter.fetch(
        RequestOptions(path: 'https://jwzx.zjxu.edu.cn/', cancelToken: token),
        null,
        null,
      ),
      cancelled,
    );
    await fallbackStarted.future;
    token.cancel();
    await result;
    final responseClosed = Completer<void>();
    lateReply.complete(
      ResponseBody.fromString('late', 200, onClose: responseClosed.complete),
    );
    await responseClosed.future;
  });

  for (final fakeIp in [false, true]) {
    test(
      'network switch rejects old ${fakeIp ? 'Fake-IP evidence' : 'native response'}',
      () async {
        final controller = CampusNetworkController.instance;
        addTearDown(controller.debugReset);
        controller.debugIsAndroidOverride = true;
        var generation = 7;
        controller.debugChannelInvoker = (_, _) async => {
          'generation': generation,
        };
        await controller.refreshSnapshot();
        final reply = Completer<Object?>();
        var fallbackCalls = 0;
        final adapter = AndroidDirectHttpAdapter(
          forceNativeChannelOnTests: true,
          channelInvoker: (_, _) => reply.future,
          fakeIpFallbackAdapter: _RecordingFallbackAdapter((_, _) async {
            fallbackCalls++;
            return ResponseBody.fromString('late', 200);
          }),
        );
        addTearDown(adapter.close);
        final result = expectLater(
          adapter.fetch(
            RequestOptions(path: 'https://jwzx.zjxu.edu.cn/'),
            null,
            null,
          ),
          throwsA(
            isA<DioException>().having(
              (e) => AuthFailureClassifier.fromTransport(e),
              'kind',
              AuthFailureKind.staleOperation,
            ),
          ),
        );
        generation = 8;
        await controller.refreshSnapshot();
        if (fakeIp) {
          reply.completeError(_preSendFakeIp());
        } else {
          reply.complete({'statusCode': 200, 'networkGeneration': 7});
        }
        await result;
        expect(fallbackCalls, 0);
      },
    );
  }

  test('force close targets only its registered native request and rejects a late success', () async {
    final replies = <String, Completer<Object?>>{};
    final cancelled = <String>[];
    Future<Object?> invoke(String method, Object? args) async {
      final id = (args as Map)['requestId'] as String;
      if (method == 'cancel') {
        cancelled.add(id);
        return true;
      }
      return (replies[id] = Completer<Object?>()).future;
    }

    final a = AndroidDirectHttpAdapter(
      isAndroidProvider: () => true,
      channelInvoker: invoke,
    );
    final b = AndroidDirectHttpAdapter(
      isAndroidProvider: () => true,
      channelInvoker: invoke,
    );
    final options = RequestOptions(path: 'https://jwzx.zjxu.edu.cn/jwglxt/');
    final first = a.fetch(options, null, null);
    final firstResult = expectLater(first, throwsA(isA<DioException>()));
    final second = b.fetch(options, null, null);
    final ids = replies.keys.toList();
    a.close();
    a.close(force: true);
    for (final reply in replies.values) {
      reply.complete({'statusCode': 200});
    }
    await firstResult;
    expect(cancelled, [ids.first]);
    expect((await second).statusCode, 200);
    b.close();
  });

  test(
    'concurrent adapters allocate independent IDs and target cancellation',
    () async {
      final replies = <Completer<Object?>>[];
      final ids = <String>[];
      final cancel = Completer<void>();
      final observedCancel = Completer<String>();
      Future<Object?> invoke(String method, Object? args) async {
        final id = (args as Map)['requestId'] as String;
        if (method == 'cancel') {
          observedCancel.complete(id);
          return true;
        }
        ids.add(id);
        final reply = Completer<Object?>();
        replies.add(reply);
        return reply.future;
      }

      final first = AndroidDirectHttpAdapter(
        forceNativeChannelOnTests: true,
        channelInvoker: invoke,
      );
      final second = AndroidDirectHttpAdapter(
        forceNativeChannelOnTests: true,
        channelInvoker: invoke,
      );
      final options = RequestOptions(path: 'https://jwzx.zjxu.edu.cn/');
      final a = expectLater(
        first.fetch(options, null, cancel.future),
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.cancel,
          ),
        ),
      );
      final b = second.fetch(options, null, null);
      cancel.complete();
      try {
        expect(await observedCancel.future, ids.first);
        expect(ids, hasLength(2));
        expect(ids.toSet(), hasLength(2));
      } finally {
        for (final reply in replies) {
          reply.complete({'statusCode': 200});
        }
        await a;
        expect((await b).statusCode, 200);
        first.close();
        second.close();
      }
    },
  );

  test('Trace labels only the exact approved academic endpoint', () {
    const grades = '/jwglxt/cjcx/cjcx_cxDgXscj.html';
    String target(String url) => TraceContext(
      requestId: 'test',
      generation: null,
      method: 'POST',
      uri: Uri.parse(url),
    ).target;
    expect(
      target('https://jwzx.zjxu.edu.cn$grades?ticket=secret'),
      'jwzx.zjxu.edu.cn$grades',
    );
    expect(
      target('https://jwzx.zjxu.edu.cn$grades/secret'),
      'jwzx.zjxu.edu.cn/<redacted>',
    );
    expect(
      target('https://other.zjxu.edu.cn$grades'),
      '*.zjxu.edu.cn/<redacted>',
    );
  });

  test(
    'traces only channel measurements and safe fields, capped at 300',
    () async {
      final controller = CampusNetworkController.instance;
      addTearDown(controller.debugReset);
      controller.debugIsAndroidOverride = true;
      controller.debugChannelInvoker = (_, _) async => {'generation': 27};
      await controller.refreshSnapshot();
      final adapter = AndroidDirectHttpAdapter(
        forceNativeChannelOnTests: true,
        channelInvoker: (method, args) async {
          final payload = args as Map;
          expect(method, 'send');
          expect(payload['expectedGeneration'], 27);
          expect(payload['traceId'], payload['requestId']);
          return {
            'statusCode': 200,
            'networkGeneration': 27,
            't_native_net_ms': 14,
            'headers': {
              'Set-Cookie': ['cookie-secret'],
            },
            'body': Uint8List.fromList(utf8.encode('body-secret')),
          };
        },
      );
      addTearDown(adapter.close);
      final options = RequestOptions(
        path: 'https://id-secret.zjxu.edu.cn/student/20261210;ticket=seg-secret?ticket=query-secret',
        headers: {'Cookie': 'request-cookie-secret'},
      );
      for (var i = 0; i < 301; i++) {
        await adapter.fetch(options, null, null);
      }
      final trace = TraceContext.formatRecent();
      final lines = const LineSplitter().convert(trace);
      expect(lines, hasLength(300));
      expect(trace, isNot(contains('secret')));
      expect(trace, isNot(contains('20261210')));
      final row = jsonDecode(lines.last) as Map;
      expect(row['target'], '*.zjxu.edu.cn/<redacted>');
      expect(row['epochId'], 27);
      expect(row['epochSource'], 'native');
      expect(row['t_native_net_ms'], 14);
      expect(row['t_channel_ms'], isA<int>());
    },
  );

  test('native channel inherits the enclosing trace parent', () async {
    final controller = CampusNetworkController.instance;
    addTearDown(controller.debugReset);
    controller.debugIsAndroidOverride = true;
    controller.debugChannelInvoker = (_, _) async => {'generation': 31};
    await controller.refreshSnapshot();

    late String parentId;
    final adapter = AndroidDirectHttpAdapter(
      forceNativeChannelOnTests: true,
      channelInvoker: (method, args) async {
        final payload = args as Map;
        expect(method, 'send');
        expect(payload['traceId'], parentId);
        return {
          'statusCode': 204,
          'networkGeneration': 31,
          'headers': <String, List<String>>{},
          'body': Uint8List(0),
        };
      },
    );
    addTearDown(adapter.close);

    await TraceContext.run(() async {
      parentId = TraceContext.currentId!;
      await adapter.fetch(
        RequestOptions(path: 'https://jwzx.zjxu.edu.cn/jwglxt/'),
        null,
        null,
      );
    });

    final row = jsonDecode(
      const LineSplitter().convert(TraceContext.formatRecent()).last,
    );
    expect(row['traceId'], parentId);
    expect(row['epochId'], 31);
  });

  test('Fake-IP replay requires explicit pre-send evidence for POST', () async {
    for (final evidence in [true, null]) {
      final adapter = AndroidDirectHttpAdapter(
        forceNativeChannelOnTests: true,
        fakeIpFallbackAdapter: MockHttpClientAdapter(),
        channelInvoker: (_, _) async => throw PlatformException(
          code: 'fake_ip_detected',
          details: {'requestHeadersStarted': evidence},
        ),
      );
      try {
        await expectLater(
          adapter.fetch(
            RequestOptions(
              path: 'https://newca.zjxu.edu.cn/cas/login',
              method: 'POST',
            ),
            null,
            null,
          ),
          throwsA(
            isA<DioException>().having(
              (error) => error.error,
              'typed transport failure',
              isA<CampusTransportException>(),
            ),
          ),
        );
      } finally {
        adapter.close();
      }
    }
  });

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

  test('Fake-IP native rejection retries once with system proxy and preserves POST body', () async {
    var nativeCalls = 0;
    final fallback = MockHttpClientAdapter()
      ..register('POST', '/jwglxt/test', (options) async {
        expect(options.data, 'hello=world');
        return ResponseBody.fromString('proxy-ok', 200);
      });
    final adapter = AndroidDirectHttpAdapter(
      fakeIpFallbackAdapter: fallback,
      isAndroidProvider: () => true,
      channelInvoker: (method, args) async {
        nativeCalls++;
        throw _preSendFakeIp();
      },
    );
    final dio = Dio()..httpClientAdapter = adapter;

    final response = await dio.post<String>(
      'https://jwzx.zjxu.edu.cn/jwglxt/test',
      data: 'hello=world',
    );

    expect(response.data, 'proxy-ok');
    expect(nativeCalls, 1);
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

  test('Fake-IP fallback consumes and replays exact multi-chunk binary stream and empty body', () async {
    final capturedPayloads = <Uint8List>[];
    var fallbackCalls = 0;
    final recordingFallback = _RecordingFallbackAdapter((options, bytes) async {
      fallbackCalls++;
      capturedPayloads.add(bytes);
      return ResponseBody.fromString('ok-$fallbackCalls', 200);
    });

    final adapter = AndroidDirectHttpAdapter(
      fakeIpFallbackAdapter: recordingFallback,
      isAndroidProvider: () => true,
      channelInvoker: (_, _) async => throw _preSendFakeIp(),
    );

    final multiChunkStream = Stream<Uint8List>.fromIterable(<Uint8List>[
      Uint8List.fromList(<int>[0, 1, 2]),
      Uint8List.fromList(<int>[253, 254, 255]),
    ]);
    final resp1 = await adapter.fetch(
      RequestOptions(
        path: 'https://jwzx.zjxu.edu.cn/jwglxt/upload',
        method: 'POST',
      ),
      multiChunkStream,
      null,
    );
    expect(await utf8.decodeStream(resp1.stream), 'ok-1');
    expect(capturedPayloads.single, equals(<int>[0, 1, 2, 253, 254, 255]));

    final resp2 = await adapter.fetch(
      RequestOptions(
        path: 'https://jwzx.zjxu.edu.cn/jwglxt/empty',
        method: 'POST',
      ),
      Stream<Uint8List>.value(Uint8List(0)),
      null,
    );
    expect(await utf8.decodeStream(resp2.stream), 'ok-2');
    expect(capturedPayloads[1], isEmpty);
    expect(fallbackCalls, 2);
  });

  test('Fake-IP does not fallback when cancelled during native call', () async {
    var fallbackCalls = 0;
    final recordingFallback = _RecordingFallbackAdapter((_, _) async {
      fallbackCalls++;
      return ResponseBody.fromString('should-not-run', 200);
    });
    final sendStarted = Completer<void>();
    final sendCompleter = Completer<Object?>();
    final cancelAdapter = AndroidDirectHttpAdapter(
      fakeIpFallbackAdapter: recordingFallback,
      isAndroidProvider: () => true,
      channelInvoker: (method, _) {
        if (method == 'send') {
          if (!sendStarted.isCompleted) sendStarted.complete();
          return sendCompleter.future;
        }
        return Future<Object?>.value(null);
      },
    );
    final cancelCompleter = Completer<void>();
    final pendingCancel = cancelAdapter.fetch(
      RequestOptions(
        path: 'https://jwzx.zjxu.edu.cn/jwglxt/login',
        method: 'POST',
      ),
      Stream<Uint8List>.value(Uint8List.fromList(utf8.encode('a=1'))),
      cancelCompleter.future,
    );
    final cancelExpectation = expectLater(
      pendingCancel,
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.cancel,
        ),
      ),
    );
    await sendStarted.future;
    cancelCompleter.complete();
    await Future<void>.delayed(Duration.zero);
    sendCompleter.completeError(_preSendFakeIp());
    await cancelExpectation;
    expect(fallbackCalls, 0);
  });

  test(
    'Fake-IP does not fallback when mandatory update blocks during native call',
    () async {
      addTearDown(MandatoryUpdateController.instance.debugReset);
      var fallbackCalls = 0;
      final recordingFallback = _RecordingFallbackAdapter((_, _) async {
        fallbackCalls++;
        return ResponseBody.fromString('should-not-run', 200);
      });
      final sendStarted = Completer<void>();
      final sendCompleter = Completer<Object?>();
      final gateAdapter = AndroidDirectHttpAdapter(
        fakeIpFallbackAdapter: recordingFallback,
        isAndroidProvider: () => true,
        channelInvoker: (_, _) {
          if (!sendStarted.isCompleted) sendStarted.complete();
          return sendCompleter.future;
        },
      );
      final pendingGate = gateAdapter.fetch(
        RequestOptions(
          path: 'https://jwzx.zjxu.edu.cn/jwglxt/login',
          method: 'POST',
        ),
        Stream<Uint8List>.value(Uint8List.fromList(utf8.encode('a=1'))),
        null,
      );
      final gateExpectation = expectLater(
        pendingGate,
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.cancel,
          ),
        ),
      );
      await sendStarted.future;
      MandatoryUpdateController.instance.blocked.value = true;
      sendCompleter.completeError(_preSendFakeIp());
      await gateExpectation;
      expect(fallbackCalls, 0);
    },
  );

  test('Fake-IP does not fallback when closed during native call or on TLS/cleartext errors', () async {
    var fallbackCalls = 0;
    final recordingFallback = _RecordingFallbackAdapter((_, _) async {
      fallbackCalls++;
      return ResponseBody.fromString('should-not-run', 200);
    });
    final sendStarted = Completer<void>();
    final sendCompleter = Completer<Object?>();
    final closeAdapter = AndroidDirectHttpAdapter(
      fakeIpFallbackAdapter: recordingFallback,
      isAndroidProvider: () => true,
      channelInvoker: (_, _) {
        if (!sendStarted.isCompleted) sendStarted.complete();
        return sendCompleter.future;
      },
    );
    final pendingClose = closeAdapter.fetch(
      RequestOptions(
        path: 'https://jwzx.zjxu.edu.cn/jwglxt/login',
        method: 'POST',
      ),
      Stream<Uint8List>.value(Uint8List.fromList(utf8.encode('a=1'))),
      null,
    );
    final closeExpectation = expectLater(
      pendingClose,
      throwsA(isA<DioException>()),
    );
    await sendStarted.future;
    closeAdapter.close();
    sendCompleter.completeError(_preSendFakeIp());
    await closeExpectation;
    expect(recordingFallback.closed, isTrue);

    for (final code in const <String>['tls_failed', 'cleartext_blocked']) {
      final errAdapter = AndroidDirectHttpAdapter(
        fakeIpFallbackAdapter: recordingFallback,
        isAndroidProvider: () => true,
        channelInvoker: (_, _) async =>
            throw PlatformException(code: code, message: code),
      );
      await expectLater(
        (Dio()..httpClientAdapter = errAdapter).get<String>(
          'https://jwzx.zjxu.edu.cn/jwglxt/',
        ),
        throwsA(isA<DioException>()),
      );
    }

    expect(fallbackCalls, 0);
  });
}

class _RecordingFallbackAdapter implements HttpClientAdapter {
  _RecordingFallbackAdapter(this._onFetch);

  final Future<ResponseBody> Function(RequestOptions options, Uint8List bytes)
  _onFetch;
  bool closed = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final builder = BytesBuilder(copy: false);
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        builder.add(chunk);
      }
    }
    return _onFetch(options, builder.takeBytes());
  }

  @override
  void close({bool force = false}) {
    closed = true;
  }
}

PlatformException _preSendFakeIp() => PlatformException(
  code: 'fake_ip_detected',
  message: 'Fake-IP',
  details: const {'requestHeadersStarted': false},
);
