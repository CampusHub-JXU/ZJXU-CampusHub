import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../logging/app_logger.dart';
import '../network/cancel_token_x.dart';
import '../network/campus_network_controller.dart';
import '../network/network_epoch.dart';
import 'auth_failure.dart';
import 'auth_file_lock.dart';
import 'auth_recovery_state_store.dart';
import 'unified_auth.dart';
import 'zhengfang_auth.dart';

/// 请求来源：区分后台/静默自动恢复与用户主动发起的人工登录。
enum AuthRequestOrigin { automatic, manual }

/// 认证限流/冷却异常：同时兼容 [CaptchaException] 与 [UnifiedAuthCaptchaException]，
/// 方便既有调用方捕获，也让登录界面能够读取准确的剩余冷却时间与熔断状态。
class AuthRateLimitException
    implements CaptchaException, UnifiedAuthCaptchaException {
  AuthRateLimitException({
    required this.remaining,
    required this.reason,
    required this.attempt,
    required this.circuitOpen,
    this.serverRateLimited = false,
    Duration? retryAfter,
    AuthFailureKind? failureKind,
    String? message,
  }) : retryAfter = retryAfter ?? remaining,
       failureKind =
           failureKind ??
           (serverRateLimited
               ? AuthFailureKind.serverRateLimited
               : (circuitOpen
                     ? AuthFailureKind.autoRecoveryCircuitOpen
                     : AuthFailureKind.unknown)),
       message =
           message ??
           formatMessage(
             remaining,
             circuitOpen: circuitOpen,
             serverRateLimited: serverRateLimited,
           );

  final Duration remaining;
  final Duration retryAfter;
  final String reason;
  final int attempt;
  final bool circuitOpen;
  final bool serverRateLimited;
  @override
  final AuthFailureKind failureKind;

  @override
  final String message;

  static String formatMessage(
    Duration remaining, {
    bool circuitOpen = false,
    bool serverRateLimited = false,
  }) {
    final seconds = math.max(1, (remaining.inMilliseconds + 999) ~/ 1000);
    if (serverRateLimited) {
      return '学校服务器繁忙（限流），请 $seconds 秒后重试';
    }
    if (circuitOpen) {
      if (seconds >= 60) {
        final mins = (seconds + 59) ~/ 60;
        return '连续认证失败次数过多，已触发保护性熔断，请 $mins 分钟（$seconds 秒）后重试';
      }
      return '连续认证失败次数过多，已触发保护性熔断，请 $seconds 秒后重试';
    }
    return '请求过于频繁，请 $seconds 秒后重试';
  }

  @override
  String toString() => message;
}

class _RateLimitBucketState {
  _RateLimitBucketState({
    this.failures = 0,
    this.cooldownUntilMonotonic = Duration.zero,
    this.cooldownUntilWallMs = 0,
    this.hasMonotonic = false,
    this.circuitOpen = false,
    this.lastReason = '',
    this.lastFailureKind = AuthFailureKind.unknown,
    this.networkGeneration,
    this.networkAuthority,
  });

  int failures;
  Duration cooldownUntilMonotonic;
  int cooldownUntilWallMs;
  bool hasMonotonic;
  bool circuitOpen;
  String lastReason;
  AuthFailureKind lastFailureKind;
  int? networkGeneration;
  String? networkAuthority;

  Map<String, dynamic> toJson() => {
    'failures': failures,
    'cooldownUntilWallMs': cooldownUntilWallMs,
    'circuitOpen': circuitOpen,
    'lastReason': lastReason,
    'lastFailureKind': lastFailureKind.name,
    if (networkGeneration != null) 'networkGeneration': networkGeneration,
    if (networkAuthority != null) 'networkAuthority': networkAuthority,
  };

  factory _RateLimitBucketState.fromJson(Map<String, dynamic> json) {
    final failures = json['failures'];
    final untilMs = json['cooldownUntilWallMs'];
    final circuitOpen = json['circuitOpen'];
    final lastReason = json['lastReason'];
    final kindName = json['lastFailureKind']?.toString() ?? '';
    final netGen = json['networkGeneration'];
    return _RateLimitBucketState(
      failures: failures is int && failures >= 0 ? failures : 0,
      cooldownUntilWallMs: untilMs is int && untilMs > 0 ? untilMs : 0,
      circuitOpen: circuitOpen is bool ? circuitOpen : false,
      lastReason: lastReason is String ? lastReason : '',
      lastFailureKind: _parseKind(kindName),
      networkGeneration: netGen is int ? netGen : null,
      networkAuthority: switch (json['networkAuthority']) {
        final String value => value,
        _ => null,
      },
    );
  }

