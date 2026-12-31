import 'package:jxu_campus_hub/shared/widgets/app_feedback.dart';
import 'package:prism_ui/campus.dart';
import 'package:jxu_campus_hub/core/theme/app_design_tokens.dart';

import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../core/auth/credential_store.dart';
import '../../core/auth/login_page_detection.dart';
import '../../core/logging/app_logger.dart';
import '../../core/maintenance_window.dart';
import 'desktop_webview_adapter.dart';
import 'external_url_launcher.dart';
import 'qr_scanner_page.dart';
import 'system_downloader.dart';
import './glass_top_bar.dart';

part 'webview_page_helpers.dart';
part 'webview_page_build.dart';

typedef WebViewLoadStopCallback = Future<void> Function(
  InAppWebViewController controller,
  String currentUrl,
);
typedef WebViewPageLoadConfirmCallback = Future<bool> Function(
  InAppWebViewController controller,
  String currentUrl,
);
typedef WebViewNavigationRequestCallback =
    Future<NavigationActionPolicy?> Function(
      InAppWebViewController controller,
      Uri uri,
    );

/// 连接层（`onReceivedError`）主框架加载失败的不可变事实快照。
///
/// 只暴露判定所需的事实：触发失败的实际请求 URL、可空 HTTP 方法、可空主框架
/// 标记与类型化连接层错误码。原始 `WebResourceError.description` 仅供内部日志，
/// **不进本对象**——调用方不得基于原始文案做策略判断。
@immutable
class WebViewMainFrameLoadFailure {
  const WebViewMainFrameLoadFailure({
    required this.url,
    required this.method,
    required this.isForMainFrame,
    required this.type,
  });

  /// 触发失败的实际请求 URL（原样，不做脱敏）。
  final String url;

  /// 请求方法（如 `GET` / `POST`）；平台未提供时为 null。
  final String? method;

  /// 是否主框架请求；平台未提供时为 null。
  ///
  /// 回调只在 `isForMainFrame == true` 时触发，因此这里通常为 `true`；保留原始
  /// 可空值以如实暴露平台事实（不把 null 猜成 true）。
  final bool? isForMainFrame;

  /// 类型化连接层错误码。
  final WebResourceErrorType type;
}

/// 主框架连接层加载失败回调。
///
/// 返回 `true` 表示调用方已接管该失败并抑制默认错误页；返回 `false` 或抛异常
/// 时保留现有错误 UI（异常只记录脱敏日志）。
///
/// 本回调只是把连接层事实透出给上层策略：不证明失败发生在初始 GET 上，也不
/// 追踪取消/重试；重试、幂等与取消策略由上层控制器决定。
typedef WebViewMainFrameLoadFailureCallback = Future<bool> Function(
  WebViewMainFrameLoadFailure failure,
);

typedef _WebViewPageSnapshot = ({
  String title,
  String readyState,
  int textLength,
  int childCount,
});

enum _WebViewMenuAction { refresh, toggleDesktopLayout, openExternal }

/// Reusable full-screen WebView page with progress bar and error handling.
class WebViewPage extends StatefulWidget {
  const WebViewPage({
    super.key,
    required this.title,
    required this.url,
    this.initialHeaders = const {},
    this.onLoadStop,
    this.confirmInitialLoad,
    this.onNavigationRequest,
    this.onMainFrameLoadFailure,
    this.enableLoginQuickFill = false,
    this.emulateDingTalkEnvironment = true,
    this.emulateWeChatEnvironment = false,
    this.preferDesktopContent = false,
    this.showWebViewBottomBackButton = false,
    this.showHomeButton = false,
    this.onHomePressed,
    this.appBarActions = const [],
    this.topNotice,
    this.customCss,
  });

  final String title;
  final String url;
  final Map<String, String> initialHeaders;
  final WebViewLoadStopCallback? onLoadStop;
  final WebViewPageLoadConfirmCallback? confirmInitialLoad;
  final WebViewNavigationRequestCallback? onNavigationRequest;

  /// 可选：连接层主框架加载失败透出（仅 `isForMainFrame == true` 触发）。
  ///
  /// 默认 null 时行为与历史一致（记录日志并展示默认错误页）。返回 `true` 的
  /// 回调会抑制默认错误页；`onReceivedHttpError` **不**触发本回调。
  final WebViewMainFrameLoadFailureCallback? onMainFrameLoadFailure;
  final bool enableLoginQuickFill;
  final bool emulateDingTalkEnvironment;
  final bool emulateWeChatEnvironment;
  final bool preferDesktopContent;
  final bool showWebViewBottomBackButton;
  final bool showHomeButton;
  final VoidCallback? onHomePressed;
  final List<Widget> appBarActions;
  final Widget? topNotice;

  /// 可选：向目标网页注入自定义 CSS（只用于内部页面的外壳适配，不改业务逻辑）。
  final String? customCss;

  @override
  State<WebViewPage> createState() => _WebViewPageState();
}

class _WebViewPageState extends State<WebViewPage> {
  double _progress = 0;
  bool _hasError = false;
  bool _initialLoadCompleted = false;
  bool _hasShownEnvHint = false;
  bool _hasFallbackToHome = false;
  bool _canGoBackInWebView = false;
  late String _currentUrl;
  InAppWebViewController? _controller;

