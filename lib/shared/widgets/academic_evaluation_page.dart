import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/campus.dart';

import '../../core/auth/academic_cas_sso_adapter.dart';
import '../../core/auth/academic_evaluation.dart';
import '../../core/auth/academic_web_entry_preparer.dart';
import '../../core/auth/unified_auth.dart';
import '../../core/auth/zhengfang_auth.dart';
import '../../core/logging/app_logger.dart';
import '../../core/network/webview_direct_route.dart';
import 'app_error_view.dart';
import 'app_feedback.dart';
import 'auth_required_view.dart';
import 'glass_top_bar.dart';
import 'webview_page.dart';

enum _EvaluationPageStatus { preparing, ready, unavailable, needsLogin }

enum _ReloginEvaluationOutcome { success, stillRequired, failed }

/// 学生评教页：用 App 外壳承载学校评教 H5，并明确标注学校强制要求。
///
/// 这里不仿造或代填评教结果；页面直接加载学校评教入口。评教是学校必填项，
/// 未完成时教务系统会持续把入口重定向回评教页，不是 App 故障。
class AcademicEvaluationPage extends StatefulWidget {
  const AcademicEvaluationPage({
    super.key,
    this.initialUrl,
    this.initialHeaders = const <String, String>{},
    this.selectedMode = ZhengfangMode.direct,
    this.preparer,
    this.webViewDirectRoute,
    this.reloginAction,
  });

  final String? initialUrl;
  final Map<String, String> initialHeaders;
  final ZhengfangMode selectedMode;

  final AcademicWebEntryPreparer? preparer;
  final WebViewDirectRoute? webViewDirectRoute;

  /// 测试注入：模拟“退出教务登录并重新登录后的状态确认”。
  final Future<bool> Function()? reloginAction;

  @override
  State<AcademicEvaluationPage> createState() => _AcademicEvaluationPageState();
}

class _AcademicEvaluationPageState extends State<AcademicEvaluationPage> {
  AcademicWebEntryPreparer get _preparer =>
      widget.preparer ?? AcademicWebEntryPreparer.instance;

  WebViewDirectRoute get _directRoute =>
      widget.webViewDirectRoute ?? WebViewDirectRoute.instance;

  _EvaluationPageStatus _status = _EvaluationPageStatus.preparing;
  String _url = '';
  Map<String, String> _headers = const <String, String>{};
  String _errorMessage = '';
  bool _checking = false;
  bool _domChecked = false;
  bool _domCompleted = false;
  bool _completionPopped = false;
  int _generation = 0;
  CancelToken? _prepareToken;
  Key _webViewKey = UniqueKey();
  Future<WebViewDirectLease?>? _leaseFuture;
  InAppWebViewController? _webViewController;

  static const String _evaluationStateScript = r'''
(() => {
  const bodyText = document.body?.innerText || '';
  const html = document.documentElement?.innerHTML || '';
  const text = bodyText + '\n' + html;
  const read = (name) => {
    const re = new RegExp('jwglxt\\.' + name + '\\s*[:：]\\s*(\\d+)', 'i');
    const m = text.match(re);
    return m ? parseInt(m[1], 10) : null;
  };
  let wp = read('wp');
  if (wp === null) {
    try {
      const g = window.jwglxt;
      if (g && g.wp !== undefined && g.wp !== null) {
        const parsed = parseInt(g.wp, 10);
        if (!Number.isNaN(parsed)) wp = parsed;
      }
    } catch (_) {}
  }
  const tj = read('tj');
  const bc = read('bc');
  const rows = Array.from(document.querySelectorAll('table tbody tr'));
  const rowTexts = rows.map((r) => (r.innerText || '').trim()).filter(Boolean);
  const hasPendingRows =
    /未评|未提交|待评/.test(bodyText) ||
    rowTexts.some((r) => /未评|未提交|待评/.test(r));
  const allRowsSubmitted =
    rowTexts.length > 0 && rowTexts.every((r) => /已评|已提交|已评价/.test(r));
  return { wp, tj, bc, hasPendingRows, allRowsSubmitted, rowCount: rowTexts.length };
})();
''';

  @override
  void initState() {
    super.initState();
    _leaseFuture = _acquireDirectRoute();
    unawaited(_bootstrap());
  }

  @override
  void dispose() {
    _cancelInflight('academic evaluation page disposed');
    final leaseFuture = _leaseFuture;
    _leaseFuture = null;
    if (leaseFuture != null) {
      unawaited(
        leaseFuture.then<void>(
          (lease) => lease?.release(),
          onError: (Object _) {},
        ),
      );
    }
    super.dispose();
  }

