import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:ffi/ffi.dart';

class AuthLockTimeoutException implements Exception {
  const AuthLockTimeoutException([this.message = '获取认证文件锁超时']);

  final String message;

  @override
  String toString() => message;
}

/// A stable sidecar inode with an OS-owned lock. Never remove the sidecar:
/// unlinking it would let another process lock a different inode. The OS releases
/// the handle on process exit, so an old timestamp can never evict a live writer.
class AuthFileLock {
  AuthFileLock({
    required this.lockFile,
    this.maxPollDelay = const Duration(milliseconds: 50),
    this.acquireTimeout,
  });

  final File lockFile;
  final Duration maxPollDelay;
  final Duration? acquireTimeout;

  Future<T> withLock<T>(Future<T> Function() action) async {
    // Prior releases left transient markers at lockFile; they are not live locks.
    final sidecar = File('${lockFile.path}.guard');
    await sidecar.create();
    final elapsed = Stopwatch()..start();
    var delay = const Duration(milliseconds: 1);
    final timeout = acquireTimeout;
    while (timeout == null || elapsed.elapsed < timeout) {
      final release = await _tryLock(sidecar);
      if (release != null) {
        try {
          return await action();
        } finally {
          await release();
        }
      }
      await Future<void>.delayed(delay);
      if (delay < maxPollDelay) delay *= 2;
    }
    throw const AuthLockTimeoutException();
  }

  Future<Future<void> Function()?> _tryLock(File sidecar) async {
    if (Platform.isWindows) {
      RandomAccessFile? handle;
      try {
        handle = await sidecar.open(mode: FileMode.append);
        await handle.lock(FileLock.exclusive);
        final held = handle;
        return held.close;
      } on FileSystemException catch (error) {
        await handle?.close();
        // Win32 ERROR_SHARING_VIOLATION and ERROR_LOCK_VIOLATION.
        if (const {32, 33}.contains(error.osError?.errorCode)) return null;
        rethrow;
      }
    }
    return _PosixLock.tryLock(sidecar.path);
  }
}

/// flock is scoped to the open file description, including across isolates of
/// the same process. POSIX fcntl locks are process-wide and would admit both.
abstract final class _PosixLock {
  static final _libc = ffi.DynamicLibrary.process();
  static final _open = _libc
      .lookupFunction<
        ffi.Int32 Function(ffi.Pointer<Utf8>, ffi.Int32),
        int Function(ffi.Pointer<Utf8>, int)
      >('open');
  static final _flock = _libc
      .lookupFunction<
        ffi.Int32 Function(ffi.Int32, ffi.Int32),
        int Function(int, int)
      >('flock');
  static final _close = _libc
      .lookupFunction<ffi.Int32 Function(ffi.Int32), int Function(int)>(
        'close',
      );

  static Future<void> Function()? tryLock(String path) {
    final pointer = path.toNativeUtf8();
    final int fd;
    try {
      fd = _open(pointer, 2); // O_RDWR; the Dart side has already created it.
    } finally {
      malloc.free(pointer);
    }
    if (fd < 0) throw FileSystemException('Cannot open auth lock', path);
    if (_flock(fd, 2 | 4) == 0) {
      // LOCK_EX | LOCK_NB
      return () async {
        _close(fd);
      };
    }
    _close(fd);
    return null;
  }
}
