import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:prism_ui/campus.dart';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/academic_cas_sso_adapter.dart';
import '../../core/auth/auth_failure.dart';
import '../../core/auth/auth_operation_coordinator.dart';
import '../../core/auth/auth_recovery_state_store.dart';
import '../../core/auth/captcha_challenge.dart';
import '../../core/auth/credential_store.dart';
import '../../core/auth/unified_auth.dart';
import '../../core/auth/zhengfang_auth.dart';
import '../../core/logging/app_logger.dart';
import '../../core/network/cancel_token_x.dart';
import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/app_typography.dart';
import 'app_banner.dart';
import 'login_parts.dart';
import 'unified_auth_login_widget.dart';

/// 教务系统（正方）官方找回密码页面（教务登录页「忘记密码？」直达地址）。
const String kAcademicForgotPasswordUrl =
    'https://jwzx.zjxu.edu.cn/jwglxt/pwdmgr/retake/index.zf';

typedef AcademicCasSsoHandler = Future<AcademicCasSsoResult> Function({
  CancelToken? cancelToken,
});
typedef AcademicCaptchaLoader = Future<Uint8List> Function();
typedef AcademicLoginHandler = Future<LoginResult> Function(
  String username,
  String password,
  String captcha,
);
typedef AcademicChallengeLoader = Future<CaptchaChallenge> Function({
  CancelToken? cancelToken,
});
typedef AcademicChallengeLoginHandler = Future<LoginResult> Function({
  required String challengeId,
  required String username,
  required String password,
  required String captcha,
  CancelToken? cancelToken,
});
typedef AcademicChallengeInvalidator = void Function(String challengeId);
typedef AcademicCredentialLoader = Future<(String, String)?> Function();
typedef AcademicCredentialSaver = Future<void> Function(
  String username,
  String password,
);
typedef AcademicCredentialClearer = Future<void> Function();

/// 「记住账号并自动登录」勾选后启用该域自动恢复（可注入，默认走协调器）。
typedef AcademicAutoLoginEnabler = Future<AuthRecoveryEnableResult> Function(
  String account,
);

/// 登录成功且自动恢复已启用时记录一次成功（可注入，默认走协调器）。
typedef AcademicAutoLoginSuccessRecorder = Future<void> Function();

/// 未勾选时关闭该域自动恢复（可注入，默认走协调器）。
typedef AcademicAutoLoginDisabler = Future<void> Function();

typedef AcademicModeSetter = void Function(ZhengfangMode mode);
typedef UnifiedAuthStageBuilder = Widget Function(
  BuildContext context,
  VoidCallback onLoginSuccess,
);

class LoginWidget extends StatefulWidget {
  const LoginWidget({
    super.key,
    required this.onLoginSuccess,
    this.showHeader = true,
    this.padding = const EdgeInsets.all(AppSpacing.xl),
    this.initialLegacyMode = false,
    this.casSsoHandler,
    this.captchaLoader,
    this.loginHandler,
    this.challengeLoader,
    this.challengeLoginHandler,
    this.challengeInvalidator,
    this.credentialLoader,
    this.credentialSaver,
    this.credentialClearer,
    this.enableAutoLogin,
    this.recordAutoLoginSuccess,
    this.disableAutoLogin,
    this.modeSetter,
    this.unifiedAuthStageBuilder,
  });

  final VoidCallback onLoginSuccess;
  final bool showHeader;
  final EdgeInsetsGeometry padding;
  final bool initialLegacyMode;
  final AcademicCasSsoHandler? casSsoHandler;
  final AcademicCaptchaLoader? captchaLoader;
  final AcademicLoginHandler? loginHandler;
  final AcademicChallengeLoader? challengeLoader;
  final AcademicChallengeLoginHandler? challengeLoginHandler;
  final AcademicChallengeInvalidator? challengeInvalidator;
  final AcademicCredentialLoader? credentialLoader;
  final AcademicCredentialSaver? credentialSaver;
  final AcademicCredentialClearer? credentialClearer;
  final AcademicAutoLoginEnabler? enableAutoLogin;
  final AcademicAutoLoginSuccessRecorder? recordAutoLoginSuccess;
  final AcademicAutoLoginDisabler? disableAutoLogin;
  final AcademicModeSetter? modeSetter;
  final UnifiedAuthStageBuilder? unifiedAuthStageBuilder;

