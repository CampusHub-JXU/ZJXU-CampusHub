import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import '../async/refresh_backoff.dart';
import '../auth/academic_request_identity.dart';
import '../auth/zhengfang_auth.dart';
import '../network/campus_network_controller.dart';
import '../network/network_epoch.dart';
import '../system_surface/domain_event_bus.dart';
import 'private_cache_store.dart';

class PrivateCacheRun {
  PrivateCacheRun._(this.session, this.scope, this._networkEpoch);

  NetworkEpoch _networkEpoch;

  void acceptNetworkEpoch(NetworkEpoch epoch) {
    epoch.check();
    _networkEpoch = epoch;
  }

  final AcademicSession session;
  final String? scope;

  String get owner => session.owner;
}

typedef PrivateCacheFetched<T> = ({T value, AcademicSession session});

/// Each resource has its own storage key and optionally an additional scope.
/// Only the verified owner may read a retained entry. A live session authorizes
/// reads and writes, while the entry's epoch records its origin.
class PrivateOwnerCache<T extends Object> {
  PrivateOwnerCache({
    required this.domain,
    required this._store,
    required this.refreshWindow,
    Duration? retentionWindow,
    required this._encode,
    required this._decode,
    this._currentScope,
    this._legacyKeys = const [],
    this.onPersist,
  }) : retentionWindow = retentionWindow ?? refreshWindow,
       assert(retentionWindow == null || retentionWindow >= refreshWindow) {
    ZhengfangAuth.instance.addListener(_onAuthChanged);
  }

  /// 本缓存承载的业务域：成功提交后只向该域发布变更。
  final CampusDomain domain;
  final PrivateCacheStore _store;
  final Duration refreshWindow;
  final Duration retentionWindow;
  final Object? Function(T value) _encode;
  final T? Function(Object? payload) _decode;
  final String? Function()? _currentScope;
  final List<String> _legacyKeys;
  final Future<void> Function(AcademicSession session, T value)? onPersist;

  ({String owner, String? scope, DateTime savedAt, T value})? _memory;
  ({
    AcademicSession session,
    String? scope,
    bool force,
    bool scheduled,
    NetworkEpoch network,
    Future<T> future,
  })?
  _inFlight;
  final _retry = RefreshBackoff<({Object error, StackTrace stack})>();
  Future<void>? _loadPreparation;
  int _generation = 0;
  AcademicRequestIdentity _lastIdentity = currentAcademicIdentity;

  /// 测试注入：restore 读取持久 epoch 之后、获取同域锁之前的屏障，
  /// 用于在锁前推进 epoch 以验证 restore 竞态。
  Future<void> Function()? debugRestoreBarrier;

  void _onAuthChanged() {
    final identity = currentAcademicIdentity;
    if (identity == _lastIdentity) return;
    final retainedOwner = ZhengfangAuth.instance.retainedStudentId;
    final passiveExpiryForSameOwner =
        identity.owner == null &&
        retainedOwner != null &&
        retainedOwner == _lastIdentity.owner;
    if (identity.owner != _lastIdentity.owner && !passiveExpiryForSameOwner) {
      _memory = null;
      _generation++;
      // 身份边界使本缓存的 owner 作用域数据整体失效：广播到 auth 域，
      // 投影类消费方据此重算；它不携带任何账号或数据。
      DomainEventBus.instance.publish(CampusDomain.auth);
    }
    _lastIdentity = identity;
    _inFlight = null;
  }

  bool _within(DateTime savedAt, Duration window) {
    final age = DateTime.now().difference(savedAt);
    return !age.isNegative && age < window;
  }

  ({String owner, String? scope, DateTime savedAt, T value})? get _visible {
    final entry = _memory;
    final visibleOwner =
        currentAcademicIdentity.owner ??
        ZhengfangAuth.instance.retainedStudentId;
    if (entry == null ||
        visibleOwner == null ||
        entry.owner != visibleOwner ||
        entry.scope != _currentScope?.call() ||
        !_within(entry.savedAt, retentionWindow)) {
      return null;
    }
    return entry;
  }

  DateTime? get updatedAt => _visible?.savedAt;
  bool get isFresh {
    final entry = _visible;
    return entry != null && _within(entry.savedAt, refreshWindow);
  }

  bool get isStale => !isFresh;
  T? get cached => _visible?.value;

  Future<bool> restore({
    Future<void> Function(String owner)? prepareScope,
  }) async {
    final identity = currentAcademicIdentity;
    final generation = _generation;
    await _cleanupLegacyCache();
    final session = await captureAcademicSession(identity);
    if (session == null) {
      if (currentAcademicIdentity == identity) _memory = null;
      return false;
    }
    await prepareScope?.call(session.owner);
    final scope = _currentScope?.call();
    await debugRestoreBarrier?.call();
    return await _read(session, scope, generation, restoring: true) != null;
  }

  Future<T?> _read(
    AcademicSession session,
    String? scope,
    int generation, {
    bool restoring = false,
  }) => withCurrentAcademicSession(session, () async {
    if (_generation != generation || scope != _currentScope?.call()) {
      return null;
    }
    final memory = restoring ? null : _visible;
    if (memory != null && _within(memory.savedAt, refreshWindow)) {
      return memory.value;
    }

    final envelope = await _store.read();
    if (envelope == null ||
        !envelope.matchesSubject(session.owner, scope: scope) ||
        !_within(envelope.updatedAt, retentionWindow) ||
        !isAcademicIdentityCurrent(session) ||
        _generation != generation ||
        scope != _currentScope?.call()) {
      return null;
    }
    final value = _decodeSafely(envelope.payload);
    if (value == null) return null;
    _memory = (
      owner: session.owner,
      scope: scope,
      savedAt: envelope.updatedAt,
      value: value,
    );
    return restoring || _within(envelope.updatedAt, refreshWindow)
        ? value
        : null;
  });

