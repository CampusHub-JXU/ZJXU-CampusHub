import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';

import '../auth/auth_session_persistence.dart';
import '../auth/credential_store.dart';
import '../auth/shared_auth_storage.dart';
import '../logging/app_logger.dart';
import 'network_epoch.dart';

typedef CookieRequestVersion = ({int academic, int unified, String deletion});

/// Retains the existing FileStorage format while serializing its read/modify/write.
class SharedPersistCookieJar extends PersistCookieJar {
  SharedPersistCookieJar(String directory, {AuthSessionPersistence? sessions})
    : this._(directory, sessions ?? AuthSessionPersistence.instance);

  SharedPersistCookieJar._(String directory, this._sessions)
    : _deletionVersion = File('$directory/.deletion-version'),
      super(storage: _SessionCookieStorage(directory, _sessions)) {
    _sessions.registerSharedJar();
  }

  final AuthSessionPersistence _sessions;
  final File _deletionVersion;
  _SessionCookieStorage get _sessionStorage => storage as _SessionCookieStorage;

  /// 最近一次完整加载 `.index` / `.domains` 时对应的 session image 版本与
  /// 旧版 FileStorage 目录快照。二者都未变化时内存 Cookie 索引仍然有效，
  /// 无需每个请求清空重建；任一变化（含其它 isolate/旧版写入）立即重载。
  int? _loadedImageVersion;
  String? _loadedLegacySnapshot;

  String _legacySnapshot() {
    final dir = Directory(_sessionStorage.legacyRootDir);
    if (!dir.existsSync()) return '';
    final entries = <String>[];
    for (final entity in dir.listSync(followLinks: false)) {
      if (entity is! File) continue;
      final stat = entity.statSync();
      entries.add(
        '${entity.uri.pathSegments.last}|${stat.size}|'
        '${stat.modified.microsecondsSinceEpoch}',
      );
    }
    entries.sort();
    return entries.join('\n');
  }

  Future<CookieRequestVersion> requestVersion() async => (
    academic: await _sessions.readEpoch(CredentialSessionDomain.academic),
    unified: await _sessions.readEpoch(CredentialSessionDomain.unified),
    deletion: await _sessionStorage.readVersion(_deletionVersion) ?? '',
  );

  void requirePublication(void Function() guard) =>
      _sessions.sessionImage.require(guard);

  void cancelPublication(CancelToken token) =>
      _sessions.sessionImage.cancelWith(token);

  void limitPublication(Duration Function() remaining) =>
      _sessions.sessionImage.limitPublication(remaining);

  Future<T> withLock<T>(Future<T> Function() action) =>
      _sessions.withCookieFileLock(action);

  Future<void> _reload() async {
    hostCookies.clear();
    domainCookies.clear();
    await super.forceInit();
    _loadedImageVersion = _sessions.sessionImage.version;
    _loadedLegacySnapshot = _legacySnapshot();
  }

  Future<void> _ensureFresh() async {
    if (_loadedImageVersion == _sessions.sessionImage.version &&
        _loadedLegacySnapshot == _legacySnapshot()) {
      return;
    }
    await _reload();
  }

  @override
  Future<void> forceInit() => withLock(() async {
    try {
      await _reload();
    } catch (_) {
      _loadedImageVersion = null;
      _loadedLegacySnapshot = null;
      rethrow;
    }
  });

  @override
  Future<List<Cookie>> loadForRequest(Uri uri) => withLock(() async {
    await _ensureFresh();
    return super.loadForRequest(uri);
  });

  @override
  Future<void> saveFromResponse(Uri uri, List<Cookie> cookies) async {
    if (cookies.isEmpty) return;
    try {
      await withLock(() async {
        _sessions.sessionImage.guard(NetworkEpoch.scoped);
        await _ensureFresh();
        await super.loadForRequest(uri);
        await super.saveFromResponse(uri, cookies);
      });
      _loadedImageVersion = _sessions.sessionImage.version;
      _loadedLegacySnapshot = _legacySnapshot();
    } on SharedAuthAccessException {
      // 共享存储明确拒绝访问：fail-closed，不回退到私有 Cookie 镜像，
      // 但当前已返回响应的请求不应因为无法落盘 Cookie 而被判失败。
      _loadedImageVersion = null;
      _loadedLegacySnapshot = null;
      AppLogger.instance.auth(LogLevel.warn, '共享 Cookie 镜像写入被拒绝，本次不持久化 Cookie');
    } catch (_) {
      _loadedImageVersion = null;
      _loadedLegacySnapshot = null;
      rethrow;
    }
  }

  Future<void> _delete(Future<void> Function() action) async {
    try {
      await withLock(() async {
        await _ensureFresh();
        final random = Random.secure();
        _sessionStorage.writeVersion(
          '${random.nextInt(1 << 32)}:${random.nextInt(1 << 32)}',
        );
        await action();
      });
    } catch (_) {
      _loadedImageVersion = null;
      _loadedLegacySnapshot = null;
      rethrow;
    }
  }

