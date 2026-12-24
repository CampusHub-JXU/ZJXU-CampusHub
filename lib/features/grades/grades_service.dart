import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as html_parser;

import '../../core/academic/academic_exceptions.dart';
import '../../core/academic/zhengfang_query_post.dart';
import '../../core/auth/academic_auth_guard.dart';
import '../../core/auth/academic_request_identity.dart';
import '../../core/auth/zhengfang_auth.dart';
import '../../core/cache/private_cache_store.dart';
import '../../core/cache/private_owner_cache.dart';
import '../../core/network/campus_query_operation.dart';
import '../../core/network/dio_client.dart';
import '../../core/system_surface/domain_event_bus.dart';
import 'grades_model.dart';
import 'grade_release_notifications.dart';

class GradesService {
  GradesService._() {
    ZhengfangAuth.instance.addListener(() {
      final identity = currentAcademicIdentity;
      if (identity == _detailIdentity) return;
      _detailCache.clear();
      _detailIdentity = identity;
    });
  }

  static final GradesService instance = GradesService._();

  /// 成绩的自动刷新间隔。
  static const refreshWindow = Duration(minutes: 15);
  static const retentionWindow = Duration(days: 7);

  /// 成绩接口每页条数（`queryModel.showCount`）。
  static const int pageSize = 100;

  /// 最多翻几页；达到上限（[maxEntries] 条）仍未取尽时结果可能不全。
  static const int maxPages = 10;

  static const int maxEntries = pageSize * maxPages;

  /// 条数已触及抓取上限，说明教务端可能还有更多成绩未取到。
  /// 按条数判定，对缓存读取与联网结果一视同仁。
  static bool mayBeTruncated(int entryCount) => entryCount >= maxEntries;

  /// 单条原子 JSON envelope（owner + updatedAt + durable epoch + payload）。
  static const cacheKey = 'grades_private_cache_v1';

  /// 私有缓存内核（归属 / epoch / TTL / inflight / 条件落盘），与考试共用。
  final PrivateOwnerCache<List<GradeEntry>> _cache =
      PrivateOwnerCache<List<GradeEntry>>(
        domain: CampusDomain.grades,
        store: SharedPreferencesPrivateCacheStore(cacheKey),
        refreshWindow: refreshWindow,
        retentionWindow: retentionWindow,
        encode: (grades) => grades.map((e) => e.toJson()).toList(),
        decode: _decodeEntries,
        onPersist: recordGradeReleases,
        // 旧多 key 无法原子证明数据归属。
        legacyKeys: const [
          'grades_cached_data',
          'grades_cached_at',
          'grades_cached_owner',
        ],
      );

  /// 课程分项明细会话级缓存：key 含 owner、revision、学年学期与教学班 ID。
  final Map<String, GradeDetailResult> _detailCache = {};
  AcademicRequestIdentity _detailIdentity = currentAcademicIdentity;

  /// 测试注入：restore 读取持久 epoch 之后、获取同域锁之前的屏障，
  /// 用于在锁前推进 epoch 以验证 restore 竞态。
  @visibleForTesting
  Future<void> Function()? get debugRestoreBarrier =>
      _cache.debugRestoreBarrier;

  @visibleForTesting
  set debugRestoreBarrier(Future<void> Function()? barrier) =>
      _cache.debugRestoreBarrier = barrier;

  DateTime? get updatedAt => _cache.updatedAt;

  bool get isCacheFresh => _cache.isFresh;

  bool get isStale => _cache.isStale;

  /// 只向当前已验证账号展示保留期内已提交的成绩。
  List<GradeEntry>? get cachedGrades => _cache.cached;

  Future<bool> restoreCache() => _cache.restore();

  Future<List<GradeEntry>> fetchGrades(
    String studentId, {
    bool forceRefresh = false,
    bool scheduled = false,
  }) async {
    final owner = studentId.trim();
    final current = currentAcademicIdentity.owner;
    if (current == null) throw const GradesAuthExpiredException();
    if (owner != current) {
      throw const GradesRequestException('学号与当前登录身份不一致，请重新查询');
    }

    final grades = await _cache.load(
      owner: owner,
      forceRefresh: forceRefresh,
      scheduled: scheduled,
      authExpired: () => const GradesAuthExpiredException(),
      identityChanged: () => const GradesRequestException('登录状态已变化，请重新查询'),
      fetch: (run) => _fetchGradesRemote(run),
    );
    await notifyGradeReleases();
    return grades;
  }