  @override
  State<LoginWidget> createState() => _LoginWidgetState();
}

enum _AcademicLoginStage { casAutoSso, casLogin, legacyDirect }

class _LoginWidgetState extends State<LoginWidget> {
  final _usernameCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _captchaCtrl = TextEditingController();
  final _usernameFocusNode = FocusNode();
  final _passwordFocusNode = FocusNode();
  final _captchaFocusNode = FocusNode();

  Uint8List? _captchaBytes;
  String? _challengeId;
  int _captchaRequestId = 0;
  int _syntheticChallengeCounter = 0;
  bool _loading = false;
  bool _captchaLoading = false;
  bool _ssoBusy = false;
  CancelToken? _captchaCancelToken;
  CancelToken? _loginCancelToken;
  CancelToken? _ssoCancelToken;
  bool _obscurePassword = true;

  /// 「记住账号并自动登录」勾选状态：仅本次会话有效，重新打开默认勾选。
  bool _rememberAccount = true;
  String? _error;
  final GlobalKey _errorKey = GlobalKey();
  _AcademicLoginStage _stage = _AcademicLoginStage.casLogin;

  /// 路由 / CAS-SSO 切换代次：作废过期异步结果，避免覆盖用户手动切换。
  int _pathGeneration = 0;
  int _cooldownSeconds = 0;
  bool _cooldownCircuitOpen = false;
  Timer? _cooldownTimer;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> Function()? _releaseManualAttempt;

  void _invalidateChallenge(String? challengeId) {
    if (challengeId == null) return;
    final invalidator = widget.challengeInvalidator;
    if (invalidator != null) {
      invalidator(challengeId);
      return;
    }
    ZhengfangAuth.instance.invalidateChallenge(challengeId: challengeId);
  }

  bool get _hasLegacyOverride =>
      widget.initialLegacyMode ||
      widget.captchaLoader != null ||
      widget.challengeLoader != null ||
      widget.loginHandler != null ||
      widget.challengeLoginHandler != null;

  Future<void> _bootstrap() async {
    final release = AuthOperationCoordinator.instance.acquireManualAttempts([
      AuthRecoveryDomain.cas,
      AuthRecoveryDomain.academic,
    ]);
    if (!mounted) {
      await release();
      return;
    }
    _releaseManualAttempt = release;
    if (_hasLegacyOverride) {
      await _switchToLegacyDirect();
      return;
    }
    if (UnifiedAuthService.instance.isLoggedIn) {
      await _runCasAutoSso();
    } else {
      _enterCasLoginStage();
    }
  }

  void _enterCasLoginStage({String? error}) {
    if (!mounted || _loading) return;
    ++_pathGeneration;
    _ssoCancelToken?.cancel('Entered CAS login stage');
    _captchaCancelToken?.cancel('Entered CAS login stage');
    _invalidateChallenge(_challengeId);
    setState(() {
      _stage = _AcademicLoginStage.casLogin;
      _ssoBusy = false;
      _captchaLoading = false;
      _captchaBytes = null;
      _challengeId = null;
      _error = error;
    });
  }