  @override
  Future<void> delete(Uri uri, [bool withDomainSharedCookie = false]) =>
      _delete(() => super.delete(uri, withDomainSharedCookie));

  @override
  Future<void> deleteAll() => _delete(super.deleteAll);

  /// Revoke one authentication scope in both image and downgrade storage.
  Future<void> revokeScope(String host, {bool Function(String)? pathMatches}) =>
      _delete(() async {
        await _sessionStorage.revokeScope(host, pathMatches: pathMatches);
      });
}

/// Retains cookie_jar's format. Legacy records are read until the corresponding
/// key is updated or explicitly tombstoned in the common session image.
final class _SessionCookieStorage implements Storage {
  _SessionCookieStorage(String directory, this.sessions)
    : legacy = FileStorage(directory),
      legacyRootDir = _legacyRoot(directory),
      namespace =
          'cookie/${Uri.file(directory).normalizePath().path.replaceFirst(RegExp(r'/+$'), '')}/';

  static String _legacyRoot(String directory) {
    var base = directory.replaceAll('\\', '/');
    if (!base.endsWith('/')) base = '$base/';
    // PersistCookieJar 默认 persistSession=true、ignoreExpires=false。
    return '${base}ie0_ps1/';
  }

  final AuthSessionPersistence sessions;
  final FileStorage legacy;
  final String legacyRootDir;
  final String namespace;

  @override
  Future<void> init(bool persistSession, bool ignoreExpires) =>
      legacy.init(persistSession, ignoreExpires);

  @override
  Future<String?> read(String key) =>
      sessions.sessionImage.read('$namespace$key', () => legacy.read(key));

  @override
  Future<void> write(String key, String value) async =>
      sessions.sessionImage.write('$namespace$key', value);

  @override
  Future<void> delete(String key) async =>
      sessions.sessionImage.write('$namespace$key', null);

  @override
  Future<void> deleteAll(List<String> keys) async {
    for (final key in keys) {
      sessions.sessionImage.write('$namespace$key', null);
    }
  }

  Future<void> revokeScope(
    String host, {
    bool Function(String)? pathMatches,
  }) async {
    String? filtered(String? raw, {required bool domainJar}) {
      if (raw == null) return null;
      final Object? decoded;
      try {
        decoded = jsonDecode(raw);
      } on FormatException {
        return null;
      }
      if (decoded is! Map<String, dynamic>) return null;
      final data = Map<String, dynamic>.from(decoded);
      if (domainJar) {
        for (final key in [host, '.$host']) {
          if (pathMatches == null) {
            data.remove(key);
          } else if (data[key] case final Map paths) {
            paths.removeWhere((path, _) => path is String && pathMatches(path));
            if (paths.isEmpty) data.remove(key);
          }
        }
      } else {
        data.removeWhere((path, _) => pathMatches!(path));
      }
      return data.isEmpty ? null : jsonEncode(data);
    }

    if (pathMatches == null) {
      await delete(host);
      await _deleteLegacyScope(host);
    } else {
      final updated = filtered(await read(host), domainJar: false);
      final legacyUpdated = filtered(
        await _readLegacyScope(host),
        domainJar: false,
      );
      sessions.sessionImage.write('$namespace$host', updated);
      await _writeLegacyScope(host, legacyUpdated);
    }
    const domains = '.domains';
    final updated = filtered(await read(domains), domainJar: true);
    final legacyUpdated = filtered(
      await _readLegacyScope(domains),
      domainJar: true,
    );
    sessions.sessionImage.write('$namespace$domains', updated);
    await _writeLegacyScope(domains, legacyUpdated);
  }

  Future<String?> _readLegacyScope(String key) async {
    try {
      return await legacy.read(key);
    } catch (error, stackTrace) {
      // The common image remains authoritative. A damaged downgrade file must
      // not keep an explicit logout from writing its scoped tombstones.
      AppLogger.instance.storage(
        LogLevel.warn,
        '旧版 Cookie 存储读取降级',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  Future<void> _writeLegacyScope(String key, String? value) async {
    try {
      if (value == null) {
        await legacy.delete(key);
      } else {
        await legacy.write(key, value);
      }
    } catch (error, stackTrace) {
      // The image tombstone is authoritative. Keep logout usable even when a
      // rotated or damaged legacy file cannot be rewritten.
      AppLogger.instance.storage(
        LogLevel.warn,
        '旧版 Cookie 存储清理降级',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _deleteLegacyScope(String key) => _writeLegacyScope(key, null);

  Future<String?> readVersion(File legacyVersion) => sessions.sessionImage.read(
    '$namespace.deletion-version',
    () async =>
        await legacyVersion.exists() ? legacyVersion.readAsString() : null,
  );

  void writeVersion(String value) =>
      sessions.sessionImage.write('$namespace.deletion-version', value);
}
