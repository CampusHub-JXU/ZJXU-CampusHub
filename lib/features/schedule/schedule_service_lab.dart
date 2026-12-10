part of 'schedule_remote_source.dart';

// 学生课表页的 xskbcx.js / BaseJqGrid 配置：独立的只读分页查询。
const _labSchedulePath = '/xssygl/sykbcx_cxSykbcxxsIndex.html';
const _labPageSize = 50; // 教务分页器支持的大小
const _maxLabPages = 20;

extension on ScheduleRemoteSource {
  /// 附表复用已验证的直连路线，不单独恢复登录。
  /// null 表示取数未完成，不等同于教务返回空附表。
  Future<List<CourseEntry>?> _loadLabSchedule({
    required String studentId,
    required int revision,
    required int year,
    required int term,
  }) async {
    final auth = ZhengfangAuth.instance;
    final courses = <CourseEntry>[];
    final rowIds = <String>{};
    int? totalPages;
    int? totalRows;
    var rowsRead = 0;
    try {
      for (var page = 1; page <= _maxLabPages; page++) {
        // 每页复查总预算：多跳分页不得绕过外层操作的统一 deadline。
        CampusQueryOperation.current?.check();
        if (!isScheduleIdentityCurrent(studentId, revision)) return null;
        final response = await AcademicAuthGuard.queryDirectFirst(
          (mode) => auth
              .academicDioForMode(mode)
              .post<dynamic>(
                auth.buildPortalUrl(_labSchedulePath, mode: mode),
                queryParameters: {
                  'doType': 'query',
                  'gnmkdm': 'N2151',
                  'su': studentId,
                },
                data:
                    'xnm=$year&xqm=$term&kzlx=ck&_search=false'
                    '&queryModel.showCount=$_labPageSize&queryModel.currentPage=$page'
                    '&queryModel.sortName=&queryModel.sortOrder=asc',
                options: Options(
                  contentType: 'application/x-www-form-urlencoded',
                  followRedirects: false,
                  headers: {
                    'Referer': _scheduleReferer(auth, studentId, mode),
                    'X-Requested-With': 'XMLHttpRequest',
                  },
                ),
              ),
          const ScheduleAuthExpiredException(),
        );
        if (!isScheduleIdentityCurrent(studentId, revision) ||
            response.statusCode != 200 ||
            AcademicAuthGuard.isAuthExpiredResponse(response)) {
          return null;
        }
        final data = response.data;
        if (data is! Map<String, dynamic>) return null;
        final items = data['items'];
        final current = int.tryParse('${data['currentPage']}');
        final pages = int.tryParse('${data['totalPage']}');
        final rows = int.tryParse('${data['totalResult']}');
        if (items is! List ||
            pages == null ||
            rows == null ||
            pages < 0 ||
            pages > _maxLabPages ||
            rows < 0 ||
            (totalPages != null &&
                (totalPages != pages || totalRows != rows))) {
          return null;
        }
        if (page == 1 &&
            rows == 0 &&
            items.isEmpty &&
            pages <= 1 &&
            (current == 0 || current == 1)) {
          return const [];
        }
        if (current != page || page > pages || items.isEmpty) return null;
        totalPages = pages;
        totalRows = rows;
        rowsRead += items.length;
        if (rowsRead > rows) return null;
        for (final row in items) {
          if (row is! Map<String, dynamic>) return null;
          final id = row['xmz_id']?.toString() ?? '';
          if (id.isNotEmpty && !rowIds.add(id)) return null;
          final course = _parseLabRow(row);
          if (course != null) courses.add(course);
        }
        if (page == pages) return rowsRead == rows ? courses : null;
      }
    } on DioException catch (error, stack) {
      NetworkEpoch.scoped?.allowFailureTranslation(error, stack);
      CampusQueryOperation.current?.check();
      return null;
    } on FormatException {
      return null;
    }
    return null;
  }
}

final _labTime = RegExp(
  r'^(?:星期|周)([一二三四五六日天])\s*[\[［（(]\s*'
  r'(\d{1,2})(?:\s*[-–－]\s*(\d{1,2}))?\s*节\s*(\d{1,2})\s*周\s*'
  r'[\]］）)]\s*(.*)$',
);

CourseEntry? _parseLabRow(Map<String, dynamic> row) {
  String text(String key) => row[key]?.toString().trim() ?? '';
  final time = text('sksjdd');
  if (time.isEmpty || time == '未安排' || time == '未排时间') return null;
  final match = _labTime.firstMatch(time);
  final name = text('kcmc');
  if (match == null || name.isEmpty) {
    throw const FormatException('Unrecognized lab timetable row');
  }
  final start = int.parse(match[2]!);
  final end = int.parse(match[3] ?? match[2]!);
  final week = int.parse(match[4]!);
  if (week < 1 || start < 1 || end < start || end > scheduleSlotCount) {
    throw const FormatException('Invalid lab timetable slot');
  }
  final site = text('dycdxq').split('/').map((part) => part.trim()).toList();
  final room = site.length >= 2 && site[1].isNotEmpty
      ? site[1]
      : (match[5]!.isNotEmpty ? match[5]! : site.first);
  return CourseEntry(
    courseName: name,
    courseCode: text('kch'),
    labProject: text('xmmc'),
    teacherName: text('jsxm'),
    weekday: _weekdayToInt(match[1]!)!,
    startLesson: start,
    endLesson: end,
    weekRange: '$week周',
    classroom: room,
    campus: site.length >= 3 ? site[2] : '',
    typeSymbol: '◇',
    fromLabSchedule: true,
  );
}