  Future<PrivateCacheFetched<List<GradeEntry>>> _fetchGradesRemote(
    PrivateCacheRun run,
  ) async {
    await DioClient.instance.ensureInitialized();
    final ts = DateTime.now().millisecondsSinceEpoch;
    try {
      return await CampusQueryOperation.read(() async {
        final items = <Map<String, dynamic>>[];
        AcademicSession? settledSession;
        String? previousPage;
        for (var page = 1; ; page++) {
          final query = await postZhengfangQuery(
            path: '/cjcx/cjcx_cxDgXscj.html',
            gnmkdm: 'N305005',
            session: settledSession ?? run.session,
            formBody:
                'xnm=&xqm=&_search=false&nd=$ts'
                '&queryModel.showCount=$pageSize&queryModel.currentPage=$page'
                '&queryModel.sortName=&queryModel.sortOrder=asc&time=1',
            authExpiredException: const GradesAuthExpiredException(),
            unexpectedResponseException: const GradesRequestException(
              '成绩响应异常，保留上次成功数据',
            ),
          );
          // 多页必须出自同一会话：中途重登 / 换号则整次作废，不拼接新旧会话的页。
          if (settledSession != null && settledSession != query.session) {
            throw const GradesRequestException('登录状态已变化，请重新查询');
          }
          settledSession = query.session;
          run.acceptNetworkEpoch(query.networkEpoch);
          final pageItems = query.items.cast<Map<String, dynamic>>();
          // 服务端不认 currentPage 而重复返回同一页时，不重复累计。
          final fingerprint = jsonEncode(pageItems);
          if (page > 1 && fingerprint == previousPage) break;
          previousPage = fingerprint;
          items.addAll(pageItems);
          if (pageItems.length < pageSize || page >= maxPages) break;
        }

        final grades = items.map(GradeEntry.fromJson).toList();
        return (value: grades, session: settledSession);
      });
    } on GradesAuthExpiredException {
      rethrow;
    } on AcademicAuthRecoveryPendingException {
      // 临时恢复失败交给前台调度退避；保留现有缓存，不触发强制登录 UI。
      rethrow;
    } on AcademicAuthExpiredException catch (e) {
      // 自动登录被暂停（连续身份失败）时透传该语义，供页面区分「需要手动登录」。
      throw GradesAuthExpiredException(
        automaticLoginPaused: e.automaticLoginPaused,
      );
    }
  }

