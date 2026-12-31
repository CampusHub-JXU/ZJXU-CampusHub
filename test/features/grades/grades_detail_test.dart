import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/auth/connect_mode_resolver.dart';
import 'package:jxu_campus_hub/core/auth/credential_store.dart';
import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/core/network/dio_client.dart';
import 'package:jxu_campus_hub/features/grades/grades_model.dart';
import 'package:jxu_campus_hub/features/grades/grades_page.dart';
import 'package:jxu_campus_hub/features/grades/grades_service.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/credential_store_test_ext.dart';
import '../../helpers/mock_http_client_adapter.dart';
import '../../helpers/test_setup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    const pathProviderChannel = MethodChannel(
      'plugins.flutter.io/path_provider',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(pathProviderChannel, (call) async {
      if (call.method == 'getApplicationDocumentsDirectory' ||
          call.method == 'getApplicationSupportDirectory') {
        return Directory.systemTemp.path;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(pathProviderChannel, null),
    );
    await resetTestEnvironment();
    addTearDown(ConnectModeResolver.instance.debugReset);
    addTearDown(DioClient.instance.debugReset);
    ConnectModeResolver.instance.directReachabilityChecker = () async => true;
    ConnectModeResolver.instance.webVpnReachabilityChecker = () async => false;
    DioClient.instance.debugCookieDirectoryPathProvider = (folderName) async =>
        'test/$folderName';
    await DioClient.instance.ensureInitialized();
  });

  group('GradesService.parseGradeDetailResponse', () {
    test('parses #subtab 3-column HTML breakdown table', () {
      const html = '''
        <table id="subtab" class="datelist">
          <thead><tr><th>成绩分项</th><th>比例</th><th>成绩</th></tr></thead>
          <tbody>
            <tr><td>平时</td><td>30%</td><td>92</td></tr>
            <tr><td>期末</td><td>70%</td><td>88</td></tr>
            <tr><td>总评</td><td></td><td>89</td></tr>
          </tbody>
        </table>
      ''';
      final items = GradesService.parseGradeDetailResponse(html);
      expect(items, hasLength(3));
      expect(items[0].name, '平时');
      expect(items[0].weight, '30%');
      expect(items[0].score, '92');
      expect(items[0].weightFraction, closeTo(0.30, 0.001));
      expect(items[1].name, '期末');
      expect(items[1].weight, '70%');
      expect(items[1].score, '88');
      expect(items[2].isTotal, isTrue);
      expect(items[2].score, '89');
    });

    test('parses combined bracketed 2-column format', () {
      const html = '''
        <table id="subtab">
          <tbody>
            <tr><td>【 平时(40%) 】</td><td>90</td></tr>
            <tr><td>【 期末（60％） 】</td><td>85</td></tr>
          </tbody>
        </table>
      ''';
      final items = GradesService.parseGradeDetailResponse(html);
      expect(items, hasLength(2));
      expect(items[0].name, '平时');
      expect(items[0].weight, '40%');
      expect(items[0].score, '90');
      expect(items[1].name, '期末');
      expect(items[1].weight, '60%');
      expect(items[1].score, '85');
    });

    test('parses JSON items payload', () {
      final items = GradesService.parseGradeDetailResponse({
        'items': [
          {'xmblmc': '平时', 'xmbl': '30%', 'xmcj': '95'},
          {'xmblmc': '总评', 'xmbl': '', 'xmcj': '92'},
        ],
      });
      expect(items, hasLength(2));
      expect(items[0].name, '平时');
      expect(items[0].weight, '30%');
      expect(items[0].score, '95');
      expect(items[1].isTotal, isTrue);
    });

    test('returns empty list for empty table and throws on login HTML', () {
      expect(
        GradesService.parseGradeDetailResponse('<table id="subtab"></table>'),
        isEmpty,
      );
      expect(
        () => GradesService.parseGradeDetailResponse(
          '<html><title>教学综合信息服务平台</title><form action="/jwglxt/xtgl/login_slogin.html"><input id="yhm" name="yhm" /><input id="mm" name="mm" /></form></html>',
        ),
        throwsA(isA<GradesAuthExpiredException>()),
      );
    });
  });

  group('GradesService.fetchGradeDetail', () {
    test(
      'returns legacy-cache guidance when teachingClassId is empty',
      () async {
        ZhengfangAuth.instance.debugSetSession(
          active: true,
          studentId: '20250001',
        );
        await CredentialStore.instance.saveZhengfangSession('20250001');

        const entry = GradeEntry(
          courseName: '高等数学',
          grade: '90',
          percentageScore: '90',
          gpaPoints: 4.0,
          credits: 5.0,
          academicYear: '2025-2026',
          semester: '1',
          examType: '正常考试',
          assessmentMethod: '考试',
          courseRequirement: '必修',
        );
        final result = await GradesService.instance.fetchGradeDetail(
          '20250001',
          entry,
        );
        expect(result.items, isEmpty);
        expect(result.unavailableReason, '当前为旧版缓存数据，刷新成绩后可查看分项占比');
      },
    );

    test(
      'missing term codes reports missing params instead of no-data',
      () async {
        ZhengfangAuth.instance.debugSetSession(
          active: true,
          studentId: '20250001',
        );
        await CredentialStore.instance.saveZhengfangSession('20250001');

        var hits = 0;
        final adapter = MockHttpClientAdapter();
        adapter.register('POST', '/jwglxt/cjcx/cjcx_cxCjxqGjh.html', (
          options,
        ) async {
          hits++;
          return ResponseBody.fromString('', 200);
        });
        DioClient.instance.dio.httpClientAdapter = adapter;

        const entry = GradeEntry(
          courseName: '无学期课程',
          grade: '85',
          percentageScore: '85',
          gpaPoints: 3.5,
          credits: 2.0,
          academicYear: '',
          semester: '',
          examType: '',
          assessmentMethod: '',
          courseRequirement: '',
          teachingClassId: 'JXB_NO_TERM',
        );

        final result = await GradesService.instance.fetchGradeDetail(
          '20250001',
          entry,
        );
        expect(result.items, isEmpty);
        expect(result.unavailableReason, contains('学年学期'));
        // 缺参数时不发请求，更不能把「没查到」说成「教务未公开」。
        expect(hits, 0);
      },
    );

    test('posts cjcx_cxCjxqGjh.html and caches detail result', () async {
      ZhengfangAuth.instance.debugSetSession(
        active: true,
        studentId: '20250001',
      );
      await CredentialStore.instance.saveZhengfangSession('20250001');

      var hits = 0;
      final adapter = MockHttpClientAdapter();
      adapter.register('POST', '/jwglxt/cjcx/cjcx_cxCjxqGjh.html', (
        options,
      ) async {
        hits++;
        expect(options.queryParameters['gnmkdm'], 'N305005');
        expect(options.queryParameters['su'], '20250001');
        expect(options.data, contains('xnm=2025'));
        expect(options.data, contains('xqm=3'));
        expect(options.data, contains('jxb_id=JXB_101'));
        return ResponseBody.fromString(
          '<table id="subtab"><tbody><tr><td>平时</td><td>30%</td><td>94</td></tr></tbody></table>',
          200,
          headers: const {
            Headers.contentTypeHeader: ['text/html;charset=UTF-8'],
          },
        );
      });
      DioClient.instance.dio.httpClientAdapter = adapter;

      const entry = GradeEntry(
        courseName: '大学英语',
        grade: '90',
        percentageScore: '90',
        gpaPoints: 4.0,
        credits: 2.0,
        academicYear: '2025-2026',
        semester: '第一学期',
        examType: '正常考试',
        assessmentMethod: '考试',
        courseRequirement: '必修',
        academicYearCode: '2025',
        semesterCode: '3',
        teachingClassId: 'JXB_101',
      );

      final first = await GradesService.instance.fetchGradeDetail(
        '20250001',
        entry,
      );
      final second = await GradesService.instance.fetchGradeDetail(
        '20250001',
        entry,
      );
      expect(hits, 1);
      expect(first.items.single.name, '平时');
      expect(second.items.single.score, '94');

      await GradesService.instance.fetchGradeDetail(
        '20250001',
        entry,
        forceRefresh: true,
      );
      expect(hits, 2);
    });
  });

  group('GradesPage breakdown detail sheet UI', () {
    testWidgets('旧账号分项过期不能关闭上层对话框或清空新账号成绩', (tester) async {
      final auth = ZhengfangAuth.instance;
      auth.debugSetSession(active: true, studentId: 'A');
      final pending = Completer<GradeDetailResult>();
      await tester.pumpWidget(
        MaterialApp(
          home: GradesPage(
            fetchGrades: (owner, {bool forceRefresh = false}) async => [
              GradeEntry.fromJson({
                'kcmc': '$owner课程',
                'cj': '88',
                'xnmmc': '2025-2026',
                'xqmmc': '第一学期',
              }),
            ],
            fetchGradeDetail: (_, _, {bool forceRefresh = false}) =>
                pending.future,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('A课程'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final context = tester.element(find.text('成绩构成与占比'));
      unawaited(
        showDialog<void>(
          context: context,
          builder: (_) => const AlertDialog(title: Text('保留对话框')),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      auth.debugSetSession(active: true, studentId: 'B');
      pending.completeError(const GradesAuthExpiredException());
      await tester.pumpAndSettle();
      expect(find.text('保留对话框'), findsOneWidget);
      Navigator.of(tester.element(find.text('保留对话框'))).pop();
      await tester.pumpAndSettle();
      expect(find.text('B课程'), findsOneWidget);
      expect(find.text('成绩构成与占比'), findsNothing);
    });

    testWidgets('tapping a course opens detail sheet and supports retry', (
      tester,
    ) async {
      ZhengfangAuth.instance.debugSetSession(
        active: true,
        studentId: '20250001',
      );

      const entry = GradeEntry(
        courseName: '数据结构',
        grade: '89',
        percentageScore: '89',
        gpaPoints: 3.9,
        credits: null,
        academicYear: '2025-2026',
        semester: '1',
        examType: '正常考试',
        assessmentMethod: '考试',
        courseRequirement: '必修',
        academicYearCode: '2025',
        semesterCode: '3',
        teachingClassId: 'JXB_DS_1',
        teacherName: '陈教授',
        collegeName: '信息科学与工程学院',
        courseCode: 'CS201',
        courseCategory: '专业核心课',
        yibanRank: '3',
        courseMark: '正常',
        remark: '期末缓考',
        teachingClassName: '2025-2026-1-数据结构-01',
      );

      var attempt = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: GradesPage(
            fetchGrades: (_, {bool forceRefresh = false}) async => [entry],
            fetchGradeDetail: (_, _, {bool forceRefresh = false}) async {
              attempt++;
              if (attempt == 1) {
                throw const GradesRequestException('临时超时');
              }
              return const GradeDetailResult(
                items: [
                  GradeBreakdownItem(name: '平时', weight: '30%', score: '92'),
                  GradeBreakdownItem(name: '期末', weight: '70%', score: '88'),
                  GradeBreakdownItem(name: '总评', weight: '', score: '89'),
                ],
              );
            },
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('数据结构'), findsOneWidget);
      await tester.tap(find.text('数据结构'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('成绩构成与占比'), findsOneWidget);
      expect(find.text('-- 学分'), findsOneWidget);
      expect(find.text('班排名 3'), findsNothing);
      expect(find.text('班排名'), findsOneWidget);
      expect(find.text('排名来源'), findsOneWidget);
      expect(find.text('易班「我的成绩」'), findsOneWidget);
      // 课程详情只展示该课程的「班排名」，总分班级排名只留在概览卡。
      expect(find.text('当前总分班级排名'), findsNothing);
      expect(find.text('共 33 人，第 15 名'), findsNothing);
      expect(find.textContaining('超过班级'), findsNothing);
      expect(find.text('课程代码'), findsOneWidget);
      expect(find.text('CS201'), findsOneWidget);
      expect(find.text('备注'), findsOneWidget);
      expect(find.text('期末缓考'), findsOneWidget);
      // 课程类别/教学班/课程标记默认收在「更多」里。
      expect(find.text('课程类别'), findsNothing);
      expect(find.text('教学班'), findsNothing);
      expect(find.text('课程标记'), findsNothing);
      expect(find.text('更多'), findsOneWidget);

      await tester.ensureVisible(find.text('更多'));
      await tester.tap(find.text('更多'));
      await tester.pump();
      expect(find.text('课程类别'), findsOneWidget);
      expect(find.text('专业核心课'), findsOneWidget);
      expect(find.text('教学班'), findsOneWidget);
      expect(find.text('2025-2026-1-数据结构-01'), findsOneWidget);
      expect(find.text('课程标记'), findsOneWidget);
      expect(find.text('正常'), findsOneWidget);
      expect(find.text('收起'), findsOneWidget);
      expect(find.textContaining('信息科学与工程学院'), findsOneWidget);
      expect(find.textContaining('临时超时'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);

      await tester.ensureVisible(find.text('重试'));
      await tester.tap(find.text('重试'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('平时'), findsOneWidget);
      expect(find.text('30%'), findsOneWidget);
      expect(find.text('92'), findsOneWidget);
      expect(find.text('期末'), findsOneWidget);
      expect(find.text('70%'), findsOneWidget);
      expect(find.text('88'), findsOneWidget);
      expect(find.text('总评'), findsOneWidget);

      ZhengfangAuth.instance.debugSetSession(active: true, studentId: 'B');
      await tester.pumpAndSettle();
      expect(find.text('成绩构成与占比'), findsNothing);
      expect(find.text('平时'), findsNothing);
    });
  });
}
