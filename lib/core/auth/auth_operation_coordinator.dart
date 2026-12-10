import 'dart:async';
import 'dart:io';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../logging/app_logger.dart';
import '../network/campus_network_controller.dart';
import '../network/network_epoch.dart';

import 'auth_failure.dart';
import 'auth_rate_limiter.dart';
import 'auth_recovery_decision.dart';
import 'auth_recovery_state_store.dart';
import 'auth_session_persistence.dart';
import 'background_auth_context.dart';
import 'credential_store.dart';
import 'isolated_auth_session.dart';

export 'auth_recovery_decision.dart' show AuthRecoveryDecision;

/// 取消不合作的交换到达 abort 窗口时抛出的内部信号。
class _ExchangeHandle {
  _ExchangeHandle(this.token, this.epoch);

  final CancelToken token;

  final NetworkEpoch epoch;

  /// 被人工登录接管取消（区别于 deadline/调用方取消）。
  bool preempted = false;
}

class _ExchangeAborted implements Exception {
  const _ExchangeAborted();

  @override
  String toString() => 'automatic exchange aborted (abort window exceeded)';
}

class _AutomaticFlight<T> {
  final token = CancelToken();
  late final Future<T> result;
  int waiters = 0;
  bool settled = false;
}

enum AuthRecoveryEnableResult { enabled, credentialsMissing, accountMismatch }

/// 一次自动事务的结果。[didCommit] 仅在真正提交成功时为 true。
class AuthAutomaticOutcome<T> {
  const AuthAutomaticOutcome({
    required this.decision,
    this.value,
    this.ticket,
    this.receipt,
    this.error,
  });

  final AuthRecoveryDecision decision;
  final T? value;
  final AuthRecoveryTicket? ticket;

  /// 真实 challenge 提交产出的 typed receipt（仅 [decision] 为 committed 时
  /// 非空）。自动恢复层不再自己写身份/metadata，只接受该句柄。
  final SessionCommitResult? receipt;
  final Object? error;

  bool get didCommit => decision == AuthRecoveryDecision.committed;
}

/// 认证事务协调器（阶段 2 使用）。
///
/// - 交换前与 commit 前各校验一次持久 ticket；commit 回调只在两次校验都
///   通过后执行，因此身份/metadata 副作用永不早于 ticket 验证。
/// - 交换有硬 deadline，到期通过 [CancelToken] 取消底层 Dio；对取消不合作的
///   交换另有一个 abort 窗口，到期返回 [AuthRecoveryDecision.aborted]。
/// - 人工验证码持有窗口期间自动恢复跳过。
///
/// ## 新不变量：自动登录以前台为主（后台仅 CAS 教务处通知经 BackgroundSessionGate 有限例外）
/// **workmanager 后台 isolate 不得发起 CAS / 教务登录**（后台只做纯 Dio 的
/// 信息刷新与通知）。因此本协调器**不再**用持久交换 lease 假装跨 isolate
/// 互斥：跨 isolate 的状态互斥由 `AuthFileLock` 的短 RMW 收敛，同 isolate
/// 非重入由 [_runningExchanges] 保证。若将来需要后台登录，必须重新引入真正的
/// 跨 isolate 协调，而不是恢复「过期即接管」的 lease。
///
/// ## 固定加锁顺序
/// 不跨 await 持有文件锁；每个 store 调用内部短暂持状态锁。无反向顺序。
///
/// ## 跨 isolate CookieJar 风险（未消除，必须遵守上述不变量）
/// 持久 epoch/ticket **不能**消除跨 isolate `PersistCookieJar` 的内存镜像陈旧
/// 与文件竞争。所有登录/Cookie 交换只能来自前台单 isolate；后台不发起登录，
/// 从根上避免并发写 Cookie。
class AuthOperationCoordinator {
  AuthOperationCoordinator._({
    required AuthRecoveryStateStore stateStore,
    AuthRateLimiter? rateLimiter,
    Future<Directory> Function()? directoryProvider,
  }) : _store = stateStore,
       _rateLimiter = rateLimiter ?? AuthRateLimiter.instance,
       debugDirectoryProvider = directoryProvider;

  static final AuthOperationCoordinator instance = AuthOperationCoordinator._(
    stateStore: AuthRecoveryStateStore.instance,
    rateLimiter: AuthRateLimiter.instance,
  );

  @visibleForTesting
  static AuthOperationCoordinator debugNew({
    required AuthRecoveryStateStore store,
    AuthRateLimiter? rateLimiter,
    required Future<Directory> Function() directoryProvider,
  }) => AuthOperationCoordinator._(
    stateStore: store,
    rateLimiter:
        rateLimiter ?? AuthRateLimiter(directoryProvider: directoryProvider),
    directoryProvider: directoryProvider,
  );

