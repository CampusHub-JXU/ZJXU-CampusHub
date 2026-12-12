import 'dart:async';
import 'dart:io' show HttpClient;
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../logging/request_trace.dart';
import '../update/mandatory_update_controller.dart';
import 'campus_network_controller.dart';
import 'campus_transport_exception.dart';
import 'network_epoch.dart';

typedef CampusChannelInvoker = Future<Object?> Function(
  String method,
  Object? arguments,
);

/// Android 校园直连 [HttpClientAdapter]：
/// - 仅在 Android 平台且目标为 `*.zjxu.edu.cn` 时经由
///   `edu.zjxu.jxucampushub/campus_network` 走绑定物理网络的 OkHttp；
/// - 非校园域（外部 AI、更新、图书馆汇图等）与非 Android 平台，或测试未注册通道时，
///   透明回落到内嵌 [IOHttpClientAdapter]；
/// - 保留多值 `Set-Cookie` 响应头，支持流式字节体与 `CancelToken` 取消，
///   并将原生结构化错误映射为 [CampusTransportException]（挂在 [DioException.error] 上）。
class AndroidDirectHttpAdapter implements HttpClientAdapter {
  AndroidDirectHttpAdapter({
    HttpClientAdapter? fallbackAdapter,
    HttpClientAdapter? fakeIpFallbackAdapter,
    this.channelInvoker,
    this.isAndroidProvider,
    this.forceNativeChannelOnTests = false,
  }) : _fallbackAdapter =
           fallbackAdapter ??
           IOHttpClientAdapter(
             createHttpClient: () => HttpClient()..findProxy = (_) => 'DIRECT',
           ),
       _fakeIpFallbackAdapter =
           fakeIpFallbackAdapter ??
           IOHttpClientAdapter(createHttpClient: () => HttpClient());

  static const MethodChannel _channel = MethodChannel(
    CampusNetworkController.channelName,
  );

  final HttpClientAdapter _fallbackAdapter;
  final HttpClientAdapter _fakeIpFallbackAdapter;
  final CampusChannelInvoker? channelInvoker;
  final bool Function()? isAndroidProvider;
  final bool forceNativeChannelOnTests;

  bool _pluginMissing = false;
  bool _closed = false;
  bool _forceClosed = false;
  final _pending = <String, _NativeRequest>{};
  static final _isolateId = Random.secure().nextInt(1 << 32).toRadixString(16);
  static int _adapterSeq = 0;
  static int _requestSeq = 0;
  final int _adapterId = ++_adapterSeq;

  static bool isCampusUri(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    if (host.isEmpty) return false;
    return host == 'zjxu.edu.cn' || host.endsWith('.zjxu.edu.cn');
  }

  bool get _isAndroid {
    final override = isAndroidProvider;
    if (override != null) return override();
    return CampusNetworkController.instance.usesAndroidTransport;
  }

  static DioException? mandatoryUpdateError(RequestOptions options) {
    if (!isCampusUri(options.uri) ||
        !MandatoryUpdateController.instance.isBlocked) {
      return null;
    }
    return DioException.requestCancelled(
      requestOptions: options,
      reason: '校园请求已暂停，请先更新应用',
    );
  }

  bool _shouldUseNative(Uri uri) {
    if (!isCampusUri(uri)) return false;
    if (forceNativeChannelOnTests) return true;
    return _isAndroid;
  }

