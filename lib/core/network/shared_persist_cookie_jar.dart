import 'dart:io';
import 'dart:math';

import 'package:cookie_jar/cookie_jar.dart';

import '../auth/auth_session_persistence.dart';
import '../auth/credential_store.dart';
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

  Future<CookieRequestVersion> requestVersion() async => (
    academic: await _sessions.readEpoch(CredentialSessionDomain.academic),
    unified: await _sessions.readEpoch(CredentialSessionDomain.unified),
    deletion: await _sessionStorage.readVersion(_deletionVersion) ?? '',
  );

  void requirePublication(void Function() guard) =>
      _sessions.sessionImage.require(guard);

  Future<T> withLock<T>(Future<T> Function() action) =>
      _sessions.withCookieFileLock(action);

  Future<void> _reload() async {
    hostCookies.clear();
    domainCookies.clear();
    await super.forceInit();
  }

  @override
  Future<void> forceInit() => withLock(_reload);

  @override
  Future<List<Cookie>> loadForRequest(Uri uri) => withLock(() async {
    await _reload();
    return super.loadForRequest(uri);
  });

  @override
  Future<void> saveFromResponse(Uri uri, List<Cookie> cookies) async {
    if (cookies.isEmpty) return;
    await withLock(() async {
      _sessions.sessionImage.guard(NetworkEpoch.scoped);
      await _reload();
      await super.loadForRequest(uri);
      await super.saveFromResponse(uri, cookies);
    });
  }

  Future<void> _delete(Future<void> Function() action) => withLock(() async {
    await _reload();
    final random = Random.secure();
    _sessionStorage.writeVersion(
      '${random.nextInt(1 << 32)}:${random.nextInt(1 << 32)}',
    );
    await action();
  });

  @override
  Future<void> delete(Uri uri, [bool withDomainSharedCookie = false]) =>
      _delete(() => super.delete(uri, withDomainSharedCookie));

  @override
  Future<void> deleteAll() => _delete(super.deleteAll);
}

/// Retains cookie_jar's format. Legacy records are read until the corresponding
/// key is updated or explicitly tombstoned in the common session image.
final class _SessionCookieStorage implements Storage {
  _SessionCookieStorage(String directory, this.sessions)
    : legacy = FileStorage(directory),
      namespace =
          'cookie/${Uri.file(directory).normalizePath().path.replaceFirst(RegExp(r'/+$'), '')}/';

  final AuthSessionPersistence sessions;
  final FileStorage legacy;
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

  Future<String?> readVersion(File legacyVersion) => sessions.sessionImage.read(
    '$namespace.deletion-version',
    () async =>
        await legacyVersion.exists() ? legacyVersion.readAsString() : null,
  );

  void writeVersion(String value) =>
      sessions.sessionImage.write('$namespace.deletion-version', value);
}
