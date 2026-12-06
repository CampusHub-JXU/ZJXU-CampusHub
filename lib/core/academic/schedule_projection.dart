import '../semester/schedule_term_context.dart';
import 'schedule_cache_snapshot.dart';
import 'schedule_change_rule.dart';
import 'schedule_date_override.dart';
import 'schedule_model.dart';

// Allow advance notices in the display without treating dates as term proof.
const _notificationPreSemesterWindow = Duration(days: 60);

/// Composes the legacy facade's read model from independently stored inputs.
ScheduleCacheSnapshot projectScheduleSnapshot(
  ScheduleCacheSnapshot remote,
  Iterable<ScheduleDateOverride> localOverrides, {
  Iterable<CourseEntry> customCourses = const [],
}) {
  final scopedRules = remote.changeRules
      .where(
        (rule) =>
            rule.termContext == null || rule.termContext == remote.termContext,
      )
      .toList();
  final scopedOverrides = localOverrides.where(
    (override) =>
        override.termContext == null ||
        override.termContext == remote.termContext,
  );
  final customList = customCourses.toList();
  final baseCourses = remote.courses.where((course) => !course.isCustom);
  final projectedCourses =
      customList.isEmpty && baseCourses.length == remote.courses.length
      ? remote.courses
      : List<CourseEntry>.unmodifiable([...baseCourses, ...customList]);
  return remote.copyWith(
    courses: projectedCourses,
    changeRules: scopedRules,
    dateOverrides: List.unmodifiable(scopedOverrides),
    clearChangeRulesUpdatedAt: scopedRules.isEmpty,
  );
}

/// 将按周解析出的规则按原文合并，供通知列表展示。
List<CourseChangeNotice> projectCourseChangeNotices({
  required List<CourseEntry> courses,
  required List<CourseChangeRule> changeRules,
  required ScheduleTermContext termContext,
  required ScheduleTermContext currentTerm,
  required DateTime semesterStart,
}) {
  final grouped = <String, List<CourseChangeRule>>{};
  for (final rule in changeRules) {
    if (!_isVisibleCourseChangeRule(
      rule,
      termContext,
      currentTerm,
      semesterStart,
    )) {
      continue;
    }
    grouped.putIfAbsent(rule.noticeSignature, () => []).add(rule);
  }

  return [
    for (final rules in grouped.values)
      _buildCourseChangeNotice(rules, courses),
  ];
}

bool _isVisibleCourseChangeRule(
  CourseChangeRule rule,
  ScheduleTermContext termContext,
  ScheduleTermContext currentTerm,
  DateTime semesterStart,
) {
  // A message's explicit term always outranks its publication date.
  if (rule.termContext != null) return rule.termContext == termContext;

  final publishedAt = rule.publishedAt;
  if (publishedAt == null) return true;

  // Do not use today's date to censor notices while viewing a history term.
  if (termContext != currentTerm) return true;

  final configuredStart = _normalizeDate(semesterStart);
  // ScheduleTermContext.current is a month-based heuristic only.  It is used
  // here to reject an unrelated global calendar setting, never as term proof.
  if (ScheduleTermContext.current(configuredStart) != termContext) {
    return true;
  }

  final earliestVisible = configuredStart.subtract(
    _notificationPreSemesterWindow,
  );
  return !_normalizeDate(publishedAt).isBefore(earliestVisible);
}

DateTime _normalizeDate(DateTime date) =>
    DateTime(date.year, date.month, date.day);

CourseChangeNotice _buildCourseChangeNotice(
  List<CourseChangeRule> rules,
  List<CourseEntry> courses,
) {
  if (rules.isNotEmpty &&
      rules.every((rule) => _findReflectedCourse(rule, courses) != null)) {
    return CourseChangeNotice(
      rule: rules.first,
      status: CourseChangeNoticeStatus.reflected,
      effectiveCourse: _findReflectedCourse(rules.first, courses),
    );
  }
  return CourseChangeNotice(
    rule: rules.first,
    status: CourseChangeNoticeStatus.unapplied,
  );
}

