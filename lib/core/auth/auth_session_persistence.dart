import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../logging/app_logger.dart';
import '../network/network_epoch.dart';
import '../network/campus_network_controller.dart';
import '../network/campus_query_operation.dart';
import '../network/dio_client.dart';
import 'auth_file_lock.dart';
import 'auth_session_image.dart';
import 'background_auth_context.dart';
import 'credential_store.dart';
import 'isolated_auth_session.dart';

/// 会话 envelope 的读写后端抽象：默认走 [CredentialStore]（安全存储），
/// 测试可注入可控后端验证「阻塞写 + 退出」等时序。
abstract class AuthSessionEnvelopeBackend {
  Future<CredentialSessionEnvelope> read(CredentialSessionDomain domain);
  Future<void> write(
    CredentialSessionDomain domain,
    CredentialSessionEnvelope envelope,
  );
}

class _CredentialStoreBackend implements AuthSessionEnvelopeBackend {
  const _CredentialStoreBackend();

  @override
  Future<CredentialSessionEnvelope> read(CredentialSessionDomain domain) =>
      CredentialStore.instance.readLegacySessionEnvelope(domain);

  @override
  Future<void> write(
    CredentialSessionDomain domain,
    CredentialSessionEnvelope envelope,
  ) => CredentialStore.instance.writeLegacySessionEnvelope(domain, envelope);
}

/// [AuthSessionPersistence.commit] 成功时返回的提交句柄：记录本次真正写入的
/// 账号与**新的持久 epoch**，供调用方在迟到/失效路径上做条件撤销，
/// 而不是无条件全局 revoke（那会杀掉后来居上的新会话）。
class SessionCommitResult {
  const SessionCommitResult({required this.account, required this.epoch});

  final String account;

  /// 提交成功后 envelope 的 epoch（= 提交时 expectedEpoch + 1）。
  final int epoch;
}

/// Publishes durable identity and shared Cookie changes as one session image.
/// Lock order is recovery state, then session domain, then the shared image.
/// Network and interactive work finish before acquiring these locks.
class AuthSessionPersistence {
  AuthSessionPersistence._({
    AuthSessionEnvelopeBackend? backend,
    Future<Directory> Function()? directoryProvider,
  }) : _backend = backend ?? const _CredentialStoreBackend(),
       debugDirectoryProvider = directoryProvider;

  static final AuthSessionPersistence instance = AuthSessionPersistence._();

  @visibleForTesting
  static AuthSessionPersistence debugNew({
    required AuthSessionEnvelopeBackend backend,
    required Future<Directory> Function() directoryProvider,
  }) => AuthSessionPersistence._(
    backend: backend,
    directoryProvider: directoryProvider,
  );

  final AuthSessionEnvelopeBackend _backend;
  late final sessionImage = AuthSessionImage(_storageDirectory);
  bool _sharedJarRegistered = false;
  bool get usesSessionImage =>
      (_sharedJarRegistered && debugDirectoryProvider != null) ||
      Platform.environment['FLUTTER_TEST'] != 'true';

  void registerSharedJar() => _sharedJarRegistered = true;
  bool get hasFixtureDirectory => debugDirectoryProvider != null;

  @visibleForTesting
  Future<void> Function()? debugBeforePublish;

  Future<Directory> _storageDirectory() async {
    final override = debugDirectoryProvider;
    if (override != null) return override();
    final cached = _cachedDirectory;
    if (cached != null) return cached;
    final dir = await getApplicationSupportDirectory();
    _cachedDirectory = dir;
    return dir;
  }

  Directory? _cachedDirectory;

  /// 已解密 envelope 缓存：同一密文在密钥未轮换时无需重复跨平台解密。
  /// 仅缓存生产 `CredentialStore` 后端；测试注入后端保持原行为。
  final Map<String, Map<String, CredentialSessionEnvelope>> _decodedEnvelopes =
      {};
  bool get _cacheDecodedEnvelopes => _backend is _CredentialStoreBackend;

  @visibleForTesting
  Future<Directory> Function()? debugDirectoryProvider;

  /// 测试用：强制关闭文件锁（仅保留同 isolate 串行链，避免 fake-async 下
  /// 真实文件 I/O 不完成导致挂起）。
  @visibleForTesting
  bool debugDisableFileLock = false;

