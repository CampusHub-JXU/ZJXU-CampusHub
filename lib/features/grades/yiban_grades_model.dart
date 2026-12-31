import 'package:flutter/foundation.dart';

import 'grades_model.dart';

/// 易班「我的成绩」筛选参数：学年（`2025-2026`）+ 学期（`1`/`2`/`3`）。
@immutable
class YibanTermRef {
  const YibanTermRef({required this.academicYear, required this.semester});

  /// `2025-2026`。
  final String academicYear;

  /// 易班筛选器使用的学期编号：`1` 第一学期，`2` 第二学期，`3` 第三学期。
  final String semester;

  String get key => '$academicYear|$semester';

  static YibanTermRef? fromGrade(GradeEntry grade) {
    final year = normalizeAcademicYear(grade.academicYear);
    final semesterCode = semesterCodeOf(grade);
    if (year.isEmpty || semesterCode.isEmpty) return null;
    return YibanTermRef(academicYear: year, semester: semesterCode);
  }

  /// 从成绩页当前选中的 `学年|学期` key 还原易班筛选参数。
  static YibanTermRef? fromGradeTermKey(String? key) {
    if (key == null || key.isEmpty) return null;
    final separator = key.indexOf('|');
    if (separator <= 0 || separator >= key.length - 1) return null;
    final year = normalizeAcademicYear(key.substring(0, separator));
    final semesterCode = semesterCodeFromLabel(key.substring(separator + 1));
    if (year.isEmpty || semesterCode.isEmpty) return null;
    return YibanTermRef(academicYear: year, semester: semesterCode);
  }

  static List<YibanTermRef> fromGrades(Iterable<GradeEntry> grades) {
    final seen = <String>{};
    final refs = <YibanTermRef>[];
    for (final grade in grades) {
      final ref = fromGrade(grade);
      if (ref != null && seen.add(ref.key)) refs.add(ref);
    }
    return refs;
  }

  static String normalizeAcademicYear(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return '';
    final match = RegExp(r'(\d{4})\s*[-–—~至]\s*(\d{2,4})').firstMatch(text);
    if (match == null) return '';
    final start = match.group(1)!;
    final rawEnd = match.group(2)!;
    final end = rawEnd.length == 2 ? '${start.substring(0, 2)}$rawEnd' : rawEnd;
    return '$start-$end';
  }

  /// 将成绩页学期标签/代码统一成易班筛选器的 `1`/`2`/`3`。
  static String semesterCodeOf(GradeEntry grade) {
    final byLabel = semesterCodeFromLabel(grade.semester);
    if (byLabel.isNotEmpty) return byLabel;
    // 正方 `xqm` 代码：3=第一学期，12=第二学期，16=第三学期。
    return switch (grade.semesterCode.trim()) {
      '3' => '1',
      '12' => '2',
      '16' => '3',
      _ => '',
    };
  }

  static String semesterCodeFromLabel(String raw) {
    final label = raw.trim();
    if (label.isEmpty) return '';
    if (label == '第一学期' ||
        label == '1' ||
        label.contains('一') ||
        label.contains('秋')) {
      return '1';
    }
    if (label == '第二学期' ||
        label == '2' ||
        label.contains('二') ||
        label.contains('春')) {
      return '2';
    }
    if (label == '第三学期' ||
        label == '3' ||
        label.contains('三') ||
        label.contains('短') ||
        label.contains('夏')) {
      return '3';
    }
    return '';
  }

  Map<String, dynamic> toJson() => {
    'academicYear': academicYear,
    'semester': semester,
  };

  static YibanTermRef? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final year = normalizeAcademicYear(raw['academicYear']?.toString() ?? '');
    final semester = raw['semester']?.toString().trim() ?? '';
    if (year.isEmpty || semester.isEmpty) return null;
    return YibanTermRef(academicYear: year, semester: semester);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is YibanTermRef &&
          other.academicYear == academicYear &&
          other.semester == semester;

