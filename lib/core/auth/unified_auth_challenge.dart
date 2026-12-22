part of 'unified_auth.dart';

/// 统一认证验证码事务（challenge）扩展。
///
/// 每个 challenge 持有**独立内存 CookieJar + 冻结 Dio**（[IsolatedAuthSession]），
/// 从当前可信统一认证 jar 快照初始化；prepare 的登录表单与验证码图片都在
/// 该会话内取得，submit 只使用同一会话，因此并发 prepare 不会串扰
/// （context_A + cookie_B + image_B）。
///
/// 兼容包装：`fetchCaptcha` 仍返回图片字节并 arm 当前 challenge；
/// 无 id 的 `login` 只消费它所引用的当前 challenge，**绝不重新初始化上下文**。
extension UnifiedAuthChallengeExtension on UnifiedAuthService {
  /// 准备一次验证码事务：隔离会话 → 登录表单 → 验证码图片 → arm。
  Future<CaptchaChallenge> prepareCaptchaChallenge({
    String serviceUrl = UnifiedAuthService.defaultServiceUrl,
    bool automatic = false,
    String? account,
    CancelToken? cancelToken,
  }) async {
    final accountAtStart = account ?? currentAccount;
    final origin = automatic
        ? AuthRequestOrigin.automatic
        : AuthRequestOrigin.manual;
    await AuthRateLimiter.instance.check(
      AuthRecoveryDomain.cas,
      account: accountAtStart,
      origin: origin,
    );
    await DioClient.instance.ensureInitialized();
    cancelToken.throwIfCancelled();
    final revisionAtStart = sessionRevision;
    // prepare 时固定持久 epoch：提交必须用它做条件提交，跨 isolate 撤销后
    // 即使内存 revision 未变也会被拒绝。
    final expectedEpoch = await AuthSessionPersistence.instance.readEpoch(
      CredentialSessionDomain.unified,
    );
    cancelToken.throwIfCancelled();
    if (revisionAtStart != sessionRevision) {
      throw UnifiedAuthIncompleteSessionException(
        '统一认证登录上下文已过期，请重试',
        failureKind: AuthFailureKind.staleOperation,
      );
    }

    final session = await IsolatedAuthSession.create(
      sourceJar: _cookieJar,
      seedUris: [
        if (automatic && isLoggedIn) ...[
          Uri.parse('${UnifiedAuthService._newcaOrigin}/cas/login'),
          Uri.parse('${UnifiedAuthService._newcaOrigin}/'),
        ],
      ],
      template: _dio,
      fallbackAdapter: debugProxyFallbackAdapter,
    );
    cancelToken.throwIfCancelled();
    if (revisionAtStart != sessionRevision) {
      throw UnifiedAuthIncompleteSessionException(
        '统一认证登录上下文已过期，请重试',
        failureKind: AuthFailureKind.staleOperation,
      );
    }

    final context = await _buildChallengeContext(
      session,
      serviceUrl,
      expectedEpoch: expectedEpoch,
      origin: origin,
      account: accountAtStart,
      cancelToken: cancelToken,
    );
    cancelToken.throwIfCancelled();
    if (revisionAtStart != sessionRevision) {
      throw UnifiedAuthIncompleteSessionException(
        '统一认证登录上下文已过期，请重试',
        failureKind: AuthFailureKind.staleOperation,
      );
    }

    final bytes = await _fetchChallengeCaptcha(
      session,
      serviceUrl,
      origin: origin,
      account: accountAtStart,
      cancelToken: cancelToken,
    );
    cancelToken.throwIfCancelled();
    if (revisionAtStart != sessionRevision) {
      throw UnifiedAuthIncompleteSessionException(
        '统一认证登录上下文已过期，请重试',
        failureKind: AuthFailureKind.staleOperation,
      );
    }

    final store = _challengeStore(automatic: automatic);
    final challenge = store.arm(
      domain: CaptchaChallengeDomain.unifiedAuth,
      accountRevision: sessionRevision,
      bytes: bytes,
      context: context,
      serviceUrl: serviceUrl,
    );
    return challenge;
  }

