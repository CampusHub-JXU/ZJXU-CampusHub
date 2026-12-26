import 'package:flutter/foundation.dart';

import '../../core/auth/academic_request_identity.dart';
import '../../core/cache/private_cache_store.dart';
import '../../core/cache/private_owner_cache.dart';
import '../../core/system_surface/domain_event_bus.dart';
import 'grades_service.dart';
import 'yiban_grade_gateway.dart';
import 'yiban_grades_model.dart';

/// 易班「我的成绩」班排名服务：按教务账号隔离缓存，独立于教务成绩缓存。
///
/// 教务成绩仍由 [GradesService] 拉取；本服务只持久化易班快照（班排名与
/// 学期百分比）。展示层通过 [YibanGradesSnapshot.applyToGrades] 合并副本，
/// 不把易班数据写进教务缓存，也避免易班暂不可用时阻断成绩加载。
class YibanGradeService {
  YibanGradeService._();

  static final YibanGradeService instance = YibanGradeService._();

  static const cacheKey = 'grades_yiban_private_cache_v1';
  static const refreshWindow = Duration(minutes: 15);
  static const retentionWindow = Duration(days: 7);

  final PrivateOwnerCache<YibanGradesSnapshot> _cache =
      PrivateOwnerCache<YibanGradesSnapshot>(
        domain: CampusDomain.grades,
        store: SharedPreferencesPrivateCacheStore(cacheKey),
        refreshWindow: refreshWindow,
        retentionWindow: retentionWindow,
        encode: (snapshot) => snapshot.toJson(),
        decode: YibanGradesSnapshot.fromJson,
      );

  YibanGradesSnapshot? get cached => _cache.cached;
  DateTime? get updatedAt => _cache.updatedAt;
  bool get isCacheFresh => _cache.isFresh;

  Future<bool> restoreCache() => _cache.restore();

  Future<YibanGradesSnapshot> fetchRanks({
    required String studentId,
    required List<YibanTermRef> terms,
    bool forceRefresh = false,
  }) async {
    final owner = studentId.trim();
    final current = currentAcademicIdentity.owner;
    if (current == null) throw const GradesAuthExpiredException();
    if (owner != current) {
      throw const GradesRequestException('学号与当前登录身份不一致，请重新查询');
    }
    if (terms.isEmpty) return YibanGradesSnapshot.empty;

    Future<YibanGradesSnapshot> load({required bool force}) => _cache.load(
      owner: owner,
      forceRefresh: force,
      authExpired: () => const GradesAuthExpiredException(),
      identityChanged: () => const GradesRequestException('登录状态已变化，请重新查询'),
      fetch: (run) async {
        final snapshot = await YibanGradeGateway.instance.fetch(terms);
        return (value: snapshot, session: run.session);
      },
    );

    var snapshot = await load(force: forceRefresh);
    if (!forceRefresh && !snapshot.coversAll(terms)) {
      snapshot = await load(force: true);
    }
    return snapshot;
  }

  @visibleForTesting
  void debugReset() {
    _cache.debugReset();
  }
}