CourseEntry? _findReflectedCourse(
  CourseChangeRule rule,
  List<CourseEntry> courses,
) {
  final lesson = rule.targetLesson ?? rule.originalLesson;
  if (lesson == null) return null;

  for (final course in courses) {
    if (!course.hasScheduleChange ||
        course.weekday != lesson.weekday ||
        course.startLesson != lesson.startLesson ||
        course.endLesson != lesson.endLesson) {
      continue;
    }
    if (!course.isInWeek(lesson.week)) continue;
    if (!matchesCourseName(course.courseName, rule.courseName ?? '')) {
      continue;
    }
    final teacher = rule.teacherName?.trim() ?? '';
    if (teacher.isEmpty || course.teacherName.trim() != teacher) {
      continue;
    }
    final classroom = rule.classroom?.trim() ?? '';
    if (classroom.isEmpty || course.classroom.trim() != classroom) {
      continue;
    }
    return course;
  }
  return null;
}

List<CourseEntry> mergeLabSchedule(
  List<CourseEntry> main,
  List<CourseEntry> labs,
) {
  if (labs.isEmpty) return main;
  final replacedWeeks = <CourseEntry, Set<int>>{};
  final additions = <CourseEntry>[];
  final seen =
      <
        (String, String, String, String, int, int, int, String, String, String)
      >{};
  for (final lab in labs) {
    final week = int.parse(lab.weekRange.replaceAll('周', ''));
    final candidates = main.where((course) {
      if (course.weekday != lab.weekday ||
          course.startLesson != lab.startLesson ||
          course.endLesson != lab.endLesson ||
          !course.isInWeek(week) ||
          !const {'◇', '●', '★'}.contains(course.typeSymbol)) {
        return false;
      }
      if (course.courseCode.isNotEmpty && lab.courseCode.isNotEmpty) {
        return course.courseCode == lab.courseCode;
      }
      return course.courseName.replaceAll(RegExp(r'\s'), '') ==
          lab.courseName.replaceAll(RegExp(r'\s'), '');
    }).toList();
    // 只替换同课、同节次的唯一实践类条目，不猜测同名课的归属。
    final existing = candidates.length == 1 ? candidates.single : null;
    if (existing != null) (replacedWeeks[existing] ??= {}).add(week);
    final entry = _copyLabCourse(
      lab,
      courseName: existing?.courseName,
      teacherName: lab.teacherName.isEmpty ? existing?.teacherName : null,
      classroom: lab.classroom.isEmpty ? existing?.classroom : null,
      campus: lab.campus.isEmpty ? existing?.campus : null,
      typeSymbol: existing?.typeSymbol,
      hasScheduleChange: existing?.hasScheduleChange,
    );
    if (seen.add((
      entry.courseCode,
      entry.courseName,
      entry.labProject,
      entry.weekRange,
      entry.weekday,
      entry.startLesson,
      entry.endLesson,
      entry.teacherName,
      entry.classroom,
      entry.campus,
    ))) {
      additions.add(entry);
    }
  }
  final retained = <CourseEntry>[];
  for (final course in main) {
    final excluded = replacedWeeks[course];
    if (excluded == null) {
      retained.add(course);
      continue;
    }
    // 只裁掉实际匹配的周次，保留主表的其余排课。
    final remaining = course.weekRangeExcluding(excluded);
    if (remaining != null) {
      retained.add(_copyLabCourse(course, weekRange: remaining));
    }
  }
  return [...retained, ...additions];
}

CourseEntry _copyLabCourse(
  CourseEntry course, {
  String? courseName,
  String? teacherName,
  String? classroom,
  String? campus,
  String? typeSymbol,
  String? weekRange,
  bool? hasScheduleChange,
}) => CourseEntry(
  courseName: courseName ?? course.courseName,
  courseCode: course.courseCode,
  labProject: course.labProject,
  teacherName: teacherName ?? course.teacherName,
  weekday: course.weekday,
  startLesson: course.startLesson,
  endLesson: course.endLesson,
  weekRange: weekRange ?? course.weekRange,
  classroom: classroom ?? course.classroom,
  campus: campus ?? course.campus,
  typeSymbol: typeSymbol ?? course.typeSymbol,
  hasScheduleChange: hasScheduleChange ?? course.hasScheduleChange,
  fromLabSchedule: course.fromLabSchedule,
  customId: course.customId,
);
