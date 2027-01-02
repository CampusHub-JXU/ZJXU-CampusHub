import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import '../network/campus_network_controller.dart';
import '../network/network_epoch.dart';
import '../storage/atomic_json_file.dart';
import 'shared_auth_storage.dart';

/// A single durable image for both session envelopes and their Cookie indexes.
/// The caller owns the shared auth lock until publication has finished.
final class AuthSessionImage {
  AuthSessionImage(this.directory, {SharedAuthStorage? sharedStorage})
    : _sharedStorage = sharedStorage ?? SharedAuthStorage.instance;

  final Future<Directory> Function() directory;
  final SharedAuthStorage _sharedStorage;
  static const _invalidImage = '@invalid-image';
  final _scope = Object();
  _StagedImage? get _staged => Zone.current[_scope] as _StagedImage?;

  /// 数据修订号：磁盘内容变化或本实例提交写入后递增，供共享 Cookie
  /// 容器判断是否真的需要清空并重建内存 Cookie 索引。
  int _version = 0;
  int get version => _version;

  File? _cachedFile;
  bool _cachedExists = false;
  DateTime? _cachedModified;
  int? _cachedLength;
  Map<String, String?>? _cachedEntries;
  int? _remoteVersion;

  Future<T> transaction<T>(
    Future<T> Function() action, {
    Future<void> Function()? beforePublish,
  }) async {
    if (_staged != null) return action();
    final file = await _file();
    const maxConflictRetries = 4;
    for (var attempt = 0; ; attempt++) {
      // 事务内会修改 map，必须拷贝一份，不能直接改动只读缓存。
      final before = Map<String, String?>.from(await _load(file));
      final staged = _StagedImage(Map<String, String?>.from(before));
      final result = await runZoned(action, zoneValues: {_scope: staged});
      if (!staged.dirty) return result;
      for (final check in staged.guards) {
        check();
      }
      final remote = await _sharedStorage.writeImage(
        expectedVersion: _remoteVersion ?? 0,
        value: jsonEncode(staged.values),
      );
      if (remote != null && !remote.written) {
        _invalidateCache();
        _remoteVersion = remote.version;
        if (attempt + 1 >= maxConflictRetries) {
          throw SharedAuthConflictException();
        }
        // 另一个包已提交新镜像：重新加载权威镜像后重放本次事务。
        await Future<void>.delayed(Duration(milliseconds: 8 * (attempt + 1)));
        continue;
      }
      try {
        // 共享 Provider 已接受本次版本；如果本地镜像/原生发布失败，尽力
        // 回滚共享镜像到事务前内容，避免只提交了一半的状态。
        await AtomicJsonFile.write(
          file,
          staged.values,
          beforePublish: beforePublish,
          beforeReplace: () {
            for (final check in staged.guards) {
              check();
            }
          },
          synchronousReplace: true,
          publish: CampusNetworkController.instance.publishesSessionImages
              ? (temporary) =>
                    CampusNetworkController.instance.publishSessionImage(
                      temporary.uri.pathSegments.last,
                      staged.network,
                      cancelTokens: staged.tokens.toList(),
                      remaining: staged.remaining?.call(),
                    )
              : null,
        );
        await _rememberWritten(file, staged.values);
        if (remote != null) _remoteVersion = remote.version;
        return result;
      } catch (_) {
        _invalidateCache();
        if (remote != null) {
          await _rollbackRemote(remote.version, before);
        }
        rethrow;
      }
    }
  }

  void guard(NetworkEpoch? epoch) {
    if (epoch == null) return;
    require(epoch.check);
    final staged = _staged;
    if (staged != null && epoch.id > 0) staged.network = epoch;
  }

  void cancelWith(CancelToken token) {
    require(() {
      if (token.isCancelled) throw token.cancelError!;
    });
    _staged?.tokens.add(token);
  }

  void limitPublication(Duration Function() remaining) {
    _staged?.remaining = remaining;
  }

  void require(void Function() check) {
    check();
    _staged?.guards.add(check);
  }

  Future<String?> read(String key, Future<String?> Function() legacy) async {
    final entries = _staged?.values ?? await _load(await _file());
    if (entries.containsKey(key)) return entries[key];
    return entries.containsKey(_invalidImage) ? null : legacy();
  }

  Future<int?> invalidRevision() async {
    final entries = _staged?.values ?? await _load(await _file());
    final marker = entries[_invalidImage];
    return marker == null ? null : int.parse(marker);
  }

  static int recoveryRevision(String invalidValue) {
    final hash = sha256.convert(utf8.encode(invalidValue)).toString();
    return (1 << 51) + int.parse(hash.substring(0, 12), radix: 16);
  }

  void write(String key, String? value) {
    final staged = _staged;
    if (staged == null) throw StateError('Missing session transaction');
    if (staged.values.containsKey(key) && staged.values[key] == value) return;
    staged.values[key] = value;
    staged.dirty = true;
  }

  Future<File> _file() async => File(
    '${(await directory()).path}${Platform.pathSeparator}auth_session_v3.json',
  );