  static List<GradeEntry>? _decodeEntries(Object? payload) {
    if (payload is! List) return null;
    try {
      return payload
          .cast<Map<String, dynamic>>()
          .map(GradeEntry.fromJson)
          .toList();
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  void debugReset() {
    _detailCache.clear();
    _cache.debugReset();
  }

  /// 查询单门课程的分项成绩构成（平时、期中、期末、总评及比例）。
  Future<GradeDetailResult> fetchGradeDetail(
    String studentId,
    GradeEntry grade, {
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) => CampusQueryOperation.read(
    () => _fetchGradeDetail(studentId, grade, forceRefresh: forceRefresh),
    clock: AcademicAuthGuard.now,
    cancelToken: cancelToken,
  );

  Future<GradeDetailResult> _fetchGradeDetail(
    String studentId,
    GradeEntry grade, {
    required bool forceRefresh,
  }) async {
    final owner = studentId.trim();
    final identity = currentAcademicIdentity;
    if (identity.owner == null) throw const GradesAuthExpiredException();
    if (owner != identity.owner) {
      throw const GradesRequestException('学号与当前登录身份不一致，请重新查询');
    }

    final xnm = _resolveAcademicYearCode(grade);
    final xqm = _resolveSemesterCode(grade);
    final jxbId = grade.teachingClassId.trim();
    if (jxbId.isEmpty) {
      return const GradeDetailResult(
        items: [],
        unavailableReason: '当前为旧版缓存数据，下拉刷新成绩后可查看分项占比',
      );
    }
    // 学年学期代码是分项接口的必需参数：缺失时请求必然查不到记录，不能
    // 把「查不到」说成「教务未公开」，这属于我们自己缺参数。
    if (xnm.isEmpty || xqm.isEmpty) {
      return const GradeDetailResult(
        items: [],
        unavailableReason: '缺少该课程的学年学期信息，下拉刷新成绩后可再次查看',
      );
    }

    final cacheKey =
        '$owner|${identity.revision}|$xnm|$xqm|$jxbId|${grade.courseName}';
    if (!forceRefresh && _detailCache.containsKey(cacheKey)) {
      return _detailCache[cacheKey]!;
    }

    await DioClient.instance.ensureInitialized();
    final auth = ZhengfangAuth.instance;
    try {
      final guarded = await AcademicAuthGuard.guardRoutedQuery<Object?>(
        owner: owner,
        authExpiredException: const GradesAuthExpiredException(),
        request: (mode) => auth
            .academicDioForMode(mode)
            .post<Object?>(
              auth.buildPortalUrl('/cjcx/cjcx_cxCjxqGjh.html', mode: mode),
              queryParameters: {'gnmkdm': 'N305005', 'su': owner},
              data:
                  'xnm=${Uri.encodeQueryComponent(xnm)}'
                  '&xqm=${Uri.encodeQueryComponent(xqm)}'
                  '&jxb_id=${Uri.encodeQueryComponent(jxbId)}'
                  '&kcmc=${Uri.encodeQueryComponent(grade.courseName)}',
              options: Options(
                contentType: 'application/x-www-form-urlencoded',
                followRedirects: false,
                validateStatus: (status) => status != null && status < 1000,
                headers: {
                  'Referer': auth.buildPortalUrl(
                    '/cjcx/cjcx_cxDgXscj.html',
                    mode: mode,
                    queryParameters: {'gnmkdm': 'N305005', 'layout': 'default'},
                  ),
                  'X-Requested-With': 'XMLHttpRequest',
                },
              ),
            ),
      );

      final settledSession = guarded.session;
      if (settledSession == null ||
          settledSession.owner != owner ||
          !isAcademicIdentityCurrent(settledSession)) {
        throw const GradesAuthExpiredException();
      }
      if (AcademicAuthGuard.responseRouteFailure(guarded.response)
          case final failure?) {
        throw failure;
      }
      if (AcademicAuthGuard.isAuthExpiredResponse(guarded.response)) {
        throw const GradesAuthExpiredException();
      }
      if (guarded.response.statusCode != 200) {
        throw GradesRequestException(
          '成绩明细接口异常（状态码：${guarded.response.statusCode}）',
        );
      }

      final items = parseGradeDetailResponse(guarded.response.data);
      final result = items.isEmpty
          ? const GradeDetailResult(
              items: [],
              unavailableReason: '教务系统未公开该课程的分项成绩占比',
            )
          : GradeDetailResult(items: List.unmodifiable(items));
      guarded.networkEpoch.check();
      CampusQueryOperation.current?.check();
      _detailCache['$owner|${settledSession.revision}|$xnm|$xqm|$jxbId|${grade.courseName}'] =
          result;
      return result;
    } on GradesAuthExpiredException {
      rethrow;
    } on AcademicAuthRecoveryPendingException {
      rethrow;
    } on AcademicAuthExpiredException catch (e) {
      throw GradesAuthExpiredException(
        automaticLoginPaused: e.automaticLoginPaused,
      );
    }
  }

  static String _resolveAcademicYearCode(GradeEntry grade) {
    final code = grade.academicYearCode.trim();
    if (code.isNotEmpty) return code;
    final match = RegExp(r'(\d{4})').firstMatch(grade.academicYear);
    return match?.group(1) ?? '';
  }

  static String _resolveSemesterCode(GradeEntry grade) {
    final code = grade.semesterCode.trim();
    if (code.isNotEmpty) return code;
    final label = grade.semester.trim();
    if (label == '1' || label.contains('一')) return '3';
    if (label == '2' || label.contains('二')) return '12';
    if (label == '3' || label.contains('三') || label.contains('短')) {
      return '16';
    }
    return '';
  }

  /// 解析正方 `/cjcx/cjcx_cxCjxqGjh.html` 返回的 HTML 表格或 JSON `items`。
  @visibleForTesting
  static List<GradeBreakdownItem> parseGradeDetailResponse(Object? data) {
    if (data == null) return const [];
    if (data is Map) {
      final rawItems = data['items'];
      if (rawItems is! List) return const [];
      final parsed = <GradeBreakdownItem>[];
      for (final row in rawItems) {
        if (row is! Map) continue;
        final rawName = (row['xmblmc'] ?? row['cjfxmc'] ?? '')
            .toString()
            .trim();
        final rawWeight = (row['xmbl'] ?? row['bl'] ?? '').toString().trim();
        final rawScore = (row['xmcj'] ?? row['cj'] ?? '').toString().trim();
        if (rawName.isEmpty && rawScore.isEmpty) continue;
        final (:name, :weight) = _splitLabelAndWeight(rawName, rawWeight);
        parsed.add(
          GradeBreakdownItem(
            name: name,
            weight: weight,
            score: rawScore.isEmpty ? '--' : rawScore,
          ),
        );
      }
      return parsed;
    }

    final rawText = data.toString().trim();
    if (rawText.isEmpty) return const [];
    if (looksLikeZhengfangLoginHtml(rawText)) {
      throw const GradesAuthExpiredException();
    }
    if (rawText.startsWith('{')) {
      try {
        final decoded = jsonDecode(rawText);
        if (decoded is Map) return parseGradeDetailResponse(decoded);
      } catch (_) {}
    }

    final doc = html_parser.parse(rawText);
    var rows = doc.querySelectorAll('#subtab tbody tr');
    if (rows.isEmpty) rows = doc.querySelectorAll('table tbody tr');
    if (rows.isEmpty) rows = doc.querySelectorAll('table tr');

    final items = <GradeBreakdownItem>[];
    for (final row in rows) {
      final cells = row.querySelectorAll('td');
      if (cells.length < 2) continue;
      final texts = [
        for (final cell in cells)
          cell.text.replaceAll(RegExp(r'\s+'), ' ').trim(),
      ];
      if (cells.length >= 3) {
        final (:name, :weight) = _splitLabelAndWeight(texts[0], texts[1]);
        final score = texts[2];
        if (name.isEmpty && score.isEmpty) continue;
        items.add(
          GradeBreakdownItem(
            name: name,
            weight: weight,
            score: score.isEmpty ? '--' : score,
          ),
        );
      } else {
        final (:name, :weight) = _splitLabelAndWeight(texts[0], '');
        final score = texts[1];
        if (name.isEmpty && score.isEmpty) continue;
        items.add(
          GradeBreakdownItem(
            name: name,
            weight: weight,
            score: score.isEmpty ? '--' : score,
          ),
        );
      }
    }
    return items;
  }

  static ({String name, String weight}) _splitLabelAndWeight(
    String rawName,
    String rawWeight,
  ) {
    var name = rawName.replaceAll('【', '').replaceAll('】', '').trim();
    var weight = rawWeight.replaceAll('％', '%').trim();
    final match = RegExp(r'[（(]\s*([0-9]+(?:\.[0-9]+)?\s*[%％])\s*[)）]')
        .firstMatch(name);
    if (match != null) {
      if (weight.isEmpty) {
        weight = match.group(1)!.replaceAll('％', '%').replaceAll(' ', '');
      }
      name = name.replaceFirst(match.group(0)!, '').trim();
    }
    name = name.replaceAll(RegExp(r'[:：]+$'), '').trim();
    return (name: name.isEmpty ? '分项' : name, weight: weight);
  }
}

class GradesRequestException extends AcademicRequestException {
  const GradesRequestException(super.message);
}

class GradesAuthExpiredException extends GradesRequestException
    implements AcademicSessionExpired {
  const GradesAuthExpiredException({this.automaticLoginPaused = false})
    : super(academicSessionExpiredMessage);

  @override
  final bool automaticLoginPaused;
}