  Future<Object?> _invoke(String method, Object? arguments) {
    final custom = channelInvoker;
    if (custom != null) return custom(method, arguments);
    return _channel.invokeMethod<Object?>(method, arguments);
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (_closed) throw _closedError(options);
    final token = options.cancelToken;
    if (token?.isCancelled == true) throw token!.cancelError!;
    if (!_shouldUseNative(options.uri)) {
      final blocked = mandatoryUpdateError(options);
      if (blocked != null) throw blocked;
      if (!isCampusUri(options.uri)) {
        return _fallbackAdapter.fetch(options, requestStream, cancelFuture);
      }
    }

    final requestId = 'cd-$_isolateId-$_adapterId-${++_requestSeq}';
    final epoch =
        options.extra[NetworkEpoch.requestKey] as NetworkEpoch? ??
        CampusNetworkController.instance.operationEpoch;
    final request = _NativeRequest(options, epoch);
    final native = _shouldUseNative(options.uri) && !_pluginMissing;
    _pending[requestId] = request;
    final cancellation = cancelFuture ?? token?.whenCancel;
    void Function()? onCancel = () => _cancel(requestId, request);
    if (cancellation != null) {
      unawaited(cancellation.then<void>((_) => onCancel?.call()));
    }
    try {
      if (!native) {
        return await _fallback(
          request,
          _fallbackAdapter,
          requestStream,
          epoch.id,
        );
      }
      return await _fetchNative(requestId, request, requestStream);
    } on NetworkEpochChanged catch (change) {
      throw _wrapDioException(options, change);
    } finally {
      onCancel = null;
      _pending.remove(requestId);
    }
  }

