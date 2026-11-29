import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import '../../core/auth/auth_file_lock.dart';
import '../../core/auth/auth_session_persistence.dart';
import '../../core/auth/background_session_gate.dart';
import '../../core/auth/credential_store.dart';
import '../../core/auth/unified_auth.dart';
import '../../core/epay100/epay100_gateway.dart';
import '../../core/logging/app_logger.dart';
import '../../core/notification/background_task_service.dart';
import '../../core/storage/atomic_json_file.dart';
import 'dorm_electricity_service.dart';

const dormUsageCollect = 'dormUsageCollectV3_15m';

/// Background opt-in sampling. Never automatically recover credentials or
/// bypass the school's authentication.
class DormUsageBackground {
  DormUsageBackground._();
  static final instance = DormUsageBackground._();
  @visibleForTesting
  bool? debugAvailableOverride;
  @visibleForTesting
  DateTime Function()? debugNow;
  @visibleForTesting
  Future<Directory> Function()? debugDirectoryProvider;
  @visibleForTesting
  Future<BackgroundLoginClaim?> Function()? debugTryClaim;
  @visibleForTesting
  Future<bool> Function(BackgroundLoginClaim claim)? debugShouldYield;
  @visibleForTesting
  Future<void> Function(BackgroundLoginClaim claim)? debugRelease;
  @visibleForTesting
  Future<String> Function(Map<String, String> arguments)? debugFetchBalance;
  @visibleForTesting
  Future<void> Function()? debugCancelTask;
  @visibleForTesting
  Future<void> Function()? debugRegisterTask;

  bool get available =>
      debugAvailableOverride ?? (!kIsWeb && Platform.isAndroid);
  static const interval = Duration(hours: 1);
  static const minAttemptInterval = Duration(minutes: 10);
  late final _io = AtomicJsonFile(
    'dorm_usage_background_v3.json',
    directory: () => debugDirectoryProvider?.call(),
  );
  bool _authListenerRegistered = false;
  String? _observedAuthOwner;
  DateTime _now() => (debugNow ?? DateTime.now)();

  void _watchAuthIdentity() {
    if (_authListenerRegistered) return;
    final auth = UnifiedAuthService.instance;
    _observedAuthOwner = auth.verifiedAccount;
    auth.addListener(_onAuthIdentityChanged);
    _authListenerRegistered = true;
  }

  void _onAuthIdentityChanged() {
    final owner = UnifiedAuthService.instance.verifiedAccount;
    if (owner == _observedAuthOwner) return;
    _observedAuthOwner = owner;
    unawaited(_reconcileAuthChange());
  }