  final AuthRecoveryStateStore _store;
  final AuthRateLimiter _rateLimiter;
  Future<void>? _networkRecovery;

  int? get networkGeneration => _rateLimiter.networkGeneration;

  final _flights =
      <
        (AuthRecoveryDomain, Object, Object, Type, NetworkEpoch),
        _AutomaticFlight<dynamic>
      >{};

  void cancelAutomaticFlights(Object scope) {
    for (final entry in _flights.entries) {
      if (identical(entry.key.$2, scope)) {
        entry.value.token.cancel('application left foreground');
      }
    }
  }

  Future<T> shareAutomatic<T>({
    required AuthRecoveryDomain domain,
    required Object scope,
    required Object compatibilityKey,
    required Future<T> Function(CancelToken token) action,
    CancelToken? callerCancelToken,
    CancelToken? backgroundCancelToken,
  }) async {
    final existingCancellation =
        callerCancelToken?.cancelError ?? backgroundCancelToken?.cancelError;
    if (existingCancellation != null) throw existingCancellation;
    final epoch = CampusNetworkController.instance.operationEpoch;
    epoch.check();
    final key = (domain, scope, compatibilityKey, T, epoch);
    var flight = _flights[key] as _AutomaticFlight<T>?;
    if (flight == null || flight.token.isCancelled) {
      final draining = [
        for (final entry in _flights.entries)
          if (entry.key.$1 == domain && entry.value.token.isCancelled)
            entry.value.result.then<void>((_) {}, onError: (Object _) {}),
      ];
      final next = _AutomaticFlight<T>();
      final detach = epoch.cancelOnRetirement(next.token);
      _flights[key] = next;
      if (backgroundCancelToken != null) {
        unawaited(
          backgroundCancelToken.whenCancel.then((error) {
            if (!next.settled) next.token.cancel(error);
          }),
        );
      }
      next.result = Future<T>.microtask(() async {
        try {
          await Future.wait(draining);
          final cancelled = next.token.cancelError;
          if (cancelled != null) throw cancelled;
          return await epoch.run(() async {
            final value = await action(next.token);
            epoch.check();
            return value;
          });
        } finally {
          detach();
          next.settled = true;
          if (identical(_flights[key], next)) _flights.remove(key);
        }
      });
      flight = next;
    }
    flight.waiters++;
    try {
      return await Future.any<T>([
        flight.result,
        if (callerCancelToken != null)
          callerCancelToken.whenCancel.then<T>((error) => throw error),
        if (backgroundCancelToken != null)
          backgroundCancelToken.whenCancel.then<T>((error) => throw error),
      ]);
    } finally {
      if (--flight.waiters == 0 && !flight.settled) {
        flight.token.cancel('all automatic callers cancelled');
      }
    }
  }

  void onNetworkChanged(int generation) {
    final priorRecovery = _networkRecovery;
    final limiterRecovery = _rateLimiter.onNetworkChanged(generation);
    for (final exchange in _activeExchanges.values) {
      if (!exchange.epoch.isCurrent || exchange.epoch.id < generation) {
        exchange.token.cancel(
          NetworkEpochChanged(
            attempted: exchange.epoch.id,
            observed: generation,
          ),
        );
      }
    }
    _networkRecovery = () async {
      try {
        await priorRecovery;
        await limiterRecovery;
      } catch (error) {
        AppLogger.instance.auth(
          LogLevel.warn,
          '处理认证网络变化失败: ${error.runtimeType}',
        );
      }
    }();
  }

  /// 同 isolate 内正在运行的交换域；用于「取消不合作的交换真正结束前不得
  /// 开始第二次交换」的保证。这是**唯一**的运行时非重入机制（跨 isolate 由
  /// 前台单 isolate 不变量 + `AuthFileLock` 短 RMW 收敛）。
  final Set<AuthRecoveryDomain> _runningExchanges = <AuthRecoveryDomain>{};

  /// 正在运行的自动交换句柄；人工登录开始时据此**立即取消**在途自动交换，
  /// 否则它会在后台继续 prepare/提交（最长 deadline 90s），顶掉用户的验证码。
  final Map<AuthRecoveryDomain, _ExchangeHandle> _activeExchanges =
      <AuthRecoveryDomain, _ExchangeHandle>{};

  @visibleForTesting
  Future<Directory> Function()? debugDirectoryProvider;

