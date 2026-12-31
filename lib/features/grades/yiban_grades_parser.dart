import 'yiban_grades_model.dart';

/// 解析易班「我的成绩」FineReport 报表 `page_content` 的单元格数据。
///
/// 报表模板固定分为：汇总卡、成绩影响榜、险险踏过及格线、磕磕绊绊终过关、
/// 成绩单。班排名只取「成绩单」表格的「班排名」列；其他表格没有该列
/// 或仅作展示，不参与排名合并。
class YibanGradesParser {
  const YibanGradesParser._();

  static YibanTermGrades parseTerm({
    required YibanTermRef ref,
    required List<dynamic> rows,
  }) {
    final texts = <String>[];
    final rowMaps = <Map<int, String>>[];

    for (final rawRow in rows) {
      final row = _rowCells(rawRow);
      if (row.isEmpty) continue;
      rowMaps.add(row);
      texts.addAll(row.values);
    }

    final percentileMatch = RegExp(r'成绩总分超过班级\s*([0-9]+(?:\.[0-9]+)?)\s*%')
        .firstMatch(texts.join(' '));
    final percentile = percentileMatch?.group(1)?.trim() ?? '';

    final headerIndex = rowMaps.indexWhere((row) {
      final values = row.values.toSet();
      return values.contains('课程名称') && values.contains('班排名');
    });

    final courses = <YibanCourseRank>[];
    if (headerIndex >= 0) {
      final header = rowMaps[headerIndex];
      final courseColumn = _columnOf(header, '课程名称');
      final gradeColumn = _columnOf(header, '课程成绩');
      final creditsColumn = _columnOf(header, '学分');
      final gpaColumn = _columnOf(header, '绩点');
      final rankColumn = _columnOf(header, '班排名');

      for (var index = headerIndex + 1; index < rowMaps.length; index++) {
        final row = rowMaps[index];
        final courseName = _valueAt(row, courseColumn);
        final grade = _valueAt(row, gradeColumn);
        if (courseName.isEmpty && grade.isEmpty) continue;
        if (courseName == '课程名称' || grade == '课程成绩') break;
        if (courseName == '成绩影响榜' ||
            courseName == '成绩单' ||
            courseName == '险险踏过及格线' ||
            courseName == '磕磕绊绊终过关') {
          break;
        }
        if (courseName.isEmpty) continue;
        courses.add(
          YibanCourseRank(
            courseName: courseName,
            grade: grade,
            credits: _parseDouble(_valueAt(row, creditsColumn)),
            gpaPoints: _parseDouble(_valueAt(row, gpaColumn)),
            classRank: _valueAt(row, rankColumn),
          ),
        );
      }
    }

    return YibanTermGrades(
      ref: ref,
      percentile: percentile,
      totalCourses: _parseInt(_findLabelValue(texts, '总课程数')),
      totalCredits: _parseDouble(_findLabelValue(texts, '总学分')),
      totalGpa: _parseDouble(_findLabelValue(texts, '总绩点')),
      courses: List.unmodifiable(courses),
    );
  }

  static Map<int, String> _rowCells(Object? rawRow) {
    if (rawRow is! Map) return const {};
    final rawCells = rawRow['cells'];
    if (rawCells is! List) return const {};
    final cells = <int, String>{};
    for (final rawCell in rawCells) {
      if (rawCell is! Map) continue;
      final colRaw = rawCell['col'] ?? rawCell['c'];
      final col = colRaw is int
          ? colRaw
          : int.tryParse(colRaw?.toString() ?? '');
      if (col == null) continue;
      var text = rawCell['text'] ?? rawCell['t'];
      if (text == null) {
        final value = rawCell['value'];
        if (value is Map && value['type'] == 'text') text = value['text'];
      }
      final cleaned = text?.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
      if (cleaned != null && cleaned.isNotEmpty) cells[col] = cleaned;
    }
    return cells;
  }

  static int? _columnOf(Map<int, String> header, String label) {
    for (final entry in header.entries) {
      if (entry.value == label) return entry.key;
    }
    return null;
  }

  static String _valueAt(Map<int, String> row, int? column) {
    if (column == null) return '';
    return row[column] ?? '';
  }

  static String _findLabelValue(List<String> texts, String label) {
    final pattern = RegExp('$label\\s*[：:]\\s*([0-9]+(?:\\.[0-9]+)?)');
    for (final text in texts) {
      final match = pattern.firstMatch(text);
      if (match != null) return match.group(1) ?? '';
    }
    return '';
  }

  static int? _parseInt(String raw) => int.tryParse(raw.trim());

  static double? _parseDouble(String raw) {
    final value = double.tryParse(raw.trim());
    return value != null && value.isFinite ? value : null;
  }
}
