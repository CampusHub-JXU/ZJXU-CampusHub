import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../core/async/refresh_backoff.dart';
import '../../core/auth/academic_auth_guard.dart';
import '../../core/auth/zhengfang_auth.dart';
import '../../core/network/route_failure.dart';
import '../../core/network/refresh_failure_message.dart';
import '../../core/semester/term_repository.dart';
import '../../core/semester/semester_calendar.dart';
import '../../core/system_surface/domain_event_bus.dart';
import '../../core/academic/schedule_cache_snapshot.dart';
import '../../core/academic/schedule_change_rule.dart';
import '../../core/academic/schedule_date_override.dart';
import '../../core/academic/schedule_model.dart';
import '../../core/semester/schedule_term_context.dart';

import '../../core/academic/schedule_projection.dart';
import 'schedule_identity.dart';
import 'schedule_remote_source.dart';
import 'schedule_store.dart';

export '../../core/academic/schedule_change_rule.dart';

export 'schedule_remote_source.dart' hide ScheduleRemoteSource;

class ScheduleLoadResult {
  const ScheduleLoadResult({
    this.snapshot,
    this.message,
    this.requiresLogin = false,
    this.usedCache = false,
    this.didRefresh = false,
    this.effectiveTermContext,
    this.automaticLoginPaused = false,
    this.settledRevision,
  });

  final ScheduleCacheSnapshot? snapshot;
  final String? message;
  final bool requiresLogin;
  final bool usedCache;
  final bool didRefresh;

  /// 自动识别发生学期回退时，实际展示课表的学期上下文；
  /// null 表示与请求时的学期一致。
  final ScheduleTermContext? effectiveTermContext;

  /// 本次 require 登录是否由「自动登录已暂停」触发；仅影响未登录引导文案。
  final bool automaticLoginPaused;

  /// guard 恢复 / 自动登录后本次加载被证实为当前身份的 revision。
  ///
  /// null 表示本次未发生身份推进（沿用调用方请求开始时的 revision）。
  /// 调用方做后续 notify / 上一学期 fallback 时必须使用该值，不能用请求
  /// 开始时的旧 revision，否则合法恢复会被误判为身份已变化。
  final int? settledRevision;

  bool get hasData => snapshot?.hasData ?? false;
}

class ScheduleService {
  ScheduleService._();

  static final ScheduleService instance = ScheduleService._();

  static const refreshWindow = Duration(minutes: 15);
  static const _labRefreshWarning = '实验课表未能完整更新，请稍后刷新';
  final _remote = const ScheduleRemoteSource();
  final _store = ScheduleStore();
  final Map<String, Future<ScheduleLoadResult>> _inflightLoads = {};
  final _scheduleRetry = RefreshBackoff<ScheduleLoadResult>();
  final _changeRulesRetry = RefreshBackoff<ScheduleLoadResult>();

  int getCurrentWeek() {
    return SemesterCalendar.instance.weekForDate(DateTime.now());
  }

  ScheduleTermContext getCurrentTermContext([DateTime? now]) {
    return ScheduleTermContext.current(now);
  }

  String? get preferredStudentId {
    return _resolveStudentId();
  }

  Future<void> restoreCache() => _store.restore();

  ScheduleCacheSnapshot? preferredSnapshot({
    ScheduleTermContext? termContext,
    String? studentId,
  }) {
    final resolvedStudentId = _resolveStudentId(studentId);
    if (resolvedStudentId == null || resolvedStudentId.isEmpty) return null;
    final context = termContext ?? TermRepository.instance.currentTerm();
    return _store.read(resolvedStudentId, context);
  }

  /// Periodic current-term sync. A successful empty schedule is also fresh.
  Future<ScheduleLoadResult> refreshCurrentSchedule({DateTime? now}) {
    final at = now ?? DateTime.now();
    final context = TermRepository.instance.currentTerm(at);
    return _loadScheduleSnapshot(termContext: context, periodicAt: at);
  }