  static AuthFailureKind _parseKind(String name) {
    for (final kind in AuthFailureKind.values) {
      if (kind.name == name) return kind;
    }
    return AuthFailureKind.unknown;
  }
}

/// 全链路认证请求限流器：提供有上限指数退避 + 正向 Jitter、单轮熔断、
/// `Retry-After`（429/503）遵循、Singleflight 并发合并、账号维度隔离与
/// 跨 isolate 文件持久化冷却共享。
///
/// 核心原则：
/// - 自动恢复失败触发的指数退避与 5 分钟熔断仅作用于 [AuthRequestOrigin.automatic]，
///   **绝不阻断**用户主动发起的 [AuthRequestOrigin.manual] 登录；
/// - 服务端明确 HTTP 429/503 (`serverRateLimited`) 写入独立 `server_rl:` 桶，
///   约束自动与人工双方，但不会误把客户端自动恢复熔断标为开启；
/// - 网络切换后可清理仅由网络/DNS/VPN 引起的客户端自动退避，保留 `server_rl:` 与身份安全状态。
class AuthRateLimiter {
  AuthRateLimiter({
    Duration Function()? elapsed,
    DateTime Function()? now,
    int Function(int bound)? jitter,
    Future<Directory> Function()? directoryProvider,
    this.maxFailuresBeforeCircuitBreak = defaultMaxFailuresBeforeCircuitBreak,
    this.circuitBreakCooldown = defaultCircuitBreakCooldown,
    this.maxExponentialBackoff = defaultMaxExponentialBackoff,
    bool disableFilePersistence = false,
  }) : _elapsed = elapsed ?? _defaultElapsed,
       _now = now ?? DateTime.now,
       _jitter = jitter ?? math.Random().nextInt,
       debugDirectoryProvider = directoryProvider,
       debugDisableFilePersistence = disableFilePersistence;

  static final AuthRateLimiter instance = AuthRateLimiter();

  static const int defaultMaxFailuresBeforeCircuitBreak = 5;
  static const Duration defaultCircuitBreakCooldown = Duration(minutes: 5);
  static const Duration defaultMaxExponentialBackoff = Duration(seconds: 60);
  static const Duration maxRetryAfter = Duration(minutes: 30);
  static const String _stateFileName = 'auth_rate_limits.json';
  static const String _lockFileName = 'auth_rate_limits.lock';

  static final Stopwatch _clock = Stopwatch()..start();
  static Duration _defaultElapsed() => _clock.elapsed;

  final Duration Function() _elapsed;
  final DateTime Function() _now;
  final int Function(int bound) _jitter;
  final int maxFailuresBeforeCircuitBreak;
  final Duration circuitBreakCooldown;
  final Duration maxExponentialBackoff;

  @visibleForTesting
  Future<Directory> Function()? debugDirectoryProvider;

  @visibleForTesting
  bool debugDisableFilePersistence;

  final Map<String, _RateLimitBucketState> _buckets = {};
  final _inflight =
      <
        (String, AuthRequestOrigin, NetworkEpoch, String, Type),
        Future<dynamic>
      >{};
  Future<void> _ioChain = Future<void>.value();
  // Independent limiter fixtures have no native snapshot authority.
  int? _fixtureGeneration;
  String? _networkAuthority;
  int? get networkGeneration => identical(this, instance)
      ? CampusNetworkController.instance.generation
      : _fixtureGeneration;

  static String bucketKey(AuthRecoveryDomain domain, {String? account}) {
    final normalized = account?.trim();
    final owner = (normalized == null || normalized.isEmpty)
        ? 'anonymous'
        : normalized;
    return '${domain.wireName}:$owner';
  }

  /// 服务端真实限流（HTTP 429/503 Retry-After）独立桶：同时约束自动与人工请求。
  static String serverBucketKey(AuthRecoveryDomain domain, {String? account}) =>
      'server_rl:${bucketKey(domain, account: account)}';