  @override
  int get hashCode => Object.hash(academicYear, semester);

  @override
  String toString() => 'YibanTermRef($key)';
}

/// 易班成绩单单行（含班排名）。
@immutable
class YibanCourseRank {
  const YibanCourseRank({
    required this.courseName,
    required this.grade,
    required this.credits,
    required this.gpaPoints,
    required this.classRank,
  });

  final String courseName;
  final String grade;
  final double? credits;
  final double? gpaPoints;

  /// 易班报表「班排名」列原文。
  final String classRank;

  String get normalizedCourseName => normalizeYibanCourseName(courseName);
  String get normalizedGrade => normalizeYibanGrade(grade);

  Map<String, dynamic> toJson() => {
    'courseName': courseName,
    'grade': grade,
    'credits': credits,
    'gpaPoints': gpaPoints,
    'classRank': classRank,
  };

  static YibanCourseRank? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final courseName = raw['courseName']?.toString().trim() ?? '';
    if (courseName.isEmpty) return null;
    double? number(Object? value) {
      if (value is num) return value.toDouble();
      return double.tryParse(value?.toString().trim() ?? '');
    }

    return YibanCourseRank(
      courseName: courseName,
      grade: raw['grade']?.toString().trim() ?? '',
      credits: number(raw['credits']),
      gpaPoints: number(raw['gpaPoints']),
      classRank: raw['classRank']?.toString().trim() ?? '',
    );
  }
}

/// 单个学年学期的易班统计与课程班排名。
@immutable
class YibanTermGrades {
  const YibanTermGrades({
    required this.ref,
    this.percentile = '',
    this.totalCourses,
    this.totalCredits,
    this.totalGpa,
    this.courses = const [],
  });

  final YibanTermRef ref;

  /// 易班「成绩总分超过班级 xx% 的同学」中的数值原文（如 `54.55`）。
  final String percentile;
  final int? totalCourses;
  final double? totalCredits;
  final double? totalGpa;
  final List<YibanCourseRank> courses;

  bool get isEmpty => courses.isEmpty;

  /// 概览卡直接展示的总分百分比文案（学校官方口径），如 `超过班级 69.7% 同学`。
  ///
  /// 百分比四舍五入后不能唯一反推班级人数与名次（例如 50% 在 24 人班和
  /// 30 人班都成立），因此不在这里估算「共 N 人，第 X 名」误导用户。
  String get classRankSummary {
    final value = percentile.trim();
    final parsed = double.tryParse(value);
    if (parsed == null || !parsed.isFinite || parsed < 0 || parsed > 100) {
      return '';
    }
    return '超过班级 $value% 同学';
  }

  YibanCourseRank? findCourse(GradeEntry grade) {
    final target = normalizeYibanCourseName(grade.courseName);
    if (target.isEmpty) return null;
    final candidates = courses
        .where((course) => course.normalizedCourseName == target)
        .toList();
    if (candidates.isEmpty) return null;
    if (candidates.length == 1) return candidates.first;

    int score(YibanCourseRank candidate) {
      var value = 0;
      final credits = grade.credits;
      if (credits != null &&
          candidate.credits != null &&
          (credits - candidate.credits!).abs() < 0.01) {
        value += 4;
      }
      if (candidate.normalizedGrade == normalizeYibanGrade(grade.grade)) {
        value += 3;
      }
      if (grade.gpaPoints > 0 &&
          candidate.gpaPoints != null &&
          (grade.gpaPoints - candidate.gpaPoints!).abs() < 0.01) {
        value += 2;
      }
      if (candidate.classRank.isNotEmpty) value += 1;
      return value;
    }

    candidates.sort((a, b) => score(b).compareTo(score(a)));
    return candidates.first;
  }

  Map<String, dynamic> toJson() => {
    'ref': ref.toJson(),
    'percentile': percentile,
    'totalCourses': totalCourses,
    'totalCredits': totalCredits,
    'totalGpa': totalGpa,
    'courses': courses.map((course) => course.toJson()).toList(),
  };

