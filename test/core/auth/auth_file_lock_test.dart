import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/auth/auth_file_lock.dart';

void main() {
  late Directory dir;
  late File lockFile;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('auth_file_lock_test_');
    lockFile = File('${dir.path}${Platform.pathSeparator}x.lock');
  });

  tearDown(() => dir.delete(recursive: true));

  test('legacy crash marker cannot block the OS-owned lock', () async {
    await lockFile.writeAsString('abandoned legacy marker');
    final lock = AuthFileLock(lockFile: lockFile);
    expect(await lock.withLock(() async => 7), 7);
  });

  test('withLock releases on failure and leaves a stable sidecar', () async {
    final lock = AuthFileLock(lockFile: lockFile);
    await expectLater(
      lock.withLock<void>(() async => throw StateError('fixture')),
      throwsStateError,
    );
    expect(await File('${lockFile.path}.guard').exists(), isTrue);
    await lock.withLock(() async {});
  });

  test(
    'a second isolate cannot evict a live holder or open a separate inode',
    () async {
      final entered = Completer<void>();
      final release = Completer<void>();
      final path = lockFile.path;
      final holder = AuthFileLock(lockFile: lockFile).withLock(() async {
        entered.complete();
        await release.future;
      });
      await entered.future;
      try {
        expect(await _probeInIsolate(path), isTrue);
      } finally {
        release.complete();
        await holder;
      }
      expect(await _takeInIsolate(path), 7);
    },
  );
}

Future<bool> _probeInIsolate(String path) => Isolate.run(() async {
  final lock = AuthFileLock(
    lockFile: File(path),
    acquireTimeout: const Duration(milliseconds: 150),
  );
  try {
    await lock.withLock(() async {});
    return false;
  } on AuthLockTimeoutException {
    return true;
  }
});

Future<int> _takeInIsolate(String path) => Isolate.run(
  () => AuthFileLock(lockFile: File(path)).withLock(() async => 7),
);
