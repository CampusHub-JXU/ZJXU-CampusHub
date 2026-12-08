import 'dart:io';
import 'dart:math';

import 'package:cookie_jar/cookie_jar.dart';

import '../auth/auth_session_persistence.dart';
import '../auth/credential_store.dart';
import '../storage/atomic_json_file.dart';

typedef CookieRequestVersion = ({int academic, int unified, String deletion});

/// Retains the existing FileStorage format while serializing its read/modify/write.
class SharedPersistCookieJar extends PersistCookieJar {
  SharedPersistCookieJar(String directory, {AuthSessionPersistence? sessions})
    : _sessions = sessions ?? AuthSessionPersistence.instance,
      _deletionVersion = File('$directory/.deletion-version'),
      super(storage: FileStorage(directory));

  final AuthSessionPersistence _sessions;
  final File _deletionVersion;

  Future<CookieRequestVersion> requestVersion() async => (
    academic: await _sessions.readEpoch(CredentialSessionDomain.academic),
    unified: await _sessions.readEpoch(CredentialSessionDomain.unified),
    deletion: await _deletionVersion.exists()
        ? await _deletionVersion.readAsString()
        : '',
  );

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
      await _reload();
      await super.loadForRequest(uri);
      await super.saveFromResponse(uri, cookies);
    });
  }

  Future<void> _delete(Future<void> Function() action) => withLock(() async {
    await _reload();
    final random = Random.secure();
    await AtomicJsonFile.write(
      _deletionVersion,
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