  static YibanTermGrades? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final ref = YibanTermRef.fromJson(raw['ref']);
    if (ref == null) return null;
    double? number(Object? value) {
      if (value is num) return value.toDouble();
      return double.tryParse(value?.toString().trim() ?? '');
    }

    final rawCourses = raw['courses'];
    final courses = <YibanCourseRank>[];
    if (rawCourses is List) {
      for (final item in rawCourses) {
        final parsed = YibanCourseRank.fromJson(item);
        if (parsed != null) courses.add(parsed);
      }
    }
    return YibanTermGrades(
      ref: ref,
      percentile: raw['percentile']?.toString().trim() ?? '',
      totalCourses: raw['totalCourses'] is num
          ? (raw['totalCourses'] as num).toInt()
          : int.tryParse(raw['totalCourses']?.toString().trim() ?? ''),
      totalCredits: number(raw['totalCredits']),
      totalGpa: number(raw['totalGpa']),
      courses: List.unmodifiable(courses),
    );
  }
}

/// 易班成绩快照：按学年学期保存班排名与学期统计。
@immutable
class YibanGradesSnapshot {
  const YibanGradesSnapshot({this.terms = const {}});

  static const empty = YibanGradesSnapshot();

  final Map<String, YibanTermGrades> terms;

  bool coversAll(Iterable<YibanTermRef> refs) =>
      refs.every((ref) => terms.containsKey(ref.key));

  YibanTermGrades? forTerm(YibanTermRef? ref) =>
      ref == null ? null : terms[ref.key];

  /// 将单门课程班排名合并到成绩条目副本上，不改写原教务条目；
  /// 学期总分排名不进入课程条目，只在概览卡使用。
  List<GradeEntry> applyToGrades(Iterable<GradeEntry> grades) {
    if (terms.isEmpty) return grades.toList(growable: false);
    return [
      for (final grade in grades)
        () {
          final ref = YibanTermRef.fromGrade(grade);
          final term = forTerm(ref);
          if (term == null) return grade;
          final rank = term.findCourse(grade)?.classRank.trim() ?? '';
          if (rank.isEmpty) return grade;
          return grade.withYiban(rank: rank);
        }(),
    ];
  }

  Map<String, dynamic> toJson() => {
    'terms': terms.values.map((term) => term.toJson()).toList(),
  };

  static YibanGradesSnapshot? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final rawTerms = raw['terms'];
    if (rawTerms is! List) return null;
    final terms = <String, YibanTermGrades>{};
    for (final item in rawTerms) {
      final parsed = YibanTermGrades.fromJson(item);
      if (parsed != null) terms[parsed.ref.key] = parsed;
    }
    return YibanGradesSnapshot(terms: Map.unmodifiable(terms));
  }
}

/// 易班课程名归一化：去空白、统一全角 ASCII、忽略大小写。
String normalizeYibanCourseName(String raw) {
  final normalized = _normalizeAsciiWidth(raw)
      .replaceAll(RegExp(r'\s+'), '')
      .replaceAll('（', '(')
      .replaceAll('）', ')')
      .replaceAll('＋', '+')
      .replaceAll('－', '-')
      .toLowerCase();
  return normalized;
}

/// 易班成绩等级归一化：去空白、统一全角 ASCII。
String normalizeYibanGrade(String raw) =>
    _normalizeAsciiWidth(raw)
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll('＋', '+')
        .replaceAll('－', '-')
        .toLowerCase();

String _normalizeAsciiWidth(String input) {
  final buffer = StringBuffer();
  for (final rune in input.runes) {
    if (rune >= 0xFF01 && rune <= 0xFF5E) {
      buffer.writeCharCode(rune - 0xFEE0);
    } else if (rune == 0x3000) {
      buffer.write(' ');
    } else {
      buffer.writeCharCode(rune);
    }
  }
  return buffer.toString();
}