  static String _networkBucketKey(AuthRecoveryDomain domain, String? account) =>
      'network:${bucketKey(domain, account: account)}';

  static bool isRateLimitStatus(int? statusCode) =>
      statusCode == 429 || statusCode == 503;

  /// 解析 HTTP `Retry-After`（支持纯秒数与 IMF-fixdate/RFC 850/asctime 日期）。
  static Duration? parseRetryAfter(String? raw, {DateTime? now}) {
    final value = raw?.trim();
    if (value == null || value.isEmpty) return null;
    final seconds = int.tryParse(value);
    if (seconds != null) {
      if (seconds <= 0) return null;
      final clamped = Duration(seconds: seconds);
      return clamped > maxRetryAfter ? maxRetryAfter : clamped;
    }
    try {
      final target = HttpDate.parse(value).toUtc();
      final current = (now ?? DateTime.now()).toUtc();
      final diff = target.difference(current);
      if (diff <= Duration.zero) return null;
      return diff > maxRetryAfter ? maxRetryAfter : diff;
    } on FormatException {
      return null;
    } catch (_) {
      return null;
    }
  }

  static Duration? extractRetryAfter(Headers headers, {DateTime? now}) =>
      parseRetryAfter(headers.value('retry-after'), now: now);

  Future<void> enforceResponseRateLimit(
    Response<dynamic>? response, {
    required AuthRecoveryDomain domain,
    required String? account,
    required AuthRequestOrigin origin,
    required String stage,
  }) async {
    if (response == null ||
        AuthFailureClassifier.fromHttpResponse(
              response.statusCode,
              retryAfter: response.headers.value('retry-after'),
            ) !=
            AuthFailureKind.serverRateLimited) {
      return;
    }
    final reason = '${stage}_http_${response.statusCode}';
    await recordFailure(
      domain,
      account: account,
      reason: reason,
      retryAfter: extractRetryAfter(response.headers, now: _now()),
      origin: origin,
      serverRateLimited: true,
    );
    throw buildException(
      domain,
      account: account,
      reason: reason,
      serverRateLimited: true,
    );
  }

  Duration remainingFor(
    AuthRecoveryDomain domain, {
    String? account,
    AuthRequestOrigin origin = AuthRequestOrigin.automatic,
  }) {
    var remaining = Duration.zero;
    for (final key in _keysToCheck(domain, account: account, origin: origin)) {
      final wait = _remainingForKey(key);
      if (wait > remaining) remaining = wait;
    }
    return remaining;
  }

  bool isAutoCircuitOpen(AuthRecoveryDomain domain, {String? account}) {
    return [
      bucketKey(domain, account: account),
      _networkBucketKey(domain, account),
    ].any(
      (key) =>
          _buckets[key]?.circuitOpen == true &&
          _remainingForKey(key) > Duration.zero,
    );
  }

  Duration _remainingForKey(String key) {
    final bucket = _buckets[key];
    if (bucket == null) return Duration.zero;
    return _remainingFromBucket(bucket);
  }

  Duration _remainingFromBucket(_RateLimitBucketState bucket) {
    if (bucket.hasMonotonic) {
      final monoLeft = bucket.cooldownUntilMonotonic - _elapsed();
      return monoLeft.isNegative ? Duration.zero : monoLeft;
    }
    final wallNowMs = _now().millisecondsSinceEpoch;
    final wallLeftMs = bucket.cooldownUntilWallMs - wallNowMs;
    var wall = wallLeftMs > 0
        ? Duration(milliseconds: wallLeftMs)
        : Duration.zero;
    if (wall > maxRetryAfter) {
      wall = maxRetryAfter;
    }
    return wall;
  }

