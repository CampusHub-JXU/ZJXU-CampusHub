import 'dart:async';

import 'package:jxu_campus_hub/shared/widgets/app_feedback.dart';
import 'package:prism_ui/campus.dart';
import 'package:prism_ui/liquid_glass.dart' as prism;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:material_ui/material_ui.dart';

import 'package:go_router/go_router.dart';

import '../core/auth/auth_expiry_notifier.dart';
import '../core/logging/app_logger.dart';
import '../shared/widgets/login_shell.dart';
import '../shared/widgets/preferred_campus_scope.dart';
import '../core/network/proxy_mode.dart';
import '../core/theme/app_preferences_controller.dart';
import '../core/update/mandatory_update_controller.dart';
import '../features/welcome/welcome_page.dart';
import 'app_messenger.dart';
import 'routes.dart';
import '../core/theme/text_scale_controller.dart';
import 'theme.dart';

typedef SystemProxyDetector = Future<String?> Function({String testUrl});
typedef ConnectivityChecker = Future<List<ConnectivityResult>> Function();
typedef AuthExpiryAction = Future<void> Function(
  BuildContext context,
  AuthExpiryNotice notice,
);

class JXUCampusHubApp extends StatefulWidget {
  JXUCampusHubApp({
    super.key,
    RouterConfig<Object>? routerConfig,
    SystemProxyDetector? systemProxyDetector,
    ConnectivityChecker? connectivityChecker,
    this.startupProxyWarningDuration = const Duration(seconds: 4),
    this.onStartupProxyWarningShown,
    Future<void> Function(NavigatorState rootNavigator)? welcomeGate,
    this.onAuthExpiryAction,
  }) : routerConfig = routerConfig ?? appRouter,
       systemProxyDetector = systemProxyDetector ?? detectSystemProxy,
       connectivityChecker = connectivityChecker ?? _defaultConnectivityChecker,
       welcomeGate = welcomeGate ?? _defaultWelcomeGate;

  final RouterConfig<Object> routerConfig;
  final SystemProxyDetector systemProxyDetector;
  final ConnectivityChecker connectivityChecker;
  final Duration startupProxyWarningDuration;
  final VoidCallback? onStartupProxyWarningShown;

  /// 首启 / 版本更新迎新闸门；测试注入以禁用（避免遮罩挡住被测页面）。
  final Future<void> Function(NavigatorState rootNavigator) welcomeGate;

  /// 登录失效提示中“去登录”的动作；测试可注入以验证路由与弹窗接线。
  final AuthExpiryAction? onAuthExpiryAction;

  static Future<void> _defaultWelcomeGate(NavigatorState rootNavigator) async {
    final mode = await WelcomeFlow.resolveMode();
    if (mode == null || !rootNavigator.mounted) return;
    await WelcomeFlow.showOnNavigator(
      rootNavigator,
      mode: mode,
      onLoginShortcut: (_) => appRouter.goNamed('my'),
      onNotificationsShortcut: (_) => appRouter.pushNamed('permissions'),
      onCalendarShortcut: (_) => appRouter.pushNamed('settings'),
      onAiShortcut: (_) => unawaited(appRouter.pushNamed('ai-settings')),
    );
  }

  static Future<void> _defaultAuthExpiryAction(
    BuildContext context,
    AuthExpiryNotice notice,
  ) async {
    switch (notice.domain) {
      case AuthExpiryDomain.unified:
        await showUnifiedAuthLoginModal(
          context,
          title: '登录一卡通',
          alsoEstablishAcademicSession: true,
        );
        return;
      case AuthExpiryDomain.academic:
        await showAcademicSystemLoginModal(context);
        return;
      case AuthExpiryDomain.secondClassroom:
        GoRouter.of(context).goNamed('second-classroom');
        return;
    }
  }

  static Future<List<ConnectivityResult>> _defaultConnectivityChecker() {
    return Connectivity().checkConnectivity();
  }

  @override
  State<JXUCampusHubApp> createState() => _JXUCampusHubAppState();
}

class _JXUCampusHubAppState extends State<JXUCampusHubApp> {
  static const _startupProxyWarningMessage =
      '检测到系统代理或 VPN/TUN；若校务功能异常，请排除本 App 或将 *.zjxu.edu.cn 设为 DIRECT';

