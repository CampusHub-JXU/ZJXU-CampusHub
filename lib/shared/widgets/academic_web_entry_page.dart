import 'dart:async';

import 'package:prism_ui/campus.dart';
import 'package:dio/dio.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:material_ui/material_ui.dart';

import '../../core/auth/academic_evaluation.dart';
import '../../core/auth/academic_web_entry_preparer.dart';
import '../../core/network/webvpn_compat.dart';
import '../../core/auth/academic_cas_sso_adapter.dart';
import '../../core/auth/unified_auth.dart';
import '../../core/auth/zhengfang_auth.dart';
import '../../core/logging/app_logger.dart';
import '../../core/maintenance_window.dart';
import '../../core/network/campus_network_controller.dart';
import '../../core/network/webview_direct_route.dart';
import 'glass_top_bar.dart';
import 'app_error_view.dart';
import 'app_feedback.dart';
import 'academic_evaluation_page.dart';
import 'auth_required_view.dart';
import 'login_shell.dart';
import 'webview_page.dart';

/// 教务 H5 入口页面的 UI 状态。
enum AcademicEntryPageStatus {
  /// 正在 headless 准备直连入口。
  preparing,

  /// 准备就绪，WebView 已挂载。
  ready,

  /// 需要统一认证（CAS）会话。
  needsUnifiedLogin,

  /// 需要教务会话。
  needsAcademicLogin,

  /// 教务会话有效，但学校强制要求先完成学生评教。
  needsStudentEvaluation,

  /// 暂不可用：可手动重试。
  unavailable,

  /// 被拒绝：不可重试。
  denied,
}

enum _AcademicWebBounceKind { unifiedAuth, academicAuth, routeMismatch }

/// 受信教务 H5 入口页面（直连 `jwzx.zjxu.edu.cn`，不再切换或回退至 WebVPN）。
class AcademicWebEntryPage extends StatefulWidget {
  const AcademicWebEntryPage({
    super.key,
    required this.title,
    this.jsdm = 'xs',
    this.loginDescription = '账号为校园一卡通号或学号',
    this.onHomePressed,
    this.autoPromptLogin = true,
    this.preparer,
    this.unifiedLoginPrompt,
    this.academicLoginPrompt,
    this.webViewDirectRoute,
    this.onConfirmedLoad,
  });

  final String title;

  /// 受信入口的 `jsdm`（仅 `xs` / `query`）。
  final String jsdm;
  final String loginDescription;
  final VoidCallback? onHomePressed;
  final WebViewLoadStopCallback? onConfirmedLoad;

  /// 需要登录时是否自动弹出原生登录弹窗（只自动弹一次）。
  final bool autoPromptLogin;

  @visibleForTesting
  final AcademicWebEntryPreparer? preparer;

  @visibleForTesting
  final Future<bool> Function(BuildContext context)? unifiedLoginPrompt;

  @visibleForTesting
  final Future<bool> Function(BuildContext context)? academicLoginPrompt;

  @visibleForTesting
  final WebViewDirectRoute? webViewDirectRoute;

  @override
  State<AcademicWebEntryPage> createState() => AcademicWebEntryPageState();
}

@visibleForTesting
class AcademicWebEntryPageState extends State<AcademicWebEntryPage> {
  static const int maxRecoveryAttempts = 1;

  AcademicWebEntryPreparer get _preparer =>
      widget.preparer ?? AcademicWebEntryPreparer.instance;

  AcademicEntryPageStatus _status = AcademicEntryPageStatus.preparing;
  String _errorMessage = '';
  bool _errorRetryable = false;

  String? _readyUrl;
  Map<String, String> _readyHeaders = const <String, String>{};
  Key _webViewKey = UniqueKey();

  int _generation = 0;
  CancelToken? _prepareToken;

  bool _loginPromptInFlight = false;
  bool _unifiedPromptAutoShown = false;
  bool _academicPromptAutoShown = false;

