import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter/widgets.dart';

import '../../../core/auth/zhengfang_auth.dart';
import '../../../core/semester/semester_calendar.dart';
import '../../../core/academic/effective_week_courses.dart';
import '../../../core/academic/exam_model.dart';
import '../../../core/academic/exam_schedule_block.dart';
import '../../../core/semester/term_repository.dart';
import '../../../core/system_surface/domain_event_bus.dart';
import '../../../core/academic/schedule_cache_snapshot.dart';
import '../../../core/academic/schedule_constants.dart';
import '../../../core/academic/schedule_date_override.dart';
import '../../../core/academic/schedule_model.dart';
import '../../../core/storage/app_preferences_store.dart';
import '../../../core/network/refresh_failure_message.dart';
import '../../../core/notification/feature_notification_inbox.dart';
import '../schedule_service.dart';
import '../../../core/semester/schedule_term_context.dart';
import '../schedule_week_view_model.dart';

typedef ScheduleExamEntriesProvider = List<ExamEntry>? Function(
  String studentId,
);
typedef ScheduleExamRefresher = Future<void> Function(String studentId);

typedef ScheduleSnapshotLoader = Future<ScheduleLoadResult> Function({
  ScheduleTermContext? termContext,
  String? studentId,
  bool forceRefresh,
});

class SchedulePageController extends ChangeNotifier {
  SchedulePageController({
    required this._loggedIn,
    String? studentId,
    this._examEntriesProvider,
    this._examRefresher,
    @visibleForTesting this._loader,
    @visibleForTesting ScheduleService? service,
  }) : _service = service ?? ScheduleService.instance,
       _termContext = ScheduleService.instance.getCurrentTermContext(),
       _displayWeek = ScheduleService.instance.getCurrentWeek() {
    _studentId = _loggedIn ? _normalizeStudentId(studentId) : null;
    _term = _termContext.term;
    if (_studentId != null) {
      _activeAuthRevision = ZhengfangAuth.instance.sessionRevision;
    }
    if (_examEntriesProvider != null) {
      DomainEventBus.instance
          .revision(CampusDomain.exam)
          .addListener(_handleExamDomainChanged);
    }
  }

  final ScheduleExamEntriesProvider? _examEntriesProvider;
  final ScheduleExamRefresher? _examRefresher;
  ScheduleViewMode _viewMode = ScheduleViewMode.week;
  int _selectedWeekday = DateTime.now().weekday;
  ScheduleViewMode get viewMode => _viewMode;
  int get selectedWeekday => _selectedWeekday;

  void setViewMode(ScheduleViewMode mode) {
    if (_viewMode == mode) return;
    _viewMode = mode;
    notifyListeners();
  }

  void setSelectedWeekday(int day) {
    RangeError.checkValueInInterval(day, 1, 7, 'day');
    if (_selectedWeekday == day) return;
    _selectedWeekday = day;
    notifyListeners();
  }

  bool get _isExamTerm =>
      activeTermContext == TermRepository.instance.currentTerm();

  void _handleExamDomainChanged() {
    if (_disposed) return;
    _weekViewModels.clear();
    notifyListeners();
  }

  Future<void> refreshExams() async {
    final refresh = _examRefresher;
    final owner = _verifiedOwner;
    if (_disposed || refresh == null || owner == null || !_isExamTerm) return;
    final epoch = _identityEpoch;
    final termEpoch = _viewTermEpoch;
    try {
      await refresh(owner);
    } catch (_) {
      // 考试刷新独立失败时保留本地投影，不影响课表加载。
      return;
    }
    if (_isCurrentView(epoch, termEpoch) && _isExamTerm) {
      _handleExamDomainChanged();
    }
  }

  final ScheduleSnapshotLoader? _loader;

  /// 特定日期课程编辑的持久化服务；测试可注入，生产走单例。
  final ScheduleService _service;

  bool _loggedIn;

  /// 当前**已验证**的教务身份（学号）；未登录或身份不可验证时为 null。
  /// 只有该身份自己的缓存/请求结果才允许展示。
  String? _studentId;

  /// 身份 revision：登录、登出、A→B 切换都会递增，用于丢弃迟到结果。
  int _identityEpoch = 0;
  bool _loading = false;
  String? _error;
  String? _infoMessage;
  List<CourseEntry> _courses = [];
  List<CourseChangeRule> _courseChangeRules = const [];

  /// 当前身份的特定日期课程编辑；随快照采纳同步，随身份切换清空。
  List<ScheduleDateOverride> _dateOverrides = const [];
  ScheduleTermContext _termContext;
  late int _term;
  int _displayWeek;
  DateTime? _scheduleUpdatedAt;

