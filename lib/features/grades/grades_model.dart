class GradeEntry {
  const GradeEntry({
    required this.courseName,
    required this.grade,
    required this.percentageScore,
    required this.gpaPoints,
    required this.credits,
    required this.academicYear,
    required this.semester,
    required this.examType,
    required this.assessmentMethod,
    required this.courseRequirement,
    this.academicYearCode = '',
    this.semesterCode = '',
    this.teachingClassId = '',
    this.courseCode = '',
    this.teacherName = '',
    this.courseCategory = '',
    this.collegeName = '',
  });

  final String courseName;
  final String grade;
  final String percentageScore;
  final double gpaPoints;
  final double? credits;
  final String academicYear;
  final String semester;
  final String examType;
  final String assessmentMethod;
  final String courseRequirement;
  final String academicYearCode;
  final String semesterCode;
  final String teachingClassId;
  final String courseCode;
  final String teacherName;
  final String courseCategory;
  final String collegeName;

  factory GradeEntry.fromJson(Map<String, dynamic> json) {
    final credits = double.tryParse(json['xf']?.toString() ?? '');
    return GradeEntry(
      courseName: json['kcmc'] as String? ?? '',
      grade: json['cj'] as String? ?? '',
      percentageScore: json['bfzcj'] as String? ?? '',
      gpaPoints: double.tryParse(json['jd'] as String? ?? '0') ?? 0.0,
      credits: credits != null && credits.isFinite ? credits : null,
      academicYear: json['xnmmc'] as String? ?? '',
      semester: json['xqmmc'] as String? ?? '',
      examType: json['ksxz'] as String? ?? '',
      assessmentMethod: json['khfsmc'] as String? ?? '',
      courseRequirement: json['kcxzmc'] as String? ?? '',
      academicYearCode: json['xnm']?.toString() ?? '',
      semesterCode: json['xqm']?.toString() ?? '',
      teachingClassId: json['jxb_id']?.toString() ?? '',
      courseCode: (json['kch'] ?? json['kch_id'])?.toString() ?? '',
      teacherName: json['jsxm']?.toString() ?? '',
      courseCategory: json['kclbmc']?.toString() ?? '',
      collegeName: json['kkbmmc']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
    'kcmc': courseName,
    'cj': grade,
    'bfzcj': percentageScore,
    'jd': gpaPoints.toString(),
    'xf': credits?.toString(),
    'xnmmc': academicYear,
    'xqmmc': semester,
    'ksxz': examType,
    'khfsmc': assessmentMethod,
    'kcxzmc': courseRequirement,
    if (academicYearCode.isNotEmpty) 'xnm': academicYearCode,
    if (semesterCode.isNotEmpty) 'xqm': semesterCode,
    if (teachingClassId.isNotEmpty) 'jxb_id': teachingClassId,
    if (courseCode.isNotEmpty) 'kch': courseCode,
    if (teacherName.isNotEmpty) 'jsxm': teacherName,
    if (courseCategory.isNotEmpty) 'kclbmc': courseCategory,
    if (collegeName.isNotEmpty) 'kkbmmc': collegeName,
  };
}

/// 单条成绩分项构成（如平时、期中、期末、总评）。
class GradeBreakdownItem {
  const GradeBreakdownItem({
    required this.name,
    required this.weight,
    required this.score,
  });

  final String name;
  final String weight;
  final String score;

  /// 是否为汇总行：`总评` / `总成绩` / `总分` 等写法都不参与占比条。
  bool get isTotal {
    final label = name.trim();
    return label.contains('总评') ||
        label.contains('总成绩') ||
        label == '总分' ||
        label == '总评分';
  }

  /// 解析比例（如 `'30%'` -> `0.30`）；总评或非数值返回 null。
  double? get weightFraction {
    if (isTotal || weight.isEmpty) return null;
    final cleaned = weight.replaceAll('%', '').replaceAll('％', '').trim();
    final value = double.tryParse(cleaned);
    if (value == null || value <= 0 || value > 100) return null;
    return value / 100.0;
  }
}

/// 课程成绩详情查询结果。
class GradeDetailResult {
  const GradeDetailResult({required this.items, this.unavailableReason});

  final List<GradeBreakdownItem> items;
  final String? unavailableReason;
}
