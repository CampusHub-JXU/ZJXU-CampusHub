import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import '../network/campus_network_controller.dart';
import '../network/network_epoch.dart';
import '../storage/atomic_json_file.dart';

/// A single durable image for both session envelopes and their Cookie indexes.
/// The caller owns the shared auth lock until publication has finished.
final class AuthSessionImage {
  AuthSessionImage(this.directory);

  final Future<Directory> Function() directory;
  static const _invalidImage = '@invalid-image';
  final _scope = Object();
  _StagedImage? get _staged => Zone.current[_scope] as _StagedImage?;

  Future<T> transaction<T>(
    Future<T> Function() action, {
    Future<void> Function()? beforePublish,
  }) async {
    if (_staged != null) return action();
    final file = await _file();
    final staged = _StagedImage(await _load(file));
    final result = await runZoned(action, zoneValues: {_scope: staged});
    if (staged.dirty) {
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
    }
    return result;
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
    if (!await file.exists()) return {};
    final raw = utf8.decode(await file.readAsBytes(), allowMalformed: true);
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic> &&
          decoded.values.every((value) => value == null || value is String) &&
          (!decoded.containsKey(_invalidImage) ||
              int.tryParse(decoded[_invalidImage]?.toString() ?? '') != null)) {
        return Map<String, String?>.from(decoded);
      }
    } on FormatException {
      // Preserve a stable fence for the damage and disable all legacy reads.
    }
    return {_invalidImage: recoveryRevision(raw).toString()};
  }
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