  /// 最近一次教务过期是否由「自动登录已暂停」触发；仅影响未登录引导文案。
  bool _automaticLoginPaused = false;

  /// 用户手动切换过学期后不再自动识别，避免覆盖用户的选择。
  bool _termOverridden = false;

  /// 手动切学期的视图代数：切换后递增，用于丢弃切换前发起的旧学期请求结果
  ///（含 finally 的 loading / 错误 / 提示写回），不阻断新学期的正常刷新。
  int _viewTermEpoch = 0;

  /// 最近一次**结束**的已验证会话（账号 + 该会话的控制器身份代数 + 该会话的
  /// auth `sessionRevision`）。
  ///
  /// 仅用于判定迟到的「自动登录已暂停」是否仍属于当前未登录引导：
  /// 只有发起自该会话的迟到结果才允许写回暂停提示。绑定 auth revision 是
  /// 为了覆盖「同账号成功重登」——此时 owner/身份代数不变，但旧会话的暂停
  /// 已不属于新会话的引导。登录成功或身份不可验证时清空，无法证明关联的
  /// 旧暂停一律保守丢弃。
  ({String owner, int epoch, int authRevision})? _loggedOutSession;

  /// 当前已验证会话对应的 auth `sessionRevision`（由 auth 通知与登录入口维护）。
  /// 同账号重登的通知即使身份 no-op 也会刷新它，使旧会话的暂停归属失效。
  int? _activeAuthRevision;

  final Map<int, ScheduleWeekViewModel> _weekViewModels = {};
  bool _showNonCurrentWeekCourses = true;
  int _nonCurrentVersion = 0;
  int _axisHeightVersion = 0;
  double _axisHeight = scheduleAxisHeightDefault;
  double get axisHeight => _axisHeight;
  Future<void> _preferenceWriteChain = Future<void>.value();
  bool _disposed = false;

  @override
  void dispose() {
    if (_examEntriesProvider != null) {
      DomainEventBus.instance
          .revision(CampusDomain.exam)
          .removeListener(_handleExamDomainChanged);
    }
    _disposed = true;
    super.dispose();
  }

  bool get loggedIn => _loggedIn;
  bool get loading => _loading;
  String? get error => _error;
  String? get infoMessage => _infoMessage;
  bool get automaticLoginPaused => _automaticLoginPaused;
  bool get showNonCurrentWeekCourses => _showNonCurrentWeekCourses;
  List<CourseEntry> get courses => _courses;
  List<ScheduleDateOverride> get dateOverrides =>
      List.unmodifiable(_dateOverrides);
  List<CourseChangeNotice> get courseChangeNotices =>
      ScheduleService.instance.buildCourseChangeNotices(
        courses: _courses,
        changeRules: _courseChangeRules,
        termContext: activeTermContext,
      );
  SharedPreferences? _changePrefs;

  String _digest(String value) => sha256.convert(utf8.encode(value)).toString();

  // 只保存已看过的调课内容摘要，不保存学号、教室或通知正文。
  String? get _seenKey {
    final owner = _verifiedOwner;
    return owner == null
        ? null
        : 'schedule.ack.${_digest(owner)}.${activeTermContext.key}';
  }

  String _changeId(CourseChangeNotice notice) =>
      _digest(jsonEncode(notice.rule.toJson()));

  bool isChangeUnread(CourseChangeNotice notice) {
    final key = _seenKey;
    if (key == null || _changePrefs == null) return false;
    return !(_changePrefs!.getStringList(key)?.contains(_changeId(notice)) ??
        false);
  }

  bool get hasUnreadChanges =>
      _courseChangeRules.isNotEmpty && courseChangeNotices.any(isChangeUnread);

  // 弹层打开时固定账号和学期，旧弹层不能确认新账号的提醒。
  Future<void> Function(CourseChangeNotice) changeAcknowledger() {
    final key = _seenKey;
    return (notice) => _acknowledgeWithKey(key, [notice]);
  }

  /// 一键标为已读（同样固定弹层打开时的账号与学期）。
  Future<void> Function(Iterable<CourseChangeNotice>) changeAllAcknowledger() {
    final key = _seenKey;
    return (notices) => _acknowledgeWithKey(key, notices);
  }

  String _changeInboxId(CourseChangeNotice notice) =>
      'schedule_change:${_changeId(notice)}';