  /// 根据已记录桶状态构造 [AuthRateLimitException]（真实 `attempt` 与 `circuitOpen`）。
  AuthRateLimitException buildException(
    AuthRecoveryDomain domain, {
    String? account,
    required String reason,
    Duration? fallbackRemaining,
    bool serverRateLimited = false,
    Duration? retryAfter,
  }) {
    final key = serverRateLimited
        ? serverBucketKey(domain, account: account)
        : bucketKey(domain, account: account);
    final bucket = _buckets[key];
    final wait = bucket == null ? Duration.zero : _remainingFromBucket(bucket);
    final effectiveWait = wait > Duration.zero
        ? wait
        : (fallbackRemaining ?? const Duration(seconds: 1));
    return AuthRateLimitException(
      remaining: effectiveWait,
      retryAfter: retryAfter,
      reason: reason,
      attempt: math.max(1, bucket?.failures ?? 1),
      circuitOpen: !serverRateLimited && (bucket?.circuitOpen ?? false),
      serverRateLimited: serverRateLimited,
      failureKind: serverRateLimited
          ? AuthFailureKind.serverRateLimited
          : (bucket?.circuitOpen == true
                ? AuthFailureKind.autoRecoveryCircuitOpen
                : bucket?.lastFailureKind),
    );
  }

  /// 同步检查本 isolate 内是否处于冷却期；处于冷却期立即抛 [AuthRateLimitException]。
  ///
  /// 人工请求（[AuthRequestOrigin.manual]）只受服务端真实 429/503 限流约束，
  /// 不受自动恢复失败累计触发的 5 分钟熔断阻塞。
  void checkSync(
    AuthRecoveryDomain domain, {
    String? account,
    AuthRequestOrigin origin = AuthRequestOrigin.automatic,
  }) {
    _checkKeysSync(_keysToCheck(domain, account: account, origin: origin));
  }

  List<String> _keysToCheck(
    AuthRecoveryDomain domain, {
    String? account,
    required AuthRequestOrigin origin,
  }) {
    return [
      serverBucketKey(domain, account: account),
      if (account?.trim().isNotEmpty == true) serverBucketKey(domain),
      if (origin == AuthRequestOrigin.automatic) ...[
        bucketKey(domain, account: account),
        _networkBucketKey(domain, account),
      ],
    ];
  }

  void _checkKeysSync(List<String> keys) {
    String? longestReason;
    Duration longestWait = Duration.zero;
    int longestAttempt = 0;
    bool longestCircuitOpen = false;
    bool longestServerRateLimited = false;
    AuthFailureKind? longestKind;
    for (final key in keys) {
      final bucket = _buckets[key];
      if (bucket == null) continue;
      final wait = _remainingFromBucket(bucket);
      if (wait > longestWait) {
        longestWait = wait;
        longestReason = bucket.lastReason;
        longestAttempt = bucket.failures;
        final isServer = key.startsWith('server_rl:');
        longestServerRateLimited = isServer;
        longestCircuitOpen = !isServer && bucket.circuitOpen;
        longestKind = isServer
            ? AuthFailureKind.serverRateLimited
            : (longestCircuitOpen
                  ? AuthFailureKind.autoRecoveryCircuitOpen
                  : bucket.lastFailureKind);
      }
    }
    if (longestWait > Duration.zero) {
      throw AuthRateLimitException(
        remaining: longestWait,
        reason: (longestReason == null || longestReason.isEmpty)
            ? 'cooldown'
            : longestReason,
        attempt: longestAttempt,
        circuitOpen: longestCircuitOpen,
        serverRateLimited: longestServerRateLimited,
        failureKind: longestKind,
      );
    }
  }

  /// 异步检查（读取跨 isolate 持久化状态并合并）；处于冷却期立即抛 [AuthRateLimitException]。
  Future<void> check(
    AuthRecoveryDomain domain, {
    String? account,
    AuthRequestOrigin origin = AuthRequestOrigin.automatic,
  }) async {
    final epoch = NetworkEpoch.scoped;
    epoch?.check();
    final keys = _keysToCheck(domain, account: account, origin: origin);
    if (debugDisableFilePersistence) return _checkKeysSync(keys);
    final persistedBuckets = await _readPersistedBuckets();
    epoch?.check();
    final generation = networkGeneration;
    if (persistedBuckets == null) return _checkKeysSync(keys);
    for (final key in keys) {
      final existing = _buckets[key];
      final value = persistedBuckets[key];
      if (value is! Map<String, dynamic>) {
        if (existing?.hasMonotonic == false) _buckets.remove(key);
        continue;
      }
      final persisted = _RateLimitBucketState.fromJson(value);
      if (_networkAuthority != null &&
          _isResettableNetworkFailure(key, persisted) &&
          (persisted.networkAuthority != _networkAuthority ||
              persisted.networkGeneration != generation)) {
        if (existing?.hasMonotonic == false) _buckets.remove(key);
        continue;
      }
      final persistedWait = _remainingFromBucket(persisted);
      final existingWait = existing == null
          ? Duration.zero
          : _remainingFromBucket(existing);
      if (existing == null ||
          !existing.hasMonotonic ||
          persistedWait > existingWait) {
        _buckets[key] = persisted;
      }
    }
    _checkKeysSync(keys);
  }

