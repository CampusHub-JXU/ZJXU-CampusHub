import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../core/academic/academic_exceptions.dart';
import '../../core/academic/exam_model.dart';
import '../../core/academic/zhengfang_query_post.dart';
import '../../core/auth/academic_auth_guard.dart';
import '../../core/auth/academic_request_identity.dart';
import '../../core/cache/private_cache_store.dart';
import '../../core/cache/private_owner_cache.dart';
import '../../core/network/network_epoch.dart';
import '../../core/network/dio_client.dart';
import '../../core/semester/term_repository.dart';
import '../../core/semester/schedule_term_context.dart';
import '../../core/system_surface/domain_event_bus.dart';

class ExamService {
  ExamService._();

  static final ExamService instance = ExamService._();

  /// 考试安排的自动刷新间隔。
  static const refreshWindow = Duration(minutes: 15);
  static const retentionWindow = Duration(days: 7);

  /// 单条原子 JSON envelope（owner + updatedAt + durable epoch + payload）。
  static const cacheKey = 'exam_private_cache_v1';

  /// 私有缓存内核（归属 / epoch / TTL / inflight / 条件落盘），与成绩共用。
  /// 缓存值始终按考试日期排序（恢复与抓取一致）。
  final PrivateOwnerCache<List<ExamEntry>> _cache =
      PrivateOwnerCache<List<ExamEntry>>(
        domain: CampusDomain.exam,
        store: SharedPreferencesPrivateCacheStore(cacheKey),
        refreshWindow: refreshWindow,
        retentionWindow: retentionWindow,
        encode: (exams) => exams.map((e) => e.toJson()).toList(),
        decode: _decodeEntries,
        currentScope: () => _currentTerm.key,
        // 旧多 key 无法原子证明数据归属。
        legacyKeys: const [
          'exam_cached_data',
          'exam_cached_at',
          'exam_cached_owner',
        ],
      );

  /// 测试注入：restore 读取持久 epoch 之后、获取同域锁之前的屏障。
  @visibleForTesting
  Future<void> Function()? get debugRestoreBarrier =>
      _cache.debugRestoreBarrier;

  @visibleForTesting
  set debugRestoreBarrier(Future<void> Function()? barrier) =>
      _cache.debugRestoreBarrier = barrier;

  DateTime? get updatedAt => _cache.updatedAt;

  bool get isCacheFresh => _cache.isFresh;

  bool get isStale => _cache.isStale;

  /// 只向当前已验证账号展示当前学期、保留期内已提交的考试。
  List<ExamEntry>? get cachedExams => _cache.cached;

  ExamEntry? get nextExam {
    final exams = cachedExams;
    if (exams == null) return null;
    for (final exam in exams) {
      if (exam.hasDate && !exam.isPast) return exam;
    }
    return null;
  }

  /// Restore exam cache from disk for the current explicit student identity.
  Future<bool> restoreCache() async {
    final restored = await _cache.restore(
      prepareScope: (owner) async {
        await TermRepository.instance.resolve(
          studentId: owner,
          allowNetwork: false,
        );
      },
    );
    // 恢复成功后广播考试域变更，已打开的课表等消费方可重算叠加考试块。
    if (restored) {
      DomainEventBus.instance.publish(CampusDomain.exam);
    }
    return restored;
  }

  /// Fetch exams from network, with cache-first strategy.
  ///
  /// 必须已登录教务；显式 [studentId] 若提供，必须与当前登录身份一致。
  Future<List<ExamEntry>> fetchExams({
    String? studentId,
    bool forceRefresh = false,
    bool scheduled = false,
  }) async {
    final current = currentAcademicIdentity.owner;
    if (current == null) throw const ExamAuthExpiredException();
    final provided = studentId?.trim();
    if (studentId != null && (provided == null || provided.isEmpty)) {
      throw const ExamRequestException('未获取到学号，请先登录教务系统');
    }
    if (provided != null && provided != current) {
      throw const ExamRequestException('学号与当前登录身份不一致，请重新查询');
    }

    return _cache.load(
      owner: current,
      forceRefresh: forceRefresh,
      scheduled: scheduled,
      authExpired: () => const ExamAuthExpiredException(),
      identityChanged: () => const ExamRequestException('登录状态已变化，请重新查询'),
      prepareScope: () async {
        await TermRepository.instance.resolve(studentId: current);
      },
      fetch: _fetchExamsRemote,
    );
  }

  Future<PrivateCacheFetched<List<ExamEntry>>> _fetchExamsRemote(
    PrivateCacheRun run,
  ) async {
    await DioClient.instance.ensureInitialized();

    final academicYearAndTerm = run.scope!.split('-');
    final [academicYear, term] = academicYearAndTerm;
    final ts = DateTime.now().millisecondsSinceEpoch;

    try {
      final query = await postZhengfangQuery(
        path: '/kwgl/kscx_cxXsksxxIndex.html',
        gnmkdm: 'N358105',
        session: run.session,
        formBody:
            'xnm=$academicYear&xqm=$term&ksmcdmb_id=&kch=&kc=&ksrq='
            '&kkbm_id=&ksmc=&_search=false&nd=$ts'
            '&queryModel.showCount=100&queryModel.currentPage=1'
            '&queryModel.sortName=&queryModel.sortOrder=asc&time=0',
        authExpiredException: const ExamAuthExpiredException(),
        unexpectedResponseException: const ExamRequestException(
          '考试响应异常，保留上次成功数据',
        ),
      );
      run.acceptNetworkEpoch(query.networkEpoch);
      final exams =
          query.items
              .cast<Map<String, dynamic>>()
              .map(ExamEntry.fromJson)
              .toList()
            ..sort(_compareExams);
      return (value: exams, session: query.session);
    } on ExamAuthExpiredException {
      rethrow;
    } on AcademicAuthRecoveryPendingException {
      // 临时恢复失败交给前台调度退避；保留现有缓存，不触发强制登录 UI。
      rethrow;
    } on AcademicAuthExpiredException catch (e) {
      // 自动登录被暂停（连续身份失败）时透传该语义，供页面区分「需要手动登录」。
      throw ExamAuthExpiredException(
        automaticLoginPaused: e.automaticLoginPaused,
      );
    } on DioException catch (e) {
      if (NetworkEpochChanged.from(e) case final change?) throw change;
      throw ExamRequestException('获取考试信息失败：${e.message}');
    }
  }

  static ScheduleTermContext get _currentTerm =>
      TermRepository.instance.currentTerm();

  static int _compareExams(ExamEntry a, ExamEntry b) {
    if (!a.hasDate && !b.hasDate) return 0;
    if (!a.hasDate) return 1;
    if (!b.hasDate) return -1;
    return a.examDate!.compareTo(b.examDate!);
  }

  static List<ExamEntry>? _decodeEntries(Object? payload) {
    if (payload is! List) return null;
    try {
      return payload
          .cast<Map<String, dynamic>>()
          .map(ExamEntry.fromJson)
          .toList()
        ..sort(_compareExams);
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  void debugReset() => _cache.debugReset();
}

class ExamRequestException extends AcademicRequestException {
  const ExamRequestException(super.message);
}

class ExamAuthExpiredException extends ExamRequestException
    implements AcademicSessionExpired {
  const ExamAuthExpiredException({this.automaticLoginPaused = false})
    : super(academicSessionExpiredMessage);

  @override
  final bool automaticLoginPaused;
}