  @visibleForTesting
  Future<(String, String)?> Function(AuthRecoveryDomain domain)?
  debugCredentialLoader;

  @visibleForTesting
  Future<void> Function(AuthRecoveryDomain domain)?
  debugBeforeManualHoldPersist;

  @visibleForTesting
  void debugReset() {
    debugDirectoryProvider = null;
    debugCredentialLoader = null;
    debugBeforeManualHoldPersist = null;
    _runningExchanges.clear();
    _activeExchanges.clear();
    _networkRecovery = null;
    // ignore: invalid_use_of_visible_for_testing_member
    _rateLimiter.debugReset();
    for (final timer in _manualTimers.values) {
      timer.cancel();
    }
    _manualTimers.clear();
    _manualHolders.clear();
    _manualHoldPersists.clear();
  }

  // ── opt-in / 退出 / 失败 ──────────────────────────────────────────

  Future<AuthRecoveryEnableResult> enableAutomaticRecovery(
    AuthRecoveryDomain domain, {
    String? expectedAccount,
  }) async {
    final credentials = await _loadCredentials(domain);
    if (credentials == null) return AuthRecoveryEnableResult.credentialsMissing;
    final account = credentials.$1.trim();
    if (account.isEmpty) return AuthRecoveryEnableResult.credentialsMissing;
    if (expectedAccount != null && expectedAccount.trim() != account) {
      return AuthRecoveryEnableResult.accountMismatch;
    }
    final record = await _store.read(domain);
    await _store.enable(
      domain,
      account: account,
      credentialRevision: record.credentialRevision,
    );
    return AuthRecoveryEnableResult.enabled;
  }

  Future<void> disableAutomaticRecovery(AuthRecoveryDomain domain) =>
      _store.disable(domain);

  /// 显式登出 vs 业务过期的语义区分由 [AuthLogoutKind] 保证。
  Future<void> recordLogout(
    AuthRecoveryDomain domain, {
    required AuthLogoutKind kind,
  }) => _store.recordLogout(domain, kind: kind);

  /// 记录一次**瞬时/识别失败**（OCR 未识别、验证码被拒、网络、超时等）。
  ///
  /// 统一由 [_rateLimiter] 计算退避（单一限流真源），绝不计入身份失败。
  Future<void> recordTransientFailure(
    AuthRecoveryDomain domain, {
    required AuthFailureKind kind,
    String? account,
    Duration? cooldown,
  }) async {
    if (kind == AuthFailureKind.staleOperation ||
        kind == AuthFailureKind.localBackpressure) {
      return;
    }
    final effectiveCooldown =
        cooldown ??
        await _rateLimiter.recordFailure(
          domain,
          account: account,
          reason: kind.name,
          origin: AuthRequestOrigin.automatic,
          failureKind: kind,
          serverRateLimited: kind == AuthFailureKind.serverRateLimited,
        );
    await _store.recordTransientFailure(
      domain,
      kind: kind,
      now: DateTime.now(),
      cooldown: kind.isNetworkRelated ? null : effectiveCooldown,
    );
  }

  /// 记录一次**身份失败**（服务端明确判定账号/密码错误）。
  ///
  /// 只有调用方明确判定为身份错误时才可调用（不得由 [AuthFailureKind] 自动
  /// 推断）；累计达到阈值后 [automaticEligibility] 返回
  /// [AuthRecoveryDecision.manualRequired]。
  Future<void> recordIdentityFailure(
    AuthRecoveryDomain domain, {
    required AuthFailureKind kind,
    Duration? cooldown,
  }) => _store.recordIdentityFailure(
    domain,
    kind: kind,
    now: DateTime.now(),
    cooldown: cooldown,
  );

  /// 自动或手动成功：清零身份失败计数、限流冷却与自动恢复暂停状态。
  Future<void> recordSuccess(
    AuthRecoveryDomain domain, {
    String? account,
  }) async {
    await _rateLimiter.reset(domain, account: account);
    try {
      await _store.recordSuccess(domain, account: account);
    } catch (error) {
      AppLogger.instance.auth(
        LogLevel.warn,
        '登录成功后重置自动恢复状态失败: ${error.runtimeType}',
      );
    }
  }

  Future<void> onCredentialsChanged(
    AuthRecoveryDomain domain, {
    String? account,
  }) async {
    await _rateLimiter.reset(domain, account: account);
    await _store.onCredentialsChanged(domain);
  }

  // ── 人工验证码持有窗口 ───────────────────────────────────────────

