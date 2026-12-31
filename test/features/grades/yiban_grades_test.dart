import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/core/network/webvpn_routes.dart';
import 'package:jxu_campus_hub/features/grades/grades_model.dart';
import 'package:jxu_campus_hub/features/grades/grades_page.dart';
import 'package:jxu_campus_hub/features/grades/yiban_grade_gateway.dart';
import 'package:jxu_campus_hub/features/grades/yiban_grades_model.dart';
import 'package:jxu_campus_hub/features/grades/yiban_grades_parser.dart';

import '../../helpers/test_setup.dart';

Map<String, dynamic> _row(Map<int, String> cells) => {
  'cells': [
    for (final entry in cells.entries) {'col': entry.key, 'text': entry.value},
  ],
};

GradeEntry _grade({
  String courseName = 'Java 语言程序设计',
  String grade = '79.5',
  double credits = 4,
  double gpa = 3,
  String year = '2025-2026',
  String semester = '2',
  String? semesterCode,
}) => GradeEntry(
  courseName: courseName,
  grade: grade,
  percentageScore: grade,
  gpaPoints: gpa,
  credits: credits,
  academicYear: year,
  semester: semester,
  semesterCode: semesterCode ?? '',
  examType: '',
  assessmentMethod: '考试',
  courseRequirement: '',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('YibanTermRef', () {
    test('maps 教务学年学期 and 正方 codes to 易班 filters', () {
      expect(
        YibanTermRef.fromGrade(
          _grade(year: '2025-2026学年', semester: '第一学期', semesterCode: '3'),
        ),
        const YibanTermRef(academicYear: '2025-2026', semester: '1'),
      );
      expect(
        YibanTermRef.fromGrade(
          _grade(year: '2025-26', semester: '2', semesterCode: '12'),
        ),
        const YibanTermRef(academicYear: '2025-2026', semester: '2'),
      );
      expect(
        YibanTermRef.fromGrade(
          _grade(year: '2026-2027', semester: '3', semesterCode: '16'),
        ),
        const YibanTermRef(academicYear: '2026-2027', semester: '3'),
      );
      expect(
        YibanTermRef.fromGradeTermKey('2025-2026|第一学期'),
        const YibanTermRef(academicYear: '2025-2026', semester: '1'),
      );
      expect(YibanTermRef.fromGradeTermKey('全部'), isNull);
    });
  });

  group('YibanGradesParser', () {
    test('extracts 成绩单 class ranks and ignores other tables', () {
      final ref = const YibanTermRef(academicYear: '2025-2026', semester: '2');
      final parsed = YibanGradesParser.parseTerm(
        ref: ref,
        rows: [
          _row({0: '2025-2026学年第2学期'}),
          _row({6: '秋收之硕'}),
          _row({6: '总课程数：12'}),
          _row({6: '总学分：28'}),
          _row({6: '总绩点：37.8'}),
          _row({3: '成绩影响榜'}),
          _row({2: '课程名称', 6: '课程成绩', 9: '班级排名'}),
          _row({2: '美术鉴赏H', 6: 'A', 9: '3'}),
          _row({3: '险险踏过及格线'}),
          _row({2: '课程名称', 6: '课程成绩', 9: '学分', 10: '绩点'}),
          _row({2: '中国近现代史纲要', 6: 'D-', 9: '2', 10: '1'}),
          _row({3: '成绩单'}),
          _row({3: '成绩总分超过班级69.7%的同学'}),
          _row({2: '课程名称', 5: '课程成绩', 7: '学分', 8: '绩点', 10: '班排名'}),
          _row({2: 'Java语言程序设计', 5: '79.5', 7: '4', 8: '3', 10: '5'}),
          _row({2: '大学英语(实用英语翻译)', 5: '82', 7: '2.0', 8: '3.3', 10: '2'}),
          _row({2: '中国近现代史纲要', 5: 'D-', 7: '2', 8: '1', 10: '6'}),
        ],
      );

      expect(parsed.percentile, '69.7');
      expect(parsed.totalCourses, 12);
      expect(parsed.totalCredits, 28);
      expect(parsed.totalGpa, 37.8);
      // 只取成绩单 3 门，不把成绩影响榜/险过表里的重复展示纳入。
      expect(parsed.courses, hasLength(3));
      expect(
        parsed.findCourse(_grade(courseName: 'Java语言程序设计'))?.classRank,
        '5',
      );
      expect(
        parsed.findCourse(_grade(courseName: '大学英语（实用英语翻译）'))?.classRank,
        '2',
      );
    });

    test('returns empty term without crashing when no courses', () {
      final ref = const YibanTermRef(academicYear: '2026-2027', semester: '2');
      final parsed = YibanGradesParser.parseTerm(
        ref: ref,
        rows: [
          _row({0: '2026-2027学年第2学期'}),
          _row({6: '总课程数：0'}),
          _row({6: '总学分：0'}),
          _row({6: '总绩点：0'}),
          _row({2: '课程名称', 5: '课程成绩', 7: '学分', 8: '绩点', 10: '班排名'}),
        ],
      );
      expect(parsed.isEmpty, isTrue);
      expect(parsed.totalCourses, 0);
      expect(parsed.percentile, '');
    });
  });

  group('YibanGradesSnapshot', () {
    test(
      'merges class rank and percentile onto copies without changing original',
      () {
        const snapshot = YibanGradesSnapshot(
          terms: {
            '2025-2026|2': YibanTermGrades(
              ref: YibanTermRef(academicYear: '2025-2026', semester: '2'),
              percentile: '69.7',
              courses: [
                YibanCourseRank(
                  courseName: 'Java语言程序设计',
                  grade: '79.5',
                  credits: 4,
                  gpaPoints: 3,
                  classRank: '5',
                ),
                YibanCourseRank(
                  courseName: '大学物理C1',
                  grade: '86',
                  credits: 3.5,
                  gpaPoints: 3.7,
                  classRank: '1',
                ),
              ],
            ),
          },
        );

        final original = _grade(
          year: '2025-2026学年',
          semester: '第二学期',
          // 课程名空格不同仍应匹配。
        );
        final unmatched = _grade(courseName: '未在易班出现的课程', semester: '第二学期');
        final merged = snapshot.applyToGrades([original, unmatched]);

        expect(original.yibanRank, '');
        expect(merged.first.yibanRank, '5');
        expect(merged.first.courseName, 'Java 语言程序设计');
        expect(merged.last.yibanRank, '');
        // 总分统计只保存在学期统计里，展示官方百分比而不猜测班级人数/名次。
        expect(
          snapshot.terms['2025-2026|2']!.classRankSummary,
          '超过班级 69.7% 同学',
        );
        expect(
          const YibanTermGrades(
            ref: YibanTermRef(academicYear: '2026-2027', semester: '1'),
            percentile: '54.55',
          ).classRankSummary,
          '超过班级 54.55% 同学',
        );
        // 回归：50% 在 24 人班与 30 人班都成立，不能把班级人数和名次写死成 30 人。
        expect(
          const YibanTermGrades(
            ref: YibanTermRef(academicYear: '2025-2026', semester: '2'),
            percentile: '50',
          ).classRankSummary,
          '超过班级 50% 同学',
        );
        expect(
          const YibanTermGrades(
            ref: YibanTermRef(academicYear: '2025-2026', semester: '2'),
            percentile: '101',
          ).classRankSummary,
          '',
        );
        expect(
          const YibanTermGrades(
            ref: YibanTermRef(academicYear: '2025-2026', semester: '2'),
          ).classRankSummary,
          '',
        );
      },
    );

    test('round-trips cache JSON', () {
      const snapshot = YibanGradesSnapshot(
        terms: {
          '2026-2027|1': YibanTermGrades(
            ref: YibanTermRef(academicYear: '2026-2027', semester: '1'),
            percentile: '54.55',
            totalCourses: 3,
            totalCredits: 2.5,
            totalGpa: 12,
            courses: [
              YibanCourseRank(
                courseName: 'Java 语言程序设计课程设计',
                grade: '优秀',
                credits: 1,
                gpaPoints: 4,
                classRank: '4',
              ),
            ],
          ),
        },
      );

      final restored = YibanGradesSnapshot.fromJson(snapshot.toJson())!;
      final term = restored.terms['2026-2027|1']!;
      expect(term.percentile, '54.55');
      expect(term.totalCourses, 3);
      expect(term.courses.single.classRank, '4');
      expect(
        term.findCourse(_grade(courseName: 'Java 语言程序设计课程设计'))?.classRank,
        '4',
      );
    });
  });

  group('YibanGradeGateway.classifyLoadedUrl', () {
    test('recognizes report page, webvpn proxy, auth and error pages', () {
      expect(
        YibanGradeGateway.classifyLoadedUrl(
          'https://mobilehall.zjxu.edu.cn/webroot/decision/view/report?viewlet=x&op=h5',
        ),
        YibanGradeLoadOutcome.ready,
      );
      expect(
        YibanGradeGateway.classifyLoadedUrl(
          WebVpnRoutes.buildProxyUrl(
            'https://mobilehall.zjxu.edu.cn/webroot/decision/view/report?viewlet=x',
          ),
        ),
        YibanGradeLoadOutcome.ready,
      );
      expect(
        YibanGradeGateway.classifyLoadedUrl(
          'https://newca.zjxu.edu.cn/cas/login?service=x',
        ),
        YibanGradeLoadOutcome.authFailure,
      );
      expect(
        YibanGradeGateway.classifyLoadedUrl(
          'https://mobilehall.zjxu.edu.cn/mportal/ssoLogin.html?ticket=ST-1',
        ),
        YibanGradeLoadOutcome.intermediate,
      );
      expect(
        YibanGradeGateway.classifyLoadedUrl('https://example.com/error'),
        YibanGradeLoadOutcome.errorPage,
      );
    });
  });

  testWidgets('grades page displays injected yiban rank and percentile', (
    tester,
  ) async {
    await resetTestEnvironment();
    ZhengfangAuth.instance.debugSetSession(active: true, studentId: '20250001');

    final snapshot = const YibanGradesSnapshot(
      terms: {
        '2025-2026|2': YibanTermGrades(
          ref: YibanTermRef(academicYear: '2025-2026', semester: '2'),
          percentile: '69.7',
          courses: [
            YibanCourseRank(
              courseName: 'Java语言程序设计',
              grade: '79.5',
              credits: 4,
              gpaPoints: 3,
              classRank: '5',
            ),
          ],
        ),
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GradesPage(
            fetchGrades: (_, {bool forceRefresh = false}) async => [
              _grade(semester: '第二学期'),
            ],
            fetchYiban: (_, terms, {bool forceRefresh = false}) async =>
                snapshot,
          ),
        ),
      ),
    );
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.text('Java 语言程序设计'), findsOneWidget);
    expect(find.textContaining('班排名 5'), findsOneWidget);
    expect(find.text('当前总分班级排名：超过班级 69.7% 同学'), findsOneWidget);
  });

  testWidgets('shows in-app authorization action when yiban auth is required', (
    tester,
  ) async {
    await resetTestEnvironment();
    ZhengfangAuth.instance.debugSetSession(active: true, studentId: '20250001');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GradesPage(
            fetchGrades: (_, {bool forceRefresh = false}) async => [
              _grade(semester: '第二学期'),
            ],
            fetchYiban: (_, terms, {bool forceRefresh = false}) async {
              throw const YibanGradeAuthException();
            },
          ),
        ),
      ),
    );
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.byKey(const Key('yiban_auth_action')), findsOneWidget);
    expect(find.text('需完成一次易班授权'), findsOneWidget);
    expect(find.text('去授权'), findsOneWidget);
  });
}