  /// 提交一次 challenge。只允许当前 challenge 单次提交；id 不匹配 / 过期 /
  /// 身份修订变化一律返回 [AuthFailureKind.staleOperation]。
  ///
  /// [recoveryTicket] 非空表示这是**自动恢复路径**：唯一提交点是
  /// [AuthOperationCoordinator.commitIsolatedSessionForTicket]（typed ticket
  /// commit），成功后把真实 [SessionCommitResult] 放进
  /// [UnifiedAuthLoginSuccess.receipt]；ticket 所属域/账号必须与本次登录输入
  /// 一致，否则直接拒绝。人工调用保持 null，走原有固定合并路径。
  ///
  /// [syncWebViewCookies] 为 false 时禁止 WebView cookie 同步（自动路径显式
  /// 关闭）；默认 true 保留人工旧行为。
  Future<UnifiedAuthLoginResult> submitCaptchaChallenge({
    required String challengeId,
    required String username,
    required String password,
    required String captcha,
    CancelToken? cancelToken,
    AuthRecoveryTicket? recoveryTicket,
    bool syncWebViewCookies = true,
  }) async {
    final revisionAtStart = sessionRevision;
    var store = _captchaChallenges;
    var attempt = store.consume(challengeId, accountRevision: revisionAtStart);
    if (attempt == null) {
      store = _automaticCaptchaChallenges;
      attempt = store.consume(challengeId, accountRevision: revisionAtStart);
    }
    if (attempt == null) {
      return UnifiedAuthLoginFailure(
        '验证码已失效，请刷新后重试',
        kind: AuthFailureKind.staleOperation,
      );
    }
    if (cancelToken?.isCancelled ?? false) {
      return UnifiedAuthLoginFailure(
        '登录已取消',
        kind: AuthFailureKind.staleOperation,
      );
    }
    if (recoveryTicket != null &&
        !_recoveryTicketMatchesInput(recoveryTicket, username)) {
      return UnifiedAuthLoginFailure(
        '登录状态已变化，请重试',
        kind: AuthFailureKind.staleOperation,
      );
    }
    return _submitUnifiedLogin(
      context: attempt.context,
      username: username,
      password: password,
      captcha: captcha,
      revisionAtStart: revisionAtStart,
      attemptGeneration: attempt.generation,
      challengeStore: store,
      cancelToken: cancelToken,
      recoveryTicket: recoveryTicket,
      syncWebViewCookies: syncWebViewCookies,
    );
  }

  /// 自动票据必须属于 CAS 域且账号与本次登录输入一致；否则不得提交。
  bool _recoveryTicketMatchesInput(AuthRecoveryTicket ticket, String username) {
    if (ticket.domain != AuthRecoveryDomain.cas) return false;
    final trimmed = username.trim();
    return trimmed.isNotEmpty && ticket.account == trimmed;
  }

  /// 使 challenge 失效。
  ///
  /// 传 [challengeId] 时只失效匹配通道里的该 id（不误清对方通道已建的 challenge）；
  /// 不传则只失效人工通道 challenge（传入 [automatic]: true 时失效自动通道）。
  void invalidateChallenge({String? challengeId, bool automatic = false}) {
    if (challengeId != null) {
      _captchaChallenges.invalidate(challengeId: challengeId);
      _automaticCaptchaChallenges.invalidate(challengeId: challengeId);
      return;
    }
    _challengeStore(automatic: automatic).invalidate();
  }

  @visibleForTesting
  bool get hasActiveCaptchaChallenge => _captchaChallenges.hasChallenge;