  Future<void> _syncChangesToInbox() async {
    if (_disposed || _changePrefs == null || _courseChangeRules.isEmpty) {
      return;
    }
    final notices = courseChangeNotices;
    if (notices.isEmpty) return;
    await FeatureNotificationInbox.instance.load();
    if (_disposed) return;
    final existingIds = {
      for (final item in FeatureNotificationInbox.instance.items.value) item.id,
    };
    for (final notice in notices) {
      if (!isChangeUnread(notice)) continue;
      final dedupeKey = _changeInboxId(notice);
      if (existingIds.contains(dedupeKey)) continue;
      final rule = notice.rule;
      final typeLabel = switch (rule.type) {
        CourseChangeType.reschedule => '调课',
        CourseChangeType.cancel => '停课',
        CourseChangeType.makeup => '补课',
      };
      final courseName = (rule.courseName ?? '').trim();
      final title = courseName.isEmpty
          ? typeLabel
          : '$typeLabel：$courseName';
      final raw = (notice.rawMessage ?? '').trim();
      final room = (rule.classroom ?? rule.originalClassroom ?? '').trim();
      final body = raw.isNotEmpty
          ? raw
          : room.isNotEmpty
          ? room
          : '点击查看详情';
      await FeatureNotificationInbox.instance.record(
        featureId: 'schedule_change',
        featureLabel: '调课提醒',
        title: title,
        body: body,
        routeName: 'schedule',
        dedupeKey: dedupeKey,
      );
      existingIds.add(dedupeKey);
    }
  }

  Future<void> _acknowledgeWithKey(
    String? key,
    Iterable<CourseChangeNotice> notices,
  ) {
    final noticeList = notices.toList();
    final task = _preferenceWriteChain.then((_) async {
      final prefs = _changePrefs;
      if (_disposed || key == null || key != _seenKey || prefs == null) {
        return;
      }
      final ids = {
        ...?prefs.getStringList(key),
        for (final notice in noticeList) _changeId(notice),
      };
      try {
        if (!await prefs.setStringList(key, ids.toList())) {
          throw StateError('调课提醒未保存');
        }
      } catch (_) {
        // SharedPreferences 先更新内存，落盘失败时不能让红点消失。
        await prefs.reload();
        rethrow;
      }
      for (final notice in noticeList) {
        unawaited(
          FeatureNotificationInbox.instance.markRead(_changeInboxId(notice)),
        );
      }
      if (!_disposed) notifyListeners();
    });
    _preferenceWriteChain = task.then<void>((_) {}, onError: (Object _) {});
    return task;
  }

  int get term => _term;
  int get displayWeek => _displayWeek;
  DateTime? get scheduleUpdatedAt => _scheduleUpdatedAt;
  int get currentWeek => SemesterCalendar.instance.weekForDate(DateTime.now());

  /// 今天是否还未开学（开学日之前）。
  bool get isBeforeSemesterStart =>
      SemesterCalendar.instance.isBeforeSemesterStart();

  /// 今天是否已超出本学期教学周范围。
  bool get isAfterSemesterEnd => SemesterCalendar.instance.isAfterSemesterEnd();

  /// 是否存在"本周"：未开学或学期已结束时不存在本周，
  /// 课表不应把假期里的今天映射到教学周上。
  bool get hasCurrentWeek => !isBeforeSemesterStart && !isAfterSemesterEnd;
  ScheduleTermContext get activeTermContext =>
      _termContext.copyWith(term: _term);

  /// 已验证身份（学号）；未登录时恒为 null。
  String? get _verifiedOwner =>
      _loggedIn ? _normalizeStudentId(_studentId) : null;

  static String? _normalizeStudentId(String? studentId) {
    final trimmed = studentId?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }

  /// 更新登录态与**已验证身份**（学号）。
  ///
  /// 身份变化（含 `isLoggedIn` 一直为 true 的 A→B 切换，以及任何登出）
  /// 都会立即清空旧身份的课程/调课/时间戳/周视图/错误/提示/暂停态，随后
  /// 只采纳新身份自己的本地缓存；[studentId] 为空表示身份不可验证，
  /// 不保留也不恢复任何私有课表。同身份重复调用是 no-op。
  void updateLoggedIn(bool loggedIn, {String? studentId}) {
    final nextStudentId = loggedIn ? _normalizeStudentId(studentId) : null;
    if (_loggedIn == loggedIn && _studentId == nextStudentId) {
      // 同账号成功重登会推进 auth sessionRevision（owner/身份不变）：即使
      // 状态 no-op 也要刷新会话归属，让旧会话的迟到暂停失效。
      if (loggedIn && nextStudentId != null) {
        _activeAuthRevision = ZhengfangAuth.instance.sessionRevision;
      }
      return;
    }

    final previousOwner = _verifiedOwner;
    final previousEpoch = _identityEpoch;

    _loggedIn = loggedIn;
    _studentId = nextStudentId;
    _identityEpoch++;
    _resetAccountScopedState();
    if (nextStudentId != null) {
      // 新会话开始：旧会话的迟到暂停不再属于当前引导。
      _activeAuthRevision = ZhengfangAuth.instance.sessionRevision;
      _loggedOutSession = null;
      _adoptCachedSnapshotFor(nextStudentId);
    } else if (!_loggedIn && previousOwner != null) {
      // 记录刚刚结束的会话（账号 + 身份代数 + auth revision），供迟到的
      // 暂停提示做归属判定。
      _loggedOutSession = (
        owner: previousOwner,
        epoch: previousEpoch,
        authRevision:
            _activeAuthRevision ?? ZhengfangAuth.instance.sessionRevision,
      );
      _activeAuthRevision = null;
    } else {
      // 身份不可验证或本就未登录：无法证明关联，保守清空。
      _loggedOutSession = null;
      _activeAuthRevision = null;
    }
    notifyListeners();
  }