  /// 计算退避时间：前 `maxFailuresBeforeCircuitBreak - 1` 次采用
  /// `1s, 2s, 4s, 8s, 16s...`（封顶 [maxExponentialBackoff]），第
  /// `maxFailuresBeforeCircuitBreak` 次起进入至少 [circuitBreakCooldown] 熔断冷却；
  /// 普通退避使用 Full Jitter，熔断保持完整冷却。服务端 Retry-After 为下限。
  Duration computeBackoff(
    int failureCount, {
    Duration? retryAfter,
    bool allowCircuitBreak = true,
  }) {
    final clampedCount = failureCount < 1 ? 1 : failureCount;
    final circuitOpen =
        allowCircuitBreak && clampedCount >= maxFailuresBeforeCircuitBreak;
    final int baseMs;
    if (circuitOpen) {
      baseMs = circuitBreakCooldown.inMilliseconds;
    } else {
      final shift = clampedCount - 1;
      final rawMs = shift >= 20
          ? maxExponentialBackoff.inMilliseconds
          : 1000 << shift;
      baseMs = math.min(rawMs, maxExponentialBackoff.inMilliseconds);
    }
    final delayMs = circuitOpen
        ? baseMs
        : baseMs - _jitter(baseMs + 1).clamp(0, baseMs);
    var delay = Duration(milliseconds: delayMs);
    if (retryAfter != null && retryAfter > delay) {
      delay = retryAfter;
    }
    return delay;
  }

  /// 记录一次失败（同步更新内存态并异步持久化，返回本次冷却时长）。
  ///
  /// - [serverRateLimited] 为 true（HTTP 429/503）：写入独立服务端限流桶
  ///   `server_rl:`，同时约束人工与自动请求，绝不误触发自动恢复熔断；
  /// - 非服务端限流且 [origin] 为 [AuthRequestOrigin.manual]：不污染自动
  ///   退避计数器，也不阻塞后续人工重试，返回 [Duration.zero]。
  Future<Duration> recordFailure(
    AuthRecoveryDomain domain, {
    String? account,
    required String reason,
    Duration? retryAfter,
    Object? routeEpoch,
    AuthRequestOrigin origin = AuthRequestOrigin.automatic,
    bool serverRateLimited = false,
    AuthFailureKind failureKind = AuthFailureKind.unknown,
    int? networkGeneration,
  }) async {
    if (failureKind == AuthFailureKind.localBackpressure) return Duration.zero;
    if (!serverRateLimited && origin == AuthRequestOrigin.manual) {
      AppLogger.instance.auth(
        LogLevel.info,
        '人工认证遇到异常，跳过自动限流计数 domain=${domain.wireName} reason=$reason',
      );
      return Duration.zero;
    }

    final effectiveKind = serverRateLimited
        ? AuthFailureKind.serverRateLimited
        : failureKind;
    final generation = networkGeneration ?? this.networkGeneration;
    final networkFailure = effectiveKind.isNetworkRelated;
    if (networkFailure &&
        this.networkGeneration != null &&
        generation != this.networkGeneration) {
      return Duration.zero;
    }
    final key = serverRateLimited
        ? serverBucketKey(domain, account: account)
        : networkFailure
        ? _networkBucketKey(domain, account)
        : bucketKey(domain, account: account);

    final bucket = _buckets.putIfAbsent(key, _RateLimitBucketState.new);
    if (bucket.failures < maxFailuresBeforeCircuitBreak) {
      bucket.failures++;
    }
    final circuitOpen =
        !serverRateLimited && bucket.failures >= maxFailuresBeforeCircuitBreak;
    final delay = computeBackoff(
      bucket.failures,
      retryAfter: retryAfter,
      allowCircuitBreak: !serverRateLimited,
    );
    final nowWallMs = _now().millisecondsSinceEpoch;
    final newMono = _elapsed() + delay;
    final newWallMs = nowWallMs + delay.inMilliseconds;
    if (!bucket.hasMonotonic || newMono > bucket.cooldownUntilMonotonic) {
      bucket.cooldownUntilMonotonic = newMono;
      bucket.hasMonotonic = true;
    }
    if (newWallMs > bucket.cooldownUntilWallMs) {
      bucket.cooldownUntilWallMs = newWallMs;
    }
    bucket.circuitOpen = bucket.circuitOpen || circuitOpen;
    bucket.lastReason = reason;
    bucket.lastFailureKind = effectiveKind;
    bucket.networkGeneration = networkFailure ? generation : null;
    bucket.networkAuthority = networkFailure ? _networkAuthority : null;

    AppLogger.instance.auth(
      LogLevel.warn,
      '认证限流退避 domain=${domain.wireName} key=$key reason=$reason '
      'kind=${effectiveKind.name} attempt=${bucket.failures} '
      'delayMs=${delay.inMilliseconds} circuitOpen=${bucket.circuitOpen} '
      'routeEpoch=${routeEpoch ?? "none"}',
    );

    if (!debugDisableFilePersistence) {
      await _writePersistedBucket(key, bucket);
    }
    return delay;
  }