  Future<_UnifiedAuthChallengeContext> _buildChallengeContext(
    IsolatedAuthSession session,
    String serviceUrl, {
    required int expectedEpoch,
    required AuthRequestOrigin origin,
    required String? account,
    CancelToken? cancelToken,
  }) async {
    final loginUri = _buildLoginUri(serviceUrl);
    var response = await session.send<String>(
      label: '统一认证登录上下文',
      cancelToken: cancelToken,
      requestTimeout: UnifiedAuthService._requestTimeout,
      request: (dio, token) => dio.getUri<String>(
        loginUri,
        cancelToken: token,
        options: Options(
          responseType: ResponseType.plain,
          followRedirects: false,
          validateStatus: (s) => s != null && s < 1000,
          headers: {'Referer': loginUri.toString()},
        ),
      ),
    );

    final statusCode = response.statusCode ?? 0;
    final location = response.headers.value('location') ?? '';
    var pageUri = loginUri;
    if ((statusCode == 302 || statusCode == 303) && location.isNotEmpty) {
      final reference = Uri.tryParse(location);
      final redirect = reference == null
          ? null
          : loginUri.resolveUri(reference);
      if (redirect != null &&
          redirect.scheme == 'https' &&
          urlHasCasTicket(redirect.toString()) &&
          origin == AuthRequestOrigin.automatic &&
          isLoggedIn &&
          account != null &&
          currentAccount == account) {
        return _UnifiedAuthChallengeContext(
          serviceUrl: serviceUrl,
          lt: '',
          execution: '',
          actionUri: loginUri,
          session: session,
          expectedEpoch: expectedEpoch,
        );
      }
      if (redirect == null ||
          redirect.scheme != 'https' ||
          redirect.port != 443 ||
          redirect.userInfo.isNotEmpty ||
          !isUnifiedAuthLoginEntryUrl(redirect.toString())) {
        AppLogger.instance.auth(LogLevel.warn, '统一认证已有未知身份 session，拒绝写成已登录');
        throw UnifiedAuthIncompleteSessionException('统一认证会话身份未知，请刷新后重试');
      }
      pageUri = redirect;
      response = await session.send<String>(
        label: '统一认证登录页重定向',
        cancelToken: cancelToken,
        requestTimeout: UnifiedAuthService._requestTimeout,
        request: (dio, token) => dio.getUri<String>(
          pageUri,
          cancelToken: token,
          options: Options(
            responseType: ResponseType.plain,
            followRedirects: false,
            validateStatus: (status) => status != null && status < 1000,
            headers: {'Referer': loginUri.toString()},
          ),
        ),
      );
    }

    await AuthRateLimiter.instance.enforceResponseRateLimit(
      response,
      domain: AuthRecoveryDomain.cas,
      account: account,
      origin: origin,
      stage: 'cas_login_page',
    );
    if (response.statusCode != 200) {
      final kind = AuthFailureClassifier.fromHttpResponse(response.statusCode);
      throw UnifiedAuthIncompleteSessionException(
        '统一认证登录页加载失败，请稍后重试',
        failureKind: kind == AuthFailureKind.unknown
            ? AuthFailureKind.protocolParseError
            : kind,
      );
    }
    final html = response.data ?? '';
    final (lt, execution, action) = _parseLoginForm(html);
    final actionUri = _resolveUri(pageUri, action);
    if (lt.isEmpty ||
        execution.isEmpty ||
        actionUri.scheme != 'https' ||
        actionUri.userInfo.isNotEmpty ||
        actionUri.port != 443 ||
        !isUnifiedAuthLoginEntryUrl(actionUri.toString())) {
      if (AuthFailureClassifier.fromLoginHtml(html) ==
          AuthFailureKind.serverError) {
        throw UnifiedAuthIncompleteSessionException(
          '统一认证正在维护，请稍后重试',
          failureKind: AuthFailureKind.serverError,
        );
      }
      throw UnifiedAuthIncompleteSessionException('统一认证登录页结构异常，请稍后重试');
    }
    return _UnifiedAuthChallengeContext(
      serviceUrl: serviceUrl,
      lt: lt,
      execution: execution,
      actionUri: actionUri,
      session: session,
      expectedEpoch: expectedEpoch,
    );
  }