  Future<ScheduleLoadResult> loadScheduleSnapshot({
    ScheduleTermContext? termContext,
    String? studentId,
    bool forceRefresh = false,
  }) => _loadScheduleSnapshot(
    termContext: termContext,
    studentId: studentId,
    forceRefresh: forceRefresh,
  );

  Future<ScheduleLoadResult> _loadScheduleSnapshot({
    ScheduleTermContext? termContext,
    String? studentId,
    bool forceRefresh = false,
    DateTime? periodicAt,
  }) async {
    await _store.ensureRestored();

    // 身份是准入前提：无当前已登录身份（或显式学号与当前账号不符）一律
    // requiresLogin，零请求、零私有展示，绝不回退到旧学号快照。
    final identity = currentScheduleIdentity();
    if (identity == null) {
      return const ScheduleLoadResult(requiresLogin: true, message: '请先登录教务系统');
    }
    final requested = studentId?.trim();
    if (requested != null &&
        requested.isNotEmpty &&
        requested != identity.owner) {
      return const ScheduleLoadResult(
        requiresLogin: true,
        message: '学号与当前登录身份不一致，请重新登录',
      );
    }
    final owner = identity.owner;
    final revision = identity.revision;

    final autoResolveTerm = termContext == null;
    final ScheduleTermContext context;
    if (autoResolveTerm) {
      final resolution = await _resolveAutoTermContext(
        owner: owner,
        revision: revision,
      );
      if (resolution.identityChanged) return _identityChangedResult();
      context = resolution.context;
    } else {
      context = termContext;
    }
    if (!isScheduleIdentityCurrent(owner, revision)) {
      return _identityChangedResult();
    }

    final result = await _loadSnapshotForContext(
      studentId: owner,
      context: context,
      forceRefresh: forceRefresh,
      periodicAt: periodicAt,
      allowChangeRules: _canFetchChangeRulesFor(context),
      owner: owner,
      revision: revision,
    );
    // guard 恢复 / 自动登录成功会推进 revision；notify 与上一学期 fallback
    // 必须以本次已被验证的 settled revision 判定，而不是请求开始时的旧值，
    // 否则合法恢复会被当作身份变化而丢弃数据。
    final settledRevision = result.settledRevision ?? revision;
    if (result.didRefresh &&
        isScheduleIdentityCurrent(owner, settledRevision)) {
      DomainEventBus.instance.publish(CampusDomain.schedule);
    }

    // 未显式指定学期且当前学期没有课表数据（常见于新学期开学前），
    // 回退展示上一学期，避免假期里打开课表是一片空白。
    // 认证过期 / 身份失效时 result.requiresLogin 为真且不含快照，直接返回，
    // 不借上一学期缓存绕过隐私策略。
    //
    // 恢复预算：整次加载（当前学期 + 上一学期回退）至多一轮 guard/OCR。
    // 当前学期刷新已经用过 guard，因此回退**绝不**再经 `_loadSnapshotForContext`
    // 触发第二轮 guard/自动登录；回退只允许 owner + revision 核验过的本地缓存，
    // 或在缓存不可用时一次不带 guard 的原始查询，且明确失效时 fail closed。
    if (!autoResolveTerm ||
        result.requiresLogin ||
        (result.snapshot?.hasData ?? false)) {
      return result;
    }
    if (!isScheduleIdentityCurrent(owner, settledRevision)) {
      return _identityChangedResult();
    }
    final previousContext = context.previous();
    final fallback = await _loadPreviousTermFallback(
      studentId: owner,
      context: previousContext,
      owner: owner,
      revision: settledRevision,
    );
    if (fallback.snapshot?.hasData != true) {
      return result;
    }
    final requiresLogin = result.requiresLogin || fallback.requiresLogin;
    return ScheduleLoadResult(
      snapshot: fallback.snapshot,
      requiresLogin: requiresLogin,
      usedCache: true,
      didRefresh: fallback.didRefresh,
      effectiveTermContext: previousContext,
      automaticLoginPaused:
          result.automaticLoginPaused || fallback.automaticLoginPaused,
      settledRevision: fallback.settledRevision ?? settledRevision,
      message: requiresLogin
          ? '当前学期暂无课表，已显示上一学期课表，刷新需要重新登录教务'
          : '当前学期暂无课表，已显示上一学期课表',
    );
  }

