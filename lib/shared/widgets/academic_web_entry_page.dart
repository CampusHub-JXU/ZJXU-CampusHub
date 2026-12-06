import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/academic_web_entry_preparer.dart';
import '../../core/auth/zhengfang_auth.dart';
import '../../core/logging/app_logger.dart';
import '../../core/maintenance_window.dart';
import '../../core/network/webview_direct_route.dart';
import 'app_app_bar.dart';
import 'app_error_view.dart';
import 'app_feedback.dart';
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

  /// 暂不可用：可手动重试。
  unavailable,

  /// 被拒绝：不可重试。
  denied,
}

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
  });

  final String title;

  /// 受信入口的 `jsdm`（仅 `xs` / `query`）。
  final String jsdm;
  final String loginDescription;
  final VoidCallback? onHomePressed;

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
  bool _directRouteHintPending = false;
  bool _directRouteHintShown = false;

  WebViewDirectRoute get _directRoute =>
      widget.webViewDirectRoute ?? WebViewDirectRoute.instance;

  @override
  void initState() {
    super.initState();
    _directLeaseFuture = _acquireDirectRoute();
    unawaited(_prepare());
  }

  Future<WebViewDirectLease?> _acquireDirectRoute() async {
    try {
      final lease = await _directRoute.acquireIfDartDirect();
      if (lease != null && !lease.applied) {
        _directRouteHintPending = true;
      }
      return lease;
    } catch (error, stackTrace) {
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

  Future<void> _prepare() async {
    final generation = ++_generation;
    final previous = _prepareToken;
    if (previous != null && !previous.isCancelled) {
      previous.cancel('superseded by a new academic entry preparation');
    }
    final token = CancelToken();
    _prepareToken = token;

    if (mounted) {
      setState(() {
        _status = AcademicEntryPageStatus.preparing;
        _errorMessage = '';
        _errorRetryable = false;
      });
    }

    await _directLeaseFuture;
    if (!mounted || generation != _generation || token.isCancelled) return;

    AcademicWebEntryResult result;
    try {
      result = await _preparer.prepare(jsdm: widget.jsdm, cancelToken: token);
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
    _readyUrl = ready.url;
    _readyHeaders = ready.headers;
    _webViewKey = UniqueKey();
    if (!mounted) return;
    setState(() {
      _status = AcademicEntryPageStatus.ready;
      _errorMessage = '';
      _errorRetryable = false;
    });
    _maybeShowDirectRouteHint();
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
    await _prepare();
  }

  Future<void> _presentAcademicLogin() async {
    if (!mounted || _loginPromptInFlight) return;
    _loginPromptInFlight = true;
    bool loggedIn = false;
    try {
      final prompt = widget.academicLoginPrompt;
      loggedIn = prompt != null
          ? await prompt(context)
          : await showAcademicSystemLoginModal(context);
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
    await _prepare();
  }

  void _onManualUnifiedLogin() {
    unawaited(_presentUnifiedLogin());
  }

  void _onManualAcademicLogin() {
    unawaited(_presentAcademicLogin());
  }

  void _onManualRetry() {
    unawaited(_prepare());
  }

  Widget _scaffold(Widget body) {
    return Scaffold(
      appBar: AppAppBar(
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
        return _scaffold(const Center(child: CircularProgressIndicator()));
      case AcademicEntryPageStatus.ready:
        return WebViewPage(
          key: _webViewKey,
          title: widget.title,
          url: _readyUrl!,
          initialHeaders: _readyHeaders,
          onHomePressed: widget.onHomePressed,
        );
      case AcademicEntryPageStatus.needsUnifiedLogin:
        return _scaffold(
          AuthRequiredView(
            title: '需要统一认证后继续',
            message: widget.loginDescription,
            buttonLabel: '登录统一认证',
            onAction: _onManualUnifiedLogin,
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
      case AcademicEntryPageStatus.unavailable:
        return _scaffold(
          AppErrorView(
            message: appendMaintenanceHint(
              _errorMessage.isEmpty ? '暂时无法连接教务系统，请稍后重试' : _errorMessage,
            ),
            onRetry: _onManualRetry,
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
  ZhengfangMode get debugReadyMode => ZhengfangMode.direct;

  @visibleForTesting
  bool get debugErrorRetryable => _errorRetryable;

  @visibleForTesting
  int get debugGeneration => _generation;

  @visibleForTesting
  CancelToken? get debugPrepareToken => _prepareToken;
}