  Future<ResponseBody> _fetchNative(
    String requestId,
    _NativeRequest request,
    Stream<Uint8List>? requestStream,
  ) async {
    final options = request.options;
    final Uint8List? bodyBytes;
    if (requestStream == null) {
      bodyBytes = null;
    } else {
      final builder = BytesBuilder(copy: false);
      final iterator = StreamIterator(requestStream);
      unawaited(request.cancelled.future.then((_) => iterator.cancel()));
      try {
        while (await iterator.moveNext()) {
          request.check();
          builder.add(iterator.current);
        }
      } finally {
        unawaited(iterator.cancel());
      }
      final collected = builder.takeBytes();
      bodyBytes = collected.isEmpty ? null : collected;
    }

    final headersMap = <String, List<String>>{};
    options.headers.forEach((key, value) {
      if (value == null) return;
      if (value is List) {
        final items = value
            .where((e) => e != null)
            .map((e) => e.toString())
            .toList(growable: false);
        if (items.isNotEmpty) {
          headersMap[key] = items;
        }
      } else {
        headersMap[key] = <String>[value.toString()];
      }
    });

    final connectMs =
        (options.connectTimeout ?? const Duration(seconds: 15)).inMilliseconds;
    final receiveMs =
        (options.receiveTimeout ?? const Duration(seconds: 15)).inMilliseconds;

    request.check();
    final blocked = mandatoryUpdateError(options);
    if (blocked != null) throw blocked;
    final generation = request.epoch.id;
    final trace = TraceContext(
      requestId: requestId,
      generation: generation > 0 ? generation : null,
      method: options.method,
      uri: options.uri,
    );
    Object? raw;
    try {
      request.sent = true;
      raw = await request.untilCancelled(
        _sendNative(trace, <String, Object?>{
          'requestId': requestId,
          'traceId': trace.traceId,
          if (generation > 0) 'expectedGeneration': generation,
          'method': options.method,
          'url': options.uri.toString(),
          'headers': headersMap,
          'body': bodyBytes,
          'connectTimeoutMs': connectMs,
          'receiveTimeoutMs': receiveMs,
        }),
      );
    } on MissingPluginException {
      request.sent = false;
      _pluginMissing = true;
      return _fallback(
        request,
        _fallbackAdapter,
        bodyBytes == null ? null : Stream.value(bodyBytes),
        generation,
      );
    } on PlatformException catch (error) {
      request.sent = false;
      final transportError = _toCampusTransportException(error, generation);
      if (transportError is NetworkEpochChanged) {
        throw _wrapDioException(options, transportError);
      }
      request.check();
      final details = error.details;
      if (transportError.kind == CampusTransportErrorKind.fakeIpDetected &&
          details is Map<Object?, Object?> &&
          details['requestHeadersStarted'] == false) {
        TraceContext.event('fake_ip_fallback', generation: generation);
        return _fallback(
          request,
          _fakeIpFallbackAdapter,
          bodyBytes == null ? null : Stream.value(bodyBytes),
          transportError.networkGeneration ?? generation,
        );
      }
      throw _wrapDioException(options, transportError);
    } finally {
      request.sent = false;
    }
    request.check();

    if (raw is! Map<Object?, Object?>) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'Invalid native transport response',
        error: const CampusTransportException(
          kind: CampusTransportErrorKind.connectFailed,
          message: '原生直连响应格式异常',
        ),
      );
    }

    _checkGeneration(
      options,
      (raw['networkGeneration'] as num?)?.toInt() ?? generation,
    );
    final statusCode = (raw['statusCode'] as num?)?.toInt() ?? 0;
    final rawRespHeaders = raw['headers'];
    final respHeaders = <String, List<String>>{};
    if (rawRespHeaders is Map<Object?, Object?>) {
      rawRespHeaders.forEach((key, value) {
        final name = key?.toString();
        if (name == null || name.isEmpty) return;
        if (value is List) {
          respHeaders[name] = value
              .where((e) => e != null)
              .map((e) => e.toString())
              .toList(growable: false);
        } else if (value != null) {
          respHeaders[name] = <String>[value.toString()];
        }
      });
    }
    final respBody = switch (raw['body']) {
      final Uint8List bytes => bytes,
      final List<int> list => Uint8List.fromList(list),
      _ => Uint8List(0),
    };
    return ResponseBody.fromBytes(respBody, statusCode, headers: respHeaders);
  }

  Future<ResponseBody> _fallback(
    _NativeRequest request,
    HttpClientAdapter adapter,
    Stream<Uint8List>? body,
    int generation,
  ) async {
    final options = request.options;
    request.check();
    if (_closed) throw _closedError(options);
    _checkGeneration(options, generation);
    final blocked = mandatoryUpdateError(options);
    if (blocked != null) throw blocked;
    final detach = request.epoch.onRetirement((_) {
      if (!request.cancelled.isCompleted) request.cancelled.complete();
    });
    try {
      return await request.untilCancelled(
        adapter.fetch(options, body, request.cancelled.future).then((
          response,
        ) async {
          try {
            request.check();
            _checkGeneration(options, generation);
            return response;
          } catch (_) {
            try {
              await response.stream.listen(null).cancel();
            } finally {
              // Dio never sees this response to run the adapter's close hook.
              // ignore: invalid_use_of_internal_member
              response.close();
            }
            rethrow;
          }
        }),
      );
    } finally {
      detach();
    }
  }

  static DioException _closedError(RequestOptions options) =>
      DioException.requestCancelled(
        requestOptions: options,
        reason: 'HTTP client adapter closed',
      );

  static void _checkGeneration(RequestOptions options, int generation) {
    final now = CampusNetworkController.instance.generation;
    if (generation > 0 && now > generation) {
      throw _wrapDioException(
        options,
        NetworkEpochChanged(attempted: generation, observed: now),
      );
    }
  }

  void _cancel(String id, _NativeRequest request) {
    if (!identical(_pending[id], request) || request.cancelled.isCompleted) {
      return;
    }
    request.cancelled.complete();
    if (request.sent) unawaited(_cancelNative(id));
  }

  Future<void> _cancelNative(String id) async {
    try {
      await _invoke('cancel', {'requestId': id});
    } catch (_) {
      // The request may already have ended or its FlutterEngine may be gone.
    }
  }

  Future<Object?> _sendNative(
    TraceContext trace,
    Map<String, Object?> arguments,
  ) async {
    final elapsed = Stopwatch()..start();
    Map<Object?, Object?>? envelope;
    String? errorCode;
    try {
      final raw = await _invoke('send', arguments);
      if (raw is Map<Object?, Object?>) {
        envelope = raw;
      } else {
        errorCode = 'invalid_response';
      }
      return raw;
    } on PlatformException catch (error) {
      errorCode = error.code;
      final details = error.details;
      if (details is Map<Object?, Object?>) envelope = details;
      CampusNetworkController.instance.observeChannelError(error);
      rethrow;
    } on MissingPluginException {
      errorCode = 'missing_plugin';
      rethrow;
    } catch (_) {
      errorCode = 'channel_failed';
      rethrow;
    } finally {
      trace.record(
        channelMs: elapsed.elapsedMilliseconds,
        envelope: envelope,
        errorCode: errorCode,
      );
    }
  }

  @override
  void close({bool force = false}) {
    if (_forceClosed || (_closed && !force)) return;
    _closed = true;
    _forceClosed = force;
    if (force) _pending.forEach(_cancel);
    _fallbackAdapter.close(force: force);
    _fakeIpFallbackAdapter.close(force: force);
  }

  static CampusTransportException _toCampusTransportException(
    PlatformException error,
    int attemptedGeneration,
  ) {
    final details = error.details is Map<Object?, Object?>
        ? error.details as Map<Object?, Object?>
        : const <Object?, Object?>{};
    final generation = (details['generation'] as num?)?.toInt();
    final transportType = details['transportType']?.toString();
    if (error.code == 'generation_changed') {
      final sent = details['requestHeadersStarted'];
      return NetworkEpochChanged(
        attempted:
            (details['attemptedGeneration'] as num?)?.toInt() ??
            attemptedGeneration,
        observed: generation ?? CampusNetworkController.instance.generation,
        requestHeadersStarted: sent is bool ? sent : null,
        routeMode: transportType,
      );
    }

    final kind = switch (error.code) {
      'vpn_policy_blocked' => CampusTransportErrorKind.vpnPolicyBlocked,
      'dns_failed' => CampusTransportErrorKind.dnsFailed,
      'fake_ip_detected' => CampusTransportErrorKind.fakeIpDetected,
      'network_unavailable' => CampusTransportErrorKind.networkUnavailable,
      'connect_failed' => CampusTransportErrorKind.connectFailed,
      'transport_busy' => CampusTransportErrorKind.localBackpressure,
      'replay_blocked' => CampusTransportErrorKind.replayBlocked,
      'tls_failed' => CampusTransportErrorKind.tlsFailed,
      'cleartext_blocked' => CampusTransportErrorKind.cleartextBlocked,
      'timeout' => CampusTransportErrorKind.timeout,
      'cancelled' => CampusTransportErrorKind.cancelled,
      _ => CampusTransportErrorKind.connectFailed,
    };

    return CampusTransportException(
      kind: kind,
      message: error.message?.trim().isNotEmpty == true
          ? error.message!.trim()
          : '校园直连请求失败',
      networkGeneration: generation,
      routeMode: transportType,
      detail: error.code,
    );
  }

  static DioException _wrapDioException(
    RequestOptions options,
    CampusTransportException error,
  ) {
    return switch (error.kind) {
      CampusTransportErrorKind.timeout => DioException.connectionTimeout(
        timeout: options.connectTimeout ?? const Duration(seconds: 15),
        requestOptions: options,
        error: error,
      ),
      CampusTransportErrorKind.tlsFailed => DioException.badCertificate(
        requestOptions: options,
        error: error,
      ),
      CampusTransportErrorKind.networkChanged ||
      CampusTransportErrorKind.localBackpressure ||
      CampusTransportErrorKind.replayBlocked => DioException(
        requestOptions: options,
        message: error.message,
        error: error,
      ),
      CampusTransportErrorKind.cancelled => DioException.requestCancelled(
        requestOptions: options,
        reason: error,
      ),
      _ => DioException.connectionError(
        requestOptions: options,
        reason: error.message,
        error: error,
      ),
    };
  }

  @visibleForTesting
  bool get debugPluginMissing => _pluginMissing;
}

final class _NativeRequest {
  _NativeRequest(this.options, this.epoch);

  final RequestOptions options;
  final NetworkEpoch epoch;
  final cancelled = Completer<void>();
  bool sent = false;

  void check() {
    final error = options.cancelToken?.cancelError;
    if (error != null) throw error;
    // Unknown admission may be resolved by the first native reply.
    if (epoch.id != 0) epoch.check();
    if (cancelled.isCompleted) throw _cancelError;
  }

  DioException get _cancelError => DioException.requestCancelled(
    requestOptions: options,
    reason: 'Campus transport request cancelled',
  );

  Future<T> untilCancelled<T>(Future<T> operation) => Future.any([
    operation,
    cancelled.future.then<T>((_) {
      check();
      throw _cancelError;
    }),
  ]);
}