  Future<Uint8List> _fetchChallengeCaptcha(
    IsolatedAuthSession session,
    String serviceUrl, {
    required AuthRequestOrigin origin,
    required String? account,
    CancelToken? cancelToken,
  }) async {
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final referer = _buildLoginUri(serviceUrl).toString();
    final captchaUri = Uri.parse(
      '${UnifiedAuthService._newcaOrigin}/cas/captcha.html?t=$timestamp',
    );
    final resp = await session.send<List<int>>(
      label: '统一认证验证码',
      cancelToken: cancelToken,
      requestTimeout: UnifiedAuthService._requestTimeout,
      request: (dio, token) => dio.getUri<List<int>>(
        captchaUri,
        cancelToken: token,
        options: Options(
          responseType: ResponseType.bytes,
          followRedirects: false,
          validateStatus: (status) => status != null && status < 1000,
          headers: {'Referer': referer},
        ),
      ),
    );
    await AuthRateLimiter.instance.enforceResponseRateLimit(
      resp,
      domain: AuthRecoveryDomain.cas,
      account: account,
      origin: origin,
      stage: 'cas_captcha',
    );
    if (resp.statusCode != 200) {
      final kind = AuthFailureClassifier.fromHttpResponse(resp.statusCode);
      throw UnifiedAuthCaptchaException(
        '统一认证验证码加载失败，请稍后重试',
        failureKind: kind == AuthFailureKind.unknown
            ? AuthFailureKind.captchaLoadFailed
            : kind,
      );
    }

    final contentType = resp.headers.value('content-type') ?? '';
    if (contentType.contains('text/html')) {
      AppLogger.instance.auth(LogLevel.warn, '统一认证验证码返回 HTML，可能服务不可用');
      throw UnifiedAuthCaptchaException('统一认证验证码加载失败，请稍后重试');
    }

    final bytes = resp.data;
    if (bytes == null || bytes.isEmpty) {
      throw UnifiedAuthCaptchaException('统一认证验证码为空，请刷新后重试');
    }

    final data = Uint8List.fromList(bytes);
    if (!_isValidImage(data)) {
      AppLogger.instance.auth(LogLevel.warn, '统一认证验证码数据非有效图片');
      throw UnifiedAuthCaptchaException('统一认证验证码无效，请刷新后重试');
    }

    AppLogger.instance.auth(LogLevel.info, '统一认证验证码获取成功, ${data.length} 字节');
    return data;
  }