  Future<void> _runCasAutoSso() async {
    if (!mounted || _ssoBusy || _cooldownSeconds > 0) return;
    final generation = ++_pathGeneration;
    _ssoCancelToken?.cancel('New CAS SSO attempt');
    final token = CancelToken();
    _ssoCancelToken = token;
    _captchaCancelToken?.cancel('Switched to CAS SSO');
    _invalidateChallenge(_challengeId);
    widget.modeSetter?.call(ZhengfangMode.direct);

    setState(() {
      _stage = _AcademicLoginStage.casAutoSso;
      _ssoBusy = true;
      _captchaLoading = false;
      _captchaBytes = null;
      _challengeId = null;
      _error = null;
    });

    try {
      final result =
          await (widget.casSsoHandler ??
              (({CancelToken? cancelToken}) =>
                  ZhengfangAuth.instance.establishSessionViaCas(
                    automatic: false,
                    cancelToken: cancelToken,
                  )))(cancelToken: token);
      if (!mounted || generation != _pathGeneration || token.isCancelled) {
        return;
      }
      switch (result) {
        case AcademicCasSsoSuccess():
          try {
            await (widget.recordAutoLoginSuccess?.call() ??
                AuthOperationCoordinator.instance.recordSuccess(
                  AuthRecoveryDomain.academic,
                ));
          } catch (error, stackTrace) {
            _logAutoLoginFailure('记录教务 CAS 登录成功失败', error, stackTrace);
          }
          if (!mounted) return;
          widget.onLoginSuccess();
        case AcademicCasSsoFailure(
          :final message,
          :final kind,
          :final rateLimit,
        ):
          if (rateLimit != null) {
            setState(() {
              _ssoBusy = false;
              _startCooldown(rateLimit);
            });
            return;
          }
          if (kind == AuthFailureKind.casSessionExpired) {
            _enterCasLoginStage(
              error: message.isNotEmpty ? message : '一卡通会话已过期，请重新登录统一认证',
            );
            return;
          }
          setState(() {
            _ssoBusy = false;
            _error = message.isNotEmpty ? message : '一卡通同步教务会话失败，请重试或切换学号兼容模式';
          });
      }
    } on AuthRateLimitException catch (rateLimit) {
      if (!mounted || generation != _pathGeneration) return;
      setState(() {
        _ssoBusy = false;
        _startCooldown(rateLimit);
      });
    } on DioException catch (error) {
      if (!mounted || generation != _pathGeneration) return;
      if (error.type == DioExceptionType.cancel &&
          error.error is! TimeoutException) {
        return;
      }
      setState(() {
        _ssoBusy = false;
        _error = _friendlyNetworkMessage(
          error,
          fallback: '一卡通同步教务会话失败，请重试或切换学号兼容模式',
        );
      });
    } catch (error) {
      if (!mounted || generation != _pathGeneration) return;
      setState(() {
        _ssoBusy = false;
        _error = _friendlyNetworkMessage(
          error,
          fallback: '一卡通同步教务会话失败，请重试或切换学号兼容模式',
        );
      });
    } finally {
      token.cancel('CAS SSO finished');
      if (mounted && generation == _pathGeneration && _ssoBusy) {
        setState(() => _ssoBusy = false);
      }
    }
  }

  Future<void> _handleCasLoginSuccess() async {
    if (!mounted) return;
    await _runCasAutoSso();
  }

  Future<void> _returnToCasFlow() async {
    if (_loading || _ssoBusy || _cooldownSeconds > 0) return;
    if (UnifiedAuthService.instance.isLoggedIn) {
      await _runCasAutoSso();
    } else {
      _enterCasLoginStage();
    }
  }

  /// 手动切换为兼容模式：「学号 + 密码 + 教务验证码」直连正方登录。
  Future<void> _switchToLegacyDirect() async {
    if (_loading || _captchaLoading || _ssoBusy || _cooldownSeconds > 0) return;
    final generation = ++_pathGeneration;
    _ssoCancelToken?.cancel('Switched to legacy mode');
    widget.modeSetter?.call(ZhengfangMode.direct);
    if (_usernameCtrl.text.isEmpty && _passwordCtrl.text.isEmpty) {
      await _loadSaved();
    }
    if (!mounted || generation != _pathGeneration) return;
    await _enterAcademicStage(expectedGeneration: generation);
  }

  Future<void> _enterAcademicStage({int? expectedGeneration}) async {
    if (!mounted) return;
    if (expectedGeneration != null && expectedGeneration != _pathGeneration) {
      return;
    }
    _captchaCancelToken?.cancel('Stage changed');
    _invalidateChallenge(_challengeId);
    setState(() {
      _stage = _AcademicLoginStage.legacyDirect;
      _ssoBusy = false;
      _captchaBytes = null;
      _challengeId = null;
      _error = null;
    });
    await _refreshCaptcha(expectedGeneration: expectedGeneration);
  }