  Future<WebViewDirectLease?> _acquireDirectRoute() async {
    try {
      return await _directRoute.acquireIfDartDirect();
    } catch (error, stackTrace) {
      AppLogger.instance.webview(
        LogLevel.warn,
        '学生评教页取得 WebView 直连租约失败',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  void _cancelInflight(String reason) {
    final token = _prepareToken;
    _prepareToken = null;
    if (token != null && !token.isCancelled) token.cancel(reason);
  }

  Future<void> _bootstrap() async {
    await _leaseFuture;
    if (!mounted) return;
    final initialUrl = widget.initialUrl?.trim() ?? '';
    if (initialUrl.isNotEmpty) {
      _activate(url: initialUrl, headers: widget.initialHeaders);
      return;
    }
    await _prepare();
  }

  void _activate({required String url, required Map<String, String> headers}) {
    if (!mounted) return;
    setState(() {
      _url = url;
      _headers = Map<String, String>.unmodifiable(headers);
      _errorMessage = '';
      _status = _EvaluationPageStatus.ready;
      _webViewKey = UniqueKey();
      _webViewController = null;
      _domChecked = false;
      _domCompleted = false;
      _completionPopped = false;
      _checking = false;
    });
  }

  Future<void> _prepare() async {
    final generation = ++_generation;
    _cancelInflight('superseded by a new evaluation preparation');
    final token = CancelToken();
    _prepareToken = token;
    if (mounted) {
      setState(() {
        _status = _EvaluationPageStatus.preparing;
        _errorMessage = '';
      });
    }

    AcademicWebEntryResult result;
    try {
      result = await _preparer.prepare(
        useWebVpn: widget.selectedMode == ZhengfangMode.webVpn,
        cancelToken: token,
      );
    } catch (error, stackTrace) {
      AppLogger.instance.webview(
        LogLevel.warn,
        '学生评教页准备异常',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted || generation != _generation || token.isCancelled) return;
      _showUnavailable('暂时无法打开学生评教，请稍后重试');
      return;
    }
    if (!mounted || generation != _generation || token.isCancelled) return;

    switch (result) {
      case AcademicWebEntryNeedsEvaluation(:final url, :final headers):
        _activate(url: url, headers: headers);
      case AcademicWebEntryReady():
        // 服务端已不再强制跳转评教，直接返回调用方继续进入教务系统。
        _popCompletedOnce();
      case AcademicWebEntryNeedsAcademicLogin():
      case AcademicWebEntryNeedsUnifiedLogin():
        setState(() => _status = _EvaluationPageStatus.needsLogin);
      case AcademicWebEntryUnavailable(:final message):
        _showUnavailable(message.isEmpty ? '暂时无法打开学生评教，请稍后重试' : message);
      case AcademicWebEntryDenied(:final message):
        _showUnavailable(message.isEmpty ? '暂时无法打开学生评教' : message);
      case AcademicWebEntryStale():
        return;
    }
  }

  void _showUnavailable(String message) {
    if (!mounted) return;
    setState(() {
      _status = _EvaluationPageStatus.unavailable;
      _errorMessage = message;
    });
  }

  Future<bool?> _probeEvaluationCompleted(
    InAppWebViewController controller,
  ) async {
    try {
      final raw = await controller.evaluateJavascript(
        source: _evaluationStateScript,
      );
      if (raw is! Map) return null;
      final map = Map<Object?, Object?>.from(raw);
      final wp = int.tryParse('${map['wp'] ?? ''}');
      return AcademicEvaluation.isEvaluationCompleted(
        pendingCount: wp,
        hasPendingRows: map['hasPendingRows'] == true,
        allRowsSubmitted: map['allRowsSubmitted'] == true,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _onWebViewLoadStop(
    InAppWebViewController controller,
    String currentUrl,
  ) async {
    if (!mounted) return;
    _webViewController = controller;
    final path = Uri.tryParse(currentUrl.trim())?.path ?? '';
    if (!AcademicEvaluation.isEvaluationPath(path)) return;
    final completed = await _probeEvaluationCompleted(controller);
    if (!mounted || completed == null) return;
    setState(() {
      _domChecked = true;
      _domCompleted = completed;
    });
  }

  void _popCompletedOnce() {
    if (_completionPopped) return;
    _completionPopped = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(true);
    });
  }

  /// 学校评教完成后不会自动退出，必须重新登录教务会话才会解除拦截。
  Future<_ReloginEvaluationOutcome> _reloginAndVerify() async {
    final unified = UnifiedAuthService.instance;
    if (!unified.isLoggedIn) return _ReloginEvaluationOutcome.failed;
    final zf = ZhengfangAuth.instance;
    try {
      await zf.logout();
      if (zf.isLoggedIn) {
        await zf.markLoggedOut();
      }
      final sso = await zf.establishSessionViaCas(automatic: false);
      if (sso is! AcademicCasSsoSuccess) {
        return _ReloginEvaluationOutcome.failed;
      }
      final result = await _preparer.prepare(
        useWebVpn: widget.selectedMode == ZhengfangMode.webVpn,
      );
      if (result is AcademicWebEntryReady) {
        return _ReloginEvaluationOutcome.success;
      }
      if (result is AcademicWebEntryNeedsEvaluation) {
        return _ReloginEvaluationOutcome.stillRequired;
      }
      return _ReloginEvaluationOutcome.failed;
    } catch (error, stackTrace) {
      AppLogger.instance.webview(
        LogLevel.warn,
        '评教完成后重新登录教务异常',
        error: error,
        stackTrace: stackTrace,
      );
      return _ReloginEvaluationOutcome.failed;
    }
  }

  Future<void> _onCompletedPressed() async {
    if (_checking) return;
    setState(() => _checking = true);
    final controller = _webViewController;
    if (controller != null) {
      final completed = await _probeEvaluationCompleted(controller);
      if (!mounted) return;
      if (completed != null) {
        setState(() {
          _domChecked = true;
          _domCompleted = completed;
        });
        if (!completed) {
          setState(() => _checking = false);
          AppFeedback.toast(context, '仍有课程未完成评教，请完成全部课程后再试');
          return;
        }
      }
    }

    final injected = widget.reloginAction;
    final outcome = injected != null
        ? (await injected()
              ? _ReloginEvaluationOutcome.success
              : _ReloginEvaluationOutcome.failed)
        : await _reloginAndVerify();
    if (!mounted) return;
    if (outcome == _ReloginEvaluationOutcome.success) {
      _popCompletedOnce();
      return;
    }
    setState(() => _checking = false);
    AppFeedback.toast(
      context,
      outcome == _ReloginEvaluationOutcome.stillRequired
          ? '重新登录后学校仍提示评教未完成，请确认全部课程已提交后再试'
          : '重新登录教务失败，请返回重新登录教务系统后再试',
    );
  }

  Widget _buildEvaluationNotice(BuildContext context) {
    final theme = Theme.of(context);
    final foreground = theme.colorScheme.onSecondaryContainer;
    final completed = _domChecked && _domCompleted;
    final message = completed
        ? '已检测到全部课程评教已提交。学校要求重新登录教务系统后才会解除拦截，'
              '请点击右侧按钮重新登录。'
        : '学生评教是学校必填项，未完成将无法进入教务系统，这不是 App 故障。'
              '完成全部评教后点右侧按钮。';
    final buttonLabel = _checking ? '处理中' : (completed ? '重新登录' : '我已完成');
    return Material(
      color: theme.colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 12, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Icon(Icons.info_outline, size: 18, color: foreground),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: theme.textTheme.bodySmall?.copyWith(color: foreground),
              ),
            ),
            const SizedBox(width: 8),
            CampusButton(
              variant: CampusButtonVariant.ghost,
              onPressed: _checking ? null : _onCompletedPressed,
              child: Text(buttonLabel),
            ),
          ],
        ),
      ),
    );
  }

  Widget _scaffold(Widget body) {
    return Scaffold(
      appBar: GlassTopBar(
        automaticallyImplyLeading: true,
        title: const Text('学生评教'),
      ),
      body: body,
    );
  }

  @override
  Widget build(BuildContext context) {
    switch (_status) {
      case _EvaluationPageStatus.preparing:
        return _scaffold(const Center(child: CampusSpinner()));
      case _EvaluationPageStatus.ready:
        return WebViewPage(
          key: _webViewKey,
          title: '学生评教',
          url: _url,
          initialHeaders: _headers,
          topNotice: _buildEvaluationNotice(context),
          onLoadStop: _onWebViewLoadStop,
        );
      case _EvaluationPageStatus.needsLogin:
        return _scaffold(
          AuthRequiredView(
            title: '需要重新登录教务系统',
            message: '登录状态已变化，请返回重新登录后再打开学生评教。',
            buttonLabel: '返回',
            onAction: () => Navigator.of(context).maybePop(false),
            icon: Icons.school_outlined,
          ),
        );
      case _EvaluationPageStatus.unavailable:
        return _scaffold(
          AppErrorView(
            title: '暂时无法打开学生评教',
            message: _errorMessage,
            onRetry: _onRetry,
          ),
        );
    }
  }

  void _onRetry() {
    unawaited(_prepare());
  }
}