  /// 网络切换后清除「仅由网络/DNS/VPN 引起」的客户端自动退避，
  /// 保留已打开的熔断、服务端 429/503 限流与非网络失败状态。
  Future<void> onNetworkChanged(int newGeneration) async {
    if (!identical(this, instance)) {
      if (_fixtureGeneration != null && newGeneration <= _fixtureGeneration!) {
        return;
      }
      _fixtureGeneration = newGeneration;
    }
    bool isOldNetworkFailure(String key, _RateLimitBucketState bucket) =>
        _isResettableNetworkFailure(key, bucket) &&
        (bucket.networkGeneration != newGeneration ||
            (_networkAuthority != null &&
                bucket.networkAuthority != _networkAuthority));
    _buckets.removeWhere(isOldNetworkFailure);
    if (!debugDisableFilePersistence) {
      await _deletePersistedBuckets(
        (key, value) =>
            value is Map<String, dynamic> &&
            isOldNetworkFailure(key, _RateLimitBucketState.fromJson(value)),
      );
    }
  }

  bool _isResettableNetworkFailure(String key, _RateLimitBucketState bucket) =>
      !bucket.circuitOpen &&
      (key.startsWith('network:') ||
          (!key.startsWith('server_rl:') &&
              bucket.failures == 1 &&
              bucket.lastFailureKind.isNetworkRelated));

  void observeNetworkAuthority(String? authority) {
    if (authority == null || authority == _networkAuthority) return;
    _networkAuthority = authority;
    _buckets.removeWhere(
      (key, bucket) =>
          _isResettableNetworkFailure(key, bucket) &&
          bucket.networkAuthority != authority,
    );
  }

  void initializeNetworkGeneration(int generation) {
    if (!identical(this, instance)) _fixtureGeneration ??= generation;
  }

  /// 认证成功或凭据更新后重置对应域和账号的客户端退避。
  Future<void> reset(AuthRecoveryDomain domain, {String? account}) async {
    final keys = <String>{
      bucketKey(domain, account: account),
      _networkBucketKey(domain, account),
    };
    for (final key in keys) {
      _buckets.remove(key);
    }
    if (!debugDisableFilePersistence) {
      await _deletePersistedBuckets((key, _) => keys.contains(key));
    }
  }