  Future<WebViewDirectLease?>? _directLeaseFuture;
  bool? _directLeaseApplied;
  bool _directRouteHintPending = false;
  bool _directRouteHintShown = false;
  int _activeNetworkGeneration = 0;
  int _preparingNetworkGeneration = 0;
  bool _networkHandoverPending = false;
  bool _lastKnownVpnActive = false;

  int _recoveryAttempts = 0;
  ZhengfangMode _activeMode = ZhengfangMode.direct;
  bool _casHandoff = false;
  int _networkPreparationRetries = 0;
  bool _webViewPositiveConfirmed = false;

  String _evaluationUrl = '';
  Map<String, String> _evaluationHeaders = const <String, String>{};
  ZhengfangMode _evaluationMode = ZhengfangMode.direct;
  bool _evaluationAutoOpened = false;
  bool _evaluationPromptInFlight = false;

  WebViewDirectRoute get _directRoute =>
      widget.webViewDirectRoute ?? WebViewDirectRoute.instance;

  @override
  void initState() {
    super.initState();
    final snap = CampusNetworkController.instance.snapshot.value;
    _activeNetworkGeneration = CampusNetworkController.instance.generation;
    _lastKnownVpnActive =
        snap?.vpnActive == true || snap?.isBypassBlocked == true;
    CampusNetworkController.instance.snapshot.addListener(
      _onNetworkSnapshotChanged,
    );
    _directLeaseFuture = _acquireDirectRoute();
    unawaited(_prepare(resetRecovery: true));
  }