/// 打开学生评教页；返回 true 表示用户点击“已完成”且服务端确认不再被评教拦截。
Future<bool> showAcademicEvaluationPage(
  BuildContext context, {
  String? initialUrl,
  Map<String, String> initialHeaders = const <String, String>{},
  ZhengfangMode selectedMode = ZhengfangMode.direct,
  AcademicWebEntryPreparer? preparer,
  WebViewDirectRoute? webViewDirectRoute,
}) async {
  final result = await Navigator.of(context, rootNavigator: true).push<bool>(
    MaterialPageRoute<bool>(
      builder: (_) => AcademicEvaluationPage(
        initialUrl: initialUrl,
        initialHeaders: initialHeaders,
        selectedMode: selectedMode,
        preparer: preparer,
        webViewDirectRoute: webViewDirectRoute,
      ),
    ),
  );
  return result == true;
}

/// 登录成功后若学校强制评教，直接进入评教页。
Future<bool> openAcademicEvaluationIfRequired(
  BuildContext context, {
  AcademicWebEntryPreparer? preparer,
  WebViewDirectRoute? webViewDirectRoute,
}) async {
  final auth = ZhengfangAuth.instance;
  if (!auth.studentEvaluationRequired) return false;
  if (!context.mounted) return false;
  await showAcademicEvaluationPage(
    context,
    preparer: preparer,
    webViewDirectRoute: webViewDirectRoute,
  );
  return true;
}
