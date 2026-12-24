import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/academic/exam_model.dart';
import 'package:jxu_campus_hub/core/academic/exam_schedule_block.dart';
import 'package:jxu_campus_hub/core/academic/schedule_constants.dart';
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
  const row = scheduleGridSlotHeight;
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

  group('examAxisOffsetForMinutes', () {
    test('interpolates inside a lesson slot proportionally', () {
      expect(
        examAxisOffsetForMinutes(parseExamClockMinutes('08:30')!),
        .75 * row,
      );
      expect(
        examAxisOffsetForMinutes(parseExamClockMinutes('09:00')!),
        1.375 * row,
      );
      expect(
        examAxisOffsetForMinutes(parseExamClockMinutes('10:40')!),
        3.25 * row,
      );
      expect(
        examAxisOffsetForMinutes(parseExamClockMinutes('14:00')!),
        5.75 * row,
      );
      expect(
        examAxisOffsetForMinutes(parseExamClockMinutes('18:30')!),
        10 * row,
      );
      expect(
        examAxisOffsetForMinutes(parseExamClockMinutes('20:30')!),
        12.75 * row,
      );
    });

    test('maps slot boundaries and gaps to row edges', () {
      expect(examAxisOffsetForMinutes(parseExamClockMinutes('08:00')!), 0);
      expect(examAxisOffsetForMinutes(parseExamClockMinutes('08:40')!), row);
      expect(examAxisOffsetForMinutes(parseExamClockMinutes('08:45')!), row);
      expect(
        examAxisOffsetForMinutes(parseExamClockMinutes('10:30')!),
        3 * row,
      );
      expect(
        examAxisOffsetForMinutes(parseExamClockMinutes('16:00')!),
        8 * row,
      );
      // 课间空档折叠到下一行顶部。
      expect(
        examAxisOffsetForMinutes(parseExamClockMinutes('12:00')!),
        5 * row,
      );
      expect(
        examAxisOffsetForMinutes(parseExamClockMinutes('17:30')!),
        10 * row,
      );
    });

    test('clamps before the first and after the last lesson', () {
      expect(examAxisOffsetForMinutes(parseExamClockMinutes('07:30')!), 0);
      expect(
        examAxisOffsetForMinutes(parseExamClockMinutes('21:00')!),
        13 * row,
      );
    });

    test('examAxisRangeForTime rejects missing, reversed or invalid input', () {
      expect(examAxisRangeForTime('', '11:00'), isNull);
      expect(examAxisRangeForTime('09:00', ''), isNull);
      expect(examAxisRangeForTime('11:00', '09:00'), isNull);
      expect(examAxisRangeForTime('09:00', '09:00'), isNull);
      expect(examAxisRangeForTime('bad', '11:00'), isNull);
      expect(examAxisRangeForTime('08:30', '10:30'), (
        top: .75 * row,
        bottom: 3 * row,
      ));
    });
  });

  group('buildWeekExamBlocks', () {
    final weekOneMonday = DateTime(2026, 3, 2);

    test('当天待定考试不按零点判为已结束，异常时刻不截取为有效时间', () {
      final today = DateTime.now().toIso8601String().substring(0, 10);
      for (final raw in ['待定', '109:00-11:00', '09:60-11:00', '22:00-01:00']) {
        final exam = examEntry(kssj: '($today) $raw');
        expect(exam.timeRange, isEmpty);
        expect(exam.isPast, isFalse);
        expect(exam.examTimeRaw, contains(raw));
      }
    });

    test('待定考试按学期和周分开，非法日期不进位，倒挂时间不猜跨夜', () {
      final missing = examEntry(kssj: '待定');
      final invalid = examEntry(kssj: '(2026-02-30) 09:00-10:00');
      final incomplete = examEntry(kssj: '(2026-03-04) 09:00');
      final reversed = examEntry(kssj: '(2026-03-05) 22:00-01:00');
      final next = examEntry(kssj: '(2026-03-09) 待定');
      final result = scheduleExamsForWeek(
        exams: [missing, invalid, incomplete, reversed, next, examEntry()],
        week: 1,
        weekOneStartDate: weekOneMonday,
        axisHeight: 64,
      );
      expect(result.undatedExams, [missing, invalid]);
      expect(result.unscheduledExams, [incomplete, reversed]);
      expect(result.blocks.single.topOffset, 88);
      expect(result.blocks.single.height, 152);
    });

    test('places by exam date, ignoring a mismatched raw week label', () {
      final exam = examEntry(kssj: '第5周 周三(2026-03-04) 09:00-11:00');
      expect(exam.weekNumber, 5);

      // 定位周次以日期为准：2026-03-04 落在第 1 周，不会因为原文写第 5 周
      // 而跑到第 5 周去（否则在表头日期对应的那一周会看不到这场考试）。
      expect(
        buildWeekExamBlocks(
          exams: [exam],
          week: 5,
          weekOneStartDate: weekOneMonday,
        ),
        isEmpty,
      );
      final blocks = buildWeekExamBlocks(
        exams: [exam],
        week: 1,
        weekOneStartDate: weekOneMonday,
      );
      expect(blocks, hasLength(1));
      final block = blocks.single;
      expect(block.weekday, 3, reason: '星期取 examDate 的真实 weekday');
      expect(block.startLesson, 2);
      expect(block.endLesson, 4);
      expect(block.span, 3);
      expect(block.topOffset, 1.375 * row);
      expect(block.height, 2.375 * row);
    });

    test('maps the six real exams from the device screenshots', () {
      // 第 17 周 = 12/21–12/27（与课表表头一致）。
      final weekOne = DateTime(2026, 8, 31);
      final exams = [
        examEntry(course: '马克思主义基本原理', kssj: '第17周 周7(2026-12-27) 10:40-11:40'),
        examEntry(course: '数据库原理及应用', kssj: '第19周 周4(2027-01-07) 18:30-20:30'),
        examEntry(course: '大学物理C2', kssj: '第19周 周7(2027-01-10) 18:30-20:30'),
        examEntry(course: '数据结构', kssj: '第19周 周7(2027-01-10) 14:00-16:00'),
        examEntry(course: '数字逻辑', kssj: '第20周 周3(2027-01-13) 14:00-16:00'),
        examEntry(course: '线性代数B', kssj: '第20周 周3(2027-01-13) 08:30-10:30'),
      ];

      Map<String, List<ScheduleExamBlock>> byWeek(int week) {
        final blocks = buildWeekExamBlocks(
          exams: exams,
          week: week,
          weekOneStartDate: weekOne,
        );
        return {
          for (final b in blocks) b.exam.courseName: [b],
        };
      }

      final week17 = byWeek(17);
      expect(week17.keys, ['马克思主义基本原理']);
      final marx = week17['马克思主义基本原理']!.single;
      expect(marx.weekday, 7);
      expect(marx.topOffset, 3.25 * row);
      expect(marx.height, 1.375 * row);
      expect((marx.startLesson, marx.endLesson), (4, 5));

      final week19 = byWeek(19);
      expect(week19.keys.toSet(), {'数据库原理及应用', '大学物理C2', '数据结构'});
      final db = week19['数据库原理及应用']!.single;
      expect(db.weekday, 4);
      expect(db.topOffset, 10 * row);
      expect(db.height, 2.75 * row);
      expect((db.startLesson, db.endLesson), (11, 13));
      final physics = week19['大学物理C2']!.single;
      expect(physics.weekday, 7);
      expect(physics.topOffset, 10 * row);
      expect(physics.height, 2.75 * row);
      final ds = week19['数据结构']!.single;
      expect(ds.weekday, 7);
      expect(ds.topOffset, 5.75 * row);
      expect(ds.height, 2.25 * row);
      expect((ds.startLesson, ds.endLesson), (6, 8));

      final week20 = byWeek(20);
      expect(week20.keys.toSet(), {'线性代数B', '数字逻辑'});
      final algebra = week20['线性代数B']!.single;
      expect(algebra.weekday, 3);
      expect(algebra.topOffset, .75 * row);
      expect(algebra.height, 2.25 * row);
      expect((algebra.startLesson, algebra.endLesson), (1, 3));
      final logic = week20['数字逻辑']!.single;
      expect(logic.weekday, 3);
      expect(logic.topOffset, 5.75 * row);
      expect(logic.height, 2.25 * row);
    });

    test('keeps a visible minimum height in gaps and at grid edges', () {
      final gap = buildWeekExamBlocks(
        exams: [examEntry(kssj: '第1周 周三(2026-03-04) 12:00-13:00')],
        week: 1,
        weekOneStartDate: weekOneMonday,
      ).single;
      expect(gap.topOffset, 5 * row);
      expect(gap.height, scheduleExamMinBlockHeight);
      expect((gap.startLesson, gap.endLesson), (6, 6));

      final afterLast = buildWeekExamBlocks(
        exams: [examEntry(kssj: '第1周 周三(2026-03-04) 21:00-22:00')],
        week: 1,
        weekOneStartDate: weekOneMonday,
      ).single;
      expect(afterLast.topOffset, 13 * row - scheduleExamMinBlockHeight);
      expect(afterLast.height, scheduleExamMinBlockHeight);
      expect((afterLast.startLesson, afterLast.endLesson), (13, 13));

      final beforeFirst = buildWeekExamBlocks(
        exams: [examEntry(kssj: '第1周 周三(2026-03-04) 07:00-07:50')],
        week: 1,
        weekOneStartDate: weekOneMonday,
      ).single;
      expect(beforeFirst.topOffset, 0);
      expect(beforeFirst.height, scheduleExamMinBlockHeight);
      expect((beforeFirst.startLesson, beforeFirst.endLesson), (1, 1));
    });

    test('works when the raw week label is missing', () {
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
