import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'mandatory_update_policy.dart';

/// 持久化缓存快照。
class MandatoryUpdateCacheSnapshot {
  const MandatoryUpdateCacheSnapshot({
    this.policy,
    this.fetchedAt,
    this.blockedVersionCode,
  });

  final MandatoryUpdatePolicy? policy;
  final DateTime? fetchedAt;

  /// 已确认触发强更的本机 `versionCode`；一旦落盘，断网启动仍保持拦截，
  /// 直到应用升级到更高 `versionCode` 或在线拿到放行策略。
  final int? blockedVersionCode;
}

/// 强制更新策略与阻断锁存的本地持久化存储（SharedPreferences，主引擎与后台
/// isolate 通过 `reload()` 共享一致视图）。
class MandatoryUpdateStore {
  MandatoryUpdateStore({Future<SharedPreferences> Function()? prefsProvider})
    : _prefsProvider = prefsProvider ?? SharedPreferences.getInstance;

  static const String policyJsonKey = 'mandatory_update_policy_json_v1';
  static const String fetchedAtMsKey = 'mandatory_update_fetched_at_ms_v1';
  static const String blockedVersionCodeKey =
      'mandatory_update_blocked_version_code_v1';

  final Future<SharedPreferences> Function() _prefsProvider;

  Future<MandatoryUpdateCacheSnapshot> load({bool forceReload = false}) async {
    final prefs = await _prefsProvider();
    if (forceReload) {
      try {
        await prefs.reload();
      } catch (_) {
        // 单元测试内存 mock 等环境忽略 reload 异常。
      }
    }

    MandatoryUpdatePolicy? policy;
    final rawPolicy = prefs.getString(policyJsonKey);
    if (rawPolicy != null && rawPolicy.trim().isNotEmpty) {
      try {
        policy = MandatoryUpdatePolicy.tryFromJson(jsonDecode(rawPolicy));
      } catch (_) {
        policy = null;
      }
    }

    final fetchedAtMs = prefs.getInt(fetchedAtMsKey);
    final fetchedAt = fetchedAtMs != null && fetchedAtMs > 0
        ? DateTime.fromMillisecondsSinceEpoch(fetchedAtMs, isUtc: true)
        : null;

    final blockedVersionCode = prefs.getInt(blockedVersionCodeKey);
    return MandatoryUpdateCacheSnapshot(
      policy: policy,
      fetchedAt: fetchedAt,
      blockedVersionCode: blockedVersionCode,
    );
  }

  Future<void> savePolicy(
    MandatoryUpdatePolicy policy, {
    required DateTime fetchedAt,
    required bool blockedForCurrentVersion,
    required int currentVersionCode,
  }) async {
    final prefs = await _prefsProvider();
    await prefs.setString(policyJsonKey, jsonEncode(policy.toJson()));
    await prefs.setInt(
      fetchedAtMsKey,
      fetchedAt.toUtc().millisecondsSinceEpoch,
    );
    if (blockedForCurrentVersion && currentVersionCode > 0) {
      await prefs.setInt(blockedVersionCodeKey, currentVersionCode);
    } else {
      await prefs.remove(blockedVersionCodeKey);
    }
  }

  Future<void> clearBlockedLatch() async {
    final prefs = await _prefsProvider();
    await prefs.remove(blockedVersionCodeKey);
  }
}
