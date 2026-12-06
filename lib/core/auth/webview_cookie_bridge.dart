import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../logging/app_logger.dart';

/// WebView CookieManager 冲刷结果。
enum WebViewCookieFlushResult {
  /// 原生 `CookieManager.flush()` 及线程屏障已真实完成。
  flushed,

  /// 当前平台非 Android 或通道未注册（例如纯 Dart VM 单测），无法执行原生冲刷。
  unavailable,

  /// Android 原生通道可用，但冲刷失败或超时。
  failed,
}

/// WebView Cookie 持久化冲刷后端（便于注入测试替身）。
abstract interface class WebViewCookieFlushBackend {
  Future<WebViewCookieFlushResult> flush({List<String> probeUrls = const []});
}

class MethodChannelWebViewCookieFlushBackend
    implements WebViewCookieFlushBackend {
  const MethodChannelWebViewCookieFlushBackend();

  static const String channelName = 'edu.zjxu.jxucampushub/webview_cookie';
  static const MethodChannel _channel = MethodChannel(channelName);
  static const Duration flushTimeout = Duration(seconds: 5);

  @override
  Future<WebViewCookieFlushResult> flush({
    List<String> probeUrls = const [],
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return WebViewCookieFlushResult.unavailable;
    }

    try {
      final ok = await _channel
          .invokeMethod<bool>('flush', <String, Object?>{'urls': probeUrls})
          .timeout(flushTimeout);
      if (ok == true) {
        return WebViewCookieFlushResult.flushed;
      }
      AppLogger.instance.webview(
        LogLevel.warn,
        'WebView Cookie 原生 flush 返回失败: ok=$ok',
      );
      return WebViewCookieFlushResult.failed;
    } on MissingPluginException {
      return WebViewCookieFlushResult.unavailable;
    } on PlatformException catch (error) {
      AppLogger.instance.webview(
        LogLevel.warn,
        'WebView Cookie 原生 flush 异常: ${error.code} ${error.message ?? ''}',
      );
      return WebViewCookieFlushResult.failed;
    } on TimeoutException {
      AppLogger.instance.webview(LogLevel.warn, 'WebView Cookie 原生 flush 超时');
      return WebViewCookieFlushResult.failed;
    } catch (error) {
      AppLogger.instance.webview(
        LogLevel.warn,
        'WebView Cookie 原生 flush 失败: $error',
      );
      return WebViewCookieFlushResult.failed;
    }
  }
}

/// Android `android.webkit.CookieManager.flush()` 桥接入口。
class WebViewCookieBridge {
  WebViewCookieBridge._();

  static final WebViewCookieBridge instance = WebViewCookieBridge._();

  final WebViewCookieFlushBackend _defaultBackend =
      const MethodChannelWebViewCookieFlushBackend();

  @visibleForTesting
  WebViewCookieFlushBackend? debugBackendOverride;

  Future<WebViewCookieFlushResult> flush({List<String> probeUrls = const []}) {
    final backend = debugBackendOverride ?? _defaultBackend;
    return backend.flush(probeUrls: probeUrls);
  }

  @visibleForTesting
  void debugReset() {
    debugBackendOverride = null;
  }
}
