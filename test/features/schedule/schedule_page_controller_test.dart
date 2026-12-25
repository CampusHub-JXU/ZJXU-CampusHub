import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/core/semester/semester_calendar.dart';
import 'package:jxu_campus_hub/core/system_surface/domain_event_bus.dart';
import 'package:jxu_campus_hub/features/schedule/controllers/schedule_page_controller.dart';
import 'package:jxu_campus_hub/core/academic/exam_model.dart';
import 'package:jxu_campus_hub/core/academic/schedule_cache_snapshot.dart';
import 'package:jxu_campus_hub/core/academic/schedule_constants.dart';
import 'package:jxu_campus_hub/core/academic/schedule_date_override.dart';
import 'package:jxu_campus_hub/core/academic/schedule_model.dart';
import 'package:jxu_campus_hub/core/storage/app_preferences_store.dart';
import 'package:jxu_campus_hub/features/schedule/schedule_service.dart';
import 'package:jxu_campus_hub/core/semester/schedule_term_context.dart';

import '../../helpers/test_setup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const ownerA = '2025000001';
  const ownerB = '2025000002';

  // 与服务端持久缓存键保持一致，用于模拟「prefs 中已存在旧身份缓存」的冷启动。
  const cacheStorageKey = 'zjxu_schedule_cache_snapshots_v1';

  setUp(() async {
    await resetTestEnvironment();
    final today = DateTime.now();
    SemesterCalendar.instance.semesterStartDate.value = DateTime(
      today.year,
      today.month,
      today.day,
    );
  });

  ScheduleCacheSnapshot snapshotFor(
    String studentId, {
    required String courseName,
    required ScheduleTermContext termContext,
  }) {
    return ScheduleCacheSnapshot(
      studentId: studentId,
      termContext: termContext,
      courses: [
        CourseEntry(
          courseName: courseName,
          teacherName: '教师',
          weekday: 1,
          startLesson: 1,
          endLesson: 2,
          weekRange: '1-18周',
          classroom: '101',
          campus: '梁林校区',
          typeSymbol: '',
        ),
      ],
      scheduleUpdatedAt: DateTime.now(),
      changeRulesUpdatedAt: DateTime.now(),
    );
  }

  String courseNamesOf(SchedulePageController controller) =>
      controller.courses.map((course) => course.courseName).join(',');

  SchedulePageController controllerWith(
    Future<ScheduleLoadResult> Function({
      ScheduleTermContext? termContext,
      String? studentId,
      bool forceRefresh,
    })
    loader, {
    bool loggedIn = true,
    String? studentId = ownerA,
  }) {
    final controller = SchedulePageController(
      loggedIn: loggedIn,
      studentId: studentId,
      loader: loader,
    );
    addTearDown(controller.dispose);
    return controller;
  }

  Future<ScheduleLoadResult> emptyResult({
    ScheduleTermContext? termContext,
    String? studentId,
    bool forceRefresh = false,
  }) async => const ScheduleLoadResult();

  test('propagates automaticLoginPaused from the load result', () async {
    final controller = controllerWith(
      ({
        ScheduleTermContext? termContext,
        String? studentId,
        bool forceRefresh = false,
      }) async => const ScheduleLoadResult(
        requiresLogin: true,
        automaticLoginPaused: true,
      ),
    );

    expect(controller.automaticLoginPaused, isFalse);
    await controller.fetchSchedule();
    expect(controller.automaticLoginPaused, isTrue);
  });

  test('ordinary load result keeps the pause flag false', () async {
    final controller = controllerWith(
      ({
        ScheduleTermContext? termContext,
        String? studentId,
        bool forceRefresh = false,
      }) async => const ScheduleLoadResult(message: 'ok'),
    );

    await controller.fetchSchedule();
    expect(controller.automaticLoginPaused, isFalse);
  });

  test('manual login success clears the pause flag', () async {
    ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
    final controller = controllerWith(
      ({
        ScheduleTermContext? termContext,
        String? studentId,
        bool forceRefresh = false,
      }) async => const ScheduleLoadResult(
        requiresLogin: true,
        automaticLoginPaused: true,
      ),
    );

    await controller.fetchSchedule();
    expect(controller.automaticLoginPaused, isTrue);

    expect(controller.onLoginSuccess(studentId: ownerA), isTrue);
    expect(controller.automaticLoginPaused, isFalse);
    expect(controller.loggedIn, isTrue);
  });

  test('passes the verified owner to the loader', () async {
    String? requestedOwner;
    final controller = controllerWith(({
      ScheduleTermContext? termContext,
      String? studentId,
      bool forceRefresh = false,
    }) async {
      requestedOwner = studentId;
      return const ScheduleLoadResult();
    });

    await controller.fetchSchedule();

    expect(requestedOwner, ownerA);
  });

  test(
    'unauthenticated cold start hides the previous account cache from prefs',
    () async {
      final termContext = ScheduleTermContext.current();
      final cached = snapshotFor(
        ownerA,
        courseName: 'A班课表',
        termContext: termContext,
      );
      SharedPreferences.setMockInitialValues({
        cacheStorageKey: jsonEncode({
          '$ownerA|${termContext.academicYear}|${termContext.term}': cached
              .toJson(),
        }),
      });
      await ScheduleService.instance.restoreCache();
      ZhengfangAuth.instance.debugReset();

      final controller = controllerWith(
        emptyResult,
        loggedIn: false,
        studentId: null,
      );
      controller.restoreCachedSnapshot();

      expect(controller.loggedIn, isFalse);
      expect(controller.courses, isEmpty);
      expect(controller.courseChangeNotices, isEmpty);
      expect(controller.scheduleUpdatedAt, isNull);

      // 同一份缓存只在身份可验证时才允许展示，证明上面的空态不是缓存缺失。
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
      controller.updateLoggedIn(true, studentId: ownerA);
      expect(courseNamesOf(controller), 'A班课表');
    },
  );

  test('A to B switch clears A immediately and only restores B', () async {
    final termContext = ScheduleTermContext.current();
    ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
    ScheduleService.instance.debugSetSnapshot(
      snapshotFor(ownerA, courseName: 'A班课表', termContext: termContext),
    );
    ScheduleService.instance.debugSetSnapshot(
      snapshotFor(ownerB, courseName: 'B班课表', termContext: termContext),
    );

    final controller = controllerWith(emptyResult);
    controller.restoreCachedSnapshot();
    expect(courseNamesOf(controller), 'A班课表');

    ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerB);
    controller.updateLoggedIn(true, studentId: ownerB);

    expect(controller.loggedIn, isTrue);
    expect(courseNamesOf(controller), 'B班课表');
    expect(controller.scheduleUpdatedAt, isNotNull);
  });

  test('repeated notifications for the same identity keep the schedule', () {
    final termContext = ScheduleTermContext.current();
    ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
    ScheduleService.instance.debugSetSnapshot(
      snapshotFor(ownerA, courseName: 'A班课表', termContext: termContext),
    );

    final controller = controllerWith(emptyResult);
    controller.restoreCachedSnapshot();
    expect(courseNamesOf(controller), 'A班课表');

    controller.updateLoggedIn(true, studentId: ownerA);

    expect(courseNamesOf(controller), 'A班课表');
  });

  test('logout clears the previous account schedule', () async {
    final termContext = ScheduleTermContext.current();
    ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
    ScheduleService.instance.debugSetSnapshot(
      snapshotFor(ownerA, courseName: 'A班课表', termContext: termContext),
    );

    final controller = controllerWith(emptyResult);
    controller.restoreCachedSnapshot();
    expect(courseNamesOf(controller), 'A班课表');

    ZhengfangAuth.instance.debugSetSession(active: false);
    controller.updateLoggedIn(false);

    expect(controller.loggedIn, isFalse);
    expect(controller.courses, isEmpty);
    expect(controller.courseChangeNotices, isEmpty);
    expect(controller.scheduleUpdatedAt, isNull);
    expect(
      ScheduleService.instance.preferredSnapshot(
        termContext: termContext,
        studentId: ownerA,
      ),
      isNull,
    );
  });

  test(
    'a late result for the previous account never restores after A to B',
    () async {
      final termContext = ScheduleTermContext.current();
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
      ScheduleService.instance.debugSetSnapshot(
        snapshotFor(ownerB, courseName: 'B班课表', termContext: termContext),
      );

      final completer = Completer<ScheduleLoadResult>();
      String? requestedOwner;
      final controller = controllerWith(({
        ScheduleTermContext? termContext,
        String? studentId,
        bool forceRefresh = false,
      }) {
        requestedOwner = studentId;
        return completer.future;
      });

      final pending = controller.fetchSchedule();
      expect(requestedOwner, ownerA);
      expect(controller.loading, isTrue);

      ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerB);
      controller.updateLoggedIn(true, studentId: ownerB);
      expect(courseNamesOf(controller), 'B班课表');
      expect(controller.loading, isFalse);

      completer.complete(
        ScheduleLoadResult(
          snapshot: snapshotFor(
            ownerA,
            courseName: 'A班课表',
            termContext: termContext,
          ),
        ),
      );
      await pending;

      expect(courseNamesOf(controller), 'B班课表');
      expect(controller.loading, isFalse);
      expect(controller.error, isNull);
    },
  );

  test('rejects a result whose snapshot belongs to another account', () async {
    ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);

    final controller = controllerWith(
      ({
        ScheduleTermContext? termContext,
        String? studentId,
        bool forceRefresh = false,
      }) async => ScheduleLoadResult(
        snapshot: snapshotFor(
          ownerB,
          courseName: 'B班课表',
          termContext: termContext ?? ScheduleTermContext.current(),
        ),
      ),
    );

    await controller.fetchSchedule();

    expect(controller.courses, isEmpty);
    expect(controller.loading, isFalse);
  });

  test('accepts a same-owner result re-queried under the new revision after silent re-login', () async {
    ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);

    late final SchedulePageController controller;
    controller = controllerWith(({
      ScheduleTermContext? termContext,
      String? studentId,
      bool forceRefresh = false,
    }) async {
      // 模拟 guard 的静默自动登录：同一账号会话 revision 变化后，服务在新
      // revision 下重新查询并返回该账号自己的结果；页面同时收到同身份通知
      //（身份 no-op，但会话归属已刷新）。控制器必须照常接纳课程结果。
      final revisionBefore = ZhengfangAuth.instance.sessionRevision;
      ZhengfangAuth.instance.debugSetSession(active: false);
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
      controller.updateLoggedIn(true, studentId: ownerA);
      expect(
        ZhengfangAuth.instance.sessionRevision,
        greaterThan(revisionBefore),
      );
      return ScheduleLoadResult(
        snapshot: snapshotFor(
          ownerA,
          courseName: 'A班课表',
          termContext: termContext ?? ScheduleTermContext.current(),
        ),
      );
    });

    await controller.fetchSchedule();

    expect(courseNamesOf(controller), 'A班课表');
    expect(controller.error, isNull);
  });

  test('manual login adopts the verified account cache', () async {
    final termContext = ScheduleTermContext.current();
    ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
    ScheduleService.instance.debugSetSnapshot(
      snapshotFor(ownerA, courseName: 'A班课表', termContext: termContext),
    );

    final controller = controllerWith(
      emptyResult,
      loggedIn: false,
      studentId: null,
    );
    expect(controller.courses, isEmpty);

    expect(controller.onLoginSuccess(studentId: ownerA), isTrue);

    expect(controller.loggedIn, isTrue);
    expect(courseNamesOf(controller), 'A班课表');
  });

  test(
    'manual login without a verified identity clears the previous account',
    () async {
      final termContext = ScheduleTermContext.current();
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
      ScheduleService.instance.debugSetSnapshot(
        snapshotFor(ownerA, courseName: 'A班课表', termContext: termContext),
      );

      var loaderCalls = 0;
      String? requestedOwner = 'unset';
      final controller = controllerWith(({
        ScheduleTermContext? termContext,
        String? studentId,
        bool forceRefresh = false,
      }) async {
        loaderCalls++;
        requestedOwner = studentId;
        return const ScheduleLoadResult();
      });
      controller.restoreCachedSnapshot();
      expect(courseNamesOf(controller), 'A班课表');

      // auth 会话仍停在 A，但登录回调没有可信学号：不得复用上一 owner。
      expect(controller.onLoginSuccess(), isFalse);
      expect(loaderCalls, 0);

      expect(controller.loggedIn, isFalse);
      expect(controller.courses, isEmpty);
      expect(controller.courseChangeNotices, isEmpty);
      expect(controller.scheduleUpdatedAt, isNull);
      expect(controller.error, isNull);
      expect(controller.infoMessage, isNull);

      // 即使随后刷新，也只能以「无身份」发出，绝不带旧 owner。
      await controller.fetchSchedule();
      expect(requestedOwner, isNull);
    },
  );

  test(
    'manual login rejects an identity that differs from the auth session',
    () async {
      final termContext = ScheduleTermContext.current();
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
      ScheduleService.instance.debugSetSnapshot(
        snapshotFor(ownerA, courseName: 'A班课表', termContext: termContext),
      );
      ScheduleService.instance.debugSetSnapshot(
        snapshotFor(ownerB, courseName: 'B班课表', termContext: termContext),
      );

      final controller = controllerWith(emptyResult);
      controller.restoreCachedSnapshot();
      expect(courseNamesOf(controller), 'A班课表');

      // 当前教务会话是 A，回调却声称 B：不采纳、清空旧 owner、也不恢复 B 缓存。
      expect(controller.onLoginSuccess(studentId: ownerB), isFalse);
      expect(controller.loggedIn, isFalse);
      expect(controller.courses, isEmpty);

      // 身份补齐后同一入口仍能正常登录。
      expect(controller.onLoginSuccess(studentId: ownerA), isTrue);
      expect(controller.loggedIn, isTrue);
      expect(courseNamesOf(controller), 'A班课表');
    },
  );

  test('switching terms restores the selected term cache', () async {
    final current = ScheduleTermContext.current();
    final other = current.copyWith(term: current.term == 3 ? 12 : 3);
    ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
    ScheduleService.instance.debugSetSnapshot(
      snapshotFor(ownerA, courseName: '本学期课表', termContext: current),
    );
    ScheduleService.instance.debugSetSnapshot(
      snapshotFor(ownerA, courseName: '另一学期课表', termContext: other),
    );

    final controller = controllerWith(emptyResult);
    controller.restoreCachedSnapshot();
    expect(courseNamesOf(controller), '本学期课表');

    controller.switchTerm(other.term);

    expect(controller.term, other.term);
    expect(courseNamesOf(controller), '另一学期课表');
  });

  test(
    'a stale result from the previous term is discarded after a manual switch',
    () async {
      final current = ScheduleTermContext.current();
      final other = current.copyWith(term: current.term == 3 ? 12 : 3);
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
      ScheduleService.instance.debugSetSnapshot(
        snapshotFor(ownerA, courseName: '另一学期课表', termContext: other),
      );

      final completer = Completer<ScheduleLoadResult>();
      final controller = controllerWith(
        ({
          ScheduleTermContext? termContext,
          String? studentId,
          bool forceRefresh = false,
        }) => completer.future,
      );

      final pending = controller.fetchSchedule();
      expect(controller.loading, isTrue);

      controller.switchTerm(other.term);
      expect(controller.term, other.term);
      expect(courseNamesOf(controller), '另一学期课表');
      expect(controller.loading, isFalse);

      // 旧学期请求此刻才返回：课程 / 提示 / 错误都不得写回。
      completer.complete(
        ScheduleLoadResult(
          snapshot: snapshotFor(
            ownerA,
            courseName: '本学期课表',
            termContext: current,
          ),
          message: '旧学期刷新完成',
        ),
      );
      await pending;

      expect(courseNamesOf(controller), '另一学期课表');
      expect(controller.loading, isFalse);
      expect(controller.error, isNull);
      expect(controller.infoMessage, isNull);
    },
  );

  test('a stale result does not end the new term loading state', () async {
    final current = ScheduleTermContext.current();
    final other = current.copyWith(term: current.term == 3 ? 12 : 3);
    ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);

    final first = Completer<ScheduleLoadResult>();
    final second = Completer<ScheduleLoadResult>();
    final requestedTerms = <int?>[];
    final controller = controllerWith(({
      ScheduleTermContext? termContext,
      String? studentId,
      bool forceRefresh = false,
    }) {
      requestedTerms.add(termContext?.term);
      return requestedTerms.length == 1 ? first.future : second.future;
    });

    final pendingFirst = controller.fetchSchedule();
    expect(requestedTerms, [null]);
    expect(controller.loading, isTrue);

    // 新学期没有缓存 → switchTerm 立即发起新学期 fetch。
    controller.switchTerm(other.term);
    expect(requestedTerms, [null, other.term]);
    expect(controller.loading, isTrue);

    // 旧学期请求先返回：不得结束新学期的 loading，也不得写入课程 / 错误 / 提示。
    first.complete(
      ScheduleLoadResult(
        snapshot: snapshotFor(
          ownerA,
          courseName: '本学期课表',
          termContext: current,
        ),
        message: '旧学期结果',
      ),
    );
    await pendingFirst;
    expect(controller.loading, isTrue);
    expect(controller.courses, isEmpty);
    expect(controller.error, isNull);
    expect(controller.infoMessage, isNull);

    // 新学期自己的结果仍能正常展示并结束 loading。
    second.complete(
      ScheduleLoadResult(
        snapshot: snapshotFor(ownerA, courseName: '另一学期课表', termContext: other),
      ),
    );
    await Future<void>.delayed(Duration.zero);

    expect(controller.loading, isFalse);
    expect(courseNamesOf(controller), '另一学期课表');
    expect(controller.error, isNull);
  });

  test('a late pause from the previous account never pauses the current logout guidance', () async {
    final completer = Completer<ScheduleLoadResult>();
    ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
    final controller = controllerWith(
      ({
        ScheduleTermContext? termContext,
        String? studentId,
        bool forceRefresh = false,
      }) => completer.future,
    );

    // A 的请求在途。
    final pending = controller.fetchSchedule();
    expect(controller.loggedIn, isTrue);

    // A→B 切换，B 登录后又登出。
    ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerB);
    controller.updateLoggedIn(true, studentId: ownerB);
    ZhengfangAuth.instance.debugSetSession(active: false);
    controller.updateLoggedIn(false);
    expect(controller.loggedIn, isFalse);
    expect(controller.automaticLoginPaused, isFalse);

    // A 的迟到结果声称自动登录已暂停：不得污染 B 登出后的未登录引导。
    completer.complete(
      const ScheduleLoadResult(
        requiresLogin: true,
        automaticLoginPaused: true,
        message: '教务登录已过期，请重新登录',
      ),
    );
    await pending;

    expect(controller.loggedIn, isFalse);
    expect(controller.automaticLoginPaused, isFalse);
    expect(controller.error, isNull);
    expect(controller.infoMessage, isNull);
  });

  test('the expired account keeps its own paused logout guidance', () async {
    final completer = Completer<ScheduleLoadResult>();
    ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
    final controller = controllerWith(
      ({
        ScheduleTermContext? termContext,
        String? studentId,
        bool forceRefresh = false,
      }) => completer.future,
    );

    final pending = controller.fetchSchedule();
    expect(controller.loggedIn, isTrue);

    // 同一账号在请求期间因认证过期被登出（auth 通知先于结果返回）。
    ZhengfangAuth.instance.debugSetSession(active: false);
    controller.updateLoggedIn(false);
    // 重复的登出通知是 no-op，不能因此丢掉当前引导的会话归属。
    controller.updateLoggedIn(false);
    expect(controller.loggedIn, isFalse);
    expect(controller.automaticLoginPaused, isFalse);

    completer.complete(
      const ScheduleLoadResult(
        requiresLogin: true,
        automaticLoginPaused: true,
        message: '教务登录已过期，请重新登录',
      ),
    );
    await pending;

    expect(controller.loggedIn, isFalse);
    expect(controller.automaticLoginPaused, isTrue);
  });

  test(
    'a current logged-out request still surfaces its paused guidance',
    () async {
      ZhengfangAuth.instance.debugSetSession(active: false);
      final controller = controllerWith(
        ({
          ScheduleTermContext? termContext,
          String? studentId,
          bool forceRefresh = false,
        }) async => const ScheduleLoadResult(
          requiresLogin: true,
          automaticLoginPaused: true,
        ),
        loggedIn: false,
        studentId: null,
      );

      await controller.fetchSchedule();

      expect(controller.loggedIn, isFalse);
      expect(controller.automaticLoginPaused, isTrue);
    },
  );

  test('a pause from before a same-owner re-login never pauses the new logout guidance', () async {
    final completer = Completer<ScheduleLoadResult>();
    ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
    final controller = controllerWith(
      ({
        ScheduleTermContext? termContext,
        String? studentId,
        bool forceRefresh = false,
      }) => completer.future,
    );

    // 旧 A 会话的请求在途。
    final pending = controller.fetchSchedule();
    expect(controller.loggedIn, isTrue);

    // 同账号成功重登：auth sessionRevision 前进、owner 不变；页面收到通知。
    ZhengfangAuth.instance.debugSetSession(active: false);
    ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
    controller.updateLoggedIn(true, studentId: ownerA);
    expect(controller.loggedIn, isTrue);

    // 新 A 会话随后登出。
    ZhengfangAuth.instance.debugSetSession(active: false);
    controller.updateLoggedIn(false);
    expect(controller.loggedIn, isFalse);
    expect(controller.automaticLoginPaused, isFalse);

    // 旧 A 会话的迟到暂停：不得冒充新 A 会话登出后的引导。
    completer.complete(
      const ScheduleLoadResult(
        requiresLogin: true,
        automaticLoginPaused: true,
        message: '教务登录已过期，请重新登录',
      ),
    );
    await pending;

    expect(controller.loggedIn, isFalse);
    expect(controller.automaticLoginPaused, isFalse);
  });

  test(
    'a pause from the current session survives a same-owner re-login',
    () async {
      final completer = Completer<ScheduleLoadResult>();
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
      final controller = controllerWith(
        ({
          ScheduleTermContext? termContext,
          String? studentId,
          bool forceRefresh = false,
        }) => completer.future,
      );

      // 同账号成功重登后再发起请求：该请求归属新会话。
      ZhengfangAuth.instance.debugSetSession(active: false);
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
      controller.updateLoggedIn(true, studentId: ownerA);

      final pending = controller.fetchSchedule();
      expect(controller.loggedIn, isTrue);

      ZhengfangAuth.instance.debugSetSession(active: false);
      controller.updateLoggedIn(false);
      expect(controller.automaticLoginPaused, isFalse);

      completer.complete(
        const ScheduleLoadResult(
          requiresLogin: true,
          automaticLoginPaused: true,
          message: '教务登录已过期，请重新登录',
        ),
      );
      await pending;

      expect(controller.loggedIn, isFalse);
      expect(controller.automaticLoginPaused, isTrue);
    },
  );

  group('date overrides', () {
    ScheduleDateOverride overrideFor({
      String id = 'o1',
      int targetWeekday = 3,
      String targetClassroom = 'C303',
    }) {
      return ScheduleDateOverride(
        id: id,
        sourceDate: '2026-04-06',
        sourceWeek: 1,
        sourceWeekday: 1,
        sourceStartLesson: 1,
        sourceEndLesson: 2,
        sourceCourseName: 'A班课表',
        sourceTeacherName: '教师',
        sourceClassroom: '101',
        targetDate: '2026-04-08',
        targetWeek: 1,
        targetWeekday: targetWeekday,
        targetStartLesson: 7,
        targetEndLesson: 8,
        targetClassroom: targetClassroom,
        targetTeacherName: '教师',
        updatedAt: DateTime(2026, 4, 1, 12, 0),
      );
    }

    /// 该课与 [snapshotFor] 的课程同槽位（周一 1-2 节，weekRange 1-18周），
    /// 因此第 1 周里 override 的 matchesSource 能命中它。
    CourseEntry editedCourseOf(SchedulePageController controller) =>
        controller.courses.single;

    test('snapshot adoption exposes persisted date overrides', () {
      final termContext = ScheduleTermContext.current();
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
      ScheduleService.instance.debugSetSnapshot(
        snapshotFor(
          ownerA,
          courseName: 'A班课表',
          termContext: termContext,
        ).copyWith(dateOverrides: [overrideFor()]),
      );

      final controller = controllerWith(emptyResult);
      controller.restoreCachedSnapshot();

      expect(controller.dateOverrides, hasLength(1));
      expect(controller.dateOverrides.single.id, 'o1');
      // 第 1 周有效课：原周一 1-2 节被挪到周三 7-8 节。
      final weekCourses = controller
          .weekViewModelFor(1)
          .coursesForDay(3)
          .currentWeekCourses;
      expect(weekCourses.single.startLesson, 7);
      expect(weekCourses.single.hasScheduleChange, isTrue);
      expect(
        controller.weekViewModelFor(1).coursesForDay(1).currentWeekCourses,
        isEmpty,
      );
    });

    test('findOverrideForCourse resolves source and synthesized courses', () {
      final termContext = ScheduleTermContext.current();
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
      ScheduleService.instance.debugSetSnapshot(
        snapshotFor(
          ownerA,
          courseName: 'A班课表',
          termContext: termContext,
        ).copyWith(dateOverrides: [overrideFor()]),
      );
      final controller = controllerWith(emptyResult);
      controller.restoreCachedSnapshot();

      // 原始课程（仍在权威列表里）。
      expect(
        controller.findOverrideForCourse(1, editedCourseOf(controller))?.id,
        'o1',
      );
      // 目标周合成课程。
      final synthesized = controller
          .weekViewModelFor(1)
          .coursesForDay(3)
          .currentWeekCourses
          .single;
      expect(controller.findOverrideForCourse(1, synthesized)?.id, 'o1');
      // 无关课程不命中。
      const other = CourseEntry(
        courseName: '别的课',
        teacherName: '教师',
        weekday: 5,
        startLesson: 1,
        endLesson: 2,
        weekRange: '1-18周',
        classroom: '',
        campus: '',
        typeSymbol: '',
      );
      expect(controller.findOverrideForCourse(1, other), isNull);
    });

    test('saveDateOverride optimistically updates and persists', () async {
      final termContext = ScheduleTermContext.current();
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
      ScheduleService.instance.debugSetSnapshot(
        snapshotFor(ownerA, courseName: 'A班课表', termContext: termContext),
      );
      final controller = controllerWith(emptyResult);
      controller.restoreCachedSnapshot();
      expect(controller.dateOverrides, isEmpty);

      final saved = await controller.saveDateOverride(overrideFor());

      expect(saved, isTrue);
      expect(controller.dateOverrides, hasLength(1));
      expect(controller.dateOverrides.single.termContext, termContext);
      // 已落到服务端快照。
      expect(
        ScheduleService.instance
            .preferredSnapshot(studentId: ownerA, termContext: termContext)
            ?.dateOverrides,
        hasLength(1),
      );
      // 周视图已重建。
      expect(
        controller.weekViewModelFor(1).coursesForDay(1).currentWeekCourses,
        isEmpty,
      );
      expect(
        controller
            .weekViewModelFor(1)
            .coursesForDay(3)
            .currentWeekCourses
            .single
            .classroom,
        'C303',
      );
    });

    test('re-editing the same course replaces the stored override', () async {
      final termContext = ScheduleTermContext.current();
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
      ScheduleService.instance.debugSetSnapshot(
        snapshotFor(ownerA, courseName: 'A班课表', termContext: termContext),
      );
      final controller = controllerWith(emptyResult);
      controller.restoreCachedSnapshot();

      await controller.saveDateOverride(
        overrideFor(id: 'a', targetClassroom: 'X1'),
      );
      await controller.saveDateOverride(
        overrideFor(id: 'b', targetClassroom: 'X2'),
      );

      expect(controller.dateOverrides, hasLength(1));
      expect(controller.dateOverrides.single.id, 'b');
      expect(
        controller
            .weekViewModelFor(1)
            .coursesForDay(3)
            .currentWeekCourses
            .single
            .classroom,
        'X2',
      );
    });

    test('revertDateOverride removes the edit optimistically', () async {
      final termContext = ScheduleTermContext.current();
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
      ScheduleService.instance.debugSetSnapshot(
        snapshotFor(
          ownerA,
          courseName: 'A班课表',
          termContext: termContext,
        ).copyWith(dateOverrides: [overrideFor()]),
      );
      final controller = controllerWith(emptyResult);
      controller.restoreCachedSnapshot();
      expect(controller.dateOverrides, hasLength(1));

      final reverted = await controller.revertDateOverride('o1');

      expect(reverted, isTrue);
      expect(controller.dateOverrides, isEmpty);
      // 原课程回到第 1 周周一。
      expect(
        controller
            .weekViewModelFor(1)
            .coursesForDay(1)
            .currentWeekCourses
            .single
            .courseName,
        'A班课表',
      );
      // 未知 id 是 no-op。
      expect(await controller.revertDateOverride('missing'), isFalse);
    });

    test('save and revert refuse when logged out', () async {
      final controller = controllerWith(
        emptyResult,
        loggedIn: false,
        studentId: null,
      );

      expect(await controller.saveDateOverride(overrideFor()), isFalse);
      expect(await controller.revertDateOverride('o1'), isFalse);
      expect(controller.dateOverrides, isEmpty);
    });

    test('a failed persist rolls the optimistic save back', () async {
      final termContext = ScheduleTermContext.current();
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
      ScheduleService.instance.debugSetSnapshot(
        snapshotFor(ownerA, courseName: 'A班课表', termContext: termContext),
      );
      final controller = controllerWith(emptyResult);
      controller.restoreCachedSnapshot();
      // 写途中身份失效 → 服务端拒绝提交。
      ScheduleService.debugBeforePersistWrite = () async {
        ZhengfangAuth.instance.debugSetSession(active: false);
      };
      addTearDown(() => ScheduleService.debugBeforePersistWrite = null);

      final saved = await controller.saveDateOverride(overrideFor());

      expect(saved, isFalse);
      expect(controller.dateOverrides, isEmpty);
      // 周视图回到原始课表。
      expect(
        controller
            .weekViewModelFor(1)
            .coursesForDay(1)
            .currentWeekCourses
            .single
            .courseName,
        'A班课表',
      );
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
    });

    test('account switch clears overrides and isolates per owner', () async {
      final termContext = ScheduleTermContext.current();
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
      ScheduleService.instance.debugSetSnapshot(
        snapshotFor(
          ownerA,
          courseName: 'A班课表',
          termContext: termContext,
        ).copyWith(dateOverrides: [overrideFor()]),
      );
      ScheduleService.instance.debugSetSnapshot(
        snapshotFor(ownerB, courseName: 'B班课表', termContext: termContext),
      );
      final controller = controllerWith(emptyResult);
      controller.restoreCachedSnapshot();
      expect(controller.dateOverrides, hasLength(1));

      ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerB);
      controller.updateLoggedIn(true, studentId: ownerB);

      expect(controller.dateOverrides, isEmpty);
      // B 的周视图绝不含 A 的编辑。
      expect(
        controller.weekViewModelFor(1).coursesForDay(3).currentWeekCourses,
        isEmpty,
      );
      // B 无法回退 A 的编辑（owner 隔离，revert 对当前 owner 是 no-op）。
      expect(await controller.revertDateOverride('o1'), isFalse);
      expect(
        ScheduleService.instance
            .preferredSnapshot(studentId: ownerB, termContext: termContext)
            ?.dateOverrides,
        isEmpty,
      );
    });
  });

  group('display preferences', () {
    test('defaults to showing non-current-week courses', () {
      final controller = controllerWith(emptyResult);
      expect(controller.showNonCurrentWeekCourses, isTrue);
    });

    test(
      'loads and persists showNonCurrentWeekCourses without mutating courses',
      () async {
        final termContext = ScheduleTermContext.current();
        ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
        ScheduleService.instance.debugSetSnapshot(
          ScheduleCacheSnapshot(
            studentId: ownerA,
            termContext: termContext,
            courses: const [
              CourseEntry(
                courseName: '本周高等数学',
                teacherName: '张老师',
                weekday: 1,
                startLesson: 1,
                endLesson: 2,
                weekRange: '1-18周',
                classroom: 'A101',
                campus: '梁林校区',
                typeSymbol: '',
              ),
              CourseEntry(
                courseName: '非本周大学物理',
                teacherName: '李老师',
                weekday: 2,
                startLesson: 3,
                endLesson: 4,
                weekRange: '2周',
                classroom: 'B202',
                campus: '梁林校区',
                typeSymbol: '',
              ),
            ],
            scheduleUpdatedAt: DateTime.now(),
            changeRulesUpdatedAt: DateTime.now(),
          ),
        );

        await AppPreferencesStore.instance.saveShowNonCurrentWeekCourses(false);

        final controller = controllerWith(emptyResult);
        controller.restoreCachedSnapshot();
        await controller.loadDisplayPreferences();

        expect(controller.showNonCurrentWeekCourses, isFalse);
        // 原始课表数据与周视图模型中的 otherWeekCourses 均保持完整，仅由视图层控制渲染。
        expect(controller.courses, hasLength(2));
        expect(
          controller.weekViewModelFor(1).coursesForDay(2).otherWeekCourses,
          hasLength(1),
        );

        await controller.setShowNonCurrentWeekCourses(true);
        expect(controller.showNonCurrentWeekCourses, isTrue);
        expect(
          await AppPreferencesStore.instance.loadShowNonCurrentWeekCourses(),
          isTrue,
        );

        await controller.setShowNonCurrentWeekCourses(false);
        expect(controller.showNonCurrentWeekCourses, isFalse);
        expect(
          await AppPreferencesStore.instance.loadShowNonCurrentWeekCourses(),
          isFalse,
        );
      },
    );

    test(
      'preserves showNonCurrentWeekCourses across account switches',
      () async {
        ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
        final controller = controllerWith(emptyResult);
        await controller.setShowNonCurrentWeekCourses(false);

        ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerB);
        controller.updateLoggedIn(true, studentId: ownerB);

        expect(controller.showNonCurrentWeekCourses, isFalse);
      },
    );

    test('defaults axis height to the compact 56dp row', () {
      final controller = controllerWith(emptyResult);
      expect(controller.axisHeight, scheduleAxisHeightDefault);
      expect(controller.axisHeight, 56);
    });

    test('loads, clamps and persists schedule axis height', () async {
      // 77 不是 4dp 档位：读取时吸附到最近的 76。
      await AppPreferencesStore.instance.saveScheduleAxisHeight(77);
      final controller = controllerWith(emptyResult);
      await controller.loadDisplayPreferences();
      expect(controller.axisHeight, 76);

      await controller.setAxisHeight(90);
      expect(controller.axisHeight, scheduleAxisHeightMax);
      expect(
        await AppPreferencesStore.instance.loadScheduleAxisHeight(),
        scheduleAxisHeightMax,
      );

      await controller.setAxisHeight(50);
      expect(controller.axisHeight, scheduleAxisHeightMin);
      expect(
        await AppPreferencesStore.instance.loadScheduleAxisHeight(),
        scheduleAxisHeightMin,
      );

      // 无效值时读取仍回到默认范围而不是崩溃或 NaN。
      await AppPreferencesStore.instance.saveScheduleAxisHeight(double.nan);
      expect(
        await AppPreferencesStore.instance.loadScheduleAxisHeight(),
        scheduleAxisHeightDefault,
      );
    });
  });

  group('exam overlay', () {
    String dateText(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    ExamEntry examEntry({
      String course = '高等数学',
      required String kssj,
      String location = '教学楼A301',
      String campus = '梁林校区',
    }) {
      return ExamEntry.fromJson({
        'kcmc': course,
        'kch': 'MATH101',
        'kssj': kssj,
        'cdmc': location,
        'cdxqmc': campus,
        'zwh': '15',
        'ksmc': '期末考试',
        'kkxy': '理学院',
        'cxbj': '',
        'xnmc': '2025-2026',
        'xqmmc': '第二学期',
      });
    }

    /// 第 1 周的周三（测试 setUp 把开学日设为今天，第 1 周周一起算）。
    DateTime weekOneWednesday() =>
        SemesterCalendar.instance.weekOneStartDate.add(const Duration(days: 2));

    ExamEntry weekOneExam() =>
        examEntry(kssj: '第1周 周三(${dateText(weekOneWednesday())}) 09:00-11:00');

    test('injects exam blocks for the displayed week from provider', () async {
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
      final controller = SchedulePageController(
        loggedIn: true,
        studentId: ownerA,
        examEntriesProvider: (_) => [weekOneExam()],
        loader:
            ({
              ScheduleTermContext? termContext,
              String? studentId,
              bool forceRefresh = false,
            }) async => ScheduleLoadResult(
              snapshot: snapshotFor(
                ownerA,
                courseName: '本学期课表',
                termContext: termContext ?? ScheduleTermContext.current(),
              ),
            ),
      );
      addTearDown(controller.dispose);
      await controller.fetchSchedule();

      final blocks = controller.weekViewModelFor(1).coursesForDay(3).exams;
      expect(blocks, hasLength(1));
      expect(blocks.single.exam.courseName, '高等数学');
      expect(blocks.single.weekday, 3);
      expect(blocks.single.startLesson, 2);
      expect(blocks.single.endLesson, 4);
      // 第 2 周不显示第 1 周的考试。
      expect(controller.weekViewModelFor(2).coursesForDay(3).exams, isEmpty);
    });

    test('rebuilds week view when exam domain changes', () async {
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
      var provided = <ExamEntry>[];
      final controller = SchedulePageController(
        loggedIn: true,
        studentId: ownerA,
        examEntriesProvider: (_) => provided,
        loader:
            ({
              ScheduleTermContext? termContext,
              String? studentId,
              bool forceRefresh = false,
            }) async => ScheduleLoadResult(
              snapshot: snapshotFor(
                ownerA,
                courseName: '本学期课表',
                termContext: termContext ?? ScheduleTermContext.current(),
              ),
            ),
      );
      addTearDown(controller.dispose);
      await controller.fetchSchedule();
      expect(controller.weekViewModelFor(1).coursesForDay(3).exams, isEmpty);

      provided = [weekOneExam()];
      DomainEventBus.instance.publish(CampusDomain.exam);

      expect(
        controller.weekViewModelFor(1).coursesForDay(3).exams,
        hasLength(1),
      );
    });

    test('hides exam blocks after switching term and restores them on switching back', () async {
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
      final controller = SchedulePageController(
        loggedIn: true,
        studentId: ownerA,
        examEntriesProvider: (_) => [weekOneExam()],
        loader:
            ({
              ScheduleTermContext? termContext,
              String? studentId,
              bool forceRefresh = false,
            }) async => ScheduleLoadResult(
              snapshot: snapshotFor(
                ownerA,
                courseName: '学期课表',
                termContext: termContext ?? ScheduleTermContext.current(),
              ),
            ),
      );
      addTearDown(controller.dispose);
      await controller.fetchSchedule();
      expect(
        controller.weekViewModelFor(1).coursesForDay(3).exams,
        hasLength(1),
      );

      final originalTerm = controller.term;
      final otherTerm = originalTerm == 3 ? 12 : 3;
      controller.switchTerm(otherTerm);
      await Future<void>.delayed(Duration.zero);
      expect(controller.weekViewModelFor(1).coursesForDay(3).exams, isEmpty);

      controller.switchTerm(originalTerm);
      await Future<void>.delayed(Duration.zero);
      expect(
        controller.weekViewModelFor(1).coursesForDay(3).exams,
        hasLength(1),
      );
    });

    test('adds no exam blocks when no exam provider is wired', () async {
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: ownerA);
      final controller = controllerWith(
        ({
          ScheduleTermContext? termContext,
          String? studentId,
          bool forceRefresh = false,
        }) async => ScheduleLoadResult(
          snapshot: snapshotFor(
            ownerA,
            courseName: '本学期课表',
            termContext: termContext ?? ScheduleTermContext.current(),
          ),
        ),
      );
      await controller.fetchSchedule();

      expect(controller.weekViewModelFor(1).coursesForDay(1).exams, isEmpty);
    });
  });
}