  /// 加载代际：每次 `onLoadStart` 推进，用于让跨 await 的失败处理识别「已被新的
  /// 加载/导航取代」，避免过期结果驱动 UI 或销毁控制器。
  int _loadGeneration = 0;
  (String, String)? _savedZhengfangCredentials;
  bool _quickFillAvailable = false;
  bool _quickFillBusy = false;
  DesktopWebViewLayoutMode _desktopLayoutMode =
      DesktopWebViewLayoutMode.mobileAdapted;
  bool _isLandscape = false;

  LogConfig get _logConfig => AppLogger.instance.config.value;

  bool get _webViewLifecycleLoggingEnabled =>
      _logConfig.webviewLifecycleEnabled;

  bool get _webViewConsoleLoggingEnabled => _logConfig.webviewConsoleEnabled;

  void _logWebViewLifecycle(String message) {
    if (!_webViewLifecycleLoggingEnabled) return;
    AppLogger.instance.webview(LogLevel.debug, message);
  }

  bool _isNoisyConsoleMessage(String lowerMessage) {
    return _webViewConsoleNoiseKeywords.any(lowerMessage.contains);
  }

  @override
  void initState() {
    super.initState();
    final initialUri = Uri.tryParse(widget.url);
    final upgraded = initialUri == null
        ? null
        : upgradeTrustedAcademicHttpUri(initialUri);
    _currentUrl = upgraded?.toString() ?? widget.url;
    if (widget.enableLoginQuickFill) {
      _restoreSavedCredentials();
      _quickFillAvailable = isZhengfangQuickFillTarget(_currentUrl);
    }
  }