  /// 测试用：强制启用文件锁（覆盖 FLUTTER_TEST 自动关闭），用于跨实例测试。
  @visibleForTesting
  bool debugForceFileLock = false;

  final Map<CredentialSessionDomain, Future<void>> _chains = {};
  final Object _cookieLockZoneKey = Object();

  bool get _skipFileLock =>
      !debugForceFileLock &&
      (debugDisableFileLock || Platform.environment['FLUTTER_TEST'] == 'true');

  @visibleForTesting
  void debugReset() {
    debugDirectoryProvider = null;
    debugDisableFileLock = false;
    debugForceFileLock = false;
    debugBeforePublish = null;
    _sharedJarRegistered = false;
    _chains.clear();
    _cachedDirectory = null;
    _decodedEnvelopes.clear();
  }

  String _envelopeKey(CredentialSessionDomain domain) =>
      'session/${domain.name}';

  Future<CredentialSessionEnvelope> read(CredentialSessionDomain domain) async {
    if (!usesSessionImage) return _backend.read(domain);
    final key = _envelopeKey(domain);
    final sealed = await sessionImage.read(key, () async => null);
    if (sealed == null) {
      final invalid = await sessionImage.invalidRevision();
      if (invalid != null) return CredentialSessionEnvelope(epoch: invalid);
      try {
        return await _backend.read(domain);
      } on PlatformException {
        return CredentialSessionEnvelope(
          epoch: AuthSessionImage.recoveryRevision(key),
        );
      }
    }
    if (sealed.startsWith('revoked:')) {
      final epoch = int.tryParse(sealed.substring('revoked:'.length));
      if (epoch != null) return CredentialSessionEnvelope(epoch: epoch);
    }
    CredentialSessionEnvelope? cachedEnvelope;
    if (_cacheDecodedEnvelopes) {
      cachedEnvelope = _decodedEnvelopes[key]?[sealed];
    }
    if (cachedEnvelope != null) return cachedEnvelope;
    try {
      final cleartext = _cacheDecodedEnvelopes
          ? await CredentialStore.instance.openSessionEnvelope(key, sealed)
          : sealed;
      final envelope = CredentialSessionEnvelope.tryParse(cleartext);
      if (envelope != null) {
        if (_cacheDecodedEnvelopes) {
          final bucket = _decodedEnvelopes.putIfAbsent(key, () => {});
          if (bucket.length >= 4) bucket.clear();
          bucket[sealed] = envelope;
        }
        if (Platform.isAndroid &&
            !CredentialStore.isSharedSessionEnvelope(sealed)) {
          await _rewrapLegacySessionEnvelopes(key, sealed, envelope);
        }
        return envelope;
      }
    } on PlatformException {
      // Unreadable Keystore payloads cannot restore identity or use legacy state.
    } on FormatException {
      // The stored ciphertext was damaged.
    } on ArgumentError {
      // The stored cipher parameters were damaged.
    }
    return CredentialSessionEnvelope(
      epoch: AuthSessionImage.recoveryRevision(sealed),
    );
  }