  final _preferencesController = AppPreferencesController.instance;
  bool _shouldShowStartupProxyWarning = false;
  bool _startupProxyWarningShown = false;
  bool _startupProxyWarningScheduled = false;
  bool _welcomeGateRequested = false;
  bool _authExpiryNoticeScheduled = false;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>?
  _authExpirySnackBar;

  @override
  void initState() {
    super.initState();
    _preferencesController.addListener(_onPreferencesChanged);
    AuthExpiryNotifier.instance.notice.addListener(_onAuthExpiryNotice);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_checkStartupGuards());
      unawaited(_requestWelcomeGate());
    });
  }

  @override
  void dispose() {
    _preferencesController.removeListener(_onPreferencesChanged);
    AuthExpiryNotifier.instance.notice.removeListener(_onAuthExpiryNotice);
    super.dispose();
  }

  void _onPreferencesChanged() => setState(() {});

  void _onAuthExpiryNotice() {
    if (AuthExpiryNotifier.instance.notice.value == null) {
      _dismissAuthExpirySnackBar();
      return;
    }
    if (_authExpiryNoticeScheduled) {
      return;
    }
    _authExpiryNoticeScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _authExpiryNoticeScheduled = false;
      if (!mounted) return;
      final notice = AuthExpiryNotifier.instance.notice.value;
      if (notice == null) {
        _dismissAuthExpirySnackBar();
        return;
      }
      final messenger = rootScaffoldMessengerKey.currentState;
      if (messenger == null) {
        _onAuthExpiryNotice();
        return;
      }
      _dismissAuthExpirySnackBar();
      late final ScaffoldFeatureController<SnackBar, SnackBarClosedReason>
      controller;
      controller = messenger.showSnackBar(
        SnackBar(
          content: Text(notice.message),
          action: SnackBarAction(
            label: '去登录',
            onPressed: () {
              if (identical(_authExpirySnackBar, controller)) {
                _authExpirySnackBar = null;
              }
              controller.close();
              AuthExpiryNotifier.instance.consume(notice);
              unawaited(_handleAuthExpiryAction(notice));
            },
          ),
        ),
      );
      _authExpirySnackBar = controller;
      unawaited(
        controller.closed.then((_) {
          if (identical(_authExpirySnackBar, controller)) {
            _authExpirySnackBar = null;
          }
        }),
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _dismissAuthExpirySnackBar() {
    final controller = _authExpirySnackBar;
    _authExpirySnackBar = null;
    controller?.close();
  }

  Future<void> _handleAuthExpiryAction(AuthExpiryNotice notice) async {
    final delegate = widget.routerConfig.routerDelegate;
    final navigatorContext = delegate is GoRouterDelegate
        ? delegate.navigatorKey.currentContext
        : null;
    final target = navigatorContext ?? (mounted ? context : null);
    if (target == null || !target.mounted) {
      appRouter.goNamed('my');
      return;
    }
    try {
      await (widget.onAuthExpiryAction ??
          JXUCampusHubApp._defaultAuthExpiryAction)(target, notice);
    } catch (error, stackTrace) {
      AppLogger.instance.auth(
        LogLevel.warn,
        '打开登录入口失败，已回退到我的页',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) appRouter.goNamed('my');
    }
  }

  /// 首启欢迎向导：第一帧之后检查 `welcome_completed` 标记，未完成的以
  /// 全屏路由盖在 shell 之上。延迟一帧重试——注入的 router 首帧时
  /// navigatorKey 可能还没就位（如路由解析尚未完成）。
  int _welcomeGateRetries = 0;

  Future<void> _requestWelcomeGate() async {
    if (_welcomeGateRequested) return;
    if (MandatoryUpdateController.instance.isBlocked) return;
    _welcomeGateRequested = true;

    final delegate = widget.routerConfig.routerDelegate;
    final rootNavigator = delegate is GoRouterDelegate
        ? delegate.navigatorKey.currentState
        : null;
    if (rootNavigator == null) {
      _welcomeGateRequested = false;
      if (_welcomeGateRetries++ < 5 && mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          unawaited(_requestWelcomeGate());
        });
      }
      return;
    }
    if (!mounted) return;
    await widget.welcomeGate(rootNavigator);
  }

  Future<void> _checkStartupGuards() async {
    if (_shouldShowStartupProxyWarning || _startupProxyWarningShown) return;

    var shouldShowWarning = false;
    final proxyRule = await widget.systemProxyDetector();
    if (proxyRule != null) {
      AppLogger.instance.network(LogLevel.warn, '检测到系统 HTTP 代理: $proxyRule');
      shouldShowWarning = true;
    }

    final connectivityResults = await widget.connectivityChecker();
    final hasVpn = connectivityResults.contains(ConnectivityResult.vpn);
    if (hasVpn) {
      AppLogger.instance.network(
        LogLevel.warn,
        '检测到 VPN 网络环境: $connectivityResults',
      );
      shouldShowWarning = true;
    }

    if (!mounted || !shouldShowWarning) return;

    setState(() {
      _shouldShowStartupProxyWarning = true;
    });
    _scheduleStartupProxyWarning();
  }

  void _scheduleStartupProxyWarning() {
    if (!_shouldShowStartupProxyWarning ||
        _startupProxyWarningShown ||
        _startupProxyWarningScheduled) {
      return;
    }

    _startupProxyWarningScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _startupProxyWarningScheduled = false;
      if (!mounted ||
          !_shouldShowStartupProxyWarning ||
          _startupProxyWarningShown) {
        return;
      }

      final messenger = rootScaffoldMessengerKey.currentState;
      if (messenger == null) {
        _scheduleStartupProxyWarning();
        return;
      }

      AppFeedback.toastOn(
        messenger,
        _startupProxyWarningMessage,
        duration: widget.startupProxyWarningDuration,
      );
      widget.onStartupProxyWarningShown?.call();
      setState(() {
        _startupProxyWarningShown = true;
        _shouldShowStartupProxyWarning = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_shouldShowStartupProxyWarning) {
      _scheduleStartupProxyWarning();
    }
    final prefs = _preferencesController.state;
    ThemeData withSurfaces(ThemeData host, ThemeData campus) => host.copyWith(
      extensions: [
        ...host.extensions.values,
        campus.extension<CampusThemeData>()!,
      ],
    );
    return MaterialApp.router(
      title: '嘉兴大学',
      theme: withSurfaces(
        AppTheme.lightThemeFor(prefs.seedColor),
        CampusTheme.light(seedColor: prefs.seedColor),
      ),
      darkTheme: withSurfaces(
        AppTheme.darkThemeFor(prefs.seedColor, pureBlack: prefs.pureBlack),
        prefs.pureBlack
            ? CampusTheme.pureBlack(seedColor: prefs.seedColor)
            : CampusTheme.dark(seedColor: prefs.seedColor),
      ),
      themeMode: prefs.materialThemeMode,
      scaffoldMessengerKey: rootScaffoldMessengerKey,
      // Disable the built-in AnimatedTheme transition — it forces every
      // Theme.of(context) dependent to rebuild on every animation frame,
      // causing visible jank during light/dark toggle.
      themeAnimationDuration: Duration.zero,
      builder: (context, child) {
        if (child == null) return const SizedBox.shrink();
        final media = MediaQuery.of(context);
        final glass =
            !media.disableAnimations &&
            !prefs.reduceMotion &&
            prefs.liquidGlassMode != LiquidGlassMode.off;
        // Relative to the ambient system textScaler: AppTextScaleScope
        // multiplies the system scale by the user factor and passes the
        // system scale through untouched at the default factor (0.9).
        // ignore: deprecated_member_use -- 包方标 deprecated 的临时迁移桥接，过渡期内保留
        return MaterialUiCompatibilityBridge(
          child: PreferredCampusScope(
            campus: prefs.preferredCampus,
            child: MediaQuery(
              data: media.copyWith(
                disableAnimations:
                    media.disableAnimations || prefs.reduceMotion,
              ),
              child: AppTextScaleScope(
                scaleFactor: prefs.textScale,
                child: CampusMotionScope(
                  reduceMotion: prefs.reduceMotion,
                  child: CampusGlassScope(
                    level: prefs.glassLevel,
                    child: prism.LiquidGlassScope(
                      enabled: glass,
                      quality:
                          glass &&
                              prefs.liquidGlassMode == LiquidGlassMode.ultra
                          ? prism.LiquidGlassQuality.ultra
                          : prism.LiquidGlassQuality.standard,
                      child: prism.LiquidGlassHost(
                        enabled: glass,
                        child: child,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      routerConfig: widget.routerConfig,
      debugShowCheckedModeBanner: false,
    );
  }
}