  Future<UnifiedAuthLoginResult> _submitUnifiedLogin({
    required _UnifiedAuthChallengeContext context,
    required String username,
    required String password,
    required String captcha,
    required int revisionAtStart,
    required int? attemptGeneration,
    CaptchaChallengeStore<_UnifiedAuthChallengeContext>? challengeStore,
    CancelToken? cancelToken,
    AuthRecoveryTicket? recoveryTicket,
    bool syncWebViewCookies = true,
  }) async {
    try {
      final origin = recoveryTicket == null
          ? AuthRequestOrigin.manual
          : AuthRequestOrigin.automatic;
      await AuthRateLimiter.instance.check(
        AuthRecoveryDomain.cas,
        account: username,
        origin: origin,
      );
      cancelToken.throwIfCancelled();
      if (_isAttemptStale(
        revisionAtStart,
        attemptGeneration,
        challengeStore: challengeStore,
      )) {
        return UnifiedAuthLoginFailure(
          '登录状态已变化，请重试',
          kind: AuthFailureKind.staleOperation,
        );
      }
      if (context.lt.isEmpty || context.execution.isEmpty) {
        // 空上下文只允许已知身份同账号短路，不得把输入学号绑到旧 session。
        if (isLoggedIn && currentAccount == username) {
          AppLogger.instance.auth(LogLevel.info, '统一认证已有有效 session，跳过登录');
          return UnifiedAuthLoginSuccess();
        }
        AppLogger.instance.auth(LogLevel.warn, '统一认证初始化上下文缺失');
        return UnifiedAuthLoginFailure(
          '统一认证初始化失败，请刷新验证码后重试',
          kind: AuthFailureKind.protocolChanged,
        );
      }

      final encryptedPassword = AuthCrypto.instance.encryptPassword(password);
      final referer = _buildLoginUri(context.serviceUrl).toString();
      final response = await context.session.send<String>(
        label: '统一认证登录',
        cancelToken: cancelToken,
        requestTimeout: UnifiedAuthService._requestTimeout,
        request: (dio, token) => dio.postUri<String>(
          context.actionUri,
          cancelToken: token,
          data: {
            'username': username,
            'password': encryptedPassword,
            'veriyCode': captcha,
            'lt': context.lt,
            'execution': context.execution,
            '_eventId': 'submit',
          },
          options: Options(
            contentType: 'application/x-www-form-urlencoded',
            responseType: ResponseType.plain,
            followRedirects: false,
            validateStatus: (status) => status != null && status < 1000,
            headers: {
              'Referer': referer,
              'Origin': UnifiedAuthService._newcaOrigin,
            },
          ),
        ),
      );

      cancelToken.throwIfCancelled();
      if (_isAttemptStale(
        revisionAtStart,
        attemptGeneration,
        challengeStore: challengeStore,
      )) {
        return UnifiedAuthLoginFailure(
          '登录状态已变化，请重试',
          kind: AuthFailureKind.staleOperation,
        );
      }

      final location = response.headers.value('location') ?? '';
      final html = response.data ?? '';
      await AuthRateLimiter.instance.enforceResponseRateLimit(
        response,
        domain: AuthRecoveryDomain.cas,
        account: username,
        origin: origin,
        stage: 'cas_login_submit',
      );
      final httpFailure = AuthFailureClassifier.fromHttpResponse(
        response.statusCode,
      );
      if (httpFailure == AuthFailureKind.serverError) {
        return UnifiedAuthLoginFailure('统一认证服务暂不可用，请稍后重试', kind: httpFailure);
      }
      if (isLoginSuccess(response.statusCode, location, html)) {
        try {
          if (location.isNotEmpty) {
            await _followChallengeRedirectChain(
              context.session,
              context.actionUri,
              location,
              cancelToken: cancelToken,
            );
          }
        } on DioException catch (error) {
          cancelToken.throwIfCancelled();
          final cookies = await context.session.cookiesForRequest(
            context.actionUri,
          );
          if (error.type == DioExceptionType.cancel ||
              !cookies.any(
                (c) =>
                    (c.name == 'TGC' || c.name == 'CASTGC') &&
                    c.value.isNotEmpty,
              )) {
            rethrow;
          }
          AppLogger.instance.auth(LogLevel.warn, 'CAS 已签发主会话，下游回调连接失败');
        }
        cancelToken.throwIfCancelled();
        if (_isAttemptStale(
          revisionAtStart,
          attemptGeneration,
          challengeStore: challengeStore,
        )) {
          return UnifiedAuthLoginFailure(
            '登录状态已变化，请重试',
            kind: AuthFailureKind.staleOperation,
          );
        }

        // 条件提交：epoch 校验通过才把隔离会话 cookie 合并回共享 jar 并写
        // envelope；epoch 已变（logout/换号/跨 isolate 撤销）则整体拒绝。
        // 使用 prepare 时固定的 context.expectedEpoch，绝不重新读取当前 epoch。
        //
        // 自动恢复路径（recoveryTicket != null）**唯一**走 typed ticket commit：
        // 它在恢复状态锁内重新校验 ticket（opt-in/撤销/epoch/凭据/人工租约），
        // 是唯一登录提交点，不再有第二次 metadata 写入。
        final result = recoveryTicket == null
            ? await AuthSessionPersistence.instance.commitWithIsolatedSession(
                CredentialSessionDomain.unified,
                account: username,
                expectedEpoch: context.expectedEpoch,
                session: context.session,
                target: _cookieJar,
                cancelToken: cancelToken,
              )
            : await AuthOperationCoordinator.instance
                  .commitIsolatedSessionForTicket(
                    recoveryTicket,
                    expectedSessionEpoch: context.expectedEpoch,
                    sessionDomain: CredentialSessionDomain.unified,
                    session: context.session,
                    target: _cookieJar,
                  );
        if (result == null) {
          // 别的提交（logout 或更新的登录）已胜出：绝不全局 revoke，避免误杀。
          return UnifiedAuthLoginFailure(
            '登录状态已变化，请重试',
            kind: AuthFailureKind.staleOperation,
          );
        }
        if (_isAttemptStale(
          revisionAtStart,
          attemptGeneration,
          challengeStore: challengeStore,
        )) {
          // 本提交已写入但已过期：只在 envelope 仍是本次提交时条件撤销。
          await AuthSessionPersistence.instance.revokeIfCurrent(
            CredentialSessionDomain.unified,
            account: result.account,
            epoch: result.epoch,
          );
          return UnifiedAuthLoginFailure(
            '登录状态已变化，请重试',
            kind: AuthFailureKind.staleOperation,
          );
        }

        if (syncWebViewCookies) {
          unawaited(_syncCookiesToWebViewSafely());
        }
        // 真实提交了新会话：同账号也必须推进 revision，使旧在途结果与旧提示失效。
        _applySessionIdentity(
          active: true,
          account: username,
          forceRevision: true,
        );
        if (recoveryTicket == null) {
          await AuthOperationCoordinator.instance.recordSuccess(
            AuthRecoveryDomain.cas,
            account: username,
          );
        }
        _notifyLoginSuccess();
        AppLogger.instance.auth(
          LogLevel.info,
          syncWebViewCookies ? '统一认证登录成功，已同步 WebView Cookie' : '统一认证登录成功',
        );
        return UnifiedAuthLoginSuccess(receipt: result);
      }

      final kind = response.statusCode == 200
          ? AuthFailureClassifier.fromLoginHtml(html)
          : AuthFailureKind.unknown;
      final msg = response.statusCode == 200
          ? extractLoginFailureMessage(html)
          : '统一认证登录响应异常，请稍后重试';
      AppLogger.instance.auth(LogLevel.warn, '统一认证登录失败: $msg');
      return UnifiedAuthLoginFailure(msg, kind: kind);
    } on AuthRateLimitException catch (error) {
      if (recoveryTicket != null) rethrow;
      return UnifiedAuthLoginFailure(error.message, kind: error.failureKind);
    } on UnifiedAuthIncompleteSessionException catch (error) {
      AppLogger.instance.auth(LogLevel.warn, error.message);
      return UnifiedAuthLoginFailure(error.message, kind: error.failureKind);
    } on DioException catch (error) {
      if (_isAttemptStale(
        revisionAtStart,
        attemptGeneration,
        challengeStore: challengeStore,
      )) {
        return UnifiedAuthLoginFailure(
          '登录状态已变化，请重试',
          kind: AuthFailureKind.staleOperation,
        );
      }
      AppLogger.instance.auth(LogLevel.error, '统一认证登录传输异常: ${error.type.name}');
      return UnifiedAuthLoginFailure(
        '统一认证网络异常，请重试',
        kind: AuthFailureClassifier.fromTransport(error),
      );
    } catch (error) {
      final kind = AuthFailureClassifier.fromTransport(error);
      return UnifiedAuthLoginFailure('统一认证登录失败，请重试', kind: kind);
    }
  }