  /// 被动会话过期（非用户主动登出）：保留当前课表缓存不清空，只把登录态置为
  /// false 并在顶部轻提示需要重新登录。
  void markSessionExpiredRetainingCache({String? message}) {
    final previousOwner = _verifiedOwner;
    final previousEpoch = _identityEpoch;
    _loggedIn = false;
    _weekViewModels.clear();
    _identityEpoch++;
    if (previousOwner != null) {
      _loggedOutSession = (
        owner: previousOwner,
        epoch: previousEpoch,
        authRevision:
            _activeAuthRevision ?? ZhengfangAuth.instance.sessionRevision,
      );
      _activeAuthRevision = null;
    }
    _loading = false;
    if (_courses.isNotEmpty) {
      _infoMessage = message ?? RefreshFailureMessage.loginExpired;
    }
    notifyListeners();
  }

  void restoreCachedSnapshot({String? fallbackStudentId}) {
    _resetAccountScopedState();
    final owner = _verifiedOwner ?? _normalizeStudentId(fallbackStudentId);
    if (owner != null) {
      _adoptCachedSnapshotFor(owner);
      if (!_loggedIn && _courses.isNotEmpty) {
        _infoMessage = RefreshFailureMessage.loginExpired;
      }
    }
    notifyListeners();
  }

  /// 两个偏好分别校验版本，任一项被修改不影响另一项恢复。
  ///
  /// 若加载途中用户已显式切换开关或控制器已释放，丢弃迟到的读盘结果。
  Future<void> loadDisplayPreferences() async {
    final version = _nonCurrentVersion;
    final heightVersion = _axisHeightVersion;
    final show = await AppPreferencesStore.instance
        .loadShowNonCurrentWeekCourses();
    final height = await AppPreferencesStore.instance.loadScheduleAxisHeight();
    final prefs = await SharedPreferences.getInstance();
    if (_disposed) return;
    var changed = _changePrefs == null && _courseChangeRules.isNotEmpty;
    _changePrefs = prefs;
    unawaited(_syncChangesToInbox());
    if (version == _nonCurrentVersion && _showNonCurrentWeekCourses != show) {
      _showNonCurrentWeekCourses = show;
      changed = true;
    }
    if (heightVersion == _axisHeightVersion && height != _axisHeight) {
      _axisHeight = height;
      _weekViewModels.clear();
      changed = true;
    }
    if (changed) notifyListeners();
  }

  Future<void> setAxisHeight(double value) {
    final next = clampScheduleAxisHeight(value);
    final previous = _axisHeight;
    final version = ++_axisHeightVersion;
    void apply(double height) {
      if (_axisHeight == height) return;
      _axisHeight = height;
      _weekViewModels.clear();
      if (!_disposed) notifyListeners();
    }

    apply(next);
    return _preferenceWriteChain = _preferenceWriteChain.then((_) async {
      if (version != _axisHeightVersion) return;
      try {
        await AppPreferencesStore.instance.saveScheduleAxisHeight(next);
      } catch (_) {
        if (!_disposed && version == _axisHeightVersion) apply(previous);
      }
    });
  }

  /// 切换并持久化「显示非本周课程」开关。
  ///
  /// 先乐观更新界面以保证点击即响应；串行化写盘并校验版本号，避免快速连点
  /// 时旧写盘覆盖最新选择。若持久化失败且无更新切换，回滚界面态。
  Future<void> setShowNonCurrentWeekCourses(bool value) {
    final previous = _showNonCurrentWeekCourses;
    final version = ++_nonCurrentVersion;
    if (previous != value) {
      _showNonCurrentWeekCourses = value;
      if (!_disposed) {
        notifyListeners();
      }
    }
    final task = _preferenceWriteChain.then((_) async {
      if (version != _nonCurrentVersion) return;
      try {
        await AppPreferencesStore.instance.saveShowNonCurrentWeekCourses(value);
      } catch (_) {
        if (!_disposed &&
            version == _nonCurrentVersion &&
            _showNonCurrentWeekCourses != previous) {
          _showNonCurrentWeekCourses = previous;
          notifyListeners();
        }
      }
    });
    _preferenceWriteChain = task.then<void>((_) {}, onError: (Object _) {});
    return task;
  }

