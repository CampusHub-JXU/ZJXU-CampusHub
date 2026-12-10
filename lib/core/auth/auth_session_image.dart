import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../network/campus_network_controller.dart';
import '../network/network_epoch.dart';
import '../storage/atomic_json_file.dart';

/// A single durable image for both session envelopes and their Cookie indexes.
/// The caller owns the shared auth lock until publication has finished.
final class AuthSessionImage {
  AuthSessionImage(this.directory);

  final Future<Directory> Function() directory;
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
        publish: Platform.isAndroid && staged.network != null
            ? (temporary) =>
                  CampusNetworkController.instance.publishSessionImage(
                    temporary.uri.pathSegments.last,
                    staged.network!,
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

  void require(void Function() check) {
    check();
    _staged?.guards.add(check);
  }

  Future<String?> read(String key, Future<String?> Function() legacy) async {
    final entries = _staged?.values ?? await _load(await _file());
    return entries.containsKey(key) ? entries[key] : legacy();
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
    final decoded = jsonDecode(await file.readAsString()) as Map;
    return Map<String, String?>.from(decoded);
  }
}

final class _StagedImage {
  _StagedImage(this.values);

  final Map<String, String?> values;
  final guards = <void Function()>{};
  NetworkEpoch? network;
  bool dirty = false;
}
