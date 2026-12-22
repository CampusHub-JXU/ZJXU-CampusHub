import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/academic/exam_model.dart';
import 'package:jxu_campus_hub/core/academic/exam_schedule_block.dart';
import 'package:jxu_campus_hub/core/preferences/preferred_campus.dart';

ExamEntry examEntry({
  String course = '高等数学',
  String kssj = '第1周 周三(2026-03-04) 09:00-11:00',
  String location = '教学楼A301',
  String campus = '梁林校区',
  String examName = '期末考试',
  String seat = '15',
}) {
  return ExamEntry.fromJson({
    'kcmc': course,
    'kch': 'MATH101',
    'kssj': kssj,
    'cdmc': location,
    'cdxqmc': campus,
    'zwh': seat,
    'ksmc': examName,
    'kkxy': '理学院',
    'cxbj': '',
    'xnmc': '2025-2026',
    'xqmmc': '第二学期',
  });
}

void main() {
  group('parseExamClockMinutes', () {
    test('parses H:mm and HH:mm', () {
      expect(parseExamClockMinutes('08:00'), 480);
      expect(parseExamClockMinutes('8:05'), 485);
      expect(parseExamClockMinutes(' 14:30 '), 870);
      expect(parseExamClockMinutes('23:59'), 1439);
    });

    test('returns null for empty or invalid input', () {
      expect(parseExamClockMinutes(''), isNull);
      expect(parseExamClockMinutes('  '), isNull);
      expect(parseExamClockMinutes('abc'), isNull);
      expect(parseExamClockMinutes('12'), isNull);
      expect(parseExamClockMinutes('24:00'), isNull);
      expect(parseExamClockMinutes('12:60'), isNull);
      expect(parseExamClockMinutes('-1:10'), isNull);
    });
  });

  group('examLessonSpan', () {
    test('maps by overlapping lesson slots', () {
      expect(examLessonSpan('09:00', '11:00'), (startLesson: 2, endLesson: 4));
      expect(examLessonSpan('14:00', '16:00'), (startLesson: 6, endLesson: 8));
      expect(examLessonSpan('08:00', '10:00'), (startLesson: 1, endLesson: 3));
      expect(examLessonSpan('08:00', '08:40'), (startLesson: 1, endLesson: 1));
      expect(examLessonSpan('20:00', '20:40'), (
        startLesson: 13,
        endLesson: 13,
      ));
    });

    test('clamps before first / after last lesson', () {
      expect(examLessonSpan('07:00', '07:50'), (startLesson: 1, endLesson: 1));
      expect(examLessonSpan('21:00', '22:00'), (
        startLesson: 13,
        endLesson: 13,
      ));
    });

    test('falls back to nearest following lesson in a gap', () {
      // 12:00-13:00 完全在课间空档，无任何重叠：落到之后最近的下午第一节。
      expect(examLessonSpan('12:00', '13:00'), (startLesson: 6, endLesson: 6));
    });

    test('returns null for missing, reversed or invalid times', () {
      expect(examLessonSpan('', '11:00'), isNull);
      expect(examLessonSpan('09:00', ''), isNull);
      expect(examLessonSpan('11:00', '09:00'), isNull);
      expect(examLessonSpan('09:00', '09:00'), isNull);
      expect(examLessonSpan('bad', '11:00'), isNull);
    });
  });

  group('buildWeekExamBlocks', () {
    final weekOneMonday = DateTime(2026, 3, 2);

    test('uses raw week number when present', () {
      final exam = examEntry(kssj: '第5周 周三(2026-03-04) 09:00-11:00');
      expect(exam.weekNumber, 5);

      // 原文周次优先于日历推算：2026-03-04 按日期是第1周，但原文为第5周。
      expect(
        buildWeekExamBlocks(
          exams: [exam],
          week: 1,
          weekOneStartDate: weekOneMonday,
        ),
        isEmpty,
      );
      final blocks = buildWeekExamBlocks(
        exams: [exam],
        week: 5,
        weekOneStartDate: weekOneMonday,
      );
      expect(blocks, hasLength(1));
      expect(blocks.single.weekday, 3, reason: '星期取 examDate 的真实 weekday');
      expect(blocks.single.startLesson, 2);
      expect(blocks.single.endLesson, 4);
      expect(blocks.single.span, 3);
    });

    test('falls back to date-derived week when raw week is missing', () {
      final exam = examEntry(kssj: '周三(2026-03-04) 09:00-11:00');
      expect(exam.weekNumber, 0);

      final blocks = buildWeekExamBlocks(
        exams: [exam],
        week: 1,
        weekOneStartDate: weekOneMonday,
      );
      expect(blocks, hasLength(1));
      expect(blocks.single.weekday, 3);
    });

    test('skips undated, out-of-range or invalid-time exams', () {
      final undated = examEntry(kssj: '');
      final outOfRange = examEntry(kssj: '周三(2027-06-02) 09:00-11:00');
      final invalidTime = examEntry(kssj: '第1周 周三(2026-03-04) 时间待定');
      final reversed = examEntry(kssj: '第1周 周三(2026-03-04) 11:00-09:00');

      for (final exam in [undated, outOfRange, invalidTime, reversed]) {
        expect(
          buildWeekExamBlocks(
            exams: [exam],
            week: 1,
            weekOneStartDate: weekOneMonday,
          ),
          isEmpty,
          reason: '${exam.examTimeRaw} 不应进入网格',
        );
      }
    });

    test('sorts by start lesson then course name', () {
      final late = examEntry(
        course: '大学物理',
        kssj: '第1周 周三(2026-03-04) 14:00-16:00',
      );
      final early = examEntry(
        course: '高等数学',
        kssj: '第1周 周三(2026-03-04) 09:00-11:00',
      );
      final sameTime = examEntry(
        course: '线性代数',
        kssj: '第1周 周三(2026-03-04) 09:00-11:00',
      );

      final blocks = buildWeekExamBlocks(
        exams: [late, early, sameTime],
        week: 1,
        weekOneStartDate: weekOneMonday,
      );
      expect(blocks.map((b) => b.exam.courseName).toList(), [
        '线性代数',
        '高等数学',
        '大学物理',
      ]);
    });
  });

  group('formatExamLocation', () {
    test('prepends campus for non-preferred campus', () {
      final exam = examEntry(location: '教学楼A301', campus: '本部');
      expect(formatExamLocation(exam, PreferredCampus.lianglin), '教学楼A301 本部');
      expect(formatExamLocation(exam, PreferredCampus.none), '教学楼A301 本部');
    });

    test('strips preferred campus prefix', () {
      final exam = examEntry(location: '梁林校区 教学楼A301', campus: '梁林校区');
      expect(formatExamLocation(exam, PreferredCampus.lianglin), '教学楼A301');
    });

    test('handles empty room or campus', () {
      expect(
        formatExamLocation(
          examEntry(location: '', campus: '梁林校区'),
          PreferredCampus.none,
        ),
        '梁林校区',
      );
      expect(
        formatExamLocation(
          examEntry(location: '教学楼A301', campus: ''),
          PreferredCampus.none,
        ),
        '教学楼A301',
      );
      expect(
        formatExamLocation(
          examEntry(location: '', campus: ''),
          PreferredCampus.none,
        ),
        '',
      );
    });
  });
}