  /// Rewrap any session envelope still protected by an app-local Keystore
  /// into the shared provider envelope. The production package can open every
  /// legacy domain with its old key; Debug cannot, so the first production
  /// read proactively migrates both domains to avoid exposing unreadable
  /// legacy ciphertext to Debug.
  Future<void> _rewrapLegacySessionEnvelopes(
    String currentKey,
    String currentSealed,
    CredentialSessionEnvelope currentEnvelope,
  ) async {
    try {
      final replacements = <String, ({String legacy, String shared})>{};
      Future<void> addReplacement(
        String key,
        String legacy,
        CredentialSessionEnvelope envelope,
      ) async {
        final shared = await CredentialStore.instance.sealSessionEnvelope(
          key,
          envelope,
        );
        if (CredentialStore.isSharedSessionEnvelope(shared)) {
          replacements[key] = (legacy: legacy, shared: shared);
        }
      }

      await addReplacement(currentKey, currentSealed, currentEnvelope);
      for (final domain in CredentialSessionDomain.values) {
        final key = _envelopeKey(domain);
        if (key == currentKey) continue;
        final other = await sessionImage.read(key, () async => null);
        if (other == null ||
            other.startsWith('revoked:') ||
            CredentialStore.isSharedSessionEnvelope(other)) {
          continue;
        }
        try {
          final cleartext = await CredentialStore.instance.openSessionEnvelope(
            key,
            other,
          );
          final parsed = CredentialSessionEnvelope.tryParse(cleartext);
          if (parsed != null) {
            await addReplacement(key, other, parsed);
          }
        } catch (_) {
          // 另一个域可能已损坏；保留原值，后续由对应域自己的恢复逻辑处理。
        }
      }
      if (replacements.isEmpty) return;
      await withCookieFileLock(() async {
        for (final entry in replacements.entries) {
          final current = await sessionImage.read(entry.key, () async => null);
          if (current == entry.value.legacy) {
            sessionImage.write(entry.key, entry.value.shared);
          }
        }
      });
    } catch (error, stackTrace) {
      // 重封失败不能阻断当前会话读取；下次读取或事务仍会重试迁移。
      AppLogger.instance.auth(
        LogLevel.warn,
        '旧版会话 envelope 迁移到共享存储失败',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _write(
    CredentialSessionDomain domain,
    CredentialSessionEnvelope envelope,
  ) async {
    if (!usesSessionImage) return _backend.write(domain, envelope);
    final key = _envelopeKey(domain);
    final sealed = !envelope.active
        ? 'revoked:${envelope.epoch}'
        : _cacheDecodedEnvelopes
        ? await CredentialStore.instance.sealSessionEnvelope(key, envelope)
        : jsonEncode(envelope.toJson());
    sessionImage.write(key, sealed);
    if (_cacheDecodedEnvelopes) {
      final bucket = _decodedEnvelopes[key];
      bucket?.clear();
      if (envelope.active) {
        _decodedEnvelopes.putIfAbsent(key, () => {})[sealed] = envelope;
      }
    }
  }

  /// Shared by both production jars: WebVPN academic sessions use the unified jar.
  /// A commit can reenter this lock through a jar operation on the same isolate.
  Future<T> withCookieFileLock<T>(Future<T> Function() action) async {
    if (Zone.current[_cookieLockZoneKey] == true) return action();
    final dir = await _resolveDir();
    final lock = AuthFileLock(
      lockFile: File('${dir.path}${Platform.pathSeparator}auth_cookies.lock'),
      maxPollDelay: const Duration(milliseconds: 5),
      acquireTimeout: const Duration(seconds: 10),
    );
    return lock.withLock(
      () => runZoned(
        () => usesSessionImage
            ? sessionImage.transaction(
                action,
                beforePublish: debugBeforePublish,
              )
            : action(),
        zoneValues: {_cookieLockZoneKey: true},
      ),
    );
  }

  Future<T> _withCookieLockForMutation<T>(Future<T> Function() action) =>
      _skipFileLock && !usesSessionImage
      ? action()
      : withCookieFileLock(action);

  Future<int> readEpoch(CredentialSessionDomain domain) async =>
      (await read(domain)).epoch;

  /// 条件提交：仅当持久 epoch 仍等于 [expectedEpoch] 时写入并推进 epoch。
  ///
  /// 成功返回 [SessionCommitResult]（含新 epoch），epoch 不匹配返回 null。
  /// **没有**任意回调入口；需要把隔离会话 cookie 合并回共享 jar 时使用
  /// [commitWithIsolatedSession]。
  Future<SessionCommitResult?> commit(
    CredentialSessionDomain domain, {
    required String account,
    required int expectedEpoch,
  }) => _commitLocked(domain, account: account, expectedEpoch: expectedEpoch);

  /// 条件提交 + 在**同一把锁内**把隔离 challenge 会话的 cookie 合并回
  /// [target]（epoch 校验通过之后才合并，因此被拒绝的提交不改动任何 cookie）。
  ///
  /// 合并原语是固定的 [IsolatedAuthSession.commitTo]，公有 API 不暴露任何可
  /// 传入任意异步工作的回调——这是 API 形状约束，不是注释约定。
  Future<SessionCommitResult?> commitWithIsolatedSession(
    CredentialSessionDomain domain, {
    required String account,
    required int expectedEpoch,
    required IsolatedAuthSession session,
    required CookieJar target,
    bool preserveRevision = false,
    int? expectedUnifiedEpoch,
    CancelToken? cancelToken,
  }) => _commitLocked(
    domain,
    account: account,
    expectedEpoch: expectedEpoch,
    merge: () => session.commitTo(target),
    network: session.networkEpoch,
    preserveRevision: preserveRevision,
    expectedUnifiedEpoch: expectedUnifiedEpoch,
    cancelToken: cancelToken,
  );

  Future<SessionCommitResult?> _commitLocked(
    CredentialSessionDomain domain, {
    required String account,
    required int expectedEpoch,
    Future<void> Function()? merge,
    NetworkEpoch? network,
    bool preserveRevision = false,
    int? expectedUnifiedEpoch,
    CancelToken? cancelToken,
  }) {
    final epoch = network ?? CampusNetworkController.instance.operationEpoch;
    final operation = CampusQueryOperation.current;
    final background = BackgroundAuthContext.current;
    return _serialize<SessionCommitResult?>(domain, () async {
      return _withDomainFileLock<SessionCommitResult?>(
        domain,
        () => _withCookieLockForMutation(() async {
          final current = await read(domain);
          if (current.epoch != expectedEpoch ||
              (preserveRevision &&
                  (!current.active || current.account != account))) {
            return null;
          }
          if (expectedUnifiedEpoch != null &&
              (await read(CredentialSessionDomain.unified)).epoch !=
                  expectedUnifiedEpoch) {
            return null;
          }
          sessionImage.guard(epoch);
          if (operation != null) {
            sessionImage.require(operation.check);
            sessionImage.cancelWith(operation.token);
            sessionImage.limitPublication(() => operation.remaining);
          }
          if (cancelToken != null) sessionImage.cancelWith(cancelToken);
          if (background != null) {
            sessionImage.cancelWith(background.cancelToken);
          }
          if (merge != null) await merge();
          epoch.check();
          if (preserveRevision) {
            return SessionCommitResult(account: account, epoch: expectedEpoch);
          }
          final committedEpoch = expectedEpoch + 1;
          await _write(
            domain,
            CredentialSessionEnvelope(
              account: account,
              active: true,
              epoch: committedEpoch,
            ),
          );
          return SessionCommitResult(account: account, epoch: committedEpoch);
        }),
      );
    });
  }

  /// 条件撤销：仅当 envelope 仍**精确等于**本次提交写入的账号/epoch 时才
  /// 置 inactive 并推进 epoch。
  ///
  /// 用于迟到提交的失效收尾：若期间已有新登录提交（epoch 前进）或已登出
  /// （inactive / epoch 前进），本方法为 no-op，绝不误伤新会话。
  Future<bool> revokeIfCurrent(
    CredentialSessionDomain domain, {
    required String account,
    required int epoch,
  }) {
    final background = BackgroundAuthContext.current;
    return _serialize<bool>(domain, () async {
      final revoked = await _withDomainFileLock<bool>(
        domain,
        () => _withCookieLockForMutation(() async {
          final current = await read(domain);
          if (!current.active) return false;
          if (current.account != account) return false;
          if (current.epoch != epoch) return false;
          // Revocation is cleanup, not a new network operation. A commit that
          // landed just before its epoch retired must still be removable.
          await _revokeLocked(domain, epoch + 1);
          return true;
        }),
      );
      if (revoked && background?.pinnedEpoch(domain) == epoch) {
        background!.advancePinnedEpoch(domain, epoch + 1);
      }
      return revoked;
    });
  }

  /// 立即持久撤销：写 inactive 并推进 epoch，使任何携带旧 epoch 的迟到
  /// 提交被 [commit] 拒绝。
  ///
  /// 在后台轮次（[BackgroundAuthContext]）内只撤销本轮钉住的那个会话：持久
  /// epoch 已不等于钉住值（前台或别的任务改过会话）则不动，绝不误伤新会话；
  /// 撤销成功后钉住值跟进，供同一轮随后的同账号自动恢复使用。
  Future<bool> revoke(CredentialSessionDomain domain, {int? expectedEpoch}) {
    final background = BackgroundAuthContext.current;
    return _serialize(domain, () async {
      final pinned = expectedEpoch ?? background?.pinnedEpoch(domain);
      final revoked = await _withDomainFileLock(
        domain,
        () => _withCookieLockForMutation(() async {
          final current = await read(domain);
          if (pinned != null && current.epoch != pinned) return false;
          await _revokeLocked(domain, current.epoch + 1);
          return true;
        }),
      );
      if (revoked &&
          pinned != null &&
          background?.pinnedEpoch(domain) == pinned) {
        background!.advancePinnedEpoch(domain, pinned + 1);
      }
      return revoked;
    });
  }

  Future<void> _revokeLocked(CredentialSessionDomain domain, int epoch) async {
    if (usesSessionImage) {
      if (_backend is _CredentialStoreBackend) {
        await CredentialStore.instance.retireLegacySession(domain);
      } else {
        await _backend.write(domain, CredentialSessionEnvelope(epoch: epoch));
      }
    }
    if (identical(this, instance)) {
      await DioClient.instance.clearAuthDomainCookies(domain);
    }
    await _write(domain, CredentialSessionEnvelope(epoch: epoch));
  }

  Future<T> _withDomainFileLock<T>(
    CredentialSessionDomain domain,
    Future<T> Function() action,
  ) async {
    if (_skipFileLock) return action();
    final lock = await _lock(domain);
    return lock.withLock(action);
  }

  /// 在同域锁内、且当前会话仍是该账号该 epoch 时执行 [action]。
  ///
  /// 条件：envelope `active == true` 且 `account == account` 且
  /// `epoch == expectedEpoch`，否则返回 null 且**不执行** [action]。
  ///
  /// 与 [commit] 的关键区别：本方法**不写 envelope、不递增 epoch**，只读校验后
  /// 在锁内执行本地回调——供 cache lane 做「按当前身份保存/清理本地缓存」。
  /// [action] 必须是本地 cache 读写，**不得**反调 auth、不得发网络（避免在
  /// 锁内长时间阻塞）。
  Future<T?> withCurrentSession<T>(
    CredentialSessionDomain domain, {
    required String account,
    required int expectedEpoch,
    required Future<T> Function() action,
  }) {
    return _serialize<T?>(domain, () async {
      return _withDomainFileLock<T?>(domain, () async {
        final current = await read(domain);
        if (!current.active) return null;
        if (current.account != account) return null;
        if (current.epoch != expectedEpoch) return null;
        return await action();
      });
    });
  }

  /// 同 isolate 串行链：commit 与 revoke 不会交错执行。
  Future<T> _serialize<T>(
    CredentialSessionDomain domain,
    Future<T> Function() action,
  ) {
    final previous = _chains[domain] ?? Future<void>.value();
    final completer = Completer<void>();
    _chains[domain] = completer.future;
    return () async {
      await previous;
      try {
        return await action();
      } finally {
        completer.complete();
      }
    }();
  }

  Future<AuthFileLock> _lock(CredentialSessionDomain domain) async {
    final dir = await _resolveDir();
    final name = domain == CredentialSessionDomain.unified
        ? 'auth_session_unified.lock'
        : 'auth_session_academic.lock';
    return AuthFileLock(
      lockFile: File('${dir.path}${Platform.pathSeparator}$name'),
      maxPollDelay: const Duration(milliseconds: 5),
      acquireTimeout: const Duration(seconds: 10),
    );
  }

  Future<Directory> _resolveDir() async {
    final override = debugDirectoryProvider;
    if (override != null) return override();
    final cached = _cachedDirectory;
    if (cached != null) return cached;
    try {
      final dir = await getApplicationSupportDirectory();
      _cachedDirectory = dir;
      return dir;
    } catch (error) {
      // 平台目录不可用（如测试环境未注册 path_provider）时回退临时目录，
      // 仅影响锁文件位置，不影响会话内容（存于 CredentialStore）。
      AppLogger.instance.auth(LogLevel.warn, '会话锁目录解析失败，回退临时目录', error: error);
      final fallback = Directory.systemTemp;
      _cachedDirectory = fallback;
      return fallback;
    }
  }
}