  /// Singleflight 并发合并：同一 [flightKey] 在途时直接复用同一 Future，
  /// 并在发起前强制检查限流冷却。若 [cancelToken] 取消，仅当前等待方退出，
  /// 不破坏其余共享同一请求结果的并发调用方。
  Future<T> runSingleflight<T>({
    required AuthRecoveryDomain domain,
    String? account,
    AuthRequestOrigin origin = AuthRequestOrigin.automatic,
    required String flightKey,
    required Future<T> Function() action,
    CancelToken? cancelToken,
  }) async {
    cancelToken.throwIfCancelled();
    final epoch = CampusNetworkController.instance.operationEpoch;
    epoch.check();
    final fullKey = (
      bucketKey(domain, account: account),
      origin,
      epoch,
      flightKey,
      T,
    );
    var future = _inflight[fullKey] as Future<T>?;
    if (future == null) {
      future = () async {
        await check(domain, account: account, origin: origin);
        epoch.check();
        final result = await epoch.run(action);
        epoch.check();
        return result;
      }();
      _inflight[fullKey] = future;
      // 清理必须同时监听成功与失败：whenComplete 返回的新 Future 会重新抛出
      // 原异常，若用 unawaited 包裹会在 action 失败时向全局 Zone 泄漏未捕获异常。
      void removeInflight() {
        if (identical(_inflight[fullKey], future)) {
          _inflight.remove(fullKey);
        }
      }

      future.then<void>(
        (_) => removeInflight(),
        onError: (Object _) => removeInflight(),
      );
    }
    if (cancelToken == null) {
      return future;
    }
    return Future.any<T>([
      future,
      cancelToken.whenCancel.then<T>((error) => throw error),
    ]);
  }

  @visibleForTesting
  void debugReset() {
    _buckets.clear();
    _inflight.clear();
    _fixtureGeneration = null;
    _networkAuthority = null;
    _ioChain = Future<void>.value();
    debugDirectoryProvider = null;
    debugDisableFilePersistence = false;
  }

  // ── 跨 isolate 持久化（短时文件锁 RMW）───────────────────────────

  Future<Directory> _resolveDir() async {
    final provider = debugDirectoryProvider;
    if (provider != null) return provider();
    return getApplicationSupportDirectory();
  }

  Future<T> _serializedIo<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _ioChain = _ioChain.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, s) {
        completer.completeError(e, s);
      }
    });
    return completer.future;
  }

  Future<Map<String, dynamic>?> _readPersistedBuckets() {
    return _serializedIo(() async {
      try {
        final dir = await _resolveDir();
        final file = File(
          '${dir.path}${Platform.pathSeparator}$_stateFileName',
        );
        if (!await file.exists()) return <String, dynamic>{};
        final decoded = jsonDecode(await file.readAsString());
        return decoded is Map<String, dynamic> ? decoded : null;
      } catch (_) {
        return null;
      }
    });
  }

  Future<void> _writePersistedBucket(String key, _RateLimitBucketState bucket) {
    return _serializedIo(() async {
      try {
        final dir = await _resolveDir();
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        final lock = AuthFileLock(
          lockFile: File('${dir.path}${Platform.pathSeparator}$_lockFileName'),
          acquireTimeout: const Duration(seconds: 2),
        );
        await lock.withLock(() async {
          final file = File(
            '${dir.path}${Platform.pathSeparator}$_stateFileName',
          );
          final map = await _readMapUnlocked(file);
          map[key] = bucket.toJson();
          await _writeMapAtomicUnlocked(dir, file, map);
        });
      } catch (e) {
        AppLogger.instance.auth(LogLevel.warn, '认证限流状态落盘失败: $e');
      }
    });
  }

  Future<void> _deletePersistedBuckets(
    bool Function(String key, dynamic value) shouldDelete,
  ) {
    return _serializedIo(() async {
      try {
        final dir = await _resolveDir();
        final file = File(
          '${dir.path}${Platform.pathSeparator}$_stateFileName',
        );
        if (!await file.exists()) return;
        final lock = AuthFileLock(
          lockFile: File('${dir.path}${Platform.pathSeparator}$_lockFileName'),
          acquireTimeout: const Duration(seconds: 2),
        );
        await lock.withLock(() async {
          final map = await _readMapUnlocked(file);
          final previousLength = map.length;
          map.removeWhere(shouldDelete);
          if (map.length != previousLength) {
            await _writeMapAtomicUnlocked(dir, file, map);
          }
        });
      } catch (_) {}
    });
  }

  Future<Map<String, dynamic>> _readMapUnlocked(File file) async {
    try {
      if (!await file.exists()) return <String, dynamic>{};
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return <String, dynamic>{};
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}
    return <String, dynamic>{};
  }

  Future<void> _writeMapAtomicUnlocked(
    Directory dir,
    File target,
    Map<String, dynamic> map,
  ) async {
    final tmp = File(
      '${dir.path}${Platform.pathSeparator}$_stateFileName.tmp.$pid',
    );
    await tmp.writeAsString(jsonEncode(map), flush: true);
    await tmp.rename(target.path);
  }
}