  T? _decodeSafely(Object? payload) {
    try {
      return _decode(payload);
    } catch (_) {
      return null;
    }
  }

  Future<void> _cleanupLegacyCache() async {
    if (_legacyKeys.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    for (final key in _legacyKeys.where(prefs.containsKey)) {
      await prefs.remove(key);
    }
  }

  Future<T> load({
    required String owner,
    required bool forceRefresh,
    bool scheduled = false,
    required Object Function() authExpired,
    required Object Function() identityChanged,
    required Future<PrivateCacheFetched<T>> Function(PrivateCacheRun run) fetch,
    Future<void> Function()? prepareScope,
  }) async {
    final identity = currentAcademicIdentity;
    if (identity.owner != owner) throw identityChanged();
    // Register requests in call order even when a cache read takes longer than
    // the later force refresh's preparation. Fetches themselves can overlap.
    final previousPreparation = _loadPreparation;
    final preparation = Completer<void>();
    _loadPreparation = preparation.future;
    final Future<T> result;
    try {
      if (previousPreparation != null) await previousPreparation;
      final session = await captureAcademicSession(identity);
      if (session == null) {
        if (currentAcademicIdentity == identity) _memory = null;
        throw authExpired();
      }
      var scope = _currentScope?.call();

      if (!forceRefresh) {
        final value = await _read(session, scope, _generation);
        if (value != null) return value;
        if (!isAcademicIdentityCurrent(session)) throw identityChanged();
      }

      if (prepareScope != null) {
        await prepareScope();
        if (!isAcademicIdentityCurrent(session)) throw identityChanged();
        final resolvedScope = _currentScope?.call();
        if (!forceRefresh && scope != resolvedScope) {
          final value = await _read(session, resolvedScope, _generation);
          if (value != null) return value;
          if (!isAcademicIdentityCurrent(session)) throw identityChanged();
        }
        scope = resolvedScope;
      }

      final network = CampusNetworkController.instance.operationEpoch;
      network.check();
      final existing = _inFlight;
      if (existing != null &&
          existing.network == network &&
          existing.session == session &&
          existing.scope == scope &&
          (!forceRefresh || existing.force || existing.scheduled)) {
        result = existing.future;
      } else {
        final retryScope = (network, session, scope);
        final deferred = forceRefresh ? null : _retry.recentFailure(retryScope);
        if (deferred != null) {
          Error.throwWithStackTrace(
            deferred.failure.error,
            deferred.failure.stack,
          );
        }
        final generation = ++_generation;
        final future =
            _run(
              PrivateCacheRun._(session, scope, network),
              generation: generation,
              authExpired: authExpired,
              identityChanged: identityChanged,
              fetch: fetch,
            ).then(
              (value) {
                if (generation == _generation) _retry.succeeded(retryScope);
                return value;
              },
              onError: (Object error, StackTrace stack) {
                if (generation == _generation &&
                    network.isCurrent &&
                    NetworkEpochChanged.from(error) == null &&
                    isAcademicIdentityCurrent(session) &&
                    scope == _currentScope?.call()) {
                  _retry.failed(retryScope, (error: error, stack: stack));
                }
                Error.throwWithStackTrace(error, stack);
              },
            );
        _inFlight = (
          session: session,
          scope: scope,
          force: forceRefresh,
          scheduled: scheduled,
          network: network,
          future: future,
        );
        result = future.whenComplete(() {
          if (identical(_inFlight?.future, future)) _inFlight = null;
        });
      }
    } finally {
      if (identical(_loadPreparation, preparation.future)) {
        _loadPreparation = null;
      }
      preparation.complete();
    }
    return result;
  }

  Future<T> _run(
    PrivateCacheRun run, {
    required int generation,
    required Object Function() authExpired,
    required Object Function() identityChanged,
    required Future<PrivateCacheFetched<T>> Function(PrivateCacheRun run) fetch,
  }) async {
    final fetched = await fetch(run);
    final network = run._networkEpoch;
    network.check();
    final session = fetched.session;
    if (session.owner != run.owner ||
        !isAcademicIdentityCurrent(session) ||
        run.scope != _currentScope?.call()) {
      throw identityChanged();
    }

    final value = fetched.value;
    final savedAt = DateTime.now();
    final committed = await withCurrentAcademicSession(session, () async {
      network.check();
      if (_generation != generation || run.scope != _currentScope?.call()) {
        return false;
      }
      await network.run(() async => onPersist?.call(session, value));
      network.check();
      await network.run(
        () => _store.write(
          PrivateCacheEnvelope(
            owner: run.owner,
            scope: run.scope,
            epoch: session.epoch,
            updatedAt: savedAt,
            payload: _encode(value),
          ),
        ),
      );
      return true;
    });
    network.check();
    if (committed == null) throw authExpired();
    if (run.scope != _currentScope?.call()) throw identityChanged();
    if (committed &&
        _generation == generation &&
        isAcademicIdentityCurrent(session)) {
      _memory = (
        owner: run.owner,
        scope: run.scope,
        savedAt: savedAt,
        value: value,
      );
      DomainEventBus.instance.publish(domain);
    }
    return value;
  }

  void debugReset() {
    _memory = null;
    _inFlight = null;
    _generation++;
    _retry.clear();
    debugRestoreBarrier = null;
    _lastIdentity = currentAcademicIdentity;
  }
}
