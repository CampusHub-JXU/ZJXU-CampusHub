import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/app/profile_overview_loader.dart';
import 'package:jxu_campus_hub/features/grades/grades_model.dart';
import 'package:jxu_campus_hub/features/grades/progress/academic_progress_model.dart';
import 'package:jxu_campus_hub/features/my/profile_overview.dart';

GradeEntry _grade({
  required String course,
  required String score,
  double gpa = 4.0,
  double credits = 3.0,
}) => GradeEntry(
  courseName: course,
  grade: score,
  percentageScore: score,
  gpaPoints: gpa,
  credits: credits,
  academicYear: '2025-2026',
  semester: '第一学期',
  examType: '',
  assessmentMethod: '',
  courseRequirement: '',
);

RequirementNode _leaf({required String id, double? earned, double? required}) =>
    RequirementNode(
      id: id,
      name: id,
      isLeaf: true,
      earnedCredits: earned,
      requiredCredits: required,
    );

void main() {
  group('ProfileOverview 空态', () {
    test('全部来源缺失时为空概览，所有数值字段为 null', () {
      const overview = ProfileOverview();
      expect(overview.isEmpty, isTrue);
      expect(overview.gpa, isNull);
      expect(overview.averageScore, isNull);
      expect(overview.gradedCredits, isNull);
      expect(overview.earnedCredits, isNull);
      expect(overview.requiredCredits, isNull);
      expect(overview.coursesPassed, isNull);
      expect(overview.coursesPlanned, isNull);
      expect(overview.cardBalance, isNull);
      expect(overview.termLabel, isNull);
    });

    test('空成绩列表不产生 0 学分或 0 绩点', () {
      final overview = buildProfileOverviewFromParts(grades: const []);
      expect(overview.isEmpty, isTrue);
      expect(overview.gpa, isNull);
      expect(overview.gradedCredits, isNull);
      expect(overview.coursesPlanned, isNull);
    });

    test('只有空白学期标签视为未知', () {
      final overview = buildProfileOverviewFromParts(termLabel: '   ');
      expect(overview.termLabel, isNull);
      expect(overview.isEmpty, isTrue);
    });
  });

  group('ProfileOverview 成绩派生', () {
    test('按学分加权计算 GPA，并给出均分与计绩点学分', () {
      final overview = buildProfileOverviewFromParts(
        grades: [
          _grade(course: 'A', score: '90', gpa: 4.0, credits: 4),
          _grade(course: 'B', score: '80', gpa: 3.0, credits: 2),
        ],
        gradesUpdatedAt: DateTime(2026, 3, 1),
      );
      expect(overview.gpa, closeTo((4 * 4 + 3 * 2) / 6, 1e-9));
      expect(overview.averageScore, closeTo(85, 1e-9));
      expect(overview.gradedCredits, closeTo(6, 1e-9));
      expect(overview.gradesUpdatedAt, DateTime(2026, 3, 1));
      expect(overview.isEmpty, isFalse);
    });

    test('等级制课程不计绩点：GPA 与学分缺失，均分仍保留', () {
      final overview = buildProfileOverviewFromParts(
        grades: [_grade(course: '体育', score: '', gpa: 0, credits: 1)],
      );
      expect(overview.gpa, isNull);
      expect(overview.gradedCredits, isNull);
      expect(overview.averageScore, isNull);
      // 有成绩缓存但没有可用于概览的数值时仍是空概览，UI 显示空态。
      expect(overview.isEmpty, isTrue);
    });
  });

  group('ProfileOverview 学业进度', () {
    test('只累加末节点学分，不重复计入中间容器', () {
      final report = AcademicProgressReport(
        summary: const AcademicProgressSummary(
          gpa: '3.8',
          planTotal: 40,
          planPassed: 36,
        ),
        roots: [
          RequirementNode(
            id: 'root',
            name: '培养方案',
            requiredCredits: 100,
            earnedCredits: 100,
            children: [
              _leaf(id: 'a', earned: 12.5, required: 20),
              _leaf(id: 'b', earned: 7.5, required: 10),
            ],
          ),
        ],
      );
      final overview = buildProfileOverviewFromParts(
        progress: report,
        progressUpdatedAt: DateTime(2026, 4, 1),
      );
      expect(overview.earnedCredits, closeTo(20, 1e-9));
      expect(overview.requiredCredits, closeTo(30, 1e-9));
      expect(overview.coursesPassed, 36);
      expect(overview.coursesPlanned, 40);
      expect(overview.progressUpdatedAt, DateTime(2026, 4, 1));
      expect(overview.isEmpty, isFalse);
    });

    test('末节点未给学分数时返回 null，而不是 0', () {
      final report = AcademicProgressReport(
        summary: const AcademicProgressSummary(),
        roots: [
          RequirementNode(
            id: 'root',
            name: '培养方案',
            children: [_leakNoCredits()],
          ),
        ],
      );
      final overview = buildProfileOverviewFromParts(progress: report);
      expect(overview.earnedCredits, isNull);
      expect(overview.requiredCredits, isNull);
      expect(overview.coursesPassed, isNull);
      expect(overview.isEmpty, isTrue);
    });

    test('部分末节点缺值时只累加有值的节点', () {
      final report = AcademicProgressReport(
        summary: const AcademicProgressSummary(),
        roots: [
          RequirementNode(
            id: 'root',
            name: '培养方案',
            children: [
              _leaf(id: 'a', earned: 5, required: 8),
              _leaf(id: 'b'),
              _leaf(id: 'c', earned: 3),
            ],
          ),
        ],
      );
      final overview = buildProfileOverviewFromParts(progress: report);
      expect(overview.earnedCredits, closeTo(8, 1e-9));
      expect(overview.requiredCredits, closeTo(8, 1e-9));
    });
  });

  group('ProfileOverview 一卡通余额', () {
    test('0 元是真实余额，不是缺失', () {
      final overview = buildProfileOverviewFromParts(
        cardBalance: 0,
        balanceUpdatedAt: DateTime(2026, 5, 1),
      );
      expect(overview.cardBalance, 0);
      expect(overview.balanceUpdatedAt, DateTime(2026, 5, 1));
      expect(overview.isEmpty, isFalse);
    });

    test('无余额时不带更新时间', () {
      final overview = buildProfileOverviewFromParts(
        balanceUpdatedAt: DateTime(2026, 5, 1),
      );
      expect(overview.cardBalance, isNull);
      expect(overview.balanceUpdatedAt, isNull);
    });
  });
}

RequirementNode _leakNoCredits() =>
    const RequirementNode(id: 'x', name: 'x', isLeaf: true);
