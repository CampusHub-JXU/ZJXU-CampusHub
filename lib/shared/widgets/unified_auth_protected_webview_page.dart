import 'dart:async';

import 'package:prism_ui/campus.dart';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../core/auth/cas_auth_broker.dart';
import '../../core/auth/cas_routed_access.dart';
import '../../core/auth/connect_mode_resolver.dart';
import '../../core/auth/unified_auth.dart';
import '../../core/logging/app_logger.dart';
import '../../core/maintenance_window.dart';
import '../../core/network/campus_network_controller.dart';
import 'auth_required_view.dart';
import 'app_error_view.dart';
import 'external_url_launcher.dart';
import 'login_shell.dart';
import 'webview_page.dart';
import './glass_top_bar.dart';

class UnifiedAuthProtectedWebViewPage extends StatefulWidget {
  const UnifiedAuthProtectedWebViewPage({
    super.key,
    required this.title,
    required this.url,
    this.serviceUrl = UnifiedAuthService.defaultServiceUrl,
    this.loginDescription = '账号为校园一卡通号',
    this.onLoadStop,
    this.onNavigationRequest,
    this.onMainFrameLoadFailure,
    this.emulateDingTalkEnvironment = true,
    this.preferDesktopContent = false,
    this.showWebViewBottomBackButton = false,
    this.showHomeButton = false,
    this.onHomePressed,
    this.appBarActions = const [],
    this.autoPromptLogin = true,
    this.warmUpAsResource = false,
    this.preserveSessionOnAuthBounce = false,
    this.allowCampusCasHandoff = false,
    this.prepareAuthenticatedUrl,
    this.preparationFailureMessage,
    this.preparationFailureAction,
    this.authRequiredTitle = '需要统一认证后继续',
    this.authRequiredButtonLabel = '登录统一认证',
  });

  final String title;
  final String url;
  final String serviceUrl;
  final String loginDescription;
  final WebViewLoadStopCallback? onLoadStop;
  final WebViewNavigationRequestCallback? onNavigationRequest;
  final WebViewMainFrameLoadFailureCallback? onMainFrameLoadFailure;
  final bool emulateDingTalkEnvironment;
  final bool preferDesktopContent;
  final bool showWebViewBottomBackButton;
  final bool showHomeButton;
  final VoidCallback? onHomePressed;
  final List<Widget> appBarActions;
  final bool autoPromptLogin;

  /// 目标 URL 本身就是资源而非注册的 CAS 回调（博达 CMS 详情页等）。
  /// 为 true 时认证预热走 [CasAuthBroker.getResource] 逐跳建立业务
  /// Cookie，而不是把资源 URL 当 service 校验——CAS 对任意 URL 都可能
  /// 签发 ticket，但那不代表目标业务的 Cookie 已建立。
  final bool warmUpAsResource;

  /// 业务回跳始终保留主会话。置 true 且本地会话仍在时，直接等待用户
  /// 手动重试；默认由 [autoPromptLogin] 控制是否自动提示一次。
  final bool preserveSessionOnAuthBounce;
  final bool allowCampusCasHandoff;

  /// Establish gateway and business cookies before selecting a network URL.
  final Future<String> Function()? prepareAuthenticatedUrl;
  final String? preparationFailureMessage;
  final Widget? preparationFailureAction;

  /// 落到 CAS 登录入口时原生 [AuthRequiredView] 的标题 / 按钮文案。
  ///
  /// 默认保持「统一认证」口径；一卡通（付款码 / 账单）等业务流程可传入
  /// 「一卡通」用词，保持同一业务内的登录提示一致。
  final String authRequiredTitle;
  final String authRequiredButtonLabel;

  @override
  State<UnifiedAuthProtectedWebViewPage> createState() =>
      UnifiedAuthProtectedWebViewPageState();
}