  /// 自动识别当前学期：优先以教务系统解析结果为准，失败时按日期推算。
  ///
  /// term GET 明确命中认证过期时不把登录页当正常空数据，仅沿日期兜底，
  /// 把**唯一一次**恢复/自动登录机会留给主课表 POST 的 guard。
  Future<({ScheduleTermContext context, bool identityChanged})>
  _resolveAutoTermContext({
    required String owner,
    required int revision,
  }) async {
    try {
      final snapshot = await TermRepository.instance.resolve(studentId: owner);
      if (!isScheduleIdentityCurrent(owner, revision)) {
        return (context: getCurrentTermContext(), identityChanged: true);
      }
      if (snapshot.authExpired) {
        // 明确过期：只沿日期兜底，不把登录页解析成正常学期/空数据。
        return (context: getCurrentTermContext(), identityChanged: false);
      }
      if (snapshot.context != null) {
        return (context: snapshot.context!, identityChanged: false);
      }
    } catch (_) {
      // 解析失败时回退到日期推算。
    }
    if (!isScheduleIdentityCurrent(owner, revision)) {
      return (context: getCurrentTermContext(), identityChanged: true);
    }
    return (context: getCurrentTermContext(), identityChanged: false);
  }

  Future<ScheduleLoadResult> _loadSnapshotForContext({
    required String studentId,
    required ScheduleTermContext context,
    required bool forceRefresh,
    required DateTime? periodicAt,
    required bool allowChangeRules,
    required String owner,
    required int revision,
  }) async {
    if (!isScheduleIdentityCurrent(owner, revision) || owner != studentId) {
      return _identityChangedResult();
    }
    final cachedSnapshot =
        _store.readRemote(studentId, context) ??
        ScheduleCacheSnapshot.empty(studentId: studentId, termContext: context);

    // 升级前的缓存没有附表状态，允许首次打开时刷新，不要求手动清缓存。
    final shouldMigrateLabCache = cachedSnapshot.labScheduleSynced == null;
    final now = periodicAt ?? DateTime.now();
    final needsSchedule = periodicAt == null
        ? cachedSnapshot.needsScheduleRefresh(now)
        : cachedSnapshot.scheduleUpdatedAt == null ||
              cachedSnapshot.labScheduleSynced != true ||
              now.difference(cachedSnapshot.scheduleUpdatedAt!) >=
                  refreshWindow;
    final scheduleDue = forceRefresh || shouldMigrateLabCache || needsSchedule;
    final changeRulesDue =
        allowChangeRules &&
        (forceRefresh ||
            ((periodicAt == null ||
                    scheduleDue ||
                    cachedSnapshot.courses.isNotEmpty) &&
                cachedSnapshot.needsChangeRulesRefresh(
                  now,
                  maxAge: periodicAt == null
                      ? const Duration(days: 1)
                      : refreshWindow,
                )));
    if (!forceRefresh &&
        periodicAt == null &&
        !shouldMigrateLabCache &&
        cachedSnapshot.hasData &&
        !changeRulesDue) {
      return ScheduleLoadResult(
        snapshot: _store.project(cachedSnapshot),
        usedCache: true,
      );
    }

    final key = _inflightKeyFor(studentId, context, revision);
    final existing = _inflightLoads[key];
    if (existing != null) return existing;
    final scheduleFailure = forceRefresh || !scheduleDue
        ? null
        : _scheduleRetry.recentFailure(key, now);
    final rulesFailure = forceRefresh || !changeRulesDue
        ? null
        : _changeRulesRetry.recentFailure(key, now);
    if (scheduleFailure?.failure.requiresLogin == true) {
      return scheduleFailure!.failure;
    }
    if (rulesFailure?.failure.requiresLogin == true) {
      return rulesFailure!.failure;
    }
    final shouldRefreshSchedule = scheduleDue && scheduleFailure == null;
    final shouldRefreshChangeRules = changeRulesDue && rulesFailure == null;
    final needsRefresh = shouldRefreshSchedule || shouldRefreshChangeRules;

    if (!needsRefresh) {
      return ScheduleLoadResult(
        snapshot: cachedSnapshot.hasData
            ? _store.project(cachedSnapshot)
            : null,
        usedCache: cachedSnapshot.hasData,
        message: (scheduleFailure ?? rulesFailure)?.failure.message,
      );
    }

    // 只有当前已登录、且账号与请求一致时才刷新；否则不展示任何历史快照。
    final canRefresh =
        isScheduleIdentityCurrent(owner, revision) && owner == studentId;
    if (!canRefresh) {
      return _identityChangedResult();
    }

    return _loadOrJoin(key, () async {
      final result = await _refreshSnapshot(
        existingSnapshot: cachedSnapshot,
        studentId: studentId,
        termContext: context,
        refreshSchedule: shouldRefreshSchedule,
        refreshChangeRules: shouldRefreshChangeRules,
        allowChangeRules: allowChangeRules,
        owner: owner,
        revision: revision,
      );
      final settled = result.settledRevision ?? revision;
      if (isScheduleIdentityCurrent(owner, settled)) {
        final settledKey = _inflightKeyFor(studentId, context, settled);
        final snapshot = result.snapshot;
        if (shouldRefreshSchedule) {
          if (snapshot?.scheduleUpdatedAt != cachedSnapshot.scheduleUpdatedAt &&
              snapshot?.labScheduleSynced == true) {
            _scheduleRetry.succeeded(settledKey);
          } else {
            _scheduleRetry.failed(settledKey, result);
          }
        }
        if (shouldRefreshChangeRules &&
            (snapshot?.courses.isNotEmpty ??
                cachedSnapshot.courses.isNotEmpty)) {
          if (snapshot?.changeRulesUpdatedAt !=
                  cachedSnapshot.changeRulesUpdatedAt &&
              snapshot?.changeRulesUpdatedAt != null) {
            _changeRulesRetry.succeeded(settledKey);
          } else {
            _changeRulesRetry.failed(settledKey, result);
          }
        }
      }
      return result;
    });
  }