  /// 开始/延长人工验证码持有窗口；自动恢复遇到未过期窗口必须跳过。
  Future<void> beginManualAttempt(
    AuthRecoveryDomain domain, {
    Duration ttl = AuthRecoveryStateStore.defaultManualHoldTtl,
  }) async {
    await _store.beginManualHold(domain, ttl: ttl);
  }

  /// 结束人工持有窗口（无条件清除，无 token 协议）。
  Future<void> endManualAttempt(AuthRecoveryDomain domain) =>
      _store.endManualHold(domain);

  final _manualHolders = <AuthRecoveryDomain, int>{};
  final _manualTimers = <AuthRecoveryDomain, Timer>{};
  final _manualHoldPersists = <AuthRecoveryDomain, Future<void>>{};

  /// 同时为多个域获取人工持有窗口（如 CAS-first 登录同时暂停 CAS 与教务自动恢复）。
  Future<void> Function() acquireManualAttempts(
    Iterable<AuthRecoveryDomain> domains,
  ) {
    final releases = [
      for (final domain in domains) acquireManualAttempt(domain),
    ];
    var released = false;
    return () async {
      if (released) return;
      released = true;
      // Synchronously invoke every domain release up to its first await so all
      // periodic renewal timers are cancelled immediately inside Widget.dispose().
      await Future.wait(releases.reversed.map((release) => release()));
    };
  }

  /// 页面持有人工验证码期间续租；多个页面关闭其中一个不会释放另一个的窗口。
  ///
  /// 获取时若同域有在途自动交换，立即取消它（记为被人工接管：只清 ticket，
  /// 不计失败、不冷却）。
  Future<void> Function() acquireManualAttempt(AuthRecoveryDomain domain) {
    _manualHolders[domain] = (_manualHolders[domain] ?? 0) + 1;
    final active = _activeExchanges[domain];
    if (active != null && !active.token.isCancelled) {
      active.preempted = true;
      active.token.cancel('manual login took over');
      AppLogger.instance.auth(
        LogLevel.info,
        '人工登录开始，取消在途自动恢复（${domain.wireName}）',
      );
    }
    _scheduleManualHoldPersist(domain);
    _manualTimers.putIfAbsent(
      domain,
      () => Timer.periodic(const Duration(minutes: 1), (_) {
        _scheduleManualHoldPersist(domain);
      }),
    );
    var released = false;
    return () async {
      if (released) return;
      released = true;
      final remaining = (_manualHolders[domain] ?? 1) - 1;
      if (remaining > 0) {
        _manualHolders[domain] = remaining;
      } else {
        _manualHolders.remove(domain);
        _manualTimers.remove(domain)?.cancel();
        final pending = _manualHoldPersists[domain];
        if (pending != null) await pending;
        // A new holder can acquire while the previous write drains. Keep the
        // newly persisted hold instead of letting the old release clear it.
        if ((_manualHolders[domain] ?? 0) > 0) return;
        try {
          await endManualAttempt(domain);
        } catch (error, stackTrace) {
          AppLogger.instance.auth(
            LogLevel.warn,
            '人工登录窗口释放失败，等待持久 TTL',
            error: error,
            stackTrace: stackTrace,
          );
        }
      }
    };
  }

  void _scheduleManualHoldPersist(AuthRecoveryDomain domain) {
    final previous = _manualHoldPersists[domain];
    final pending = (previous ?? Future<void>.value()).then(
      (_) => _persistManualHold(domain),
    );
    _manualHoldPersists[domain] = pending;
    unawaited(
      pending.whenComplete(() {
        if (identical(_manualHoldPersists[domain], pending)) {
          _manualHoldPersists.remove(domain);
        }
      }),
    );
  }