  @override
  void didUpdateWidget(covariant WebViewPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enableLoginQuickFill != widget.enableLoginQuickFill) {
      if (widget.enableLoginQuickFill) {
        _restoreSavedCredentials();
        _quickFillAvailable = isZhengfangQuickFillTarget(_currentUrl);
      } else {
        _quickFillAvailable = false;
      }
    }
    if (oldWidget.url != widget.url) {
      final updatedUri = Uri.tryParse(widget.url);
      final upgraded = updatedUri == null
          ? null
          : upgradeTrustedAcademicHttpUri(updatedUri);
      final nextUrl = upgraded?.toString() ?? widget.url;
      _trackCurrentUrlValue(nextUrl);
      _initialLoadCompleted = false;
      _hasError = false;
      _progress = 0;
      final controller = _controller;
      if (controller != null) {
        unawaited(
          controller
              .loadUrl(
                urlRequest: URLRequest(
                  url: WebUri(nextUrl),
                  headers: widget.initialHeaders.isEmpty
                      ? null
                      : Map<String, String>.from(widget.initialHeaders),
                ),
              )
              .catchError((Object _) {}),
        );
      }
    }
  }

  @override
  void dispose() {
    if (_isLandscape) {
      unawaited(SystemChrome.setPreferredOrientations(const []));
    }
    super.dispose();
  }

  Future<void> _toggleScreenOrientation() async {
    final nextLandscape = !_isLandscape;
    setState(() => _isLandscape = nextLandscape);
    try {
      await SystemChrome.setPreferredOrientations(
        nextLandscape
            ? const [
                DeviceOrientation.landscapeLeft,
                DeviceOrientation.landscapeRight,
              ]
            : const [],
      );
    } catch (_) {
      // 测试环境或不支持方向锁定的平台忽略异常。
    }
  }

  Future<void> _toggleDesktopLayoutMode() async {
    final nextMode =
        _desktopLayoutMode == DesktopWebViewLayoutMode.mobileAdapted
        ? DesktopWebViewLayoutMode.desktopOverview
        : DesktopWebViewLayoutMode.mobileAdapted;
    setState(() => _desktopLayoutMode = nextMode);
    await _applyDesktopWebViewAdapter(_controller);
    if (!mounted) return;
    _showHint(
      nextMode == DesktopWebViewLayoutMode.desktopOverview
          ? '已切换为原始桌面排版，可双指缩放'
          : '已恢复手机适配排版',
    );
  }

  Future<void> _applyDesktopWebViewAdapter(
    InAppWebViewController? controller,
  ) async {
    if (!widget.preferDesktopContent || controller == null) return;
    try {
      await controller.evaluateJavascript(
        source: buildDesktopWebViewAdapterScript(mode: _desktopLayoutMode),
      );
    } on MissingPluginException {
      // WebView 平台通道未就绪或处于测试环境，跳过脚本注入。
    } on UnimplementedError {
      // 测试替身未实现脚本注入。
    } catch (error) {
      _logWebViewLifecycle(
        '桌面模式客户端适配脚本注入失败: ${urlLocationForLog(_currentUrl)} '
        'error=${error.runtimeType}',
      );
    }
  }

  UnmodifiableListView<UserScript>? _buildInitialUserScripts() {
    final scripts = <UserScript>[];
    if (widget.emulateDingTalkEnvironment) {
      scripts.add(
        UserScript(
          source: '''
(function() {
  var ddMock = {
    ready: function(cb) { if (typeof cb === 'function') setTimeout(cb, 0); },
    error: function(cb) {},
    config: function() {},
    biz: {
      navigation: {
        setTitle: function() {},
        setRight: function() {},
        close: function() {}
      },
      util: {
        openLink: function(opts) {
          if (opts && opts.url) { window.location.href = opts.url; }
        }
      }
    },
    permission: {
      requestAuthCode: function(opts) {
        if (opts && typeof opts.onFail === 'function') {
          opts.onFail({ errorCode: 3, errorMessage: 'not supported' });
        }
      }
    },
    runtime: {
      permission: {
        requestAuthCode: function(opts) {
          if (opts && typeof opts.onFail === 'function') {
            opts.onFail({ errorCode: 3, errorMessage: 'not supported' });
          }
        }
      }
    },
    device: {
      notification: {
        alert: function(opts) {
          if (opts && typeof opts.onSuccess === 'function') opts.onSuccess();
        }
      }
    },
    env: { platform: 'notInDingTalk' },
    version: '7.0.0'
  };
  try {
    Object.defineProperty(window, 'dd', {
      get: function() { return ddMock; },
      set: function() {},
      configurable: false
    });
  } catch(e) {
    window.dd = ddMock;
  }
})();
''',
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        ),
      );
    }
    if (widget.preferDesktopContent) {
      scripts.add(
        UserScript(
          source: buildDesktopWebViewAdapterScript(mode: _desktopLayoutMode),
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_END,
        ),
      );
    }
    final customCss = widget.customCss?.trim();
    if (customCss != null && customCss.isNotEmpty) {
      scripts.add(
        UserScript(
          source:
              '''
(function() {
  var css = ${jsonEncode(customCss)};
  function inject() {
    if (!document.head) return;
    var style = document.createElement('style');
    style.textContent = css;
    document.head.appendChild(style);
  }
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', inject);
  } else {
    inject();
  }
})();
''',
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_END,
        ),
      );
    }
    return scripts.isEmpty ? null : UnmodifiableListView(scripts);
  }

  void _trackCurrentUrlValue(String? value) {
    if (value == null || value.isEmpty) return;

    _currentUrl = value;
    if (!widget.enableLoginQuickFill) return;

    final nextAvailable = isZhengfangQuickFillTarget(value);
    if (nextAvailable != _quickFillAvailable && mounted) {
      setState(() => _quickFillAvailable = nextAvailable);
    } else {
      _quickFillAvailable = nextAvailable;
    }
  }

  void _trackCurrentUrl(WebUri? url) {
    _trackCurrentUrlValue(url?.toString());
  }

  Future<String> _resolveLoadedUrl(
    InAppWebViewController controller,
    WebUri? reportedUrl,
  ) async {
    final reportedValue = reportedUrl?.toString();
    try {
      final controllerValue = (await controller.getUrl())?.toString();
      final resolved = selectLoadedWebViewUrl(
        fallbackUrl: _currentUrl,
        reportedUrl: reportedValue,
        controllerUrl: controllerValue,
      );
      if (reportedValue != null &&
          reportedValue.isNotEmpty &&
          controllerValue != null &&
          controllerValue.isNotEmpty &&
          reportedValue != controllerValue) {
        _logWebViewLifecycle(
          'WebView load stop URL 修正: reported=$reportedValue actual=$controllerValue',
        );
      }
      return resolved;
    } catch (error) {
      _logWebViewLifecycle('获取 WebView 当前 URL 失败：$error');
      return selectLoadedWebViewUrl(
        fallbackUrl: _currentUrl,
        reportedUrl: reportedValue,
      );
    }
  }

  Future<void> _restoreSavedCredentials() async {
    // 只加载教务凭据：统一认证/一卡通凭据不得进入 WebView 快速填充。
    final zhengfangCredentials = await CredentialStore.instance
        .loadCredentials();
    if (!mounted) return;

    setState(() {
      _savedZhengfangCredentials = zhengfangCredentials;
    });
  }

  void _showHint(String message) {
    if (!mounted) return;
    AppFeedback.toast(context, message);
  }

  void _setQuickFillBusy(bool value) {
    if (mounted) {
      setState(() => _quickFillBusy = value);
    } else {
      _quickFillBusy = value;
    }
  }

  static const _doubleBackWindow = Duration(milliseconds: 450);

  DateTime? _lastBackPressedAt;

  Future<int?> _resolveBackStepOffset(InAppWebViewController controller) async {
    try {
      final history = await controller.getCopyBackForwardList();
      final items = history?.list;
      final currentIndex = history?.currentIndex;
      if (items != null && currentIndex != null && items.isNotEmpty) {
        final urls = items
            .map((item) => item.url?.toString() ?? '')
            .toList(growable: false);
        final offset = resolveWebViewBackStepOffset(urls, currentIndex);
        AppLogger.instance.webview(
          LogLevel.info,
          'WebView history idx=$currentIndex offset=$offset '
          'urls=${urls.map(urlLocationForLog).toList()}',
        );
        return offset;
      }
    } on MissingPluginException {
      // Fallback to canGoBack below when platform channel is unavailable.
    } on UnimplementedError {
      // Fallback to canGoBack below in test fakes.
    } catch (_) {
      // Fallback to canGoBack below.
    }

    final canGoBack = await controller.canGoBack();
    return canGoBack ? -1 : null;
  }

  Future<bool> _goBackInWebViewIfPossible() async {
    final controller = _controller;
    if (controller == null || _hasError) return false;

    try {
      final stepOffset = await _resolveBackStepOffset(controller);
      if (stepOffset == null) {
        if (_canGoBackInWebView && mounted) {
          setState(() => _canGoBackInWebView = false);
        } else {
          _canGoBackInWebView = false;
        }
        return false;
      }
      if (stepOffset == -1) {
        await controller.goBack();
      } else {
        await controller.goBackOrForward(steps: stepOffset);
      }
      unawaited(_refreshWebViewBackState(controller));
      return true;
    } catch (error) {
      AppLogger.instance.webview(
        LogLevel.warn,
        'WebView 返回上一页失败：${urlLocationForLog(_currentUrl)} '
        'error=${error.runtimeType}',
      );
      return false;
    }
  }

  Future<void> _handleAppBackPressed() async {
    if (!mounted) return;

    final now = DateTime.now();
    final isDoubleTap =
        _lastBackPressedAt != null &&
        now.difference(_lastBackPressedAt!) < _doubleBackWindow;
    _lastBackPressedAt = now;
    if (isDoubleTap) {
      _returnToCampusHome();
      return;
    }

    final didGoBack = await _goBackInWebViewIfPossible();
    if (didGoBack || !mounted || _lastBackPressedAt != now) return;
    if (widget.showHomeButton) {
      await Future<void>.delayed(
        _doubleBackWindow - DateTime.now().difference(now),
      );
    }
    if (!mounted ||
        _lastBackPressedAt != now ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    _popRoute();
  }

  void _popRoute() {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
    } else {
      widget.onHomePressed?.call();
    }
  }

  void _returnToCampusHome() {
    _lastBackPressedAt = null;
    final onHome = widget.onHomePressed;
    final navigator = Navigator.of(context);
    if (onHome != null && (widget.showHomeButton || !navigator.canPop())) {
      onHome();
    } else {
      navigator.popUntil((route) => route.isFirst);
    }
  }

  Future<void> _refreshWebViewBackState([
    InAppWebViewController? controller,
  ]) async {
    final activeController = controller ?? _controller;
    if (activeController == null || _hasError) {
      if (_canGoBackInWebView && mounted) {
        setState(() => _canGoBackInWebView = false);
      } else {
        _canGoBackInWebView = false;
      }
      return;
    }

    try {
      final canGoBack = await _resolveBackStepOffset(activeController) != null;
      if (!mounted) {
        _canGoBackInWebView = canGoBack;
        return;
      }
      if (_canGoBackInWebView != canGoBack) {
        setState(() => _canGoBackInWebView = canGoBack);
      }
    } catch (_) {
      if (_canGoBackInWebView && mounted) {
        setState(() => _canGoBackInWebView = false);
      } else {
        _canGoBackInWebView = false;
      }
    }
  }

  Future<void> _reloadCurrentPage() async {
    if (_hasError) {
      setState(() {
        _hasError = false;
        _canGoBackInWebView = false;
        _progress = 0;
      });
      return;
    }

    final controller = _controller;
    if (controller == null) return;

    try {
      await controller.reload();
    } on MissingPluginException {
      if (!mounted) return;
      setState(() {
        _hasError = false;
        _canGoBackInWebView = false;
        _controller = null;
        _progress = 0;
      });
    }
  }

  void _fallbackToServiceHallHome(
    InAppWebViewController controller,
    String hint,
  ) {
    _hasFallbackToHome = true;
    _showHint(hint);
    controller.loadUrl(
      urlRequest: URLRequest(url: WebUri(_serviceHallHomeUrl)),
    );
  }

  void _handleConsoleMessage(
    InAppWebViewController controller,
    ConsoleMessage consoleMessage,
  ) {
    final message = consoleMessage.message;
    final lowerMessage = message.toLowerCase();

    if (_isNoisyConsoleMessage(lowerMessage)) {
      return;
    }

    if (!_hasShownEnvHint && lowerMessage.contains('notindingtalk')) {
      _hasShownEnvHint = true;
      AppLogger.instance.webview(
        LogLevel.info,
        'WebView 环境提示：${urlLocationForLog(_currentUrl)} 需要钉钉环境',
      );
      _showHint('当前页面依赖钉钉环境，部分功能可能受限');
      return;
    }

    final isErrorLevel =
        consoleMessage.messageLevel == ConsoleMessageLevel.ERROR;
    final isWarningLevel =
        consoleMessage.messageLevel == ConsoleMessageLevel.WARNING;

    if (isErrorLevel || isWarningLevel) {
      if (!_webViewConsoleLoggingEnabled && !isErrorLevel) {
        return;
      }
      AppLogger.instance.webview(
        isErrorLevel ? LogLevel.error : LogLevel.warn,
        'WebView console [${consoleMessage.messageLevel}] '
        'url=${urlLocationForLog(_currentUrl)} messageLength=${message.length}',
      );
      return;
    }

    if (_webViewConsoleLoggingEnabled) {
      AppLogger.instance.webview(
        LogLevel.debug,
        'WebView console [${consoleMessage.messageLevel}] '
        'url=${urlLocationForLog(_currentUrl)} messageLength=${message.length}',
      );
    }
  }

  /// 处理连接层主框架加载失败：记录脱敏诊断，把不可变
  /// 事实透出给可选回调，并按回调结果决定是否走默认错误页。
  ///
  /// 回调前捕获本地加载代际；回调 await 结束后若已 dispose 或被新的加载取代，
  /// 不再 `setState` 或销毁控制器。未提供回调时同步走历史行为，时序不变。
  Future<void> _handleMainFrameLoadFailure(
    WebResourceRequest request,
    WebResourceError error,
  ) async {
    final failure = WebViewMainFrameLoadFailure(
      url: request.url.toString(),
      method: request.method,
      isForMainFrame: request.isForMainFrame,
      type: error.type,
    );

    AppLogger.instance.webview(
      LogLevel.error,
      'WebView 加载失败: code=${error.type} '
      'url=${urlLocationForLog(failure.url)}',
    );

    final callback = widget.onMainFrameLoadFailure;
    if (callback != null) {
      final generation = _loadGeneration;
      var handled = false;
      try {
        handled = await callback(failure);
      } catch (callbackError, stackTrace) {
        // 回调异常视为未接管：保留默认错误页；日志脱敏，不写 URL token。
        AppLogger.instance.webview(
          LogLevel.warn,
          'WebView 主框架加载失败回调异常：'
          '${urlLocationForLog(failure.url)} '
          'error=${callbackError.runtimeType}',
          stackTrace: stackTrace,
        );
        handled = false;
      }

      // 回调期间页面可能已 dispose 或被新的加载取代：不再驱动 UI / 控制器。
      if (!mounted || generation != _loadGeneration) return;
      if (handled) return;
    }

    if (!mounted) return;
    setState(() {
      _hasError = true;
      _canGoBackInWebView = false;
      _controller = null;
      _progress = 0;
    });
  }

  Future<void> _handleDownload(DownloadStartRequest request) async {
    final url = request.url.toString();
    final suggested = (request.suggestedFilename ?? '').trim();
    final fileName = suggested.isEmpty ? 'attachment' : suggested;

    final enqueued = await SystemDownloader.enqueue(
      url: url,
      fileName: fileName,
      mimeType: request.mimeType,
      userAgent: request.userAgent,
      referer: _currentUrl,
    );

    if (!enqueued && defaultTargetPlatform == TargetPlatform.iOS) {
      final opened = await openInExternalBrowser(url, logPrefix: 'WebView 附件');
      AppLogger.instance.webview(
        opened ? LogLevel.info : LogLevel.warn,
        'WebView 附件 iOS 浏览器降级${opened ? '成功' : '失败'}: '
        '${urlLocationForLog(url)}',
      );
      if (!mounted) return;
      _showHint(opened ? '已在浏览器中打开：$fileName' : '下载失败，请重试');
      return;
    }

    AppLogger.instance.webview(
      enqueued ? LogLevel.info : LogLevel.warn,
      'WebView 附件下载${enqueued ? '已交给系统' : '入队失败'}: '
      '${urlLocationForLog(url)}',
    );

    if (!mounted) return;
    _showHint(enqueued ? '已开始下载：$fileName' : '下载失败，请重试');
  }

  Future<void> _inspectLoadedPage(
    InAppWebViewController controller,
    int generation,
  ) async {
    try {
      final snapshot = await _capturePageSnapshot(controller);
      if (snapshot == null || !mounted || generation != _loadGeneration) return;

      _logWebViewLifecycle(
        'WebView load stop: url=${urlLocationForLog(_currentUrl)} '
        'readyState=${snapshot.readyState} '
        'title=${snapshot.title.isEmpty ? '[empty]' : '[present]'} '
        'textLength=${snapshot.textLength} childCount=${snapshot.childCount}',
      );

      final isBlankLike = _isBlankLikeSnapshot(snapshot);
      if (!isBlankLike) return;

      final inspectedUrl = _currentUrl;
      final becameNonBlank = await _waitForNonBlankDomOrSettle(controller);
      if (!mounted ||
          generation != _loadGeneration ||
          _currentUrl != inspectedUrl ||
          becameNonBlank) {
        return;
      }

      final retrySnapshot = await _capturePageSnapshot(controller);
      if (retrySnapshot == null ||
          !mounted ||
          generation != _loadGeneration ||
          !_isBlankLikeSnapshot(retrySnapshot)) {
        return;
      }

      AppLogger.instance.webview(
        LogLevel.error,
        'WebView 疑似白屏：url=${urlLocationForLog(_currentUrl)}',
      );

      final uri = Uri.tryParse(_currentUrl);
      final isServiceHallEntry =
          uri != null &&
          uri.host.toLowerCase() == _serviceHallHost &&
          uri.path == '/mportal/start/index.html' &&
          uri.fragment.isEmpty;

      if (isServiceHallEntry && !_hasFallbackToHome) {
        _fallbackToServiceHallHome(controller, '服务大厅入口未渲染，已尝试切换到首页');
      }
    } catch (error) {
      _logWebViewLifecycle(
        'WebView 页面快照失败：${urlLocationForLog(_currentUrl)} '
        'error=${error.runtimeType}',
      );
    }
  }

  /// 基于 `MutationObserver` + `requestAnimationFrame` 等待空白页挂载首帧内容；
  /// 不使用固定 `Future.delayed` 睡眠。测试假控制器未实现 `callAsyncJavaScript`
  /// 时返回 `true` 跳过白屏误判。
  Future<bool> _waitForNonBlankDomOrSettle(
    InAppWebViewController controller,
  ) async {
    try {
      final result = await controller.callAsyncJavaScript(
        functionBody: '''
          return await new Promise((resolve) => {
            const hasContent = () => {
              const textLen = (document.body?.innerText?.trim() || '').length;
              const children = document.body?.children?.length || 0;
              return textLen > 0 || children > 0;
            };
            if (hasContent()) {
              resolve(true);
              return;
            }
            let done = false;
            let rafCount = 0;
            let observer = null;
            const finish = (nonBlank) => {
              if (done) return;
              done = true;
              if (observer) observer.disconnect();
              resolve(nonBlank);
            };
            if (document.body && typeof MutationObserver !== 'undefined') {
              observer = new MutationObserver(() => {
                if (hasContent()) finish(true);
              });
              observer.observe(document.body, {
                childList: true,
                subtree: true,
                characterData: true,
              });
            }
            const step = () => {
              if (done) return;
              if (hasContent()) {
                finish(true);
                return;
              }
              rafCount += 1;
              if (rafCount >= 20) {
                finish(false);
                return;
              }
              if (typeof requestAnimationFrame === 'function') {
                requestAnimationFrame(step);
              } else {
                finish(false);
              }
            };
            if (typeof requestAnimationFrame === 'function') {
              requestAnimationFrame(step);
            } else {
              finish(false);
            }
          });
        ''',
      );
      if (result == null) return true;
      return result.value == true;
    } on MissingPluginException {
      return true;
    } on UnimplementedError {
      return true;
    } catch (_) {
      return true;
    }
  }

  Future<_WebViewPageSnapshot?> _capturePageSnapshot(
    InAppWebViewController controller,
  ) async {
    final snapshot = await controller.evaluateJavascript(
      source: '''
        (() => {
          const title = document.title || '';
          const readyState = document.readyState || '';
          const bodyText = document.body?.innerText?.trim() || '';
          const childCount = document.body?.children?.length || 0;
          return {
            title,
            readyState,
            textLength: bodyText.length,
            childCount,
          };
        })();
      ''',
    );

    final map = snapshot is Map
        ? Map<Object?, Object?>.from(snapshot)
        : const {};
    return (
      title: '${map['title'] ?? ''}'.trim(),
      readyState: '${map['readyState'] ?? ''}'.trim(),
      textLength: int.tryParse('${map['textLength'] ?? 0}') ?? 0,
      childCount: int.tryParse('${map['childCount'] ?? 0}') ?? 0,
    );
  }

  bool _isBlankLikeSnapshot(_WebViewPageSnapshot snapshot) {
    return snapshot.textLength == 0 &&
        snapshot.childCount == 0 &&
        snapshot.readyState == 'complete';
  }

  @override
  Widget build(BuildContext context) {
    final canPopRoute = Navigator.of(context).canPop();
    final showBackButton = canPopRoute || _canGoBackInWebView;
    final showHomeButton =
        widget.showHomeButton || (_canGoBackInWebView && canPopRoute);
    final hasCustomLeading = showBackButton || showHomeButton;

    return PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleAppBackPressed();
      },
      child: Scaffold(
        appBar: GlassTopBar(
          automaticallyImplyLeading: !hasCustomLeading,
          // 顶栏左侧与 GlassTopBar 默认返回键使用同一套玻璃按钮，
          // 避免 WebView 页面看起来像另一套界面。
          leadingWidth: showBackButton && showHomeButton ? 112 : null,
          leading: hasCustomLeading
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (showBackButton)
                      CampusGlassIconButton(
                        icon: Icons.arrow_back_rounded,
                        label: _canGoBackInWebView ? '后退' : '返回',
                        onPressed: _handleAppBackPressed,
                      ),
                    if (showHomeButton)
                      CampusGlassIconButton(
                        icon: Icons.home_outlined,
                        label: '回到首页',
                        onPressed: widget.showHomeButton
                            ? _returnToCampusHome
                            : _popRoute,
                      ),
                  ],
                )
              : null,
          title: Text(widget.title),
          actions: [
            ...widget.appBarActions,
            if (widget.preferDesktopContent)
              IconButton(
                icon: Icon(
                  _isLandscape
                      ? Icons.stay_current_portrait
                      : Icons.screen_rotation_outlined,
                ),
                tooltip: _isLandscape ? '切回竖屏' : '横屏查看',
                onPressed: _toggleScreenOrientation,
              ),
            _buildWebViewPopupMenu(),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              widget.topNotice ?? const SizedBox.shrink(),
              Expanded(
                child: Stack(
                  children: [
                    if (_hasError)
                      _buildError()
                    else
                      InAppWebView(
                        initialUrlRequest: URLRequest(
                          url: WebUri(widget.url),
                          headers: widget.initialHeaders.isEmpty
                              ? null
                              : Map<String, String>.from(widget.initialHeaders),
                        ),
                        initialUserScripts: _buildInitialUserScripts(),
                        initialSettings: InAppWebViewSettings(
                          preferredContentMode: widget.preferDesktopContent
                              ? UserPreferredContentMode.DESKTOP
                              : null,
                          supportZoom: widget.preferDesktopContent
                              ? true
                              : null,
                          builtInZoomControls: widget.preferDesktopContent
                              ? true
                              : null,
                          displayZoomControls: widget.preferDesktopContent
                              ? false
                              : null,
                          javaScriptEnabled: true,
                          domStorageEnabled: true,
                          useShouldOverrideUrlLoading: true,
                          useShouldInterceptRequest: true,
                          useOnDownloadStart: true,
                          useHybridComposition: true,
                          allowsInlineMediaPlayback: true,
                          mixedContentMode:
                              MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
                          thirdPartyCookiesEnabled: true,
                          supportMultipleWindows: false,
                          useWideViewPort: true,
                          loadWithOverviewMode: true,
                          transparentBackground: true,
                          algorithmicDarkeningAllowed:
                              Theme.of(context).brightness == Brightness.dark,
                          userAgent: widget.emulateWeChatEnvironment
                              ? buildEmbeddedWeChatUserAgent(
                                  Theme.of(context).platform,
                                )
                              : null,
                          applicationNameForUserAgent:
                              widget.emulateWeChatEnvironment
                              ? null
                              : widget.emulateDingTalkEnvironment
                              ? ' DingTalk/7.0.0'
                              : null,
                        ),
                        onWebViewCreated: (c) {
                          _controller = c;
                          unawaited(_refreshWebViewBackState(c));
                          c.addJavaScriptHandler(
                            handlerName: 'ddReady',
                            callback: (args) => {'success': true},
                          );
                          c.addJavaScriptHandler(
                            handlerName: 'wxScanQRCode',
                            callback: (args) async {
                              final needResult = args.isNotEmpty
                                  ? (args.first is String
                                        ? (jsonDecode(
                                                args.first as String,
                                              )['needResult'] ??
                                              0)
                                        : 0)
                                  : 0;
                              AppLogger.instance.webview(
                                LogLevel.info,
                                'wxScanQRCode 被调用, needResult=$needResult',
                              );
                              if (!mounted) {
                                return jsonEncode({
                                  'cancelled': true,
                                  'resultStr': '',
                                });
                              }
                              final result = await Navigator.of(context)
                                  .push<Map<String, dynamic>?>(
                                    MaterialPageRoute(
                                      builder: (_) => const QrScannerPage(),
                                    ),
                                  );
                              if (result == null) {
                                return jsonEncode({
                                  'cancelled': true,
                                  'resultStr': '',
                                });
                              }
                              return jsonEncode({
                                'cancelled': false,
                                'resultStr': result['code'] as String? ?? '',
                              });
                            },
                          );
                        },
                        onLoadStart: (_, url) {
                          _loadGeneration++;
                          _trackCurrentUrl(url);
                          _logWebViewLifecycle(
                            'WebView load start: ${urlLocationForLog(_currentUrl)}',
                          );
                          if (!mounted) return;
                          setState(() {
                            _hasError = false;
                            _progress = 0;
                            if (widget.confirmInitialLoad != null &&
                                isWebViewAuthBounceUrl(_currentUrl)) {
                              _initialLoadCompleted = false;
                            }
                          });
                          unawaited(_refreshWebViewBackState());
                        },
                        onLoadStop: (controller, url) async {
                          if (!mounted) return;
                          final generation = _loadGeneration;
                          final resolvedUrl = await _resolveLoadedUrl(
                            controller,
                            url,
                          );
                          if (!mounted || generation != _loadGeneration) return;
                          _trackCurrentUrlValue(resolvedUrl);

                          // Service hall SSO strips the fragment id= param during redirect.
                          // Detect landing on /wfw without id and reload the original URL.
                          if (widget.url.contains('/business/ydd/wfw/id=') &&
                              _currentUrl.contains('/business/ydd/wfw') &&
                              !_currentUrl.contains('/id=')) {
                            await controller.loadUrl(
                              urlRequest: URLRequest(url: WebUri(widget.url)),
                            );
                            return;
                          }

                          await _inspectLoadedPage(controller, generation);
                          if (!mounted || generation != _loadGeneration) return;
                          if (widget.preferDesktopContent) {
                            await _applyDesktopWebViewAdapter(controller);
                            if (!mounted || generation != _loadGeneration) {
                              return;
                            }
                          }
                          await _refreshWebViewBackState(controller);
                          if (!mounted || generation != _loadGeneration) return;

                          final confirmCallback = widget.confirmInitialLoad;
                          if (confirmCallback != null) {
                            var confirmed = false;
                            try {
                              confirmed = await confirmCallback(
                                controller,
                                _currentUrl,
                              );
                            } on MissingPluginException {
                              confirmed = false;
                            } catch (error, stackTrace) {
                              AppLogger.instance.webview(
                                LogLevel.warn,
                                'WebView 初始加载正向校验异常：'
                                '${urlLocationForLog(_currentUrl)} '
                                'error=${error.runtimeType}',
                                stackTrace: stackTrace,
                              );
                              confirmed = false;
                            }
                            if (!mounted || generation != _loadGeneration) {
                              return;
                            }
                            if (confirmed && !_initialLoadCompleted) {
                              setState(() => _initialLoadCompleted = true);
                            }
                          } else if (!_initialLoadCompleted &&
                              !isWebViewAuthRedirectHistoryUrl(_currentUrl)) {
                            setState(() => _initialLoadCompleted = true);
                          }

                          final callback = widget.onLoadStop;
                          if (callback != null) {
                            try {
                              await callback(controller, _currentUrl);
                            } on MissingPluginException {
                              // WebView 平台通道尚未就绪，跳过回调。
                            } catch (error, stackTrace) {
                              AppLogger.instance.webview(
                                LogLevel.warn,
                                'WebView load-stop 回调失败：'
                                '${urlLocationForLog(_currentUrl)} '
                                'error=${error.runtimeType}',
                                stackTrace: stackTrace,
                              );
                            }
                          }
                        },
                        onUpdateVisitedHistory: (controller, url, _) {
                          _trackCurrentUrl(url);
                          unawaited(_refreshWebViewBackState(controller));
                        },
                        shouldOverrideUrlLoading: (controller, navigationAction) async {
                          final uri = navigationAction.request.url?.uriValue;
                          if (uri == null) {
                            return NavigationActionPolicy.ALLOW;
                          }

                          final requestCallback = widget.onNavigationRequest;
                          if (requestCallback != null &&
                              navigationAction.isForMainFrame) {
                            final policy = await requestCallback(
                              controller,
                              uri,
                            );
                            if (policy != null) return policy;
                          }

                          final upgradedAcademicUri =
                              upgradeTrustedAcademicHttpUri(uri);
                          if (upgradedAcademicUri != null) {
                            AppLogger.instance.webview(
                              LogLevel.info,
                              'WebView 将受信教务 HTTP 导航升级为 HTTPS: '
                              '${urlLocationForLog(upgradedAcademicUri.toString())}',
                            );
                            await controller.loadUrl(
                              urlRequest: URLRequest(
                                url: WebUri(upgradedAcademicUri.toString()),
                              ),
                            );
                            return NavigationActionPolicy.CANCEL;
                          }

                          final scheme = uri.scheme.toLowerCase();
                          if (scheme == 'http' || scheme == 'https') {
                            return NavigationActionPolicy.ALLOW;
                          }

                          if (isSafeExternalScheme(scheme)) {
                            await launchExternalUriFromWebView(uri);
                            return NavigationActionPolicy.CANCEL;
                          }

                          AppLogger.instance.webview(
                            LogLevel.warn,
                            'WebView 拦截非安全或未知 Scheme 跳转: $scheme '
                            '(url: ${urlLocationForLog(uri.toString())})',
                          );
                          return NavigationActionPolicy.CANCEL;
                        },
                        onConsoleMessage: (controller, consoleMessage) {
                          _handleConsoleMessage(controller, consoleMessage);
                        },
                        onDownloadStartRequest: (controller, request) {
                          unawaited(_handleDownload(request));
                        },
                        shouldInterceptRequest: (controller, request) async {
                          final uri = request.url.uriValue;

                          if (_isDeniedWeChatSdkRequest(uri)) {
                            _logWebViewLifecycle(
                              'WebView 拦截被 WebVPN 拒绝的微信 SDK，返回兼容 stub: '
                              '${urlLocationForLog(uri.toString())}',
                            );
                            return _buildWeChatSdkStubResponse();
                          }

                          return null;
                        },
                        onProgressChanged: (_, p) {
                          if (!mounted) return;
                          setState(() => _progress = p / 100);
                        },
                        onReceivedHttpError: (_, request, response) {
                          if (!(request.isForMainFrame ?? false)) return;

                          AppLogger.instance.webview(
                            LogLevel.error,
                            'WebView HTTP 错误: ${response.statusCode} '
                            '${response.reasonPhrase ?? ''} '
                            'url=${urlLocationForLog(request.url.toString())}',
                          );

                          if (!mounted) return;
                          setState(() {
                            _hasError = true;
                            _canGoBackInWebView = false;
                            _controller = null;
                            _progress = 0;
                          });
                        },
                        onReceivedError: (_, request, error) {
                          if (!(request.isForMainFrame ?? false)) return;

                          unawaited(
                            _handleMainFrameLoadFailure(request, error),
                          );
                        },
                      ),
                    if (!_initialLoadCompleted && !_hasError)
                      Positioned.fill(
                        child: ColoredBox(
                          color: Theme.of(context).colorScheme.surface,
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 240),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '正在加载${widget.title}...',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onSurfaceVariant,
                                        ),
                                  ),
                                  const SizedBox(height: 14),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(
                                      AppRadius.control,
                                    ),
                                    child: CampusProgressBar(
                                      value: _progress > 0.05
                                          ? _progress
                                          : 0.08,
                                      height: 4,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (_progress < 1 && !_hasError && _initialLoadCompleted)
                      CampusProgressBar(value: _progress),
                  ],
                ),
              ),
              _buildQuickFillBar(),
            ],
          ),
        ),
      ),
    );
  }

  // UI helper widgets are split into a part file to keep source files under 1000 lines.
}