  /// 上一学期回退：在「整次加载至多一轮 guard/OCR」的预算内取回退数据。
  ///
  /// 与 [_loadSnapshotForContext] 不同，本方法**绝不**经
  /// [AcademicAuthGuard.guardRequest]，因此不会触发第二次会话恢复 / 静默
  /// 自动登录（OCR）：
  /// - 优先使用经 owner + revision 核验、且展示态确有数据的本地缓存；
  /// - 缓存无数据时才查一次主课表及有界分页附表，均不带 guard；
  /// - 原始查询命中认证失效 / 身份变化一律 fail closed：不展示、不落盘、
  ///   也**不**二次 `markLoggedOut`（当前学期主 POST 的 guard 已处理终态）。
  Future<ScheduleLoadResult> _loadPreviousTermFallback({
    required String studentId,
    required ScheduleTermContext context,
    required String owner,
    required int revision,
  }) async {
    if (!isScheduleIdentityCurrent(owner, revision) || owner != studentId) {
      return _identityChangedResult();
    }
    final cached = _store.read(studentId, context);
    if (cached != null && cached.hasData) {
      return ScheduleLoadResult(
        snapshot: cached,
        usedCache: true,
        settledRevision: revision,
      );
    }

    try {
      final (:courses, :labComplete) = await _remote.fetchWithoutRecovery(
        studentId: studentId,
        year: context.academicYear,
        term: context.term,
        revision: revision,
      );
      if (!isScheduleIdentityCurrent(owner, revision)) {
        return _identityChangedResult();
      }
      if (courses.isEmpty) {
        return const ScheduleLoadResult();
      }
      final snapshot = ScheduleCacheSnapshot(
        studentId: studentId,
        termContext: context,
        courses: courses,
        labScheduleSynced: labComplete,
        scheduleUpdatedAt: DateTime.now(),
      );
      final persisted = await _store.writeRemote(
        snapshot,
        owner: owner,
        revision: revision,
        beforeWrite: debugBeforePersistWrite,
      );
      if (!persisted) return _identityChangedResult();
      return ScheduleLoadResult(
        snapshot: _store.project(snapshot),
        message: labComplete ? null : _labRefreshWarning,
        didRefresh: true,
        settledRevision: revision,
      );
    } on ScheduleAuthExpiredException {
      // 回退查询明确认证失效：fail closed，不展示、不落盘、不二次登出。
      return const ScheduleLoadResult();
    } on ScheduleRequestException catch (error) {
      return ScheduleLoadResult(
        message: error.message,
        settledRevision: revision,
      );
    } on DioException catch (error) {
      final code = error.response?.statusCode;
      return ScheduleLoadResult(
        message: code == null ? '网络请求失败，请稍后重试' : '网络请求失败（状态码：$code）',
        settledRevision: revision,
      );
    } catch (_) {
      return const ScheduleLoadResult();
    }
  }