  Future<void> _reconcileAuthChange() async {
    try {
      await _reconcileSchedule(requireVerifiedAccount: true);
    } catch (error, stackTrace) {
      AppLogger.instance.storage(
        LogLevel.warn,
        '后台采集身份变更清理失败',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _registerPeriodicTask() async {
    final override = debugRegisterTask;
    if (override != null) return override();
    await BackgroundTaskService.instance.registerPeriodicTask(
      uniqueName: dormUsageCollect,
      frequency: interval,
      initialDelay: interval,
      constraints: Constraints(networkType: NetworkType.connected),
    );
  }

  Future<void> _cancelScheduledTask() async {
    final override = debugCancelTask;
    if (override != null) return override();
    await BackgroundTaskService.instance.cancelTask(dormUsageCollect);
  }

  /// Restore scheduling without treating a missing session as a user opt-out.
  /// The verified room/owner is still required before any data can be read.
  Future<void> ensureScheduled() async {
    if (!available) return;
    _watchAuthIdentity();
    await _reconcileSchedule(requireVerifiedAccount: true);
  }

  Future<void> _reconcileSchedule({
    bool requireVerifiedAccount = false,
  }) async {
    if (!available) {
      await _cancelScheduledTask();
      return;
    }
    Future<bool> active() async {
      final current = await _scope();
      if (current == null ||
          (requireVerifiedAccount &&
              UnifiedAuthService.instance.verifiedAccount != current.owner)) {
        return false;
      }
      return _locked(
        (_, data) async =>
            data['scope'] == _key(current) &&
            data['enabled'] == true &&
            data['token'] is int,
      );
    }

    if (await active()) {
      // Only the foreground schedules work. A worker with a valid scope
      // already has its periodic request.
      if (requireVerifiedAccount) await _registerPeriodicTask();
      return;
    }
    // Preserve opt-in and mailbox while authentication is unavailable.
    await _cancelScheduledTask();
    // A foreground login or re-enable may have raced cancellation.
    if (await active()) await _registerPeriodicTask();
  }

  @visibleForTesting
  void debugReset() {
    if (_authListenerRegistered) {
      UnifiedAuthService.instance.removeListener(_onAuthIdentityChanged);
    }
    _authListenerRegistered = false;
    _observedAuthOwner = null;
    debugAvailableOverride = null;
    debugNow = null;
    debugDirectoryProvider = null;
    debugTryClaim = null;
    debugShouldYield = null;
    debugRelease = null;
    debugFetchBalance = null;
    debugCancelTask = null;
    debugRegisterTask = null;
  }

  Future<T> _locked<T>(
    Future<T> Function(File, Map<String, dynamic>) action,
  ) async {
    final file = await _io.file();
    final lock = AuthFileLock(
      lockFile: await _io.siblingFile('dorm_usage_background_v3.lock'),
      acquireTimeout: const Duration(seconds: 3),
    );
    return lock.withLock(() async {
      final data = await _io.read<Map<String, dynamic>>(
        file,
        absent: <String, dynamic>{},
        decode: (raw) =>
            raw is Map<String, dynamic> ? raw : <String, dynamic>{},
        onCorrupt: (_, _) => <String, dynamic>{},
      );
      // V3 originally included the volatile authentication epoch in scope.
      // Migrate in place under the same file lock, preserving owner and room.
      final storedScope = data['scope'];
      if (storedScope is String) {
        Object? decoded;
        try {
          decoded = jsonDecode(storedScope);
        } catch (_) {
          // Unknown formats remain inaccessible.
        }
        if (decoded is List &&
            decoded.length == 6 &&
            decoded[1] is int &&
            [decoded[0], ...decoded.skip(2)].every((v) => v is String)) {
          data['scope'] = jsonEncode([decoded[0], ...decoded.skip(2)]);
          await AtomicJsonFile.write(file, data);
        }
      }
      return action(file, data);
    });
  }

  // Epoch is captured for in-flight authorization only. The persistent
  // preference/mailbox key is stable across same-account reauthentication.
  Future<
    ({
      String owner,
      int epoch,
      String area,
      String building,
      String floor,
      String room,
    })?
  >
  _scope() async {
    final auth = await AuthSessionPersistence.instance.read(
      CredentialSessionDomain.unified,
    );
    final owner = auth.account;
    if (!auth.active || owner == null || owner.trim().isEmpty) return null;
    final p = await SharedPreferences.getInstance();
    await p.reload();
    if (p.getString(DormElectricityService.roomOwnerKey) != owner) return null;
    final area = p.getString(DormElectricityService.keyAreaId);
    final building = p.getString(DormElectricityService.keyBuildingId);
    final floor = p.getString(DormElectricityService.keyFloorId);
    final room = p.getString(DormElectricityService.keyRoomId);
    if ([area, building, floor, room].any((s) => s == null || s.isEmpty)) {
      return null;
    }
    return (
      owner: owner,
      epoch: auth.epoch,
      area: area!,
      building: building!,
      floor: floor!,
      room: room!,
    );
  }

  String _key(
    ({
      String owner,
      int epoch,
      String area,
      String building,
      String floor,
      String room,
    })
    s,
  ) => jsonEncode([s.owner, s.area, s.building, s.floor, s.room]);

  // Called on explicit room replacement while foreground owns the config.
  // Disable old scope even if the user later switches back to the same room.
  Future<void> resetRoom() async {
    if (!available) return;
    try {
      await _locked((file, d) async {
        await AtomicJsonFile.write(file, <String, dynamic>{});
      });
      await _cancelScheduledTask();
    } catch (_) {
      AppLogger.instance.storage(LogLevel.warn, '后台采集配置清理失败');
    }
  }

  Future<bool> enabled() async {
    if (!available) return false;
    try {
      final s = await _scope();
      if (s == null || UnifiedAuthService.instance.verifiedAccount != s.owner) {
        return false;
      }
      return await _locked(
        (_, d) async => d['scope'] == _key(s) && d['enabled'] == true,
      );
    } catch (_) {
      return false;
    }
  }

  /// Shared ten-minute request spacing for foreground auto sampling and the
  /// periodic worker. Manual refreshes keep their existing behavior.
  Future<bool> tryAcquireAutoSamplingSlot() async {
    final s = await _scope();
    if (s == null || UnifiedAuthService.instance.verifiedAccount != s.owner) {
      return false;
    }
    final key = _key(s);
    final now = _now().millisecondsSinceEpoch;
    final result = await _locked((file, data) async {
      if (data['scope'] != key) {
        final cancelStaleTask = data['scope'] is String;
        await AtomicJsonFile.write(file, <String, dynamic>{
          'scope': key,
          'enabled': false,
          'token': now,
          'samples': <Object?>[],
          'attemptAt': now,
        });
        return (true, cancelStaleTask);
      }
      if (!available && data['enabled'] == true) {
        await AtomicJsonFile.write(file, <String, dynamic>{
          'scope': key,
          'enabled': false,
          'token': now,
          'samples': <Object?>[],
          'attemptAt': now,
        });
        return (true, true);
      }
      final last = data['attemptAt'];
      if (last is int && now - last < minAttemptInterval.inMilliseconds) {
        return (false, false);
      }
      data['attemptAt'] = now;
      await AtomicJsonFile.write(file, data);
      return (true, false);
    });
    if (result.$2) {
      await _cancelScheduledTask();
      if (available && await enabled()) await _registerPeriodicTask();
    }
    return result.$1;
  }

  Future<bool> setEnabled(bool enable) async {
    if (!available) return false;
    _watchAuthIdentity();
    final s = await _scope();
    if (s == null || UnifiedAuthService.instance.verifiedAccount != s.owner) {
      return false;
    }
    final key = _key(s);
    final token = _now().microsecondsSinceEpoch;
    await _locked((file, d) async {
      final same = d['scope'] == key;
      final next = <String, dynamic>{
        'scope': key,
        'enabled': enable,
        'token': token,
        'samples': same ? d['samples'] ?? [] : [],
        'attemptAt': same ? d['attemptAt'] : null,
      };
      await AtomicJsonFile.write(file, next);
    });
    try {
      if (enable) {
        await _registerPeriodicTask();
      } else {
        await _cancelScheduledTask();
      }
      return await enabled();
    } catch (error, stackTrace) {
      // A scheduler error is not a change in the persisted user intent.
      AppLogger.instance.storage(
        LogLevel.warn,
        '后台用电采集调度失败，保留用户设置',
        error: error,
        stackTrace: stackTrace,
      );
      return await enabled();
    }
  }

  /// Read-only mailbox for foreground history; repeated imports are deduped
  /// by the existing chronological history algorithm. No shared prefs writes.
  Future<List<({double kwh, DateTime at})>> samplesFor({
    required String owner,
    required String area,
    required String building,
    required String floor,
    required String room,
  }) async {
    if (!available) return const [];
    final s = await _scope();
    if (s == null ||
        s.owner != owner ||
        s.area != area ||
        s.building != building ||
        s.floor != floor ||
        s.room != room) {
      return const [];
    }
    return _locked((_, d) async {
      if (d['scope'] != _key(s)) return const <({double kwh, DateTime at})>[];
      final rows = d['samples'];
      if (rows is! List || rows.length > 3200) {
        return const <({double kwh, DateTime at})>[];
      }
      final result = <({double kwh, DateTime at})>[];
      for (final row in rows) {
        if (row is! List ||
            row.length != 2 ||
            row[0] is! int ||
            row[1] is! num) {
          continue;
        }
        final value = (row[1] as num).toDouble();
        final ms = row[0] as int;
        if (!value.isFinite ||
            value < 0 ||
            ms < 0 ||
            ms > _now().millisecondsSinceEpoch) {
          continue;
        }
        result.add((kwh: value, at: DateTime.fromMillisecondsSinceEpoch(ms)));
      }
      result.sort((a, b) => a.at.compareTo(b.at));
      return result;
    });
  }

  @visibleForTesting
  static double? parseBalance(String body, String room) {
    try {
      final root = jsonDecode(body);
      if (root is! Map || root['code'].toString() != '200') return null;
      final data = root['data'];
      if (data is! Map || data['balance_list'] is! List) return null;
      for (final item in data['balance_list'] as List) {
        if (item is! Map || item['id'].toString() != room) continue;
        final v = double.tryParse(item['balance'].toString());
        return v != null && v.isFinite && v >= 0 ? v : null;
      }
    } catch (_) {}
    return null;
  }

  bool _skip(String reason) {
    AppLogger.instance.network(LogLevel.warn, '寝室后台采样本轮跳过：$reason');
    return true;
  }

  Future<bool> run() async {
    BackgroundLoginClaim? claim;
    HeadlessEpay100Gateway? gateway;
    try {
      if (!available) {
        await _reconcileSchedule();
        return true;
      }
      final s = await _scope();
      if (s == null) {
        await _reconcileSchedule();
        return true;
      }
      final key = _key(s);
      final token = await _locked(
        (_, d) async =>
            d['scope'] == key && d['enabled'] == true ? d['token'] : null,
      );
      if (token is! int) {
        await _reconcileSchedule();
        return true;
      }
      final tryClaim = debugTryClaim ?? BackgroundSessionGate.instance.tryClaim;
      claim = await tryClaim();
      if (claim == null) return _skip('认证协调锁不可用');
      final activeClaim = claim;
      final stopAt = _now().add(const Duration(seconds: 75));
      final shouldYield =
          debugShouldYield ?? BackgroundSessionGate.instance.shouldYield;
      Future<bool> allowed() async {
        if (!_now().isBefore(stopAt) || await shouldYield(activeClaim)) {
          return false;
        }
        if (await _scope() != s) return false;
        return _locked(
          (_, d) async =>
              d['scope'] == key && d['enabled'] == true && d['token'] == token,
        );
      }

      if (!await allowed()) return true;
      final attempt = await _locked((file, d) async {
        if (d['scope'] != key || d['enabled'] != true || d['token'] != token) {
          return false;
        }
        final now = _now().millisecondsSinceEpoch;
        final last = d['attemptAt'];
        if (last is int && now - last < minAttemptInterval.inMilliseconds) {
          return false;
        }
        d['attemptAt'] = now;
        await AtomicJsonFile.write(file, d);
        return true;
      });
      if (!attempt || !await allowed()) return _skip('采样节流或会话变化');
      final auth = UnifiedAuthService.instance;
      await auth.restoreSession(
        syncWebViewCookies: false,
        clearIfInactive: true,
      );
      if (auth.verifiedAccount != s.owner || !await allowed()) {
        return _skip('认证会话不可用');
      }
      // Only this secondary isolate's gateway. Guard checkpoints are
      // cooperative, not a guarantee that an already issued network request cancels.
      final arguments = <String, String>{
        'adapter_id': DormElectricityService.defaultAdapterId,
        'L1_area_id': s.area,
        'L2_building_id': s.building,
        'L3_floor_id': s.floor,
        'L4_room_id': s.room,
      };
      final testFetch = debugFetchBalance;
      late final String body;
      if (testFetch != null) {
        body = await testFetch(arguments);
      } else {
        gateway = Epay100Gateway.instance as HeadlessEpay100Gateway;
        gateway.backgroundUsageGuard = allowed;
        body = await gateway.call('app.electric.getRoomBalance', arguments);
      }
      final value = parseBalance(body, s.room);
      if (value == null) return _skip('余额响应无有效读数');
      if (!await allowed()) return _skip('提交前会话变化');
      final at = _now().millisecondsSinceEpoch;
      final committed = await AuthSessionPersistence.instance.withCurrentSession<bool>(
        CredentialSessionDomain.unified,
        account: s.owner,
        expectedEpoch: s.epoch,
        action: () async {
          // Local commit only; no auth or network calls under auth lock.
          return _locked((file, d) async {
            if (d['scope'] != key ||
                d['enabled'] != true ||
                d['token'] != token) {
              return false;
            }
            final p = await SharedPreferences.getInstance();
            await p.reload();
            if (p.getString(DormElectricityService.roomOwnerKey) != s.owner ||
                p.getString(DormElectricityService.keyAreaId) != s.area ||
                p.getString(DormElectricityService.keyBuildingId) !=
                    s.building ||
                p.getString(DormElectricityService.keyFloorId) != s.floor ||
                p.getString(DormElectricityService.keyRoomId) != s.room) {
              return false;
            }
            final rows =
                (d['samples'] is List ? d['samples'] as List : const [])
                    .where(
                      (r) =>
                          r is List &&
                          r.length == 2 &&
                          r[0] is int &&
                          (r[0] as int) >=
                              at - const Duration(days: 31).inMilliseconds &&
                          (r[0] as int) < at,
                    )
                    .toList();
            rows.add([at, value]);
            if (rows.length > 3100) rows.removeRange(0, rows.length - 3100);
            d['samples'] = rows;
            await AtomicJsonFile.write(file, d);
            // 同步更新电费缓存与时间戳，供 8h 低电预警与桌面小组件直接读取。
            await p.setDouble(DormElectricityService.keyElectricity, value);
            await p.setInt(DormElectricityService.keyElectricityUpdatedAt, at);
            return true;
          });
        },
      );
      if (committed != true) return _skip('提交时配置或会话变化');
      AppLogger.instance.network(LogLevel.info, '寝室后台采样成功');
      return true;
    } catch (error) {
      // Log the exception type only: messages may include private RPC data.
      return _skip('执行异常：${error.runtimeType}');
    } finally {
      try {
        if (gateway != null) {
          try {
            await gateway.invalidate();
          } catch (error, stackTrace) {
            AppLogger.instance.network(
              LogLevel.warn,
              '后台用电采集 WebView 清理失败',
              error: error,
              stackTrace: stackTrace,
            );
          } finally {
            gateway.backgroundUsageGuard = null;
          }
        }
      } finally {
        if (claim != null) {
          final release =
              debugRelease ?? BackgroundSessionGate.instance.release;
          await release(claim);
        }
      }
    }
  }
}