  Future<void> _persistManualHold(AuthRecoveryDomain domain) async {
    try {
      await debugBeforeManualHoldPersist?.call(domain);
      await beginManualAttempt(domain);
    } catch (error, stackTrace) {
      AppLogger.instance.auth(
        LogLevel.warn,
        '人工登录窗口持久化失败，保留前台互斥',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  // ── 资格 / ticket ────────────────────────────────────────────────

  Future<AuthRecoveryDecision> automaticEligibility(
    AuthRecoveryDomain domain, {
    required String account,
    DateTime? now,
  }) => _eligibility(domain, account: account, now: now);

  Future<bool> verifyTicketForCommit(
    AuthRecoveryTicket ticket, {
    DateTime? now,
  }) async {
    if (_manualHolders.containsKey(ticket.domain)) return false;
    final valid = await _store.verifyTicket(ticket, now: now);
    return valid && !_manualHolders.containsKey(ticket.domain);
  }

  /// 受约束的隔离会话提交：在**同一次状态锁内**重新校验 ticket，再做
  /// durable-epoch 条件提交，并把隔离 challenge 会话的 cookie 合并回 [target]。
  ///
  /// 这是**自动恢复路径唯一允许的登录提交点**（真实 challenge 提交调用它）：
  /// - 账号只取 `ticket.account`，[sessionDomain] 必须与 ticket 所属域一致，
  ///   不一致直接拒绝；
  /// - 提交在恢复状态锁 → 会话锁的固定顺序内完成，没有任何可由调用方注入的
  ///   回调/副作用，锁内不发网络；
  /// - ticket 不匹配（撤销 / 被新 ticket 取代 / 人工持有 / epoch 变化）或
  ///   durable epoch 不符时返回 null，且**不合并任何 cookie、不写 metadata**。
  ///
  /// 成功返回真实 [SessionCommitResult]（含新 epoch），调用方必须把它作为
  /// receipt 回传，禁止用 bool 代替「已提交」。
  Future<SessionCommitResult?> commitIsolatedSessionForTicket(
    AuthRecoveryTicket ticket, {
    required int expectedSessionEpoch,
    required CredentialSessionDomain sessionDomain,
    required IsolatedAuthSession session,
    required CookieJar target,
    int? expectedUnifiedEpoch,
  }) async {
    if (_manualHolders.containsKey(ticket.domain)) return null;
    if (_sessionDomainFor(ticket.domain) != sessionDomain) return null;
    final background = BackgroundAuthContext.current;
    if (background != null && !await background.allowed()) return null;
    final exchange = _activeExchanges[ticket.domain];
    return _store.withVerifiedTicket<SessionCommitResult?>(
      ticket,
      action: () =>
          (_manualHolders.containsKey(ticket.domain) ||
              exchange?.token.isCancelled == true ||
              background?.cancelToken.isCancelled == true)
          ? Future<SessionCommitResult?>.value()
          : AuthSessionPersistence.instance.commitWithIsolatedSession(
              sessionDomain,
              account: ticket.account,
              expectedEpoch: expectedSessionEpoch,
              session: session,
              target: target,
              expectedUnifiedEpoch: expectedUnifiedEpoch,
              cancelToken: exchange?.token,
            ),
    );
  }

  CredentialSessionDomain _sessionDomainFor(AuthRecoveryDomain domain) =>
      switch (domain) {
        AuthRecoveryDomain.cas => CredentialSessionDomain.unified,
        AuthRecoveryDomain.academic => CredentialSessionDomain.academic,
      };

  /// 执行一次有界自动事务。
  ///
  /// [exchange] 接收持久 ticket 与**硬 deadline 取消 token**；网络请求应把
  /// 该 token 传给 Dio（协作取消），并驱动**真实 challenge 提交**（把
  /// [AuthRecoveryTicket] 传给 `submitCaptchaChallenge`）。自动恢复层**不再**
  /// 做第二次身份/metadata 提交：唯一提交点是真实 challenge 提交里的
  /// [commitIsolatedSessionForTicket]，它产出的 [SessionCommitResult] 由
  /// [receiptOf] 从交换结果中取出。
  ///
  /// 判定规则：**没有真实 receipt 绝不 `committed`**；receipt 存在时还会在
  /// 状态锁内复核 ticket 未被撤销、且 receipt 仍是当前 durable 身份
  /// （account + epoch），任一不成立都不得 report committed，也绝不 revoke
  /// 后来居上的新会话。
  ///
  /// 取消不合作的交换：到 [exchangeAbortAfter]（默认 deadline+30s）仍未结束
  /// 则返回 [AuthRecoveryDecision.aborted]；且同 isolate 内在该交换真正结束前
  /// 不会再开始第二次交换（[busy]）。running 覆盖整个事务直到 ticket 完成。
  ///
  /// timeout / 传输错误 / 无 receipt 按失败类型退避；明确凭据错误累计身份
  /// 失败。调用方主动取消只清除本次 ticket，不记失败或冷却。
  ///
  /// **新不变量（重要）**：自动登录仅前台单 isolate 发起，workmanager 不发起
  /// CAS/教务登录。因此这里不做任何跨 isolate 互斥，只保证同 isolate 非重入。
  /// 每个 [exchange] 仍**必须** cancellation-safe 且独立有界：把 token 贯穿到
  /// Dio/OCR，并返回 timeout/aborted 结果；自动恢复保持 opt-in，且只允许已验证
  /// 的 Dio/OCR 操作。
  ///
  /// [rethrowExchangeErrors] 为 true 时交换异常向上抛，否则归入
  /// [AuthRecoveryDecision.exchangeFailed] 并附带 [AuthAutomaticOutcome.error]。
  Future<AuthAutomaticOutcome<T>> runAutomatic<T>({
    required AuthRecoveryDomain domain,
    required String account,
    required Future<T> Function(AuthRecoveryTicket ticket, CancelToken token)
    exchange,
    required SessionCommitResult? Function(T value) receiptOf,
    AuthFailureKind Function(T value)? failureOf,
    CancelToken? callerCancelToken,
    Duration? recoveryCooldown,
    Duration exchangeDeadline = const Duration(seconds: 90),
    Duration? exchangeAbortAfter,
    bool rethrowExchangeErrors = false,
    DateTime? now,
  }) async {
    final epoch = CampusNetworkController.instance.operationEpoch;
    final effectiveAbortAfter =
        exchangeAbortAfter ?? exchangeDeadline + const Duration(seconds: 30);

    if (!epoch.isCurrent || (callerCancelToken?.isCancelled ?? false)) {
      return const AuthAutomaticOutcome(decision: AuthRecoveryDecision.aborted);
    }
    // 同 isolate 非重入：取消不合作的交换真正结束前不再开始第二次。
    if (_runningExchanges.contains(domain)) {
      final decision = await _eligibility(domain, account: account, now: now);
      if (callerCancelToken?.isCancelled ?? false) {
        return const AuthAutomaticOutcome(
          decision: AuthRecoveryDecision.aborted,
        );
      }
      if (decision != AuthRecoveryDecision.proceed ||
          _runningExchanges.contains(domain)) {
        return AuthAutomaticOutcome<T>(
          decision: decision == AuthRecoveryDecision.proceed
              ? AuthRecoveryDecision.busy
              : decision,
        );
      }
    }
    _runningExchanges.add(domain);
    // running 必须覆盖整个事务（含 ticket 完成），且若交换在 deadline 后仍不
    // 结束，则一直保留到它真实结束，不能因事务体返回就提前重入。
    var runFinished = false;
    var exchangePending = false;
    void releaseRunningIfSettled() {
      if (runFinished && !exchangePending) {
        _runningExchanges.remove(domain);
      }
    }

    try {
      final decision = await _eligibility(domain, account: account, now: now);
      if (decision != AuthRecoveryDecision.proceed) {
        return AuthAutomaticOutcome<T>(decision: decision);
      }

      if (!epoch.isCurrent) {
        return const AuthAutomaticOutcome(
          decision: AuthRecoveryDecision.aborted,
        );
      }
      final ticket = await _store.beginAttempt(
        domain,
        account: account,
        now: now,
      );
      if (ticket == null) {
        final current = await _eligibility(domain, account: account, now: now);
        return AuthAutomaticOutcome(
          decision: current == AuthRecoveryDecision.proceed
              ? AuthRecoveryDecision.busy
              : current,
        );
      }

      // 交换前校验：不通过则不做任何交换，更不产生副作用。
      if (!await verifyTicketForCommit(ticket, now: now)) {
        await _store.clearTicket(domain, ticketId: ticket.id);
        return AuthAutomaticOutcome<T>(
          decision: AuthRecoveryDecision.ticketRejected,
          ticket: ticket,
        );
      }

      Future<AuthAutomaticOutcome<T>> endWithoutFailure({
        AuthRecoveryDecision decision = AuthRecoveryDecision.aborted,
        Object? error,
        T? value,
      }) async {
        await _store.clearTicket(domain, ticketId: ticket.id);
        return AuthAutomaticOutcome<T>(
          decision: decision,
          ticket: ticket,
          error: error,
          value: value,
        );
      }

      if (!epoch.isCurrent || (callerCancelToken?.isCancelled ?? false)) {
        return await endWithoutFailure();
      }

      final cancelToken = CancelToken();
      final networkGeneration = _rateLimiter.networkGeneration;
      var deadlineExceeded = false;
      bool staleFailure(AuthFailureKind kind) =>
          (kind.isNetworkRelated &&
              networkGeneration != _rateLimiter.networkGeneration) ||
          kind == AuthFailureKind.staleOperation && !deadlineExceeded;
      final detach = epoch.cancelOnRetirement(cancelToken);
      final handle = _ExchangeHandle(cancelToken, epoch);
      _activeExchanges[domain] = handle;
      // 调用方取消或被人工接管：都只清 ticket，不计失败、不冷却。
      bool abandoned() =>
          !epoch.isCurrent ||
          handle.preempted ||
          networkGeneration != _rateLimiter.networkGeneration ||
          (callerCancelToken?.isCancelled ?? false);
      if (callerCancelToken != null) {
        if (callerCancelToken.isCancelled) {
          cancelToken.cancel('automatic caller cancelled');
        } else {
          unawaited(
            callerCancelToken.whenCancel.then((_) {
              if (!cancelToken.isCancelled) {
                cancelToken.cancel('automatic caller cancelled');
              }
            }),
          );
        }
      }
      Timer? deadlineTimer;
      if (exchangeDeadline > Duration.zero) {
        deadlineTimer = Timer(exchangeDeadline, () {
          if (!cancelToken.isCancelled) {
            deadlineExceeded = true;
            cancelToken.cancel('automatic exchange deadline exceeded');
          }
        });
      }

      exchangePending = true;
      final exchangeFuture = Future<T>.sync(
        () => epoch.run(() => exchange(ticket, cancelToken)),
      );
      // 无论 runAutomatic 是否提前返回，running 标记都只在**真实交换结束**、
      // 且事务体也已结束时才移除；这样取消不合作的交换不会让第二次交换并发进入。
      unawaited(() async {
        try {
          await exchangeFuture;
        } catch (_) {
          // 错误由下方 await/timeout 分支处理。
        } finally {
          detach();
          deadlineTimer?.cancel();
          if (identical(_activeExchanges[domain], handle)) {
            _activeExchanges.remove(domain);
          }
          exchangePending = false;
          releaseRunningIfSettled();
        }
      }());

      T value;
      try {
        value = await exchangeFuture.timeout(
          effectiveAbortAfter,
          onTimeout: () {
            if (!cancelToken.isCancelled) {
              cancelToken.cancel('automatic exchange exceeded abort window');
            }
            throw const _ExchangeAborted();
          },
        );
      } on _ExchangeAborted {
        if (abandoned() || staleFailure(AuthFailureKind.timeout)) {
          return await endWithoutFailure();
        }
        final cooldown =
            recoveryCooldown ??
            await _rateLimiter.recordFailure(
              domain,
              account: account,
              reason: 'exchange_aborted_timeout',
              origin: AuthRequestOrigin.automatic,
              failureKind: AuthFailureKind.timeout,
              networkGeneration: networkGeneration,
            );
        await _store.completeAttempt(
          domain,
          ticketId: ticket.id,
          success: false,
          scope: AuthFailureScope.transient,
          failureKind: AuthFailureKind.timeout,
          now: now,
          cooldown: recoveryCooldown == null ? null : cooldown,
        );
        return AuthAutomaticOutcome<T>(
          decision: AuthRecoveryDecision.aborted,
          ticket: ticket,
          error: const _ExchangeAborted(),
        );
      } catch (error) {
        if (abandoned()) return await endWithoutFailure();
        if (error is AuthRateLimitException) {
          await _store.clearTicket(domain, ticketId: ticket.id);
          if (rethrowExchangeErrors) rethrow;
          return AuthAutomaticOutcome<T>(
            decision: AuthRecoveryDecision.cooldown,
            ticket: ticket,
            error: error,
          );
        }
        final failureKind = deadlineExceeded
            ? AuthFailureKind.timeout
            : AuthFailureClassifier.fromTransport(error);
        if (failureKind == AuthFailureKind.localBackpressure) {
          final busy = await endWithoutFailure(
            decision: AuthRecoveryDecision.busy,
            error: error,
          );
          if (rethrowExchangeErrors) rethrow;
          return busy;
        }
        if (staleFailure(failureKind)) return await endWithoutFailure();
        final cooldown =
            recoveryCooldown ??
            await _rateLimiter.recordFailure(
              domain,
              account: account,
              reason: 'exchange_error_${failureKind.name}',
              origin: AuthRequestOrigin.automatic,
              failureKind: failureKind,
              networkGeneration: networkGeneration,
              serverRateLimited:
                  failureKind == AuthFailureKind.serverRateLimited,
            );
        await _store.completeAttempt(
          domain,
          ticketId: ticket.id,
          success: false,
          scope: AuthFailureScope.transient,
          failureKind: failureKind,
          now: now,
          cooldown: failureKind.isNetworkRelated && recoveryCooldown == null
              ? null
              : cooldown,
        );
        if (rethrowExchangeErrors) rethrow;
        return AuthAutomaticOutcome<T>(
          decision: AuthRecoveryDecision.exchangeFailed,
          ticket: ticket,
          error: error,
        );
      } finally {
        if (!cancelToken.isCancelled) {
          cancelToken.cancel('automatic exchange finished');
        }
      }

      if (abandoned()) return await endWithoutFailure();

      // 唯一提交点是真实 challenge 提交（typed ticket commit）；这里只接受它
      // 产出的真实 receipt，绝不用 bool 代表「已提交」，也不再二次写 metadata。
      final receipt = receiptOf(value);
      if (receipt == null) {
        if (!await verifyTicketForCommit(ticket, now: now)) {
          await _store.clearTicket(domain, ticketId: ticket.id);
          return AuthAutomaticOutcome<T>(
            decision: AuthRecoveryDecision.ticketRejected,
            value: value,
            ticket: ticket,
          );
        }
        final kind = deadlineExceeded
            ? AuthFailureKind.timeout
            : failureOf?.call(value) ?? AuthFailureKind.unknown;
        if (kind == AuthFailureKind.localBackpressure) {
          return await endWithoutFailure(
            decision: AuthRecoveryDecision.busy,
            value: value,
          );
        }
        if (staleFailure(kind)) return await endWithoutFailure();
        final identityFailure = kind == AuthFailureKind.invalidCredentials;
        final cooldown =
            recoveryCooldown ??
            await _rateLimiter.recordFailure(
              domain,
              account: account,
              reason: 'exchange_failed_${kind.name}',
              origin: AuthRequestOrigin.automatic,
              failureKind: kind,
              networkGeneration: networkGeneration,
              serverRateLimited: kind == AuthFailureKind.serverRateLimited,
            );
        await _store.completeAttempt(
          domain,
          ticketId: ticket.id,
          success: false,
          scope: identityFailure
              ? AuthFailureScope.identity
              : AuthFailureScope.transient,
          failureKind: kind,
          now: now,
          cooldown: kind.isNetworkRelated && recoveryCooldown == null
              ? null
              : cooldown,
        );
        return AuthAutomaticOutcome<T>(
          decision: AuthRecoveryDecision.exchangeFailed,
          value: value,
          ticket: ticket,
        );
      }

      // 最终校验：ticket 未被撤销/被新 ticket 取代，且 receipt 仍是当前
      // durable 身份。任一不成立都不得 report committed；也绝不 revoke 后来者。
      // 身份检查走会话锁内条件读（固定顺序：恢复状态锁 → 会话锁），
      // 不会在锁内做网络。
      final identityCurrent = await _store.withVerifiedTicket<bool>(
        ticket,
        now: now,
        action: () async {
          final current = await AuthSessionPersistence.instance
              .withCurrentSession<bool>(
                _sessionDomainFor(ticket.domain),
                account: receipt.account,
                expectedEpoch: receipt.epoch,
                action: () async => true,
              );
          return current ?? false;
        },
      );
      if (identityCurrent != true) {
        await _store.clearTicket(domain, ticketId: ticket.id);
        return AuthAutomaticOutcome<T>(
          decision: AuthRecoveryDecision.ticketRejected,
          value: value,
          ticket: ticket,
          receipt: receipt,
        );
      }

      await _store.completeAttempt(
        domain,
        ticketId: ticket.id,
        success: true,
        scope: AuthFailureScope.transient,
      );
      await _rateLimiter.reset(domain, account: account);
      return AuthAutomaticOutcome<T>(
        decision: AuthRecoveryDecision.committed,
        value: value,
        ticket: ticket,
        receipt: receipt,
      );
    } finally {
      runFinished = true;
      releaseRunningIfSettled();
    }
  }

  // ── 内部 ────────────────────────────────────────────────────────

  Future<AuthRecoveryDecision> _eligibility(
    AuthRecoveryDomain domain, {
    required String account,
    DateTime? now,
  }) async {
    await _networkRecovery;
    if (_manualHolders.containsKey(domain)) {
      return AuthRecoveryDecision.manualHoldActive;
    }
    final decision = await _store.automaticEligibility(
      domain,
      account: account,
      now: now,
    );
    if (decision == AuthRecoveryDecision.proceed) {
      try {
        await _rateLimiter.check(domain, account: account);
      } on AuthRateLimitException {
        return AuthRecoveryDecision.cooldown;
      }
    }
    return _manualHolders.containsKey(domain)
        ? AuthRecoveryDecision.manualHoldActive
        : decision;
  }

  Future<(String, String)?> _loadCredentials(AuthRecoveryDomain domain) async {
    final override = debugCredentialLoader;
    if (override != null) return override(domain);
    switch (domain) {
      case AuthRecoveryDomain.cas:
        return CredentialStore.instance.loadUnifiedAuthCredentials();
      case AuthRecoveryDomain.academic:
        return CredentialStore.instance.loadCredentials();
    }
  }
}