  Future<void> _followChallengeRedirectChain(
    IsolatedAuthSession session,
    Uri baseUri,
    String location, {
    CancelToken? cancelToken,
  }) async {
    var nextUri = _resolveUri(baseUri, location);
    for (var i = 0; i < 8; i++) {
      final nextUrl = nextUri.toString();
      if (isUnifiedAuthLoginEntryUrl(nextUrl) && !urlHasCasTicket(nextUrl)) {
        AppLogger.instance.auth(LogLevel.debug, '统一认证重定向链: 回到 CAS 登录入口，停止跟随');
        return;
      }
      final response = await session.send<String>(
        label: '统一认证重定向链',
        cancelToken: cancelToken,
        requestTimeout: UnifiedAuthService._requestTimeout,
        request: (dio, token) => dio.getUri<String>(
          nextUri,
          cancelToken: token,
          options: Options(
            responseType: ResponseType.plain,
            followRedirects: false,
            validateStatus: (status) => status != null && status < 1000,
            headers: {'Referer': baseUri.toString()},
          ),
        ),
      );
      final redirect = response.headers.value('location') ?? '';
      if (redirect.isEmpty) return;
      nextUri = _resolveUri(nextUri, redirect);
    }
  }

  bool _isAttemptStale(
    int revisionAtStart,
    int? attemptGeneration, {
    CaptchaChallengeStore<_UnifiedAuthChallengeContext>? challengeStore,
  }) {
    if (revisionAtStart != sessionRevision) return true;
    if (attemptGeneration != null &&
        !(challengeStore ?? _captchaChallenges).isAttemptCurrent(
          attemptGeneration,
        )) {
      return true;
    }
    return false;
  }
}