  @override
  void didUpdateWidget(covariant AcademicWebEntryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.jsdm != widget.jsdm) {
      unawaited(_prepare(resetRecovery: true));
    }
  }

  void _onNetworkSnapshotChanged() {
    if (!mounted) return;
    final snap = CampusNetworkController.instance.snapshot.value;
    final nextVpnActive =
        snap?.vpnActive == true || snap?.isBypassBlocked == true;
    final nextHandover =
        snap != null &&
        _status == AcademicEntryPageStatus.ready &&
        snap.generation > _activeNetworkGeneration;
    if (nextHandover != _networkHandoverPending ||
        nextVpnActive != _lastKnownVpnActive) {
      setState(() {
        _lastKnownVpnActive = nextVpnActive;
        if (nextHandover) {
          _networkHandoverPending = true;
        }
      });
    }
  }

  Future<WebViewDirectLease?> _acquireDirectRoute() async {
    try {
      final lease = await _directRoute.acquireIfDartDirect();
      if (lease != null &&
          !lease.applied &&
          defaultTargetPlatform == TargetPlatform.android) {
        _directRouteHintPending = true;
      }
      _directLeaseApplied = lease == null || lease.applied;
      return lease;
    } catch (error, stackTrace) {
      _directLeaseApplied = false;
      AppLogger.instance.webview(
        LogLevel.warn,
        '教务 H5 入口取得 WebView 直连租约失败',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  void _releaseDirectRoute() {
    final future = _directLeaseFuture;
    _directLeaseFuture = null;
    if (future == null) return;
    unawaited(
      future.then<void>((lease) => lease?.release(), onError: (Object _) {}),
    );
  }

  void _maybeShowDirectRouteHint() {
    if (!_directRouteHintPending || _directRouteHintShown) return;
    _directRouteHintShown = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      AppFeedback.toast(
        context,
        '无法让网页绕过系统代理，若已开启代理/VPN 可能需要在网页内重新登录；'
        '可关闭代理或将 jwzx.zjxu.edu.cn 设为直连',
        dedupeKey: 'academic-web-entry-proxy-hint',
        duration: const Duration(seconds: 6),
      );
    });
  }

  @override
  void deactivate() {
    _cancelInflight('academic web entry page deactivated');
    super.deactivate();
  }

  @override
  void dispose() {
    CampusNetworkController.instance.snapshot.removeListener(
      _onNetworkSnapshotChanged,
    );
    _cancelInflight('academic web entry page disposed');
    _releaseDirectRoute();
    super.dispose();
  }

  void _cancelInflight(String reason) {
    final prepare = _prepareToken;
    _prepareToken = null;
    if (prepare != null && !prepare.isCancelled) {
      prepare.cancel(reason);
    }
  }

  Future<void> _prepare({
    bool resetRecovery = false,
    bool useWebVpn = false,
  }) async {
    _casHandoff = false;
    if (resetRecovery) {
      _recoveryAttempts = 0;
      _networkPreparationRetries = 0;
    }
    _webViewPositiveConfirmed = false;
    final generation = ++_generation;
    final previous = _prepareToken;
    if (previous != null && !previous.isCancelled) {
      previous.cancel('superseded by a new academic entry preparation');
    }
    final token = CancelToken();
    _prepareToken = token;
    _preparingNetworkGeneration = CampusNetworkController.instance.generation;

    if (mounted) {
      setState(() {
        _status = AcademicEntryPageStatus.preparing;
        _errorMessage = '';
        _errorRetryable = false;
      });
    }

    final lease = await _directLeaseFuture;
    _directLeaseApplied ??= lease == null || lease.applied;
    if (!mounted || generation != _generation || token.isCancelled) return;

    AcademicWebEntryResult result;
    try {
      result = await _preparer.prepare(
        jsdm: widget.jsdm,
        cancelToken: token,
        useWebVpn: useWebVpn,
      );
    } catch (error, stackTrace) {
      AppLogger.instance.webview(
        LogLevel.warn,
        '教务 H5 入口准备异常',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted || generation != _generation || token.isCancelled) return;
      _applyResult(const AcademicWebEntryUnavailable('教务入口准备失败'));
      return;
    }
    if (!mounted || generation != _generation || token.isCancelled) return;

    final networkChangedDuringPrepare =
        CampusNetworkController.instance.generation !=
            _preparingNetworkGeneration ||
        (result is AcademicWebEntryStale &&
            result.reason == AcademicWebEntryStaleReason.networkChanged);
    if (networkChangedDuringPrepare) {
      if (_networkPreparationRetries < 1) {
        _networkPreparationRetries++;
        unawaited(_prepare(resetRecovery: false));
      } else {
        _showError('检测到网络切换，请重试', retryable: true);
      }
      return;
    }

    _applyResult(result);
  }

  void _applyResult(AcademicWebEntryResult result) {
    switch (result) {
      case final AcademicWebEntryReady ready:
        _activateEntry(ready);
      case AcademicWebEntryNeedsUnifiedLogin():
        _showUnifiedRequired();
      case AcademicWebEntryNeedsAcademicLogin():
        _showAcademicRequired();
      case final AcademicWebEntryNeedsEvaluation evaluation:
        _showStudentEvaluation(evaluation);
      case AcademicWebEntryUnavailable(:final message):
        _showError(message, retryable: true);
      case AcademicWebEntryDenied(:final message):
        _showError(message, retryable: false);
      case AcademicWebEntryStale():
        return;
    }
  }

  void _activateEntry(AcademicWebEntryReady ready) {
    _generation++;
    final snap = CampusNetworkController.instance.snapshot.value;
    _activeNetworkGeneration = CampusNetworkController.instance.generation;
    _lastKnownVpnActive =
        snap?.vpnActive == true || snap?.isBypassBlocked == true;
    _networkHandoverPending = false;
    _webViewPositiveConfirmed = false;
    _evaluationAutoOpened = false;
    _readyUrl = ready.url;
    _activeMode = ready.selectedMode;
    _readyHeaders = ready.headers;
    _webViewKey = UniqueKey();
    if (!mounted) return;
    setState(() {
      _status = AcademicEntryPageStatus.ready;
      _errorMessage = '';
      _errorRetryable = false;
    });
    if (_activeMode == ZhengfangMode.direct) _maybeShowDirectRouteHint();
  }

  void _showError(String message, {required bool retryable}) {
    if (!mounted) return;
    setState(() {
      _status = retryable
          ? AcademicEntryPageStatus.unavailable
          : AcademicEntryPageStatus.denied;
      _errorMessage = message;
      _errorRetryable = retryable;
    });
  }

  void _showUnifiedRequired() {
    if (!mounted) return;
    setState(() => _status = AcademicEntryPageStatus.needsUnifiedLogin);
    if (!widget.autoPromptLogin || _unifiedPromptAutoShown) return;
    _unifiedPromptAutoShown = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_presentUnifiedLogin());
    });
  }

  void _showAcademicRequired() {
    if (!mounted) return;
    setState(() => _status = AcademicEntryPageStatus.needsAcademicLogin);
    if (!widget.autoPromptLogin || _academicPromptAutoShown) return;
    _academicPromptAutoShown = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_presentAcademicLogin());
    });
  }

  void _showStudentEvaluation(AcademicWebEntryNeedsEvaluation evaluation) {
    if (!mounted) return;
    setState(() {
      _status = AcademicEntryPageStatus.needsStudentEvaluation;
      _evaluationUrl = evaluation.url;
      _evaluationHeaders = evaluation.headers;
      _evaluationMode = evaluation.selectedMode;
      _errorMessage = '';
      _errorRetryable = false;
    });
    _autoOpenEvaluationPage();
  }

  void _showStudentEvaluationFromWebView() {
    if (!mounted) return;
    setState(() {
      _status = AcademicEntryPageStatus.needsStudentEvaluation;
      _evaluationUrl = '';
      _evaluationHeaders = const <String, String>{};
      _evaluationMode = _activeMode;
      _errorMessage = '';
      _errorRetryable = false;
    });
    _autoOpenEvaluationPage();
  }

  void _autoOpenEvaluationPage() {
    if (_evaluationAutoOpened) return;
    _evaluationAutoOpened = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_openEvaluationPage());
    });
  }

  Future<void> _openEvaluationPage() async {
    if (!mounted || _evaluationPromptInFlight) return;
    _evaluationPromptInFlight = true;
    bool completed = false;
    try {
      completed = await showAcademicEvaluationPage(
        context,
        initialUrl: _evaluationUrl.isEmpty ? null : _evaluationUrl,
        initialHeaders: _evaluationHeaders,
        selectedMode: _evaluationMode,
        preparer: widget.preparer,
        webViewDirectRoute: widget.webViewDirectRoute,
      );
    } catch (error, stackTrace) {
      AppLogger.instance.webview(
        LogLevel.warn,
        '学生评教页打开异常',
        error: error,
        stackTrace: stackTrace,
      );
    } finally {
      _evaluationPromptInFlight = false;
    }
    if (!mounted) return;
    if (completed) {
      await _prepare(resetRecovery: true);
    }
  }

  Future<void> _presentUnifiedLogin() async {
    if (!mounted || _loginPromptInFlight) return;
    _loginPromptInFlight = true;
    bool loggedIn = false;
    try {
      final prompt = widget.unifiedLoginPrompt;
      loggedIn = prompt != null
          ? await prompt(context)
          : await showUnifiedAuthLoginModal(
              context,
              title: '登录统一认证',
              description: widget.loginDescription,
            );
    } catch (error, stackTrace) {
      AppLogger.instance.webview(
        LogLevel.warn,
        '统一认证登录弹窗打开失败',
        error: error,
        stackTrace: stackTrace,
      );
    } finally {
      _loginPromptInFlight = false;
    }
    if (!mounted || !loggedIn) return;
    await _prepare(resetRecovery: true);
  }

  Future<void> _presentAcademicLogin({bool initialLegacyDirect = false}) async {
    if (!mounted || _loginPromptInFlight) return;
    _loginPromptInFlight = true;
    bool loggedIn = false;
    try {
      final prompt = widget.academicLoginPrompt;
      loggedIn = prompt != null
          ? await prompt(context)
          : await showAcademicSystemLoginModal(
              context,
              initialLegacyDirect: initialLegacyDirect,
            );
    } catch (error, stackTrace) {
      AppLogger.instance.webview(
        LogLevel.warn,
        '教务登录弹窗打开失败',
        error: error,
        stackTrace: stackTrace,
      );
    } finally {
      _loginPromptInFlight = false;
    }
    if (!mounted || !loggedIn) return;
    await _prepare(resetRecovery: true);
  }

  void _onManualUnifiedLogin() {
    unawaited(_presentUnifiedLogin());
  }

  void _onManualAcademicLogin() {
    unawaited(_presentAcademicLogin());
  }

  void _onManualRetry() {
    unawaited(_prepare(resetRecovery: true));
  }

  Widget get _directLoginButton => CampusButton(
    variant: CampusButtonVariant.ghost,
    onPressed: () => _presentAcademicLogin(initialLegacyDirect: true),
    child: const Text('使用学号密码直连教务'),
  );

  Future<NavigationActionPolicy?> _handleWebViewNavigationRequest(
    InAppWebViewController controller,
    Uri uri,
  ) async {
    final target = uri.toString();
    if (_activeMode == ZhengfangMode.direct &&
        WebVpnCompat.isAcademicProxy(uri)) {
      unawaited(
        _handleWebViewBounce(
          target,
          kind: _AcademicWebBounceKind.routeMismatch,
        ),
      );
      return NavigationActionPolicy.CANCEL;
    }
    if (AcademicEvaluation.isEvaluationUrl(uri)) {
      _showStudentEvaluationFromWebView();
      return NavigationActionPolicy.CANCEL;
    }
    if (_casHandoff && !WebVpnCompat.isAcademicProxy(uri)) {
      if (!AcademicCasSsoAdapter.isTrustedSsoUri(uri)) {
        _showError('统一认证跳转到了非受信入口', retryable: true);
        return NavigationActionPolicy.CANCEL;
      }
      if (uri.host == AcademicCasSsoAdapter.newcaHost) return null;
    }
    if (isWebViewAuthBounceUrl(target)) {
      unawaited(
        _handleWebViewBounce(target, kind: _AcademicWebBounceKind.unifiedAuth),
      );
      return NavigationActionPolicy.CANCEL;
    }
    if (isWebViewAcademicLoginBounceUrl(target)) {
      unawaited(
        _handleWebViewBounce(target, kind: _AcademicWebBounceKind.academicAuth),
      );
      return NavigationActionPolicy.CANCEL;
    }
    if (isWebVpnHostUrl(target) &&
        !(_activeMode == ZhengfangMode.webVpn &&
            WebVpnCompat.isAcademicProxy(uri))) {
      unawaited(
        _handleWebViewBounce(
          target,
          kind: _AcademicWebBounceKind.routeMismatch,
        ),
      );
      return NavigationActionPolicy.CANCEL;
    }
    return null;
  }

  Future<bool> _confirmWebViewLoad(
    InAppWebViewController controller,
    String currentUrl,
  ) async {
    if (!mounted || _status != AcademicEntryPageStatus.ready) {
      return false;
    }

    final uri = Uri.tryParse(currentUrl.trim());
    if (uri != null && AcademicEvaluation.isEvaluationUrl(uri)) {
      _showStudentEvaluationFromWebView();
      return false;
    }
    final academicProxy = uri != null && WebVpnCompat.isAcademicProxy(uri);
    if (_activeMode == ZhengfangMode.direct && academicProxy) {
      unawaited(
        _handleWebViewBounce(
          currentUrl,
          kind: _AcademicWebBounceKind.routeMismatch,
        ),
      );
      return false;
    }
    if (isWebViewAuthBounceUrl(currentUrl)) {
      unawaited(
        _handleWebViewBounce(
          currentUrl,
          kind: _AcademicWebBounceKind.unifiedAuth,
        ),
      );
      return false;
    }
    if (isWebViewAcademicLoginBounceUrl(currentUrl)) {
      unawaited(
        _handleWebViewBounce(
          currentUrl,
          kind: _AcademicWebBounceKind.academicAuth,
        ),
      );
      return false;
    }
    final proxy = _activeMode == ZhengfangMode.webVpn && academicProxy;
    if (isWebVpnHostUrl(currentUrl) && !proxy) {
      unawaited(
        _handleWebViewBounce(
          currentUrl,
          kind: _AcademicWebBounceKind.routeMismatch,
        ),
      );
      return false;
    }

    if (_casHandoff && uri?.host == AcademicCasSsoAdapter.newcaHost) {
      return false;
    }
    if (_casHandoff && uri?.path == '/jwglxt/zfssologin') return false;
    final host = uri?.host.toLowerCase() ?? '';
    if (host != 'jwzx.zjxu.edu.cn' && !proxy) {
      if (isSsoIntermediateLandingUrl(currentUrl)) {
        return false;
      }
      unawaited(
        _handleWebViewBounce(
          currentUrl,
          kind: _AcademicWebBounceKind.routeMismatch,
        ),
      );
      return false;
    }

    final domProbe = await _probeAcademicDom(controller);
    if (!mounted || _status != AcademicEntryPageStatus.ready) {
      return false;
    }

    if (domProbe != null) {
      if (domProbe.hasZhengfangLoginForm) {
        unawaited(
          _handleWebViewBounce(
            currentUrl,
            kind: _AcademicWebBounceKind.academicAuth,
          ),
        );
        return false;
      }
      if (domProbe.hasCasLoginForm) {
        unawaited(
          _handleWebViewBounce(
            currentUrl,
            kind: _AcademicWebBounceKind.unifiedAuth,
          ),
        );
        return false;
      }
      if (!domProbe.hasPositiveEvidence &&
          !isZhengfangAuthenticatedUrl(currentUrl)) {
        return false;
      }
    } else if (!isZhengfangAuthenticatedUrl(currentUrl) &&
        !(uri?.path.toLowerCase().startsWith('/jwglxt/') ?? false)) {
      return false;
    }

    if (_casHandoff) {
      _casHandoff = false;
      final target = AcademicWebEntryPreparer.trustedEntryUrl(
        jsdm: widget.jsdm,
      )!;
      if (currentUrl != target) {
        await controller.loadUrl(urlRequest: URLRequest(url: WebUri(target)));
        return false;
      }
    }
    _webViewPositiveConfirmed = true;
    return true;
  }

  Future<_AcademicDomProbe?> _probeAcademicDom(
    InAppWebViewController controller,
  ) async {
    try {
      final raw = await controller.evaluateJavascript(
        source: '''
          (() => {
            const html = document.documentElement?.innerHTML || '';
            const textLen = (document.body?.innerText?.trim() || '').length;
            const hasZfForm = Boolean(
              document.querySelector('#yhm, input[name="yhm"]') &&
              document.querySelector('#mm, input[name="mm"]')
            );
            const hasCasForm = Boolean(
              document.querySelector('#fm1') &&
              document.querySelector('input[name="execution"], input[name="lt"]')
            );
            const hasPositiveMarker =
              html.includes('/xtgl/index_initMenu.html') ||
              html.includes('/xtgl/index_cxYhxxIndex.html') ||
              html.includes('sessionUserKey') ||
              Boolean(document.querySelector('#navbar-header, .navbar, #cdNav, .nav, iframe'));
            return {
              hasZfForm,
              hasCasForm,
              hasPositiveMarker,
              textLen,
            };
          })();
        ''',
      );
      if (raw is! Map) return null;
      final map = Map<Object?, Object?>.from(raw);
      final textLen = int.tryParse('${map['textLen'] ?? 0}') ?? 0;
      return _AcademicDomProbe(
        hasZhengfangLoginForm: map['hasZfForm'] == true,
        hasCasLoginForm: map['hasCasForm'] == true,
        hasPositiveEvidence: map['hasPositiveMarker'] == true || textLen > 0,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _handleWebViewBounce(
    String currentUrl, {
    required _AcademicWebBounceKind kind,
  }) async {
    if (!mounted || _status != AcademicEntryPageStatus.ready) return;

    if (_recoveryAttempts < maxRecoveryAttempts) {
      _recoveryAttempts++;
      if (kind != _AcademicWebBounceKind.routeMismatch &&
          _activeMode == ZhengfangMode.direct) {
        final entry = AcademicCasSsoAdapter.entryUri.toString();
        final generation = ++_generation;
        setState(() => _status = AcademicEntryPageStatus.preparing);
        try {
          await UnifiedAuthService.instance.syncCookiesToWebViewForUrl(
            entry,
            verify: true,
          );
        } catch (_) {
          if (mounted && generation == _generation) _showUnifiedRequired();
          return;
        }
        if (!mounted || generation != _generation) return;
        setState(() {
          _casHandoff = true;
          _readyUrl = entry;
          _readyHeaders = const {};
          _webViewKey = UniqueKey();
          _status = AcademicEntryPageStatus.ready;
        });
        return;
      }
      AppLogger.instance.webview(
        LogLevel.warn,
        '教务 WebView 命中认证/路由回跳 ($kind)，执行有界重准备 '
        'attempt=$_recoveryAttempts/$maxRecoveryAttempts',
      );
      _casHandoff = false;
      await _prepare(
        useWebVpn:
            _activeMode == ZhengfangMode.webVpn ||
            WebVpnCompat.isAcademicProxy(Uri.parse(currentUrl)),
      );
      return;
    }

    final netSnap = CampusNetworkController.instance.snapshot.value;
    final routeMismatchActive =
        kind == _AcademicWebBounceKind.routeMismatch ||
        (_activeMode == ZhengfangMode.direct &&
            (_directLeaseApplied == false ||
                netSnap?.vpnActive == true ||
                netSnap?.isBypassBlocked == true));

    if (routeMismatchActive) {
      AppLogger.instance.webview(
        LogLevel.warn,
        '教务 WebView 有界恢复后仍出现路由/会话不一致 ($kind)，如实报告网络路由不匹配',
      );
      _showError(_routeMismatchMessage(kind), retryable: true);
      return;
    }

    AppLogger.instance.webview(
      LogLevel.warn,
      '教务 WebView 有界恢复耗尽 ($kind)，停在原生登录引导等待用户操作',
    );
    setState(() {
      _status = kind == _AcademicWebBounceKind.unifiedAuth
          ? AcademicEntryPageStatus.needsUnifiedLogin
          : AcademicEntryPageStatus.needsAcademicLogin;
    });
  }

  String _routeMismatchMessage(_AcademicWebBounceKind kind) {
    if (kind == _AcademicWebBounceKind.routeMismatch) {
      return '网页被重定向至 WebVPN 或非直连入口，与应用当前直连路由不一致，'
          '请检查校园网连接或关闭系统 VPN/代理后重试';
    }
    return '网页内教务会话校验未通过，可能因系统 VPN/代理导致网页与客户端出口网络不一致；'
        '请关闭 VPN/代理或将 jwzx.zjxu.edu.cn 设为直连后重试';
  }

  Widget _scaffold(Widget body) {
    return Scaffold(
      appBar: GlassTopBar(
        automaticallyImplyLeading: true,
        title: Text(widget.title),
      ),
      body: body,
    );
  }

  @override
  Widget build(BuildContext context) {
    switch (_status) {
      case AcademicEntryPageStatus.preparing:
        return _scaffold(const Center(child: CampusSpinner()));
      case AcademicEntryPageStatus.ready:
        final netSnap = CampusNetworkController.instance.snapshot.value;
        return WebViewPage(
          key: _webViewKey,
          title: widget.title,
          url: _readyUrl!,
          initialHeaders: _readyHeaders,
          onNavigationRequest: _handleWebViewNavigationRequest,
          confirmInitialLoad: (controller, url) async {
            final confirmed = await _confirmWebViewLoad(controller, url);
            if (confirmed) {
              final callback = widget.onConfirmedLoad;
              if (callback != null) unawaited(callback(controller, url));
            }
            return confirmed;
          },
          onHomePressed: widget.onHomePressed,
          appBarActions: [
            if (_networkHandoverPending)
              WebViewNetworkAction(onReconnect: _onManualRetry)
            else if (netSnap?.vpnActive == true ||
                netSnap?.isBypassBlocked == true)
              const WebViewNetworkAction(),
          ],
        );
      case AcademicEntryPageStatus.needsUnifiedLogin:
        return _scaffold(
          AuthRequiredView(
            title: '需要统一认证后继续',
            message: widget.loginDescription,
            buttonLabel: '登录统一认证',
            onAction: _onManualUnifiedLogin,
            secondaryAction: _directLoginButton,
            icon: Icons.account_balance_outlined,
          ),
        );
      case AcademicEntryPageStatus.needsAcademicLogin:
        return _scaffold(
          AuthRequiredView(
            title: '需要登录后继续',
            message: widget.loginDescription,
            buttonLabel: '登录教务系统',
            onAction: _onManualAcademicLogin,
            icon: Icons.school_outlined,
          ),
        );
      case AcademicEntryPageStatus.needsStudentEvaluation:
        return _scaffold(
          AuthRequiredView(
            title: '需要完成学生评教',
            message:
                '学校要求先完成学生评教，未完成时无法进入教务系统。'
                '这是学校流程要求，不是本 App 故障；完成全部评教后返回即可继续。',
            buttonLabel: '去完成评教',
            onAction: () => unawaited(_openEvaluationPage()),
            icon: Icons.assignment_outlined,
          ),
        );
      case AcademicEntryPageStatus.unavailable:
        return _scaffold(
          AppErrorView(
            message: appendMaintenanceHint(
              _errorMessage.isEmpty ? '暂时无法连接教务系统，请稍后重试' : _errorMessage,
            ),
            onRetry: _onManualRetry,
            secondaryAction: _directLoginButton,
          ),
        );
      case AcademicEntryPageStatus.denied:
        return _scaffold(
          AppErrorView(title: '无法打开教务系统', message: _errorMessage),
        );
    }
  }

  @visibleForTesting
  AcademicEntryPageStatus get debugStatus => _status;

  @visibleForTesting
  String? get debugReadyUrl => _readyUrl;

  @visibleForTesting
  Map<String, String> get debugReadyHeaders => _readyHeaders;

  @visibleForTesting
  ZhengfangMode get debugReadyMode => _activeMode;

  @visibleForTesting
  bool get debugErrorRetryable => _errorRetryable;

  @visibleForTesting
  int get debugGeneration => _generation;

  @visibleForTesting
  CancelToken? get debugPrepareToken => _prepareToken;

  @visibleForTesting
  bool get debugWebViewPositiveConfirmed => _webViewPositiveConfirmed;

  @visibleForTesting
  int get debugRecoveryAttempts => _recoveryAttempts;
}

/// 教务 WebView 顶栏的网络状态动作。
///
/// 网络切换后提供显式重连；系统 VPN/代理在位时只展示可解释的状态提示，
/// 不阻断页面，也不把 WebView 路由问题伪装成认证失败。
class WebViewNetworkAction extends StatelessWidget {
  const WebViewNetworkAction({super.key, this.onReconnect});

  final VoidCallback? onReconnect;

  @override
  Widget build(BuildContext context) {
    final reconnect = onReconnect;
    if (reconnect != null) {
      return IconButton(
        tooltip: '检测到网络切换，重新连接',
        onPressed: reconnect,
        icon: const Icon(Icons.refresh),
      );
    }
    return IconButton(
      tooltip: '检测到系统 VPN/代理',
      onPressed: () {
        AppFeedback.toast(
          context,
          '原生请求走物理直连；WebView 网页流量仍可能经由系统 VPN/TUN',
          dedupeKey: 'academic-webview-vpn-hint',
        );
      },
      icon: const Icon(Icons.info_outline),
    );
  }
}

class _AcademicDomProbe {
  const _AcademicDomProbe({
    required this.hasZhengfangLoginForm,
    required this.hasCasLoginForm,
    required this.hasPositiveEvidence,
  });

  final bool hasZhengfangLoginForm;
  final bool hasCasLoginForm;
  final bool hasPositiveEvidence;
}