  /// 采纳 [owner] 的本地缓存快照；调用方必须已清空旧身份数据。
  /// 身份不可验证时不读私有缓存，避免经旧 `lastStudentId` 复活他人课表。
  void _adoptCachedSnapshotFor(String owner) {
    final snapshot = ScheduleService.instance.preferredSnapshot(
      termContext: activeTermContext,
      studentId: owner,
    );
    if (snapshot == null || !snapshot.hasData) return;
    _applySnapshot(snapshot);
  }

  /// 清除只属于旧身份的状态；迟到结果由身份 revision 拦截，不能经此复活。
  void _resetAccountScopedState() {
    _courses = [];
    _courseChangeRules = const [];
    _dateOverrides = const [];
    _scheduleUpdatedAt = null;
    _weekViewModels.clear();
    _error = null;
    _infoMessage = null;
    _automaticLoginPaused = false;
    _loading = false;
  }

  void setDisplayWeek(int week) {
    if (week == _displayWeek) return;
    _displayWeek = week;
    // 顶栏、日期条和考试汇总跟随翻页更新。
    notifyListeners();
    _scheduleNearbyWeekPrime(week);
  }

  /// 帧末预热邻周 view model：把同步构建挪出滑动动画帧，
  /// 供下一次滑动直接命中缓存（weekViewModelFor 本身可惰性兜底）。
  void _scheduleNearbyWeekPrime(int centerWeek) {
    if (_disposed) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed) return;
      _primeNearbyWeekViewModels(centerWeek);
    });
  }

  void switchTerm(int term) {
    if (_term == term) return;
    _termOverridden = true;
    _term = term;
    _displayWeek = currentWeek;
    // 切换视图代数：此前发起的旧学期请求一律失效，新学期的 fetch 会捕获新值。
    _viewTermEpoch++;
    restoreCachedSnapshot();
    if (_courses.isEmpty && _loggedIn) {
      unawaited(fetchSchedule());
    }
  }

  Future<void> fetchSchedule({bool forceRefresh = false}) async {
    final epoch = _identityEpoch;
    final termEpoch = _viewTermEpoch;
    final owner = _verifiedOwner;
    // 本次请求归属的 auth 会话；只用于暂停提示归属，不参与课程结果采纳。
    final authRevision = ZhengfangAuth.instance.sessionRevision;
    _loading = true;
    if (_courses.isEmpty) {
      _error = null;
    }
    notifyListeners();

    try {
      final loader = _loader ?? ScheduleService.instance.loadScheduleSnapshot;
      final result = await loader(
        termContext: _termOverridden ? activeTermContext : null,
        studentId: owner,
        forceRefresh: forceRefresh,
      );
      if (_isStaleForCurrentView(result, epoch, termEpoch)) {
        _discardStaleResult(
          result,
          owner: owner,
          epoch: epoch,
          authRevision: authRevision,
        );
        return;
      }

      _automaticLoginPaused = result.automaticLoginPaused;

      _adoptTermContextIfNeeded(result);
      if (forceRefresh) unawaited(refreshExams());
      _infoMessage = null;

      final snapshot = result.snapshot;
      if (snapshot != null && snapshot.hasData) {
        _applySnapshot(snapshot);
        _error = null;
      }

      if (result.message != null) {
        if (_courses.isNotEmpty) {
          _infoMessage = result.message;
        } else {
          _error = result.message;
        }
      } else if (!_loggedIn && _courses.isNotEmpty) {
        _infoMessage = '显示的是本地缓存课表，刷新需要重新登录教务';
      }
    } catch (error) {
      if (!_isCurrentView(epoch, termEpoch)) return;
      final message = RefreshFailureMessage.from(
        error,
        fallback: '获取课表失败，请稍后重试',
      );
      if (_courses.isEmpty) {
        _error = message;
      } else {
        _infoMessage = '$message，显示的是缓存数据';
      }
    } finally {
      if (_isCurrentView(epoch, termEpoch)) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  /// 本次请求发起后身份或手动切换的学期是否已经变化。
  bool _isCurrentView(int epoch, int termEpoch) =>
      !_disposed && epoch == _identityEpoch && termEpoch == _viewTermEpoch;

  /// 结果是否已经不属于当前视图：身份 revision 或手动学期已变化，
  /// 或返回的快照不是当前已验证 owner 的（含当前无身份）。
  bool _isStaleForCurrentView(
    ScheduleLoadResult result,
    int epoch,
    int termEpoch,
  ) {
    if (!_isCurrentView(epoch, termEpoch)) return true;
    final snapshot = result.snapshot;
    if (snapshot == null || !snapshot.hasData) return false;
    final owner = _verifiedOwner;
    return owner == null || snapshot.studentId != owner;
  }

  /// 丢弃迟到结果：不写回旧身份的课程/调课/时间戳/错误/信息。
  ///
  /// 唯一例外是「自动登录已暂停」——它描述的是当前未登录引导而非旧身份数据。
  /// 只有当结果来自**当前引导关联的那次已结束会话**（发起时的已验证 owner、
  /// 身份代数与 auth `sessionRevision` 都吻合，且当前仍未登录）时才接纳；
  /// 无法证明关联时保守丢弃，避免旧账号/同账号旧会话的迟到暂停覆盖当前引导。
  /// 课程快照的采纳不受 auth revision 约束（见 `_isStaleForCurrentView`），
  /// 同 owner 在新 revision 下重新查询的合法结果仍会正常展示。
  void _discardStaleResult(
    ScheduleLoadResult result, {
    required String? owner,
    required int epoch,
    required int authRevision,
  }) {
    if (_disposed || _loggedIn || _automaticLoginPaused) return;
    if (!result.automaticLoginPaused) return;
    final session = _loggedOutSession;
    if (session == null || owner == null) return;
    if (owner != session.owner ||
        epoch != session.epoch ||
        authRevision != session.authRevision) {
      return;
    }
    _automaticLoginPaused = true;
    notifyListeners();
  }

  /// 未手动切换学期时，采纳服务端解析出的实际学期
  ///（自动识别修正学年/学期，或假期回退到上一学期）。
  void _adoptTermContextIfNeeded(ScheduleLoadResult result) {
    if (_termOverridden) return;
    final effective = result.effectiveTermContext;
    if (effective == null || effective == _termContext) return;
    _termContext = effective;
    _weekViewModels.clear();
    _term = effective.term;
    _displayWeek = currentWeek;
  }

  /// 手动登录成功：只采纳**明确且与当前教务会话一致**的已验证身份。
  ///
  /// 返回 `true` 表示身份已验证并已按该身份接纳（调用方随后可强制刷新）；
  /// 返回 `false` 表示 [studentId] 缺失或与 [ZhengfangAuth.currentStudentId]
  /// 不一致：清空旧 owner 的课程/规则/状态、不恢复任何缓存、也不视为已登录，
  /// 调用方不得据此对旧 owner 发起刷新请求。
  bool onLoginSuccess({String? studentId}) {
    final requested = _normalizeStudentId(studentId);
    final auth = ZhengfangAuth.instance;
    final currentOwner = auth.verifiedStudentId;

    if (requested == null || requested != currentOwner) {
      _loggedIn = false;
      _studentId = null;
      _identityEpoch++;
      _resetAccountScopedState();
      // 身份不可验证：无法证明任何旧会话与当前引导的关联，保守清空。
      _loggedOutSession = null;
      _activeAuthRevision = null;
      notifyListeners();
      return false;
    }

    if (!_loggedIn || requested != _studentId) {
      _loggedIn = true;
      _studentId = requested;
      _identityEpoch++;
      _resetAccountScopedState();
      _adoptCachedSnapshotFor(requested);
    }
    // 已按新会话登录：旧会话的迟到暂停不再属于当前引导。
    _loggedOutSession = null;
    _activeAuthRevision = ZhengfangAuth.instance.sessionRevision;
    _error = null;
    _infoMessage = null;
    // 手动登录成功即重新武装自动登录，清除暂停文案。
    _automaticLoginPaused = false;
    notifyListeners();
    return true;
  }

  ScheduleWeekViewModel weekViewModelFor(int week) {
    return _weekViewModels.putIfAbsent(week, () => _buildWeekViewModel(week));
  }

  void _applySnapshot(ScheduleCacheSnapshot snapshot) {
    _courses = snapshot.courses;
    _courseChangeRules = snapshot.changeRules;
    _dateOverrides = snapshot.dateOverrides;
    _scheduleUpdatedAt = snapshot.lastUpdatedAt;
    _weekViewModels.clear();
    _primeNearbyWeekViewModels(_displayWeek);
    unawaited(_syncChangesToInbox());
  }

  void _primeWeekViewModel(int week) {
    if (_courses.isEmpty || week < 1 || week > scheduleWeekCount) return;
    _weekViewModels.putIfAbsent(week, () => _buildWeekViewModel(week));
  }

  void _primeNearbyWeekViewModels(int centerWeek) {
    for (final week in [centerWeek - 1, centerWeek, centerWeek + 1]) {
      _primeWeekViewModel(week);
    }
  }

  ScheduleWeekViewModel _buildWeekViewModel(int week) {
    final effectiveWeekCourses = buildEffectiveWeekCourses(
      courses: _courses,
      week: week,
      changeRules: _courseChangeRules,
      dateOverrides: _dateOverrides,
      termContext: activeTermContext,
    );

    final currentWeekCoursesByDay = <int, List<CourseEntry>>{
      for (int day = 1; day <= 7; day++) day: <CourseEntry>[],
    };
    for (final course in effectiveWeekCourses) {
      currentWeekCoursesByDay[course.weekday]?.add(course);
    }

    final otherWeekCoursesByDay = <int, List<CourseEntry>>{
      for (int day = 1; day <= 7; day++) day: <CourseEntry>[],
    };
    for (final course in _courses) {
      if (course.isInWeek(week)) {
        continue;
      }
      otherWeekCoursesByDay[course.weekday]?.add(course);
    }

    final owner = _verifiedOwner;
    final entries = owner != null && _isExamTerm
        ? _examEntriesProvider?.call(owner)
        : null;
    final exams = scheduleExamsForWeek(
      exams: entries ?? const [],
      week: week,
      weekOneStartDate: SemesterCalendar.instance.weekOneStartDate,
      axisHeight: _axisHeight,
    );
    final days = <int, ScheduleDayCourses>{};
    for (int day = 1; day <= 7; day++) {
      // 保留原始有效条目，同名同槽也可能属于不同教师、地点或自定义课。
      days[day] = ScheduleDayCourses(
        currentWeekCourses: currentWeekCoursesByDay[day]!,
        otherWeekCourses: otherWeekCoursesByDay[day]!,
        exams: exams.blocks.where((block) => block.weekday == day).toList(),
        unscheduledExams: exams.unscheduledExams
            .where((e) => e.examDate!.weekday == day)
            .toList(),
      );
    }
    return ScheduleWeekViewModel(
      week: week,
      days: days,
      undatedExams: exams.undatedExams,
      unscheduledExams: exams.unscheduledExams,
    );
  }

  /// 找到覆盖 [course]（源周的原课程或目标周的合成课程）的那条编辑；
  /// 未编辑过返回 null。UI 据此区分「编辑原课程」与「再次编辑已移动的课」。
  ScheduleDateOverride? findOverrideForCourse(int week, CourseEntry course) {
    for (final override in _dateOverrides) {
      if (override.matchesSource(week, course)) return override;
    }
    for (final override in _dateOverrides) {
      if (override.matchesTarget(week, course)) return override;
    }
    return null;
  }

  /// 保存一条特定日期课程编辑：先按当前身份乐观更新展示态，再异步落盘。
  ///
  /// 按 [ScheduleDateOverride.sourceSignature] 覆盖同一原课程的旧编辑。
  /// `override.termContext` 缺失时补当前视图学期；返回 `false` 表示当前无
  /// 已验证身份（提交被拒绝，UI 不得当作成功）。持久化被身份复核拒绝时
  /// 回滚本地状态，并回读服务端快照恢复展示。
  Future<bool> saveDateOverride(ScheduleDateOverride override) async {
    final owner = _verifiedOwner;
    if (owner == null) return false;
    final epoch = _identityEpoch;
    // 归属学期一律钉到当前视图学期：与落盘缓存键（owner + activeTermContext）
    // 保持一致，避免调用方传错学期标签后编辑在展示层被过滤掉。
    final normalized = override.copyWith(termContext: activeTermContext);
    final signature = normalized.sourceSignature;
    if (normalized.isNoOp) {
      for (final existing in _dateOverrides) {
        if (existing.sourceSignature == signature) {
          return revertDateOverride(existing.id);
        }
      }
      return true;
    }
    _applyDateOverrides([
      for (final existing in _dateOverrides)
        if (existing.sourceSignature != signature) existing,
      normalized,
    ]);
    final persisted = await _service.saveDateOverride(
      termContext: activeTermContext,
      override: normalized,
    );
    if (persisted == null) {
      _rollbackOptimisticSave(normalized, epoch);
      return false;
    }
    // 身份未变时与服务端落盘态对齐（服务端可能已合并其它编辑）。
    if (epoch == _identityEpoch) {
      _applyDateOverrides(persisted.dateOverrides);
    }
    return true;
  }

  /// 回退一条特定日期课程编辑（按 id 删除）：先乐观移除，再异步落盘。
  ///
  /// override 不存在或当前无已验证身份时返回 `false`；持久化被身份复核
  /// 拒绝时把删掉的 override 放回本地（若期间无更新编辑顶掉同一原课程）。
  Future<bool> revertDateOverride(String overrideId) async {
    final owner = _verifiedOwner;
    if (owner == null) return false;
    final epoch = _identityEpoch;
    ScheduleDateOverride? removed;
    for (final override in _dateOverrides) {
      if (override.id == overrideId) {
        removed = override;
        break;
      }
    }
    if (removed == null) return false;
    _applyDateOverrides([
      for (final override in _dateOverrides)
        if (override.id != overrideId) override,
    ]);
    final persisted = await _service.revertDateOverride(
      termContext: activeTermContext,
      overrideId: overrideId,
    );
    if (persisted == null) {
      _rollbackOptimisticRevert(removed, epoch);
      return false;
    }
    if (epoch == _identityEpoch) {
      _applyDateOverrides(persisted.dateOverrides);
    }
    return true;
  }

  /// 乐观更新 + 清空周视图缓存 + 预热邻近周 + 通知刷新。
  void _applyDateOverrides(List<ScheduleDateOverride> overrides) {
    _dateOverrides = List.unmodifiable(overrides);
    _weekViewModels.clear();
    _primeNearbyWeekViewModels(_displayWeek);
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// 保存持久化被拒：把本次乐观写入从本地撤回（只删仍持有的同 id 项，
  /// 期间若有同签名的新编辑顶上来，绝不误删更新的那条），随后回读快照。
  void _rollbackOptimisticSave(ScheduleDateOverride override, int epoch) {
    if (_disposed) return;
    if (epoch == _identityEpoch) {
      final stillHeld = _dateOverrides.any(
        (existing) => identical(existing, override),
      );
      if (stillHeld) {
        _applyDateOverrides([
          for (final existing in _dateOverrides)
            if (!identical(existing, override)) existing,
        ]);
      }
      _resyncDateOverridesFromService();
    }
  }

  /// 回退持久化被拒：把删掉的 override 放回（期间同原课程已有更新编辑时
  /// 不复活旧编辑），随后回读快照。
  void _rollbackOptimisticRevert(ScheduleDateOverride removed, int epoch) {
    if (_disposed) return;
    if (epoch == _identityEpoch) {
      final superseded = _dateOverrides.any(
        (existing) => existing.sourceSignature == removed.sourceSignature,
      );
      if (!superseded) {
        _applyDateOverrides([..._dateOverrides, removed]);
      }
      _resyncDateOverridesFromService();
    }
  }

  /// 持久化被拒后的最终对账：直接读服务端 owner 快照恢复展示态。
  void _resyncDateOverridesFromService() {
    final snapshot = _service.preferredSnapshot(
      termContext: activeTermContext,
      studentId: _verifiedOwner,
    );
    if (snapshot != null) {
      _applyDateOverrides(snapshot.dateOverrides);
    }
  }

  /// 保存或更新一条本地自定义课程：先按当前身份乐观更新展示态，再异步落盘。
  Future<bool> saveCustomCourse(CourseEntry course) async {
    final owner = _verifiedOwner;
    if (owner == null || !course.isCustom) return false;
    final epoch = _identityEpoch;
    final term = activeTermContext;
    final previousCourses = _courses;
    _applyCourses([
      for (final existing in _courses)
        if (existing.customId != course.customId) existing,
      course,
    ]);
    final persisted = await _service.saveCustomCourse(
      termContext: term,
      course: course,
    );
    if (persisted == null) {
      _rollbackCustomCourseEdit(previousCourses, epoch);
      return false;
    }
    if (epoch == _identityEpoch) {
      _applyCourses(persisted.courses);
    }
    return true;
  }

  /// 删除一条本地自定义课程：先乐观移除，再异步落盘。
  Future<bool> deleteCustomCourse(String customId) async {
    final owner = _verifiedOwner;
    if (owner == null || customId.trim().isEmpty) return false;
    final epoch = _identityEpoch;
    final term = activeTermContext;
    final previousCourses = _courses;
    if (!_courses.any((course) => course.customId == customId)) return false;
    _applyCourses([
      for (final existing in _courses)
        if (existing.customId != customId) existing,
    ]);
    final persisted = await _service.deleteCustomCourse(
      termContext: term,
      customId: customId,
    );
    if (persisted == null) {
      _rollbackCustomCourseEdit(previousCourses, epoch);
      return false;
    }
    if (epoch == _identityEpoch) {
      _applyCourses(persisted.courses);
    }
    return true;
  }

  void _applyCourses(List<CourseEntry> courses) {
    _courses = List.unmodifiable(courses);
    _weekViewModels.clear();
    _primeNearbyWeekViewModels(_displayWeek);
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _rollbackCustomCourseEdit(List<CourseEntry> previousCourses, int epoch) {
    if (_disposed || epoch != _identityEpoch) return;
    final snapshot = _service.preferredSnapshot(
      termContext: activeTermContext,
      studentId: _verifiedOwner,
    );
    _applyCourses(snapshot?.courses ?? previousCourses);
  }
}