  Future<List<CourseEntry>> fetchSchedule(
    String studentId,
    int year,
    int term,
  ) async {
    return (await _remote.fetchSchedule(studentId, year, term)).courses;
  }

  Future<List<CourseChangeRule>> fetchCourseChangeRules(
    String studentId, {
    required ScheduleTermContext termContext,
  }) async {
    // 两个消息源都没有学期参数；历史学期直接禁止访问无作用域消息。
    if (!_canFetchChangeRulesFor(termContext)) return const [];
    return _remote.fetchCourseChangeRules(studentId);
  }

  List<CourseChangeNotice> buildCourseChangeNotices({
    required List<CourseEntry> courses,
    required List<CourseChangeRule> changeRules,
    required ScheduleTermContext termContext,
    DateTime? now,
  }) => projectCourseChangeNotices(
    courses: courses,
    changeRules: changeRules,
    termContext: termContext,
    currentTerm: TermRepository.instance.currentTerm(now),
    semesterStart: SemesterCalendar.instance.semesterStartDate.value,
  );

  @visibleForTesting
  Future<void> debugClearCache() async {
    _scheduleRetry.clear();
    _changeRulesRetry.clear();
    await _store.debugClear();
  }

  /// 测试注入：在整 map 写入落盘前调用，便于可控阻塞 / 失败注入。
  /// 仅用于测试；null 时走真实 `SharedPreferences`。
  @visibleForTesting
  static Future<void> Function()? debugBeforePersistWrite;

  /// 测试入口：直接驱动在途请求登记 / 清理逻辑（[_loadOrJoin]）。
  @visibleForTesting
  Future<ScheduleLoadResult> debugLoadOrJoin(
    String key,
    Future<ScheduleLoadResult> Function() loader,
  ) => _loadOrJoin(key, loader);

  @visibleForTesting
  void debugSetSnapshot(ScheduleCacheSnapshot snapshot) =>
      _store.debugSetSnapshot(snapshot);

  Future<ScheduleLoadResult> _loadOrJoin(
    String key,
    Future<ScheduleLoadResult> Function() loader,
  ) {
    final existing = _inflightLoads[key];
    if (existing != null) return existing;

    final future = loader();
    _inflightLoads[key] = future;
    // 清理必须同时监听成功与失败：只监听成功（或 `whenComplete` 返回一个无人
    // 监听的 Future）会在 loader 抛异常时留下未处理的 Future 异常。这里用带
    // onError 的 `then` 吞掉清理分支的异常，保证既不 unhandled，又总能清理登记。
    future.then<void>(
      (_) {
        // 只清理本次登记的 future，绝不删除随后登记的新 future。
        if (identical(_inflightLoads[key], future)) {
          _inflightLoads.remove(key);
        }
      },
      onError: (Object _) {
        if (identical(_inflightLoads[key], future)) {
          _inflightLoads.remove(key);
        }
      },
    );
    return future;
  }

