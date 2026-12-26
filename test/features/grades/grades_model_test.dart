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
        'kch': 'MATH101',
        'jsxm': '张老师',
        'kclbmc': '公共基础课',
        'kkbmmc': '理学院',
        'kccjpm': '12/98',
        'kcbj': '正常',
        'bzxx': '缓考',
        'jxbmc': '2025-2026-1-高等数学-01',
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
      expect(entry.courseCode, 'MATH101');
      expect(entry.teacherName, '张老师');
      expect(entry.courseCategory, '公共基础课');
      expect(entry.collegeName, '理学院');
      // 教务处不提供排名：即使响应里带旧字段也不应误当作排名。
      expect(entry.yibanRank, '');
      expect(entry.toJson().containsKey('kccjpm'), isFalse);
      expect(entry.courseMark, '正常');
      expect(entry.remark, '缓考');
      expect(entry.teachingClassName, '2025-2026-1-高等数学-01');
      final restored = GradeEntry.fromJson(entry.toJson());
      expect(restored.yibanRank, '');
      expect(restored.courseCode, 'MATH101');
      expect(restored.courseCategory, '公共基础课');
      expect(restored.collegeName, '理学院');
      expect(restored.courseMark, '正常');
      expect(restored.remark, '缓考');
      expect(restored.teachingClassName, '2025-2026-1-高等数学-01');
      final merged = restored.withYiban(rank: '3');
      expect(merged.yibanRank, '3');
      expect(merged.toJson().containsKey('kccjpm'), isFalse);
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
      expect(entry.yibanRank, '');
      expect(entry.courseMark, '');
      expect(entry.remark, '');
      expect(entry.teachingClassName, '');
      expect(GradeEntry.fromJson({'pm': 3}).yibanRank, '');
      expect(GradeEntry.fromJson({'kccjpm': '7/50'}).yibanRank, '');
      expect(GradeEntry.fromJson({'bjpm': '2/35'}).yibanRank, '');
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
