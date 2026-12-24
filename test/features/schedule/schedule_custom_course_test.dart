import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/academic/schedule_cache_snapshot.dart';
import 'package:jxu_campus_hub/core/academic/schedule_model.dart';
import 'package:jxu_campus_hub/core/auth/connect_mode_resolver.dart';
import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/core/network/dio_client.dart';
import 'package:jxu_campus_hub/core/semester/schedule_term_context.dart';
import 'package:jxu_campus_hub/core/semester/semester_calendar.dart';
import 'package:jxu_campus_hub/features/schedule/schedule_page.dart';
import 'package:jxu_campus_hub/features/schedule/schedule_service.dart';
import 'package:jxu_campus_hub/features/schedule/widgets/schedule_custom_course_sheet.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/mock_http_client_adapter.dart';
import '../../helpers/test_setup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await resetTestEnvironment();
    final start = SemesterCalendar.instance.semesterStartDate;
    final previous = start.value;
    addTearDown(() => start.value = previous);
    addTearDown(ConnectModeResolver.instance.debugReset);
    addTearDown(DioClient.instance.debugReset);
    ConnectModeResolver.instance.directReachabilityChecker = () async => true;
    ConnectModeResolver.instance.webVpnReachabilityChecker = () async => false;
    DioClient.instance.debugCookieDirectoryPathProvider = (folderName) async =>
        'test/$folderName';
    await DioClient.instance.ensureInitialized();
    final today = DateTime.now();
    SemesterCalendar.instance.semesterStartDate.value = DateTime(
      today.year,
      today.month,
      today.day,
    );
  });

  group('CourseEntry custom fields and week range formatting', () {
    test('serializes and deserializes customId safely', () {
      const custom = CourseEntry(
        courseName: '体能拓展课',
        teacherName: '张教练',
        weekday: 3,
        startLesson: 7,
        endLesson: 8,
        weekRange: '1-16周(双)',
        classroom: '梁林操场',
        campus: '',
        typeSymbol: '自',
        customId: 'custom_123',
      );
      expect(custom.isCustom, isTrue);

      final roundtrip = CourseEntry.fromJson(custom.toJson());
      expect(roundtrip.isCustom, isTrue);
      expect(roundtrip.customId, 'custom_123');
      expect(roundtrip.courseName, '体能拓展课');
      expect(roundtrip.isInWeek(2), isTrue);
      expect(roundtrip.isInWeek(3), isFalse);
    });

    test('formats and parses custom course week ranges', () {
      expect(formatCustomCourseWeekRange(startWeek: 5, endWeek: 5), '5周');
      expect(
        formatCustomCourseWeekRange(
          startWeek: 1,
          endWeek: 12,
          parity: CustomCourseWeekParity.odd,
        ),
        '1-12周(单)',
      );
      final parsed = parseCustomCourseWeekRange('3-15周(双)');
      expect(parsed.startWeek, 3);
      expect(parsed.endWeek, 15);
      expect(parsed.parity, CustomCourseWeekParity.even);
    });
  });

  group('ScheduleService custom course persistence', () {
    test(
      'custom courses survive remote schedule refresh and stay scoped',
      () async {
        final term = ScheduleTermContext.current(DateTime.now());
        ZhengfangAuth.instance.debugSetSession(
          active: true,
          studentId: '20250001',
        );

        final adapter = MockHttpClientAdapter();
        adapter.register('POST', '/jwglxt/kbcx/xskbcx_cxXsKb.html', (_) async {
          return jsonResponse({
            'kbList': [
              {
                'kcmc': '高等数学',
                'xm': '李老师',
                'xqj': '1',
                'jcs': '1-2',
                'zcd': '1-16周',
                'cdmc': '1号楼101',
                'xqmc': '梁林校区',
                'xslxbj': '◆',
              },
            ],
          });
        });
        adapter.register('POST', '/jwglxt/kbcx/xskbcx_cxXsSjk.html', (_) async {
          return jsonResponse({'sjkList': []});
        });
        DioClient.instance.dio.httpClientAdapter = adapter;

        await ScheduleService.instance.saveCustomCourse(
          termContext: term,
          course: const CourseEntry(
            courseName: '体能实践课',
            teacherName: '王老师',
            weekday: 4,
            startLesson: 5,
            endLesson: 6,
            weekRange: '1-16周',
            classroom: '田径场',
            campus: '',
            typeSymbol: '自',
            customId: 'custom_pe_1',
          ),
        );

        final result = await ScheduleService.instance.loadScheduleSnapshot(
          termContext: term,
          studentId: '20250001',
          forceRefresh: true,
        );

        final courses = result.snapshot!.courses;
        expect(
          courses.any((c) => c.courseName == '高等数学' && !c.isCustom),
          isTrue,
        );
        expect(
          courses.any((c) => c.courseName == '体能实践课' && c.isCustom),
          isTrue,
        );

        // Switching user does not leak the custom course.
        ZhengfangAuth.instance.debugSetSession(
          active: true,
          studentId: '20250002',
        );
        final other = ScheduleService.instance.preferredSnapshot(
          termContext: term,
          studentId: '20250002',
        );
        expect(other, isNull);

        // Switching back still restores and allows delete.
        ZhengfangAuth.instance.debugSetSession(
          active: true,
          studentId: '20250001',
        );
        final deleted = await ScheduleService.instance.deleteCustomCourse(
          termContext: term,
          customId: 'custom_pe_1',
        );
        expect(
          deleted!.courses.any((c) => c.customId == 'custom_pe_1'),
          isFalse,
        );
      },
    );
  });

  group('SchedulePage custom course UI flow', () {
    testWidgets('user can add, edit, and delete a custom course', (
      tester,
    ) async {
      final now = DateTime.now();
      final termContext = ScheduleTermContext.current(now);
      ZhengfangAuth.instance.debugSetSession(
        active: true,
        studentId: '2025000001',
      );
      ScheduleService.instance.debugSetSnapshot(
        ScheduleCacheSnapshot(
          studentId: '2025000001',
          termContext: termContext,
          courses: const [
            CourseEntry(
              courseName: '软件工程',
              teacherName: '周老师',
              weekday: 1,
              startLesson: 1,
              endLesson: 2,
              weekRange: '1-18周',
              classroom: '2-301',
              campus: '梁林校区',
              typeSymbol: '◆',
            ),
          ],
          scheduleUpdatedAt: now,
          changeRulesUpdatedAt: now,
          labScheduleSynced: true,
        ),
      );

      final adapter = MockHttpClientAdapter();
      adapter.register('GET', '/jwglxt/kbcx/xskbcx_cxXskbcxIndex.html', (
        _,
      ) async {
        return ResponseBody.fromString('', 200);
      });
      DioClient.instance.dio.httpClientAdapter = adapter;

      await tester.pumpWidget(const MaterialApp(home: SchedulePage()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      Future<void> flushAsync() async {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
      }

      // Open the ⋮ overflow menu and tap the custom course entry.
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('添加自定义课程'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('添加自定义课程'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('custom-course-name-field')),
        '体质健康实践',
      );
      await tester.enterText(
        find.byKey(const ValueKey('custom-course-room-field')),
        '南操场',
      );
      await tester.tap(find.byKey(const ValueKey('custom-course-save-button')));
      await flushAsync();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(ScheduleCustomCourseSheet), findsNothing);
      expect(find.text('体质健康实践'), findsOneWidget);

      // Tap the newly added custom course block to open detail sheet.
      await tester.tap(find.text('体质健康实践'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('课程类型：自定义课程'), findsOneWidget);
      expect(find.text('编辑课程'), findsOneWidget);
      expect(find.text('删除课程'), findsOneWidget);

      // Edit course name.
      await tester.ensureVisible(find.text('编辑课程'));
      await tester.pump();
      await tester.tap(find.text('编辑课程'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('编辑自定义课程'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('custom-course-name-field')),
        '体质测试补考',
      );
      await tester.tap(find.byKey(const ValueKey('custom-course-save-button')));
      await flushAsync();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(ScheduleCustomCourseSheet), findsNothing);
      expect(find.text('体质测试补考'), findsOneWidget);

      // Delete custom course from detail sheet.
      await tester.tap(find.text('体质测试补考'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.ensureVisible(find.text('删除课程'));
      await tester.pump();
      await tester.tap(find.text('删除课程'));
      await flushAsync();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('体质测试补考'), findsNothing);
      expect(find.text('软件工程'), findsOneWidget);
    });
  });
}

ResponseBody jsonResponse(Object data) {
  return ResponseBody.fromString(
    jsonEncode(data),
    200,
    headers: const {
      Headers.contentTypeHeader: ['application/json'],
    },
  );
}