  Future<ScheduleLoadResult> _refreshSnapshot({
    required ScheduleCacheSnapshot existingSnapshot,
    required String studentId,
    required ScheduleTermContext termContext,
    required bool refreshSchedule,
    required bool refreshChangeRules,
    required bool allowChangeRules,
    required String owner,
    required int revision,
  }) async {
    if (!isScheduleIdentityCurrent(owner, revision) || owner != studentId) {
      return _identityChangedResult();
    }

    var nextSnapshot = existingSnapshot;
    final hadCachedData =
        existingSnapshot.hasData || _store.project(existingSnapshot).hasData;
    var didRefresh = false;
    // 后续请求使用的期望 revision；guard 自动登录成功后会被刷新为 settled 值。
    var expectedRevision = revision;
    final warnings = <String>[];

    /// guard 恢复 / 自动登录可能已推进 revision 但随后请求失败；失败分支必须
    /// 先把 expectedRevision 与当前身份对齐，否则合法恢复会被误判为身份变化。
    /// 仅在同一 owner 且 revision 前进时对齐，绝不接受切号或回退。
    bool ownerStillCurrent() {
      final current = currentScheduleIdentity();
      if (current != null &&
          current.owner == owner &&
          current.revision > expectedRevision) {
        expectedRevision = current.revision;
      }
      return isScheduleIdentityCurrent(owner, expectedRevision);
    }

    if (refreshSchedule) {
      try {
        final settled = await _remote.fetchSchedule(
          studentId,
          termContext.academicYear,
          termContext.term,
        );
        if (!isScheduleIdentityCurrent(owner, settled.revision) ||
            owner != studentId) {
          return _identityChangedResult();
        }
        expectedRevision = settled.revision;
        if (!settled.labComplete) warnings.add(_labRefreshWarning);
        // 附表失败时不以部分数据覆盖已经取全的课表。
        if (settled.labComplete || existingSnapshot.labScheduleSynced != true) {
          nextSnapshot = nextSnapshot.copyWith(
            courses: settled.courses,
            scheduleUpdatedAt: DateTime.now(),
            labScheduleSynced: settled.labComplete,
          );
          didRefresh = true;
        }
      } on ScheduleAuthExpiredException catch (error) {
        // guard 内部终态已 markLoggedOut；此处不得二次标记，也绝不登出新账号。
        // 认证过期无法安全区分主动退出与安全 owner，保守隐藏旧课表。
        return ScheduleLoadResult(
          requiresLogin: true,
          automaticLoginPaused: error.automaticLoginPaused,
          message: RefreshFailureMessage.loginExpired,
        );
      } on ScheduleRequestException catch (error) {
        if (!ownerStillCurrent()) {
          return _identityChangedResult();
        }
        if (!hadCachedData) {
          return ScheduleLoadResult(
            message: error.message,
            settledRevision: expectedRevision,
          );
        }
        warnings.add(
          '${RefreshFailureMessage.from(error, fallback: '课表刷新失败')}，显示的是缓存数据',
        );
      } on RouteFailure catch (failure) {
        if (!ownerStillCurrent()) return _identityChangedResult();
        if (!hadCachedData) {
          return ScheduleLoadResult(
            message: failure.reason.message,
            settledRevision: expectedRevision,
          );
        }
        warnings.add(
          '${RefreshFailureMessage.from(failure, fallback: '课表刷新失败')}，显示的是缓存数据',
        );
      } on DioException catch (error) {
        if (!ownerStillCurrent()) {
          return _identityChangedResult();
        }
        if (!hadCachedData) {
          final code = error.response?.statusCode;
          return ScheduleLoadResult(
            message: RefreshFailureMessage.from(
              error,
              fallback: code == null ? '网络请求失败，请稍后重试' : '网络请求失败（状态码：$code）',
            ),
            settledRevision: expectedRevision,
          );
        }
        warnings.add(
          '${RefreshFailureMessage.from(error, fallback: '课表刷新失败')}，显示的是缓存数据',
        );
      } catch (error) {
        if (!ownerStillCurrent()) {
          return _identityChangedResult();
        }
        if (!hadCachedData) {
          return ScheduleLoadResult(
            message: RefreshFailureMessage.from(
              error,
              fallback: '获取课表失败，请稍后重试',
            ),
            settledRevision: expectedRevision,
          );
        }
        warnings.add(
          '${RefreshFailureMessage.from(error, fallback: '课表刷新失败')}，显示的是缓存数据',
        );
      }
    }

    final shouldLoadChangeRules =
        allowChangeRules &&
        refreshChangeRules &&
        nextSnapshot.courses.isNotEmpty;
    if (shouldLoadChangeRules) {
      // 调课链路不走 guard。固定它自己的身份与持久 epoch；主课表 guard
      // 可能已合法恢复并推进 revision，但调课开始后再发生的同账号重登
      // 不能被旧 inbox/AreaThree 的失效响应追认为新会话过期。
      final rulesRevision = expectedRevision;
      final rulesEpoch = await ZhengfangAuth.instance
          .durableAcademicEpochOrUnknown();
      if (!isScheduleIdentityCurrent(owner, rulesRevision)) {
        return _identityChangedResult();
      }
      try {
        final fetchedRules = await fetchCourseChangeRules(
          studentId,
          termContext: termContext,
        );
        if (!isScheduleIdentityCurrent(owner, expectedRevision) ||
            owner != studentId) {
          return _identityChangedResult();
        }
        nextSnapshot = nextSnapshot.copyWith(
          changeRules: fetchedRules,
          changeRulesUpdatedAt: DateTime.now(),
          changeRulesCurrentScoped: true,
          changeRulesDateAware: true,
        );
        final notices = buildCourseChangeNotices(
          courses: nextSnapshot.courses,
          changeRules: fetchedRules,
          termContext: termContext,
        );
        final unappliedCount = notices
            .where((notice) => notice.isUnapplied)
            .length;
        if (unappliedCount > 0) {
          warnings.add('有$unappliedCount条调课提醒未在当前课表体现');
        }
        didRefresh = true;
      } on ScheduleAuthExpiredException catch (error) {
        if (!isScheduleIdentityCurrent(owner, rulesRevision)) {
          return _identityChangedResult();
        }
        // 仅本次调课发起时的身份/持久 epoch 可被条件撤销。期间同账号
        // 重登、换号或新 epoch 提交都不得被旧请求踢掉。
        await ZhengfangAuth.instance.revokeExpiredSessionIfCurrent(
          revision: rulesRevision,
          account: owner,
          expectedEpoch: rulesEpoch,
        );
        return ScheduleLoadResult(
          requiresLogin: true,
          automaticLoginPaused: error.automaticLoginPaused,
          message: RefreshFailureMessage.loginExpired,
        );
      } on ScheduleRequestException catch (error) {
        warnings.add(
          '${RefreshFailureMessage.from(error, fallback: '调课提醒刷新失败')}，继续使用缓存',
        );
      } on DioException catch (error) {
        warnings.add(
          '${RefreshFailureMessage.from(error, fallback: '调课提醒刷新失败')}，继续使用缓存',
        );
      } catch (error) {
        warnings.add(
          '${RefreshFailureMessage.from(error, fallback: '调课提醒刷新失败')}，继续使用缓存',
        );
      }
    }

    if (!isScheduleIdentityCurrent(owner, expectedRevision) ||
        owner != studentId) {
      return _identityChangedResult();
    }
    if (didRefresh) {
      final persisted = await _store.writeRemote(
        nextSnapshot,
        owner: owner,
        revision: expectedRevision,
        beforeWrite: debugBeforePersistWrite,
      );
      if (!persisted) return _identityChangedResult();
    }

    final visibleNextSnapshot = _store.project(nextSnapshot);
    final visibleExistingSnapshot = _store.project(existingSnapshot);
    final snapshot = visibleNextSnapshot.hasData
        ? visibleNextSnapshot
        : (visibleExistingSnapshot.hasData ? visibleExistingSnapshot : null);
    return ScheduleLoadResult(
      snapshot: snapshot,
      message: warnings.isEmpty ? null : warnings.join('，'),
      usedCache: hadCachedData,
      didRefresh: didRefresh,
      settledRevision: expectedRevision,
    );
  }