  void _startCooldown(AuthRateLimitException error) {
    _cooldownTimer?.cancel();
    final seconds = ((error.remaining.inMilliseconds + 999) ~/ 1000).clamp(
      1,
      1800,
    );
    _cooldownSeconds = seconds;
    _cooldownCircuitOpen = error.circuitOpen;
    _error = AuthRateLimitException.formatMessage(
      Duration(seconds: seconds),
      circuitOpen: _cooldownCircuitOpen,
    );
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_cooldownSeconds <= 1) {
        timer.cancel();
        setState(() {
          _cooldownSeconds = 0;
          _cooldownCircuitOpen = false;
        });
        return;
      }
      setState(() {
        _cooldownSeconds--;
        _error = AuthRateLimitException.formatMessage(
          Duration(seconds: _cooldownSeconds),
          circuitOpen: _cooldownCircuitOpen,
        );
      });
    });
  }

  void _clearCooldown() {
    _cooldownTimer?.cancel();
    _cooldownTimer = null;
    _cooldownSeconds = 0;
    _cooldownCircuitOpen = false;
  }

  Future<void> _loadSaved() async {
    final credentials =
        await widget.credentialLoader?.call() ??
        await CredentialStore.instance.loadCredentials();
    if (credentials != null) {
      _usernameCtrl.text = credentials.$1;
      _passwordCtrl.text = credentials.$2;
    }
  }

  Future<void> _refreshCaptcha({
    bool preserveError = false,
    int? expectedGeneration,
  }) async {
    if (_loading || _captchaLoading || _cooldownSeconds > 0) return;
    final pathGenAtStart = expectedGeneration ?? _pathGeneration;
    final previousError = preserveError ? _error : null;
    final requestId = ++_captchaRequestId;
    final token = CancelToken();
    _captchaCancelToken?.cancel('New captcha requested');
    _captchaCancelToken = token;

    final oldChallengeId = _challengeId;
    _invalidateChallenge(oldChallengeId);

    // 真实 challenge 一旦由 service 建立就记录 id：若结果最终被丢弃
    //（超时 / 刷新 / 切阶段 / 销毁 / 解码失败），必须按 id 失效，避免 service
    // 侧遗留活动 challenge。synthetic 注入分支不产生 service challenge。
    String? armedChallengeId;

    setState(() {
      _captchaLoading = true;
      _captchaBytes = null;
      _challengeId = null;
      _error = previousError;
    });

    try {
      final challengeResult =
          await Future.any<({Uint8List bytes, String id})>([
            (() async {
              token.throwIfCancelled();
              if (widget.challengeLoader != null) {
                final ch = await widget.challengeLoader!(cancelToken: token);
                if (!mounted ||
                    requestId != _captchaRequestId ||
                    token.isCancelled) {
                  _invalidateChallenge(ch.id);
                } else {
                  armedChallengeId = ch.id;
                }
                return (bytes: ch.bytes, id: ch.id);
              }
              if (widget.captchaLoader != null) {
                final bytes = await widget.captchaLoader!();
                return (
                  bytes: bytes,
                  id: 'synthetic-challenge-${++_syntheticChallengeCounter}',
                );
              }
              final ch = await ZhengfangAuth.instance.prepareCaptchaChallenge(
                cancelToken: token,
                mode: ZhengfangMode.direct,
              );
              if (!mounted ||
                  requestId != _captchaRequestId ||
                  token.isCancelled) {
                _invalidateChallenge(ch.id);
              } else {
                armedChallengeId = ch.id;
              }
              return (bytes: ch.bytes, id: ch.id);
            })(),
            token.whenCancel.then((error) => throw error),
          ]).timeout(
            const Duration(seconds: 20),
            onTimeout: () {
              token.cancel('Captcha preparation timed out');
              throw TimeoutException('Captcha preparation timed out');
            },
          );

      final codec = await ui.instantiateImageCodec(challengeResult.bytes);
      codec.dispose();

      if (!mounted ||
          requestId != _captchaRequestId ||
          pathGenAtStart != _pathGeneration ||
          token.isCancelled) {
        return;
      }

      setState(() {
        _captchaBytes = challengeResult.bytes;
        _challengeId = challengeResult.id;
        _error = previousError;
      });
      _clearCooldown();
      armedChallengeId = null;
    } on AuthRateLimitException catch (error) {
      if (!mounted ||
          requestId != _captchaRequestId ||
          pathGenAtStart != _pathGeneration) {
        return;
      }
      setState(() {
        _captchaBytes = null;
        _challengeId = null;
        _startCooldown(error);
      });
    } on CaptchaException catch (error) {
      if (!mounted ||
          requestId != _captchaRequestId ||
          pathGenAtStart != _pathGeneration) {
        return;
      }
      setState(() {
        _captchaBytes = null;
        _challengeId = null;
        _error = error.message;
      });
    } on DioException catch (error) {
      if (!mounted ||
          requestId != _captchaRequestId ||
          pathGenAtStart != _pathGeneration) {
        return;
      }
      if (error.type == DioExceptionType.cancel &&
          error.error is! TimeoutException) {
        return;
      }
      setState(() {
        _captchaBytes = null;
        _challengeId = null;
        _error = _friendlyNetworkMessage(error, fallback: '无法加载验证码，请重试');
      });
    } catch (error) {
      if (!mounted ||
          requestId != _captchaRequestId ||
          pathGenAtStart != _pathGeneration) {
        return;
      }
      setState(() {
        _captchaBytes = null;
        _challengeId = null;
        _error = _friendlyNetworkMessage(error, fallback: '无法加载验证码，请重试');
      });
    } finally {
      if (armedChallengeId != null) {
        _invalidateChallenge(armedChallengeId);
      }
      token.cancel('Captcha loading finished');
      if (mounted && requestId == _captchaRequestId) {
        setState(() => _captchaLoading = false);
      }
    }
  }

  String _friendlyNetworkMessage(Object error, {required String fallback}) =>
      friendlyLoginNetworkMessage(
        error,
        domainName: '教务系统',
        fallback: fallback,
      );

  Future<void> _login() async {
    if (_loading ||
        _captchaLoading ||
        _captchaBytes == null ||
        _challengeId == null) {
      return;
    }
    final username = _usernameCtrl.text.trim();
    final password = _passwordCtrl.text;
    final captcha = _captchaCtrl.text.trim();
    if (username.isEmpty || password.isEmpty || captcha.isEmpty) {
      setState(() => _error = '请填写学号、密码和验证码');
      return;
    }

    final challengeId = _challengeId!;
    final token = CancelToken();
    _loginCancelToken = token;

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final LoginResult result;
      if (widget.challengeLoginHandler != null) {
        result = await widget.challengeLoginHandler!(
          challengeId: challengeId,
          username: username,
          password: password,
          captcha: captcha,
          cancelToken: token,
        );
      } else if (widget.loginHandler != null) {
        result = await widget.loginHandler!(username, password, captcha);
      } else {
        result = await ZhengfangAuth.instance.submitCaptchaChallenge(
          challengeId: challengeId,
          username: username,
          password: password,
          captcha: captcha,
          cancelToken: token,
        );
      }
      if (!mounted || token.isCancelled) return;

      switch (result) {
        case LoginSuccess():
          await _applyAutoLoginPreference(
            username: username,
            password: password,
          );
          if (!mounted) return;
          widget.onLoginSuccess();
        case LoginFailure(:final message, :final kind):
          final displayMessage = kind == AuthFailureKind.staleOperation
              ? (message.isNotEmpty ? message : '验证码已失效，请刷新后重试')
              : (message.isNotEmpty ? message : '登录失败，请重试');
          setState(() {
            _loading = false;
            _error = displayMessage;
          });
          _captchaCtrl.clear();
          await _refreshCaptcha(preserveError: true);
          _revealError();
      }
    } on DioException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _friendlyNetworkMessage(error, fallback: '登录未完成，请重试');
      });
      _revealError();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _friendlyNetworkMessage(error, fallback: '登录未完成，请重试');
      });
      _revealError();
    } finally {
      token.cancel('Login finished');
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  /// 错误横幅位于按钮下方，键盘弹起时可能被遮住：登录失败后把它滚进可视区。
  /// 没有可滚动祖先时是 no-op。
  void _revealError() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final errorContext = _errorKey.currentContext;
      if (errorContext == null) return;
      Scrollable.ensureVisible(
        errorContext,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  /// 登录成功后按勾选状态分叉：勾选则保存凭据并启用自动恢复，未勾选则清除
  /// 凭据并关闭自动恢复。**任何自动恢复侧的失败都不得影响登录成功本身**，
  /// 只记录日志（不打印凭据）。
  Future<void> _applyAutoLoginPreference({
    required String username,
    required String password,
  }) async {
    if (_rememberAccount) {
      try {
        await (widget.credentialSaver?.call(username, password) ??
            CredentialStore.instance.saveCredentials(username, password));
      } catch (error, stackTrace) {
        _logAutoLoginFailure('保存教务凭据失败', error, stackTrace);
      }

      final AuthRecoveryEnableResult enableResult;
      try {
        enableResult =
            await (widget.enableAutoLogin?.call(username) ??
                AuthOperationCoordinator.instance.enableAutomaticRecovery(
                  AuthRecoveryDomain.academic,
                  expectedAccount: username,
                ));
      } catch (error, stackTrace) {
        _logAutoLoginFailure('启用教务自动登录失败', error, stackTrace);
        return;
      }
      if (enableResult != AuthRecoveryEnableResult.enabled) {
        AppLogger.instance.auth(
          LogLevel.warn,
          '教务自动登录未启用（${enableResult.name}），登录成功不受影响',
        );
        return;
      }

      try {
        await (widget.recordAutoLoginSuccess?.call() ??
            AuthOperationCoordinator.instance.recordSuccess(
              AuthRecoveryDomain.academic,
            ));
      } catch (error, stackTrace) {
        _logAutoLoginFailure('记录教务登录成功失败', error, stackTrace);
      }
      return;
    }

    try {
      await (widget.credentialClearer?.call() ??
          CredentialStore.instance.clearCredentials());
    } catch (error, stackTrace) {
      _logAutoLoginFailure('清除教务凭据失败', error, stackTrace);
    }
    try {
      await (widget.disableAutoLogin?.call() ??
          AuthOperationCoordinator.instance.disableAutomaticRecovery(
            AuthRecoveryDomain.academic,
          ));
    } catch (error, stackTrace) {
      _logAutoLoginFailure('关闭教务自动登录失败', error, stackTrace);
    }
  }

  void _logAutoLoginFailure(
    String message,
    Object error,
    StackTrace stackTrace,
  ) {
    AppLogger.instance.auth(
      LogLevel.warn,
      message,
      error: error,
      stackTrace: stackTrace,
    );
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    unawaited(_releaseManualAttempt?.call());
    _ssoCancelToken?.cancel('Login page closed');
    _captchaCancelToken?.cancel('Login page closed');
    _loginCancelToken?.cancel('Login page closed');
    _invalidateChallenge(_challengeId);
    _usernameCtrl.dispose();
    _passwordCtrl.dispose();
    _captchaCtrl.dispose();
    _usernameFocusNode.dispose();
    _passwordFocusNode.dispose();
    _captchaFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final form = Padding(
      padding: widget.padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.showHeader) ...[
            const SizedBox(height: 16),
            Icon(Icons.school_outlined, size: 52, color: colorScheme.primary),
            const SizedBox(height: 12),
            Text(
              '登录教务系统',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.2),
            ),
            const SizedBox(height: 20),
          ],
          if (_stage == _AcademicLoginStage.casAutoSso)
            _buildCasAutoSsoStage(colorScheme),
          if (_stage == _AcademicLoginStage.casLogin)
            _buildUnifiedAuthStage(context, colorScheme),
          if (_stage == _AcademicLoginStage.legacyDirect)
            _buildAcademicStage(colorScheme),
          if (_error != null) ...[
            const SizedBox(height: 12),
            KeyedSubtree(
              key: _errorKey,
              child: AppBanner(
                message: _error!,
                icon: Icons.error_outline,
                tone: AppBannerTone.error,
              ),
            ),
          ],
        ],
      ),
    );
    return widget.showHeader ? SingleChildScrollView(child: form) : form;
  }

  Widget _buildCasAutoSsoStage(ColorScheme colorScheme) {
    if (_ssoBusy) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxl),
        child: Column(
          children: [
            const CampusSpinner(),
            const SizedBox(height: 16),
            Text(
              '正在通过校园一卡通同步教务会话...',
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildStepLabel(colorScheme, label: '校园一卡通一键登录'),
        const SizedBox(height: 12),
        CampusButton.icon(
          onPressed: _cooldownSeconds > 0 ? null : _runCasAutoSso,
          icon: const Icon(Icons.sync_rounded),
          label: Text(
            _cooldownSeconds > 0 ? '请等待 ${_cooldownSeconds}s 后重试' : '重试一卡通一键登录',
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        _buildRouteSwitchLink(
          colorScheme,
          label: '切换一卡通账号',
          onTap: _enterCasLoginStage,
        ),
        _buildRouteSwitchLink(
          colorScheme,
          label: '使用学号密码登录（兼容模式）',
          onTap: _switchToLegacyDirect,
        ),
      ],
    );
  }

  Widget _buildUnifiedAuthStage(BuildContext context, ColorScheme colorScheme) {
    final builder = widget.unifiedAuthStageBuilder;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildStepLabel(colorScheme, label: '校园一卡通统一登录（推荐）'),
        const SizedBox(height: 12),
        if (builder != null)
          builder(context, _handleCasLoginSuccess)
        else
          UnifiedAuthLoginWidget(
            title: '登录一卡通',
            skipSessionPreflight: true,
            showHeader: false,
            padding: EdgeInsets.zero,
            onLoginSuccess: _handleCasLoginSuccess,
          ),
        const SizedBox(height: AppSpacing.xs),
        _buildRouteSwitchLink(
          colorScheme,
          label: '使用学号密码登录（兼容模式）',
          onTap: _switchToLegacyDirect,
        ),
      ],
    );
  }

  Widget _buildAcademicStage(ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildRouteSwitchLink(
          colorScheme,
          label: '返回一卡通统一登录（推荐）',
          onTap: _returnToCasFlow,
        ),
        TextField(
          controller: _usernameCtrl,
          focusNode: _usernameFocusNode,
          decoration: const InputDecoration(
            hintText: '学号',
            prefixIcon: Icon(Icons.person_outline),
          ),
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.next,
          onSubmitted: (_) => _passwordFocusNode.requestFocus(),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _passwordCtrl,
          focusNode: _passwordFocusNode,
          decoration: InputDecoration(
            hintText: '教务系统密码',
            helperText: '初始密码为证件号后 6 位，末位 X 须大写',
            helperMaxLines: 2,
            prefixIcon: const Icon(Icons.lock_outline),
            suffixIcon: IconButton(
              tooltip: _obscurePassword ? '显示密码' : '隐藏密码',
              onPressed: () {
                setState(() {
                  _obscurePassword = !_obscurePassword;
                });
              },
              icon: Icon(
                _obscurePassword
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
            ),
          ),
          obscureText: _obscurePassword,
          textInputAction: TextInputAction.next,
          onSubmitted: (_) => _captchaFocusNode.requestFocus(),
        ),
        const SizedBox(height: 12),
        CaptchaRow(
          controller: _captchaCtrl,
          focusNode: _captchaFocusNode,
          hintText: '教务验证码',
          bytes: _captchaBytes,
          loading: _loading || _cooldownSeconds > 0,
          captchaLoading: _captchaLoading,
          hasError: _error != null,
          onRefresh: _refreshCaptcha,
          onSubmitted: _login,
        ),
        // 就绪后整条帮助行隐藏，不留空白 Padding/SizedBox。
        if (_captchaLoading || _captchaBytes == null) ...[
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(left: AppSpacing.xs),
            child: Text(
              '正在准备教务验证码...',
              style: TextStyle(
                color: colorScheme.onSurfaceVariant,
                fontSize: 12,
              ),
            ),
          ),
        ],
        RememberAccountTile(
          value: _rememberAccount,
          onChanged: (value) => setState(() => _rememberAccount = value),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          height: 56,
          child: CampusButton(
            onPressed:
                (_loading ||
                    _captchaLoading ||
                    _captchaBytes == null ||
                    _challengeId == null)
                ? null
                : _login,
            child: _loading
                ? SizedBox(
                    height: 20,
                    width: 20,
                    child: CampusSpinner(color: colorScheme.onPrimary),
                  )
                : const Text('登录教务系统'),
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        const ForgotPasswordLink(
          url: kAcademicForgotPasswordUrl,
          logPrefix: '教务登录',
        ),
      ],
    );
  }

  /// 登录路线切换链接：统一样式的弱提示行（meta 字号、主色文字、居中）。
  Widget _buildRouteSwitchLink(
    ColorScheme colorScheme, {
    required String label,
    required VoidCallback onTap,
  }) {
    final enabled = !_loading && !_ssoBusy && _cooldownSeconds == 0;
    return Align(
      alignment: Alignment.center,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: AppRadius.inputBorder,
        child: Padding(
          // 教务表单列在最小测试视口（600 高）下余量极小：垂直方向只留
          // 2px 呼吸，水平仍保留横向容错，避免把表单顶出可视区。
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.xxs,
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: context.appText.meta.copyWith(
              color: enabled
                  ? colorScheme.primary
                  : colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStepLabel(ColorScheme colorScheme, {required String label}) {
    return Row(
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            color: colorScheme.primary,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text(
            label,
            style: context.appText.group.copyWith(color: colorScheme.onSurface),
          ),
        ),
      ],
    );
  }
}
