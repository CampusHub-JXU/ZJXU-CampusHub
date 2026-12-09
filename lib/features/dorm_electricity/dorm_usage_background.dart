import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
import 'dorm_usage_history.dart';

const dormUsageCollect = 'dormUsageCollectV3_15m';

typedef _SamplingRoom = ({
  String owner,
  String area,
  String building,
  String floor,
  String room,
});

/// Background sampling for saved rooms, on by default. Never automatically recover credentials or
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
  int? _observedAuthRevision;
  DateTime _now() => (debugNow ?? DateTime.now)();

  void _watchAuthIdentity() {
    if (_authListenerRegistered) return;
    final auth = UnifiedAuthService.instance;
    _observedAuthRevision = auth.sessionRevision;
    auth.addListener(_onAuthIdentityChanged);
    _authListenerRegistered = true;
  }

  void _onAuthIdentityChanged() {
    final auth = UnifiedAuthService.instance;
    if (auth.sessionRevision == _observedAuthRevision) return;
    _observedAuthRevision = auth.sessionRevision;
    if (auth.verifiedAccount != null) unawaited(ensureScheduled());
  }

  Future<void> _registerPeriodicTask() async {
    final override = debugRegisterTask;
    if (override != null) return override();
    await BackgroundTaskService.instance.ensureMaintenanceScheduled();
  }

  Future<void> _cancelScheduledTask() async {
    final override = debugCancelTask;
    if (override != null) return override();
    await BackgroundTaskService.instance.cancelTask(dormUsageCollect);
  }

  /// The shared maintenance task remains installed during logout and opt-out.
  Future<void> ensureScheduled() async {
    if (!available) return;
    _watchAuthIdentity();
    try {
      if (await enabled()) await _registerPeriodicTask();
    } catch (error, stackTrace) {
      AppLogger.instance.storage(
        LogLevel.warn,
        '后台用电采集调度失败，保留用户设置',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  @visibleForTesting
  void debugReset() {
    if (_authListenerRegistered) {
      UnifiedAuthService.instance.removeListener(_onAuthIdentityChanged);
    }
    _authListenerRegistered = false;
    _observedAuthRevision = null;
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

  Future<T> _locked<T>(Future<T> Function(File, Map<String, dynamic>) action) =>
      _withRoomLock(() async {
        final file = await _io.file();
        final data = await _io.read<Map<String, dynamic>>(
          file,
          absent: <String, dynamic>{},
          decode: (raw) => raw as Map<String, dynamic>,
          onCorrupt: (error, stackTrace) =>
              Error.throwWithStackTrace(error, stackTrace),
        );
        final oldKey = data['scope'];
        if (oldKey is String) {
          final ids = jsonDecode(oldKey);
          if (ids is List && ids.length == 6 && ids[1] is int) ids.removeAt(1);
          if (ids is! List ||
              ids.length != 5 ||
              ids.any((id) => id is! String)) {
            throw const FormatException('Invalid dorm sampling scope');
          }
          // Import the legacy single-room mailbox, leaving the epoch out of its key.
          final entries = <String, dynamic>{
            jsonEncode(ids): {
              'enabled': data['enabled'],
              'token': data['token'],
              'samples': data['samples'],
            },
          };
          await AtomicJsonFile.write(file, entries);
          return action(file, entries);
        }
        return action(file, data);
      });

  Future<T> _withRoomLock<T>(Future<T> Function() action) async {
    final lock = AuthFileLock(
      lockFile: await _io.siblingFile('dorm_usage_background_v3.lock'),
      acquireTimeout: const Duration(seconds: 3),
    );
    return lock.withLock(action);
  }

  // The worker publishes its balance cache under the same lock as room edits.
  Future<void> withRoomConfigMutation(Future<void> Function() action) =>
      available ? _withRoomLock(action) : action();

  Future<_SamplingRoom?> _configuredRoom(String owner) async {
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
      area: area!,
      building: building!,
      floor: floor!,
      room: room!,
    );
  }

  String _key(_SamplingRoom room) =>
      jsonEncode([room.owner, room.area, room.building, room.floor, room.room]);

  Map<String, dynamic>? _entry(Map<String, dynamic> data, String key) =>
      data[key] as Map<String, dynamic>?;

  // A missing choice opts in; an explicit pause remains scoped to its room.
  bool _isEnabled(Map<String, dynamic>? entry) => entry?['enabled'] != false;

  Future<bool> enabled() async {
    if (!available) return false;
    final auth = UnifiedAuthService.instance;
    final owner = auth.verifiedAccount;
    final revision = auth.sessionRevision;
    if (owner == null) return false;
    return _locked((_, data) async {
      final room = await _configuredRoom(owner);
      return room != null &&
          auth.verifiedAccount == owner &&
          auth.sessionRevision == revision &&
          _isEnabled(_entry(data, _key(room)));
    });
  }

  Future<bool> setEnabled(bool enable) async {
    if (!available) return false;
    _watchAuthIdentity();
    final auth = UnifiedAuthService.instance;
    final owner = auth.verifiedAccount;
    final revision = auth.sessionRevision;
    if (owner == null) return false;
    final room = await _configuredRoom(owner);
    if (room == null) return false;
    final applied = await _locked((file, data) async {
      if (await _configuredRoom(owner) != room ||
          auth.verifiedAccount != owner ||
          auth.sessionRevision != revision) {
        return false;
      }
      final key = _key(room);
      final previous = _entry(data, key);
      if (previous?['enabled'] == enable) return true;
      data[key] = <String, dynamic>{
        ...?previous,
        'enabled': enable,
        'token': (previous?['token'] as int? ?? 0) + 1,
      };
      await AtomicJsonFile.write(file, data);
      return true;
    });
    if (applied && enable) await ensureScheduled();
    return applied && enable;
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
    final auth = UnifiedAuthService.instance;
    if (!available || auth.verifiedAccount != owner) return const [];
    final revision = auth.sessionRevision;
    final target = (
      owner: owner,
      area: area,
      building: building,
      floor: floor,
      room: room,
    );
    return _locked((_, data) async {
      if (await _configuredRoom(owner) != target ||
          auth.verifiedAccount != owner ||
          auth.sessionRevision != revision) {
        return const <({double kwh, DateTime at})>[];
      }
      final rows = _entry(data, _key(target))?['samples'];
      if (rows is! List || rows.length > DormUsageHistory.maxPoints) {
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
      return DormElectricityService.parseRoomBalance(root['data'], room);
    } on FormatException {
      return null;
    }
  }

  bool _skip(String reason, {LogLevel level = LogLevel.debug}) {
    AppLogger.instance.network(level, '寝室后台采样本轮未记录：$reason');
    return true;
  }

  Future<bool> run({bool onAuthenticatedHost = false}) async {
    BackgroundLoginClaim? claim;
    HeadlessEpay100Gateway? gateway;
    final auth = UnifiedAuthService.instance;
    final hostRevision = auth.sessionRevision;
    final sessions = AuthSessionPersistence.instance;
    const domain = CredentialSessionDomain.unified;
    try {
      if (!available) {
        if (!onAuthenticatedHost) await _cancelScheduledTask();
        return true;
      }
      final session = await sessions.read(domain);
      final owner = session.account;
      if (!session.active || owner == null) return _skip('统一认证会话未就绪');
      final room = await _configuredRoom(owner);
      if (room == null) return _skip('当前账号未确认采样寝室');
      final key = _key(room);
      int? enabledToken(Map<String, dynamic> data) {
        final entry = _entry(data, key);
        if (!_isEnabled(entry)) return null;
        return entry?['token'] as int? ?? 0;
      }

      final token = await _locked((_, data) async => enabledToken(data));
      if (token == null) return true;
      if (!onAuthenticatedHost) {
        final tryClaim =
            debugTryClaim ?? BackgroundSessionGate.instance.tryClaim;
        claim = await tryClaim();
        if (claim == null) return _skip('后台会话协调锁不可用');
      }
      final stopAt = _now().add(const Duration(seconds: 75));
      final shouldYield =
          debugShouldYield ?? BackgroundSessionGate.instance.shouldYield;
      Future<bool> allowed() async {
        if (!_now().isBefore(stopAt)) return false;
        if (onAuthenticatedHost) {
          if (!BackgroundSessionGate.instance.isForegroundHost ||
              auth.sessionRevision != hostRevision ||
              auth.verifiedAccount != owner) {
            return false;
          }
        } else if (await shouldYield(claim!)) {
          return false;
        }
        final current = await sessions.read(domain);
        if (!current.active ||
            current.account != owner ||
            current.epoch != session.epoch) {
          return false;
        }
        return _locked(
          (_, data) async =>
              enabledToken(data) == token &&
              await _configuredRoom(owner) == room,
        );
      }

      if (!await allowed()) return _skip('采样开始前配置或会话已变化');
      final attempt = await _locked((file, data) async {
        if (enabledToken(data) != token) return false;
        final entry = data.putIfAbsent(
          key,
          () => <String, dynamic>{},
        ) as Map<String, dynamic>;
        final now = _now().millisecondsSinceEpoch;
        final last = entry['attemptAt'];
        final spacing = onAuthenticatedHost ? interval : minAttemptInterval;
        if (entry['attemptEpoch'] == session.epoch &&
            last is int &&
            now >= last &&
            now - last < spacing.inMilliseconds) {
          return false;
        }
        entry['attemptAt'] = now;
        entry['attemptEpoch'] = session.epoch;
        await AtomicJsonFile.write(file, data);
        return true;
      });
      if (!attempt) return _skip('采样间隔未到或设置已变化');
      if (!await allowed()) return _skip('请求前配置或会话已变化');
      if (!onAuthenticatedHost) {
        await auth.restoreSession(
          syncWebViewCookies: false,
          clearIfInactive: true,
        );
      }
      if (auth.verifiedAccount != owner || !await allowed()) {
        return _skip('统一认证会话不可用');
      }
      // Only this secondary isolate's gateway. Guard checkpoints are
      // cooperative, not a guarantee that an already issued network request cancels.
      final arguments = <String, String>{
        'adapter_id': DormElectricityService.defaultAdapterId,
        'L1_area_id': room.area,
        'L2_building_id': room.building,
        'L3_floor_id': room.floor,
        'L4_room_id': room.room,
      };
      final testFetch = debugFetchBalance;
      late final String body;
      if (testFetch != null) {
        body = await testFetch(arguments);
      } else if (onAuthenticatedHost) {
        // Reuse the live host gateway. Never invalidate its WebView/cookies or
        // install a background-isolate guard over another host request.
        body = await Epay100Gateway.instance.call(
          'app.electric.getRoomBalance',
          arguments,
        );
      } else {
        gateway = Epay100Gateway.instance as HeadlessEpay100Gateway;
        gateway.backgroundUsageGuard = allowed;
        body = await gateway.call('app.electric.getRoomBalance', arguments);
      }
      final value = parseBalance(body, room.room);
      if (value == null) return _skip('余额响应无有效读数', level: LogLevel.warn);
      if (!await allowed()) return _skip('采样完成后配置或会话已变化');
      final at = _now().millisecondsSinceEpoch;
      final committed = await sessions.withCurrentSession<bool>(
        domain,
        account: owner,
        expectedEpoch: session.epoch,
        action: () async {
          // Local commit only; no auth or network calls under auth lock.
          return _locked((file, data) async {
            if (enabledToken(data) != token ||
                await _configuredRoom(owner) != room) {
              return false;
            }
            if (onAuthenticatedHost &&
                (!BackgroundSessionGate.instance.isForegroundHost ||
                    auth.sessionRevision != hostRevision ||
                    auth.verifiedAccount != owner)) {
              return false;
            }
            final entry = data.putIfAbsent(
              key,
              () => <String, dynamic>{},
            ) as Map<String, dynamic>;
            final rows =
                (entry['samples'] is List ? entry['samples'] as List : const [])
                    .where(
                      (r) =>
                          r is List &&
                          r.length == 2 &&
                          r[0] is int &&
                          (r[0] as int) >=
                              at - DormUsageHistory.retention.inMilliseconds &&
                          (r[0] as int) < at,
                    )
                    .toList();
            rows.add([at, value]);
            if (rows.length > DormUsageHistory.maxPoints) {
              rows.removeRange(0, rows.length - DormUsageHistory.maxPoints);
            }
            entry['samples'] = rows;
            await AtomicJsonFile.write(file, data);
            // 同步更新电费缓存与时间戳，供 8h 低电预警与桌面小组件直接读取。
            final prefs = await SharedPreferences.getInstance();
            await prefs.setDouble(DormElectricityService.keyElectricity, value);
            await prefs.setInt(
              DormElectricityService.keyElectricityUpdatedAt,
              at,
            );
            return true;
          });
        },
      );
      if (committed != true) return _skip('写入时配置或会话已变化');
      AppLogger.instance.network(LogLevel.info, '寝室后台采样成功');
      return true;
    } on EpaySessionUnavailableException {
      return _skip('一卡通会话不可用', level: LogLevel.warn);
    } on EpayGatewayException catch (error) {
      return _skip('一卡通请求失败（${error.runtimeType}）', level: LogLevel.warn);
    } catch (error) {
      return _skip('采样执行异常（${error.runtimeType}）', level: LogLevel.warn);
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