  /// Persist a local edit for the current verified account and requested term.
  Future<ScheduleCacheSnapshot?> saveDateOverride({
    required ScheduleTermContext termContext,
    required ScheduleDateOverride override,
  }) {
    if (override.termContext != null && override.termContext != termContext) {
      return Future.value();
    }
    return _editOverrides(termContext, (overrides) {
      overrides[override.sourceSignature] = override;
      return true;
    });
  }

  /// Revert a persisted local edit by ID within the account and term.
  Future<ScheduleCacheSnapshot?> revertDateOverride({
    required ScheduleTermContext termContext,
    required String overrideId,
  }) => _editOverrides(termContext, (overrides) {
    final previousSize = overrides.length;
    overrides.removeWhere((_, override) => override.id == overrideId);
    return overrides.length != previousSize;
  });

  /// Persist a locally added or edited custom course for the current account and term.
  Future<ScheduleCacheSnapshot?> saveCustomCourse({
    required ScheduleTermContext termContext,
    required CourseEntry course,
  }) {
    if (!course.isCustom) return Future.value();
    return _editCustomCourses(termContext, (courses) {
      courses[course.customId] = course;
      return true;
    });
  }

  /// Delete a persisted custom course by [customId] for the current account and term.
  Future<ScheduleCacheSnapshot?> deleteCustomCourse({
    required ScheduleTermContext termContext,
    required String customId,
  }) {
    if (customId.trim().isEmpty) return Future.value();
    return _editCustomCourses(termContext, (courses) {
      return courses.remove(customId) != null;
    });
  }

