import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/features/grades/grades_model.dart';

void main() {
  group('GradeEntry.fromJson', () {
    test('parses complete grade payload', () {
      final entry = GradeEntry.fromJson({
        'kcmc': '高等数学',
        'cj': '优秀',
        'bfzcj': '95',
        'jd': '4.8',
        'xf': '5.0',
        'xnmmc': '2025-2026',
        'xqmmc': '第一学期',
        'ksxz': '正常考试',
        'khfsmc': '考试',
        'kcxzmc': '必修',
      });

      expect(entry.courseName, '高等数学');
      expect(entry.grade, '优秀');
      expect(entry.percentageScore, '95');
      expect(entry.gpaPoints, 4.8);
      expect(entry.credits, 5.0);
      expect(entry.academicYear, '2025-2026');
      expect(entry.semester, '第一学期');
      expect(entry.examType, '正常考试');
      expect(entry.assessmentMethod, '考试');
      expect(entry.courseRequirement, '必修');
    });

    test('falls back safely for missing and invalid values', () {
      final entry = GradeEntry.fromJson({
        'kcmc': null,
        'jd': 'NaN',
        'xf': 'invalid',
      });

      expect(entry.courseName, '');
      expect(entry.grade, '');
      expect(entry.percentageScore, '');
      expect(entry.gpaPoints.isNaN, isTrue);
      expect(entry.credits, isNull);
      expect(GradeEntry.fromJson(entry.toJson()).credits, isNull);
      expect(GradeEntry.fromJson({'xf': 'NaN'}).credits, isNull);
      expect(GradeEntry.fromJson({'xf': '0'}).credits, 0);
      expect(entry.academicYear, '');
      expect(entry.semester, '');
      expect(entry.examType, '');
      expect(entry.assessmentMethod, '');
      expect(entry.courseRequirement, '');
    });
  });

  group('GradeBreakdownItem.isTotal', () {
    test('汇总行写法不参与占比条', () {
      for (final label in ['总评', '总评成绩', '总成绩', '总分']) {
        final item = GradeBreakdownItem(
          name: label,
          weight: '100%',
          score: '88',
        );
        expect(item.isTotal, isTrue, reason: label);
        // 即使接口给了 100% 权重，汇总行也不能再占一段占比条。
        expect(item.weightFraction, isNull, reason: label);
      }
    });

    test('普通分项（含「成绩」字样）仍参与占比条', () {
      for (final label in ['平时', '平时成绩', '期末成绩', '期中', '实验']) {
        final item = GradeBreakdownItem(
          name: label,
          weight: '30%',
          score: '90',
        );
        expect(item.isTotal, isFalse, reason: label);
        expect(item.weightFraction, closeTo(0.3, 1e-9), reason: label);
      }
    });
  });
}