  Future<Map<String, String?>> _load(File file) async {
    // 先只取版本号，命中内存缓存时不跨包解密整张镜像。版本变化或缓存
    // 失效时才读取并校验完整快照。
    final meta = await _sharedStorage.readImageVersion();
    if (meta != null) {
      if (_remoteVersion == meta.version && _cachedEntries != null) {
        return _cachedEntries!;
      }
      final remote = await _sharedStorage.readImage();
      if (remote != null) {
        return _loadFromRemote(file, remote);
      }
    }

    var exists = false;
    DateTime? modified;
    int? length;
    try {
      final stat = await file.stat();
      exists = stat.type != FileSystemEntityType.notFound;
      if (exists) {
        modified = stat.modified;
        length = stat.size;
      }
    } on FileSystemException {
      exists = false;
    }
    final cached = _cachedEntries;
    if (cached != null &&
        _cachedFile?.path == file.path &&
        _cachedExists == exists &&
        _cachedModified == modified &&
        _cachedLength == length) {
      return cached;
    }
    final Map<String, String?> loaded;
    if (!exists) {
      loaded = {};
    } else {
      final raw = utf8.decode(await file.readAsBytes(), allowMalformed: true);
      loaded = _decode(raw);
    }
    _cachedFile = file;
    _cachedExists = exists;
    _cachedModified = modified;
    _cachedLength = length;
    _cachedEntries = loaded;
    _version++;
    return loaded;
  }

  Future<Map<String, String?>> _loadFromRemote(
    File file,
    SharedAuthImageSnapshot remote,
  ) async {
    if (remote.value != null) {
      final loaded = _decode(remote.value!);
      await _rememberRemote(file, remote.version, loaded);
      return loaded;
    }

    final legacy = remote.allowLegacyMigration
        ? await _readLegacyFile(file)
        : null;
    if (legacy != null && legacy.isNotEmpty) {
      final migrated = await _sharedStorage.writeImage(
        expectedVersion: remote.version,
        value: jsonEncode(legacy),
      );
      if (migrated?.written == true) {
        await _rememberRemote(file, migrated!.version, legacy);
        return legacy;
      }
      return _load(file);
    }
    await _rememberRemote(file, remote.version, {});
    return _cachedEntries!;
  }

  Future<void> _rollbackRemote(
    int expectedVersion,
    Map<String, String?> previous,
  ) async {
    try {
      await _sharedStorage.writeImage(
        expectedVersion: expectedVersion,
        value: jsonEncode(previous),
      );
    } catch (_) {
      // Best effort only; cache invalidation makes the next load authoritative.
    }
  }

  void _invalidateCache() {
    _cachedFile = null;
    _cachedExists = false;
    _cachedModified = null;
    _cachedLength = null;
    _cachedEntries = null;
    _remoteVersion = null;
    _version++;
  }

  Future<Map<String, String?>?> _readLegacyFile(File file) async {
    try {
      if (!await file.exists()) return null;
      return _decode(await file.readAsString());
    } on FileSystemException {
      return null;
    }
  }

  Map<String, String?> _decode(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic> &&
          decoded.values.every((value) => value == null || value is String) &&
          (!decoded.containsKey(_invalidImage) ||
              int.tryParse(decoded[_invalidImage]?.toString() ?? '') != null)) {
        return Map<String, String?>.from(decoded);
      }
    } on FormatException {
      // Preserve a stable fence for damaged state and disable legacy reads.
    }
    return {_invalidImage: recoveryRevision(raw).toString()};
  }

  Future<void> _rememberRemote(
    File file,
    int revision,
    Map<String, String?> values,
  ) async {
    await AtomicJsonFile.write(
      file,
      values,
      synchronousReplace: true,
      publish: CampusNetworkController.instance.publishesSessionImages
          ? (temporary) => CampusNetworkController.instance.publishSessionImage(
              temporary.uri.pathSegments.last,
              null,
            )
          : null,
    );
    final stat = await file.stat();
    _cachedFile = file;
    _cachedExists = true;
    _cachedModified = stat.modified;
    _cachedLength = stat.size;
    _cachedEntries = Map<String, String?>.from(values);
    _remoteVersion = revision;
    _version++;
  }

  Future<void> _rememberWritten(File file, Map<String, String?> values) async {
    try {
      final stat = await file.stat();
      if (stat.type != FileSystemEntityType.notFound) {
        _cachedFile = file;
        _cachedExists = true;
        _cachedModified = stat.modified;
        _cachedLength = stat.size;
        _cachedEntries = Map<String, String?>.from(values);
        _version++;
        return;
      }
    } on FileSystemException {
      // Fall through to invalidate so the next read reloads from disk.
    }
    _cachedFile = null;
    _cachedEntries = null;
    _version++;
  }
}

final class SharedAuthConflictException extends StateError {
  SharedAuthConflictException()
    : super('Shared authentication state changed concurrently');
}

final class _StagedImage {
  _StagedImage(this.values);

  final Map<String, String?> values;
  final guards = <void Function()>{};
  final tokens = <CancelToken>{};
  Duration Function()? remaining;
  NetworkEpoch? network;
  bool dirty = false;
}