  Future<ScheduleCacheSnapshot?> _editCustomCourses(
    ScheduleTermContext term,
    bool Function(Map<String, CourseEntry>) edit,
  ) async {
    final identity = currentScheduleIdentity();
    if (identity == null) return null;
    await _store.ensureRestored();
    final edited = await _store.editCustomCourses(
      owner: identity.owner,
      revision: identity.revision,
      term: term,
      edit: edit,
      beforeWrite: debugBeforePersistWrite,
    );
    if (edited != null) {
      DomainEventBus.instance.publish(CampusDomain.schedule);
    }
    return edited;
  }

  Future<ScheduleCacheSnapshot?> _editOverrides(
    ScheduleTermContext term,
    bool Function(Map<String, ScheduleDateOverride>) edit,
  ) async {
    final identity = currentScheduleIdentity();
    if (identity == null) return null;
    await _store.ensureRestored();
    // 拆分后持久化串行链由 ScheduleStore 持有；课程提醒协调器依赖变更总线
    // 感知本地编辑，落盘成功后必须发布（等价于旧 _mutateSnapshotSerialized
    // 末尾的 notifyChanged）。
    final edited = await _store.editOverrides(
      owner: identity.owner,
      revision: identity.revision,
      term: term,
      edit: edit,
      beforeWrite: debugBeforePersistWrite,
    );
    if (edited != null) {
      DomainEventBus.instance.publish(CampusDomain.schedule);
    }
    return edited;
  }

  /// 身份 / 账号不一致时的统一结果：不展示任何历史快照、零副作用。
  ScheduleLoadResult _identityChangedResult() {
    return const ScheduleLoadResult(
      requiresLogin: true,
      message: '登录状态已变化，请重新登录',
    );
  }

  String? _resolveStudentId([String? studentId]) {
    final owner =
        currentScheduleIdentity()?.owner ??
        ZhengfangAuth.instance.retainedStudentId;
    if (owner == null || owner.isEmpty) return null;
    final explicit = studentId?.trim();
    if (explicit != null && explicit.isNotEmpty) {
      // 显式学号必须与当前/保留账号一致，绝不回退到其它账号的历史缓存。
      return explicit == owner ? explicit : null;
    }
    return owner;
  }

  /// 在途请求键：额外绑定 revision，同账号重登（revision 变化）也不 join。
  String _inflightKeyFor(
    String studentId,
    ScheduleTermContext termContext,
    int revision,
  ) {
    return '${scheduleScopeKey(studentId, termContext)}|r$revision';
  }

  bool _canFetchChangeRulesFor(ScheduleTermContext context) {
    final current = TermRepository.instance.currentTerm();
    return context == current;
  }
}