@visibleForTesting
class UnifiedAuthProtectedWebViewPageState
    extends State<UnifiedAuthProtectedWebViewPage> {
  late bool _authenticated;
  late bool _authResolved;
  late String _webViewUrl;
  bool _resyncing = false;
  bool _loginPromptShown = false;
  bool _loginPromptInFlight = false;
  bool _preparationFailed = false;
  String? _preparationErrorMessage;
  bool _expectedRouteIsWebVpn = false;
  bool _webViewPositiveConfirmed = false;
  Uri? _pendingCampusHandoff;
  Key _webViewKey = UniqueKey();
  CancelToken? _resourceWarmUpToken;
  int _resourceWarmUpGeneration = 0;
  int _initialAuthGeneration = 0;
  int _activeNetworkGeneration = 0;
  int _preparingNetworkGeneration = 0;
  bool _networkHandoverPending = false;
  bool _lastKnownVpnActive = false;

  /// 「已启用 VPN 或代理」提示在一次 App 启动内只出现一次：任一受保护 WebView
  /// 关掉后，本次进程内的其它页面不再重复提示。
  static bool _vpnBannerDismissedForProcess = false;

  @visibleForTesting
  static void debugResetVpnBannerDismissal() =>
      _vpnBannerDismissedForProcess = false;

  @override
  void initState() {
    super.initState();
    _webViewUrl = widget.url;
    _expectedRouteIsWebVpn = isWebVpnHostUrl(widget.url);
    final snap = CampusNetworkController.instance.snapshot.value;
    _activeNetworkGeneration = CampusNetworkController.instance.generation;
    _lastKnownVpnActive =
        snap?.vpnActive == true || snap?.isBypassBlocked == true;
    CampusNetworkController.instance.snapshot.addListener(
      _onNetworkSnapshotChanged,
    );
    // 目标本身就是 CAS / WebVPN 登录页时不预置已登录：否则 WebView 会把 H5
    // 登录页直接渲染给用户。登录引导走原生 AuthRequiredView/登录弹窗。
    _authenticated =
        UnifiedAuthService.instance.isLoggedIn &&
        !isWebViewAuthBounceUrl(widget.url);
    _authResolved = false;
    unawaited(_resolveInitialAuthentication());
  }

  @override
  void didUpdateWidget(covariant UnifiedAuthProtectedWebViewPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url == widget.url &&
        oldWidget.warmUpAsResource == widget.warmUpAsResource &&
        oldWidget.serviceUrl == widget.serviceUrl) {
      return;
    }

    _cancelResourceWarmUp();
    _resyncing = false;
    _webViewPositiveConfirmed = false;
    _preparationFailed = false;
    _preparationErrorMessage = null;
    _webViewUrl = widget.url;
    _expectedRouteIsWebVpn = isWebVpnHostUrl(widget.url);
    _authenticated =
        UnifiedAuthService.instance.isLoggedIn &&
        !isWebViewAuthBounceUrl(widget.url);
    _authResolved = false;
    unawaited(_resolveInitialAuthentication());
  }

  @override
  void dispose() {
    CampusNetworkController.instance.snapshot.removeListener(
      _onNetworkSnapshotChanged,
    );
    _cancelResourceWarmUp();
    super.dispose();
  }

  void _onNetworkSnapshotChanged() {
    if (!mounted) return;
    final snap = CampusNetworkController.instance.snapshot.value;
    final nextVpnActive =
        snap?.vpnActive == true || snap?.isBypassBlocked == true;
    final nextHandover =
        snap != null &&
        _authenticated &&
        _authResolved &&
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

  @visibleForTesting
  CancelToken? get debugResourceWarmUpToken => _resourceWarmUpToken;

  @visibleForTesting
  int get debugResourceWarmUpGeneration => _resourceWarmUpGeneration;

  @visibleForTesting
  String get debugWebViewUrl => _webViewUrl;

  @visibleForTesting
  bool get debugWebViewPositiveConfirmed => _webViewPositiveConfirmed;

  @visibleForTesting
  Future<void> debugOnCasLoginEntry(String currentUrl) {
    return _onCasLoginEntry(currentUrl);
  }

  void _cancelResourceWarmUp() {
    final token = _resourceWarmUpToken;
    _resourceWarmUpToken = null;
    _resourceWarmUpGeneration++;
    if (token != null && !token.isCancelled) {
      token.cancel('protected webview disposed or refreshed');
    }
  }

  void _onLoginSuccess() {
    if (!mounted) return;
    _resyncing = false;
    _preparationErrorMessage = null;
    if (widget.prepareAuthenticatedUrl != null) {
      unawaited(_resolveInitialAuthentication());
      return;
    }
    if (widget.warmUpAsResource) {
      // 登录只恢复了 CAS 主会话；业务 Cookie 仍需逐跳预热后才能开门。
      setState(() => _authResolved = false);
      unawaited(_resolveByResourceWarmUp());
      return;
    }
    unawaited(_resolveInitialAuthentication());
  }

  Future<void> _presentLoginPrompt({bool force = false}) async {
    if (!mounted || _loginPromptInFlight) return;
    // 常规路径已登录就不再打扰；force 用于「已登录但目标只剩 CAS 登录页」
    // 的兜底场景（见 build 的 loginUrlBlocked）。
    if (_authenticated && !force) return;
    if (!force && _loginPromptShown) return;

    _loginPromptShown = true;
    _loginPromptInFlight = true;
    final loggedIn = await showUnifiedAuthLoginModal(
      context,
      title: '登录统一认证',
      description: widget.loginDescription,
      // 资源型目标的 URL 不是 CAS service；登录弹窗走注册服务。
      serviceUrl: widget.warmUpAsResource
          ? UnifiedAuthService.defaultServiceUrl
          : widget.serviceUrl,
    );
    _loginPromptInFlight = false;
    if (!mounted || !loggedIn) return;
    _onLoginSuccess();
  }

  void _scheduleLoginPrompt({bool force = false}) {
    if (!force &&
        (_loginPromptShown || _loginPromptInFlight || _authenticated)) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_presentLoginPrompt(force: force));
    });
  }

  Future<void> _resolveInitialAuthentication() async {
    final authGeneration = ++_initialAuthGeneration;
    _preparingNetworkGeneration = CampusNetworkController.instance.generation;
    final prepare = widget.prepareAuthenticatedUrl;
    if (prepare != null) {
      setState(() {
        _authResolved = false;
        _preparationFailed = false;
        _preparationErrorMessage = null;
        _webViewPositiveConfirmed = false;
        _pendingCampusHandoff = null;
      });
      try {
        final url = await prepare();
        if (!mounted || authGeneration != _initialAuthGeneration) return;
        if (isWebViewAuthBounceUrl(url)) {
          // prepare 返回登录页说明业务 Cookie 并未真正建立：不把 CAS / WebVPN
          // H5 交给用户，退回原生登录引导。
          setState(() {
            _authenticated = false;
            _preparationFailed = false;
          });
        } else {
          final snap = CampusNetworkController.instance.snapshot.value;
          _expectedRouteIsWebVpn = isWebVpnHostUrl(url);
          AppLogger.instance.webview(
            LogLevel.info,
            '受保护 WebView 目标地址：${scrubSensitiveUrl(url)}',
          );
          _activeNetworkGeneration =
              CampusNetworkController.instance.generation;
          _lastKnownVpnActive =
              snap?.vpnActive == true || snap?.isBypassBlocked == true;
          _networkHandoverPending =
              _activeNetworkGeneration != _preparingNetworkGeneration;
          setState(() {
            _webViewUrl = url;
            _webViewKey = UniqueKey();
            _authenticated = true;
          });
        }
      } on CasAuthExpiredException {
        if (mounted && authGeneration == _initialAuthGeneration) {
          setState(() => _authenticated = false);
        }
      } catch (error, stackTrace) {
        AppLogger.instance.webview(
          LogLevel.warn,
          '业务页面网络准备失败',
          error: error,
          stackTrace: stackTrace,
        );
        if (mounted && authGeneration == _initialAuthGeneration) {
          setState(() {
            _authenticated = UnifiedAuthService.instance.isLoggedIn;
            _preparationFailed = true;
            _preparationErrorMessage = widget.preparationFailureMessage;
          });
        }
      } finally {
        if (mounted && authGeneration == _initialAuthGeneration) {
          setState(() => _authResolved = true);
        }
      }
      return;
    }
    if (widget.warmUpAsResource) {
      await _resolveByResourceWarmUp();
      return;
    }
    try {
      // CasSession.ensure 内部依次完成：恢复本地会话 → 无会话直接判未登录
      // → 有会话则对目标 service 做服务端校验；Cookie 同步在本方法内显式 await 冲刷。
      final status = await CasSession.ensure(
        widget.serviceUrl,
        syncWebViewCookies: false,
      );
      if (!mounted || authGeneration != _initialAuthGeneration) return;

      if (status == CasSessionStatus.active) {
        await _syncResourceCookies(_webViewUrl);
        if (!mounted || authGeneration != _initialAuthGeneration) return;
        _expectedRouteIsWebVpn = isWebVpnHostUrl(_webViewUrl);
        _activeNetworkGeneration = CampusNetworkController.instance.generation;
        _networkHandoverPending =
            _activeNetworkGeneration != _preparingNetworkGeneration;
        setState(() {
          _authenticated = true;
          _authResolved = true;
          _webViewPositiveConfirmed = false;
        });
        return;
      }

      if (status == CasSessionStatus.inactive) {
        setState(() {
          _authenticated = false;
          _authResolved = true;
        });
        return;
      }

      // unknown：网络异常，无法下结论时信任本地会话，让用户继续使用。
      await _syncResourceCookies(_webViewUrl);
      if (!mounted || authGeneration != _initialAuthGeneration) return;
      _expectedRouteIsWebVpn = isWebVpnHostUrl(_webViewUrl);
      _activeNetworkGeneration = CampusNetworkController.instance.generation;
      setState(() {
        _authenticated = true;
        _authResolved = true;
        _webViewPositiveConfirmed = false;
      });
    } catch (error, stackTrace) {
      AppLogger.instance.auth(
        LogLevel.warn,
        '统一认证登录态校验失败，保持当前状态',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted || authGeneration != _initialAuthGeneration) return;

      // 其他错误时，信任保存的会话
      setState(() {
        _authenticated = UnifiedAuthService.instance.isLoggedIn;
        _authResolved = true;
      });
    }
  }

  Future<void> _syncResourceCookies(String url) async {
    try {
      // WebView 打开前业务 Cookie 必须已落盘，否则详情页会再次落回 CAS
      // 登录页。有界等待：插件通道异常时不让页面无限卡住。
      await UnifiedAuthService.instance
          .syncCookiesToWebViewForUrl(url)
          .timeout(const Duration(seconds: 10));
    } catch (syncError, syncStack) {
      AppLogger.instance.webview(
        LogLevel.warn,
        '目标 URL Cookie 同步失败，交由 WebView 重同步兜底',
        error: syncError,
        stackTrace: syncStack,
      );
    }
  }

  /// 资源型目标的认证预热：逐跳跟随重定向建立业务 Cookie，收到登录
  /// 表单才判定失效。Cookie 同步失败不推翻认证结论——业务 Cookie 已在
  /// 共享 jar 中，WebView 侧缺失时由 onLoadStop 的重同步兜底。
  Future<void> _resolveByResourceWarmUp() async {
    _cancelResourceWarmUp();
    final generation = _resourceWarmUpGeneration;
    final netGenAtStart = CampusNetworkController.instance.generation;
    final token = CancelToken();
    _resourceWarmUpToken = token;
    if (mounted) {
      setState(() {
        _authResolved = false;
        _preparationFailed = false;
        _preparationErrorMessage = null;
        _webViewPositiveConfirmed = false;
      });
    }
    try {
      await CasAuthBroker.getResource(widget.url, cancelToken: token);
      if (!mounted || generation != _resourceWarmUpGeneration) return;
      await _syncResourceCookies(widget.url);
      if (!mounted || generation != _resourceWarmUpGeneration) return;
      _expectedRouteIsWebVpn = isWebVpnHostUrl(widget.url);
      _activeNetworkGeneration = CampusNetworkController.instance.generation;
      _networkHandoverPending = _activeNetworkGeneration != netGenAtStart;
      setState(() {
        _authenticated = true;
        _authResolved = true;
        _webViewUrl = widget.url;
        _webViewKey = UniqueKey();
      });
    } on CasAuthExpiredException {
      if (!mounted || generation != _resourceWarmUpGeneration) return;
      setState(() {
        _authenticated = false;
        _authResolved = true;
      });
    } catch (error, stackTrace) {
      if (token.isCancelled || generation != _resourceWarmUpGeneration) {
        return;
      }
      AppLogger.instance.webview(
        LogLevel.warn,
        '资源预热失败，信任本地会话继续',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted) return;
      // 网络未知不是登录过期：有本地会话则开门并允许重试，无会话才引导登录。
      setState(() {
        _authenticated = UnifiedAuthService.instance.isLoggedIn;
        _authResolved = true;
        // 网络未知不是登录过期：有本地会话也先给重试，避免把离线当失效。
        _preparationFailed = true;
      });
    }
  }

  Future<void> _onCasLoginEntry(String currentUrl) async {
    AppLogger.instance.webview(
      LogLevel.warn,
      'WebView 跳转到 CAS 登录页，尝试重新同步 Cookie：'
      '${scrubSensitiveUrl(currentUrl)}',
    );

    // 资源型目标：目标页/代理重复落到登录页只做局部恢复，
    // 不能仅因 CAS 入口 URL 就全局 markLoggedOut。
    if (widget.warmUpAsResource) {
      if (_resyncing) {
        AppLogger.instance.webview(
          LogLevel.warn,
          '资源页再次落到 CAS 登录入口，停止自动重试并走原生登录引导',
        );
        if (mounted) {
          setState(() {
            _authenticated = false;
            _authResolved = true;
          });
        }
        if (UnifiedAuthService.instance.isLoggedIn) {
          // 本地会话仍在却再次被 CAS 弹回：登录弹窗会被本地会话自动判成功
          // 并再次预热，形成 [预热 → CAS → 弹窗自动成功 → 预热] 的无界循环。
          // 停在原生 AuthRequiredView，等用户显式操作后再重试一次。
          _loginPromptShown = true;
          return;
        }
        await _presentLoginPrompt(force: true);
        return;
      }
      _resyncing = true;
      await _resolveByResourceWarmUp();
      return;
    }

    // 业务登录回跳只影响当前页面。
    if (_resyncing || !UnifiedAuthService.instance.isLoggedIn) {
      _requireLoginAfterBounce();
      return;
    }

    // 第一次：重新同步 cookie 后重新加载
    _resyncing = true;
    if (widget.prepareAuthenticatedUrl != null) {
      await _resolveInitialAuthentication();
      return;
    }
    try {
      await UnifiedAuthService.instance.syncCookiesToWebView().timeout(
        const Duration(seconds: 10),
      );
    } catch (error, stackTrace) {
      AppLogger.instance.webview(
        LogLevel.warn,
        'Cookie 重同步失败',
        error: error,
        stackTrace: stackTrace,
      );
      _requireLoginAfterBounce();
      return;
    }
    if (!mounted) return;

    final retryUrl =
        extractUnifiedAuthServiceUrl(currentUrl) ??
        (currentUrl.trim().isNotEmpty ? currentUrl : widget.url);
    if (isWebViewAuthBounceUrl(retryUrl)) {
      // 重试地址仍是 CAS / WebVPN 登录页（WebVPN 代理形态，或缺少 service 参数）：
      // 不把 H5 登录页挂回 WebView，恢复业务入口并走应用内登录引导。
      AppLogger.instance.webview(LogLevel.warn, 'CAS 登录页无法还原业务地址，改为应用内登录引导');
      _webViewUrl = widget.url;
      _requireLoginAfterBounce();
      return;
    }
    AppLogger.instance.webview(
      LogLevel.debug,
      'Cookie 重同步完成，重新加载 WebView: $retryUrl',
    );
    // 通过快捷方式快速进入时，这里的旧 controller 偶发会失效。
    // 直接重建 WebView 比继续调用旧实例更稳定。
    setState(() {
      _webViewUrl = retryUrl;
      _webViewKey = UniqueKey();
    });
  }

  void _requireLoginAfterBounce() {
    if (!mounted) return;
    setState(() {
      _authenticated = false;
      _authResolved = true;
      if (widget.preserveSessionOnAuthBounce &&
          UnifiedAuthService.instance.isLoggedIn) {
        _loginPromptShown = true;
      }
    });
  }

  bool _isRouteMismatchUrl(String currentUrl) {
    if (widget.prepareAuthenticatedUrl == null || _expectedRouteIsWebVpn) {
      return false;
    }
    if (isWebViewAuthBounceUrl(currentUrl)) return false;
    return isWebVpnHostUrl(currentUrl);
  }

  Future<void> _onRouteMismatch(String targetUrl) async {
    if (!mounted ||
        _activeNetworkGeneration !=
            CampusNetworkController.instance.generation) {
      return;
    }
    AppLogger.instance.webview(
      LogLevel.warn,
      '受保护 WebView 命中路由不一致（预期直连，网页跳转到 WebVPN）',
    );
    if (!_resyncing) {
      _resyncing = true;
      ConnectModeResolver.instance.markWebVpnRedirected(Uri.parse(_webViewUrl));
      CasRoutedAccess.invalidateRoute(widget.url);
      await _resolveInitialAuthentication();
      return;
    }
    setState(() {
      _authenticated = true;
      _authResolved = true;
      _preparationFailed = true;
      _preparationErrorMessage =
          '网页被重定向至 WebVPN 代理，与应用当前直连路由不一致，'
          '请切换网络或关闭系统 VPN/代理后重试';
    });
  }

  Future<bool> _hasCasOrGatewayLoginDom(
    InAppWebViewController controller, {
    bool onUnknown = false,
  }) async {
    try {
      final raw = await controller.evaluateJavascript(
        source: '''
          (() => {
            const form = document.querySelector('#fm1, form[action*="/cas/login"], form[action*="cas_login"]');
            const hasCasField = Boolean(
              document.querySelector('input[name="execution"], input[name="lt"]')
            );
            const hasWebVpnHint =
              window.location.hostname === 'webvpn.zjxu.edu.cn' &&
              window.location.pathname.toLowerCase().includes('/login');
            return Boolean((form && hasCasField) || hasWebVpnHint);
          })();
        ''',
      );
      return raw is bool ? raw : onUnknown;
    } catch (_) {
      return onUnknown;
    }
  }

  Future<bool> _confirmWebViewLoad(
    InAppWebViewController controller,
    String currentUrl,
  ) async {
    if (_activeNetworkGeneration !=
        CampusNetworkController.instance.generation) {
      return false;
    }
    if (isWebViewAuthBounceUrl(currentUrl)) {
      // Android 可在下一跳开始后才报告 CAS 的 load-stop。
      if (_pendingCampusHandoff == Uri.tryParse(currentUrl) &&
          !await _hasCasOrGatewayLoginDom(controller, onUnknown: true)) {
        return false;
      }
      _pendingCampusHandoff = null;
      await _onCasLoginEntry(currentUrl);
      return false;
    }
    if (_isRouteMismatchUrl(currentUrl)) {
      await _onRouteMismatch(currentUrl);
      return false;
    }

    // SSO 中间跳转页（oauth/forward、CAS oauth2、钉钉授权页）落地不能重置
    // bounce 计数，否则「一次自动重试」被无限重新武装。
    if (isSsoIntermediateLandingUrl(currentUrl)) {
      return false;
    }

    if (await _hasCasOrGatewayLoginDom(controller)) {
      await _onCasLoginEntry(currentUrl);
      return false;
    }

    _webViewPositiveConfirmed = true;
    _pendingCampusHandoff = null;
    _resyncing = false;
    return true;
  }

  Future<void> _handleLoadStop(
    InAppWebViewController controller,
    String currentUrl,
  ) async {
    if (!_webViewPositiveConfirmed) {
      return;
    }
    final callback = widget.onLoadStop;
    if (callback != null) {
      try {
        await callback(controller, currentUrl);
      } on MissingPluginException {
        // WebView 平台通道尚未就绪，跳过回调。
      } catch (error, stackTrace) {
        AppLogger.instance.webview(
          LogLevel.warn,
          'WebView load-stop 回调失败：$currentUrl',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
  }

  /// 导航阶段拦截 CAS / WebVPN 登录页及路由不一致跳变：`shouldOverrideUrlLoading`
  /// 早于页面渲染，避免 H5 登录页在 WebView 中闪现甚至停留。
  Future<NavigationActionPolicy?> _handleNavigationRequest(
    InAppWebViewController controller,
    Uri uri,
  ) async {
    final target = uri.toString();
    if (isWebViewAuthBounceUrl(target)) {
      // 已打开的大厅子应用可借 CAS 的 HTTP 跳转建立自己的会话。
      // 最终仍停在登录页时，_confirmWebViewLoad 会接管并恢复原生认证。
      if (widget.allowCampusCasHandoff &&
          _webViewPositiveConfirmed &&
          UnifiedAuthService.instance.isLoggedIn &&
          isCampusCasServiceHandoff(uri)) {
        _webViewPositiveConfirmed = false;
        _pendingCampusHandoff = uri;
        return NavigationActionPolicy.ALLOW;
      }
      unawaited(_onCasLoginEntry(target));
      return NavigationActionPolicy.CANCEL;
    }
    if (_isRouteMismatchUrl(target)) {
      unawaited(_onRouteMismatch(target));
      return NavigationActionPolicy.CANCEL;
    }

    final callback = widget.onNavigationRequest;
    if (callback == null) return null;
    return callback(controller, uri);
  }

  @override
  Widget build(BuildContext context) {
    if (!_authResolved) {
      return _buildScaffold(
        Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CampusSpinner(),
              const SizedBox(height: 16),
              Text(
                '正在连接${widget.title}...',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    // prepare/预热可能把 CAS / WebVPN 登录页当成可加载目标；命中时绝不挂 WebView。
    final loginUrlBlocked =
        _authenticated && isWebViewAuthBounceUrl(_webViewUrl);

    if (_authenticated && !loginUrlBlocked) {
      if (_preparationFailed) {
        return _buildScaffold(
          AppErrorView(
            message: appendMaintenanceHint(
              _preparationErrorMessage ?? '暂时无法连接服务，请切换网络后重试',
            ),
            secondaryAction: widget.preparationFailureAction,
            onRetry: () {
              _resyncing = false;
              _preparationErrorMessage = null;
              unawaited(_resolveInitialAuthentication());
            },
          ),
        );
      }
      final netSnap = CampusNetworkController.instance.snapshot.value;
      final showNotice =
          _networkHandoverPending ||
          (!_vpnBannerDismissedForProcess &&
              (netSnap?.vpnActive == true || netSnap?.isBypassBlocked == true));
      return WebViewPage(
        key: _webViewKey,
        title: widget.title,
        url: _webViewUrl,
        confirmInitialLoad: _confirmWebViewLoad,
        onLoadStop: _handleLoadStop,
        onNavigationRequest: _handleNavigationRequest,
        onMainFrameLoadFailure: widget.onMainFrameLoadFailure,
        emulateDingTalkEnvironment: widget.emulateDingTalkEnvironment,
        preferDesktopContent: widget.preferDesktopContent,
        showWebViewBottomBackButton: widget.showWebViewBottomBackButton,
        showHomeButton: widget.showHomeButton,
        onHomePressed: widget.onHomePressed,
        appBarActions: widget.appBarActions,
        topNotice: showNotice ? _buildNetworkNotice(context) : null,
      );
    }

    if (widget.autoPromptLogin) {
      // loginUrlBlocked 下 _authenticated 仍为 true，需 force 才能弹出；
      // 已弹过一次就不再强制，避免每次重建都重新弹出。
      _scheduleLoginPrompt(force: loginUrlBlocked && !_loginPromptShown);
    }

    return _buildScaffold(
      AuthRequiredView(
        title: widget.authRequiredTitle,
        message: widget.loginDescription,
        buttonLabel: widget.authRequiredButtonLabel,
        onAction: () => _presentLoginPrompt(force: true),
        icon: Icons.account_balance_outlined,
      ),
    );
  }

  Widget _buildNetworkNotice(BuildContext context) {
    final theme = Theme.of(context);
    final foreground = theme.colorScheme.onSecondaryContainer;
    return Material(
      color: theme.colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsetsDirectional.only(start: 16, end: 4),
        child: Row(
          children: [
            Icon(Icons.info_outline, size: 18, color: foreground),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _networkHandoverPending
                    ? '网络已切换，页面异常时可重连'
                    : '已启用 VPN 或代理，可能影响网页加载',
                style: theme.textTheme.bodySmall?.copyWith(color: foreground),
              ),
            ),
            if (_networkHandoverPending)
              CampusButton(
                variant: CampusButtonVariant.ghost,
                onPressed: () {
                  _resyncing = false;
                  _preparationErrorMessage = null;
                  unawaited(_resolveInitialAuthentication());
                },
                child: const Text('重连'),
              )
            else
              IconButton(
                tooltip: '关闭提示',
                icon: const Icon(Icons.close, size: 18),
                onPressed: () =>
                    setState(() => _vpnBannerDismissedForProcess = true),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildScaffold(Widget body) {
    return Scaffold(
      appBar: GlassTopBar(
        automaticallyImplyLeading: false,
        leadingWidth: widget.showHomeButton ? 112 : null,
        leading: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CampusGlassIconButton(
              icon: Icons.arrow_back_rounded,
              label: '返回',
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            if (widget.showHomeButton)
              CampusGlassIconButton(
                icon: Icons.home_outlined,
                label: '回到首页',
                onPressed:
                    widget.onHomePressed ??
                    () =>
                        Navigator.of(context)
                            .popUntil((route) => route.isFirst),
              ),
          ],
        ),
        title: Text(widget.title),
        actions: widget.appBarActions,
      ),
      body: body,
    );
  }
}
