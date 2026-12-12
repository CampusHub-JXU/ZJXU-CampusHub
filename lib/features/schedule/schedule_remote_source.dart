import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html_parser;

import '../../core/academic/academic_exceptions.dart';
import '../../core/academic/schedule_change_rule.dart';
import '../../core/academic/schedule_constants.dart';
import '../../core/academic/schedule_model.dart';
import '../../core/academic/schedule_projection.dart';
import '../../core/auth/academic_auth_guard.dart';
import '../../core/auth/zhengfang_auth.dart';
import '../../core/network/dio_client.dart';
import '../../core/network/campus_query_operation.dart';
import '../../core/network/network_epoch.dart';
import '../../core/semester/schedule_term_context.dart';
import 'schedule_identity.dart';

part 'schedule_service_change_parser.dart';
part 'schedule_service_helpers.dart';
part 'schedule_service_lab.dart';

class ScheduleRequestException extends AcademicRequestException {
  const ScheduleRequestException(super.message);
}

class ScheduleAuthExpiredException extends ScheduleRequestException
    implements AcademicSessionExpired {
  const ScheduleAuthExpiredException({this.automaticLoginPaused = false})
    : super(academicSessionExpiredMessage);

  @override
  final bool automaticLoginPaused;
}

class ScheduleRemoteSource {
  const ScheduleRemoteSource();

  /// 上一学期回退只用现有会话，整次加载的恢复预算由主课表使用。
  Future<({List<CourseEntry> courses, bool labComplete})> fetchWithoutRecovery({
    required String studentId,
    required int year,
    required int term,
    required int revision,
  }) async {
    final raw = await AcademicAuthGuard.queryDirectFirst(
      (mode) => _postScheduleQuery(
        mode: mode,
        studentId: studentId,
        year: year,
        term: term,
      ),
      const ScheduleAuthExpiredException(),
    );
    if (!isScheduleIdentityCurrent(studentId, revision)) {
      throw const ScheduleAuthExpiredException();
    }
    final main = _parseScheduleCourses(raw);
    final labs = await _loadLabSchedule(
      studentId: studentId,
      revision: revision,
      year: year,
      term: term,
    );
    if (!isScheduleIdentityCurrent(studentId, revision)) {
      throw const ScheduleAuthExpiredException();
    }
    return (
      courses: labs == null ? main : mergeLabSchedule(main, labs),
      labComplete: labs != null,
    );
  }

  /// 主课表查询 POST（当前学期课表）。
  ///
  /// 认证链路：请求经 [AcademicAuthGuard.guardWithSession] 执行，guard 闭包每次
  /// 调用都按当前直连/WebVPN 模式重建 URL 与 Referer；guard 最多做一次会话
  /// 恢复 / 静默自动登录与一次内部重试，终态 `markLoggedOut` 由 guard 内部
  /// 完成，本方法不重复标记。manualRequired 的 `automaticLoginPaused` 会透传
  /// 到 [ScheduleAuthExpiredException]。
  ///
  /// 身份修订：只解析 guard 返回的、绑定已验证 account/revision 的响应。
  /// 自动恢复后的重试使用真实 receipt 证明所属会话；外部重登、换号或登出
  /// 造成身份变化则拒绝迟到响应。附表查询沿用已验证的身份和路线，不另起 guard。
  Future<({List<CourseEntry> courses, int revision, bool labComplete})>
  fetchSchedule(String studentId, int year, int term) async {
    await DioClient.instance.ensureInitialized();
    return CampusQueryOperation.read(
      () => _fetchSchedule(studentId, year, term),
      clock: AcademicAuthGuard.now,
    );
  }

  Future<({List<CourseEntry> courses, int revision, bool labComplete})>
  _fetchSchedule(String studentId, int year, int term) async {
    final identity = currentScheduleIdentity();
    if (identity == null || identity.owner != studentId) {
      throw const ScheduleAuthExpiredException();
    }
    AcademicGuardedResponse<dynamic> guarded;
    try {
      guarded = await AcademicAuthGuard.guardRoutedQuery<dynamic>(
        owner: studentId,
        authExpiredException: const ScheduleAuthExpiredException(),
        request: (mode) => _postScheduleQuery(
          mode: mode,
          studentId: studentId,
          year: year,
          term: term,
        ),
      );
    } on AcademicAuthRecoveryPendingException {
      rethrow;
    } on AcademicAuthExpiredException catch (error) {
      // guard 的 manualRequired 以 AcademicAuthExpiredException 子类抛出，
      // 透传暂停语义；guard 内部终态已 markLoggedOut，此处不再标记。
      throw ScheduleAuthExpiredException(
        automaticLoginPaused: error.automaticLoginPaused,
      );
    }

    if (guarded.account != studentId ||
        !isScheduleIdentityCurrent(studentId, guarded.revision)) {
      throw const ScheduleAuthExpiredException();
    }
    guarded.networkEpoch.check();
    final main = _parseScheduleCourses(guarded.response);
    final labs = await guarded.networkEpoch.run(
      () => _loadLabSchedule(
        studentId: studentId,
        revision: guarded.revision,
        year: year,
        term: term,
      ),
    );
    guarded.networkEpoch.check();
    if (!isScheduleIdentityCurrent(studentId, guarded.revision)) {
      throw const ScheduleAuthExpiredException();
    }
    return (
      courses: labs == null ? main : mergeLabSchedule(main, labs),
      revision: guarded.revision,
      labComplete: labs != null,
    );
  }

  Future<Response<dynamic>> _postScheduleQuery({
    required ZhengfangMode mode,
    required String studentId,
    required int year,
    required int term,
  }) {
    final auth = ZhengfangAuth.instance;
    final referer = _scheduleReferer(auth, studentId, mode);
    return auth
        .academicDioForMode(mode)
        .post<dynamic>(
          auth.buildPortalUrl('/kbcx/xskbcx_cxXsKb.html', mode: mode),
          queryParameters: {'gnmkdm': 'N2151', 'su': studentId},
          data: 'xnm=$year&xqm=$term&kzlx=ck',
          options: Options(
            contentType: 'application/x-www-form-urlencoded',
            followRedirects: false,
            validateStatus: (status) => status != null && status < 1000,
            headers: {'Referer': referer, 'X-Requested-With': 'XMLHttpRequest'},
          ),
        );
  }

  String _scheduleReferer(
    ZhengfangAuth auth,
    String studentId,
    ZhengfangMode mode,
  ) => auth.buildPortalUrl(
    '/kbcx/xskbcx_cxXskbcxIndex.html',
    mode: mode,
    queryParameters: {'gnmkdm': 'N2151', 'layout': 'default', 'su': studentId},
  );

  List<CourseEntry> _parseScheduleCourses(Response<dynamic> resp) {
    final statusCode = resp.statusCode ?? 0;
    if (AcademicAuthGuard.isAuthExpiredResponse(resp)) {
      throw const ScheduleAuthExpiredException();
    }
    if (AcademicAuthGuard.responseRouteFailure(resp) case final failure?) {
      throw failure;
    }
    if (statusCode >= 400) {
      throw ScheduleRequestException('课表接口异常（状态码：$statusCode）');
    }

    final data = resp.data;
    if (data is! Map<String, dynamic>) {
      final raw = data?.toString() ?? '';
      // 原始文本/HTML 只认严格的正方登录页：正常页面里出现「登录」字样
      //（教学消息、导航文案）不是会话失效，误判会撤销刚建立的会话。
      if (looksLikeZhengfangLoginHtml(raw)) {
        throw const ScheduleAuthExpiredException();
      }
      throw const ScheduleRequestException('课表返回数据格式异常');
    }

    final message = data['message']?.toString() ?? '';
    if (_looksLikeLoginExpired(message)) {
      throw const ScheduleAuthExpiredException();
    }

    final kbList = data['kbList'] as List<dynamic>? ?? [];
    return kbList
        .whereType<Map<String, dynamic>>()
        .map(CourseEntry.fromJson)
        .toList();
  }

  Future<List<CourseChangeRule>> fetchCourseChangeRules(String studentId) =>
      CampusQueryOperation.read(
        () => _fetchCourseChangeRules(studentId),
        clock: AcademicAuthGuard.now,
      );

  Future<List<CourseChangeRule>> _fetchCourseChangeRules(
    String studentId,
  ) async {
    final identity = currentScheduleIdentity();
    if (identity == null || identity.owner != studentId) {
      throw const ScheduleAuthExpiredException();
    }
    final revision = identity.revision;

    await DioClient.instance.ensureInitialized();
    if (!isScheduleIdentityCurrent(studentId, revision)) {
      throw const ScheduleAuthExpiredException();
    }
    final auth = ZhengfangAuth.instance;
    final messages = <ScheduleChangeMessage>[
      ...await _fetchInboxChangeMessages(),
    ];
    // inbox 过期即停止：不再发 AreaThree（不再套 guard / OCR）。
    if (!isScheduleIdentityCurrent(studentId, revision)) {
      throw const ScheduleAuthExpiredException();
    }

    final referer = auth.buildPortalUrl(
      '/xtgl/index_initMenu.html',
      queryParameters: {'jsdm': 'xs'},
    );
    final resp = await AcademicAuthGuard.queryDirectFirst(
      (mode) => auth
          .academicDioForMode(mode)
          .post<String>(
            auth.buildPortalUrl('/xtgl/index_cxAreaThree.html', mode: mode),
            queryParameters: {
              'localeKey': 'zh_CN',
              'gnmkdm': 'index',
              'su': studentId,
            },
            options: Options(
              responseType: ResponseType.plain,
              followRedirects: false,
              contentType: 'application/x-www-form-urlencoded;charset=UTF-8',
              validateStatus: (status) => status != null && status < 1000,
              headers: {
                'Referer': referer,
                'X-Requested-With': 'XMLHttpRequest',
              },
            ),
          ),
      const ScheduleAuthExpiredException(),
    );

    if (!isScheduleIdentityCurrent(studentId, revision)) {
      throw const ScheduleAuthExpiredException();
    }
    final statusCode = resp.statusCode ?? 0;
    if (AcademicAuthGuard.isAuthExpiredResponse(resp)) {
      throw const ScheduleAuthExpiredException();
    }
    if (AcademicAuthGuard.responseRouteFailure(resp) case final failure?) {
      throw failure;
    }
    if (statusCode >= 400) {
      throw ScheduleRequestException('课表调停课接口异常（状态码：$statusCode）');
    }

    final html = resp.data ?? '';
    // AreaThree 是含教学消息的整页 HTML：只认严格的正方登录页，不能按
    // 「登录」「session」等关键字判过期（否则会撤销刚登录成功的会话）。
    if (looksLikeZhengfangLoginHtml(html)) {
      throw const ScheduleAuthExpiredException();
    }

    messages.addAll(extractScheduleChangeMessageEntriesFromAreaThreeHtml(html));
    return parseScheduleChangeMessageEntries(messages);
  }

  Future<List<ScheduleChangeMessage>> _fetchInboxChangeMessages() async {
    final auth = ZhengfangAuth.instance;
    final resp = await AcademicAuthGuard.queryDirectFirst(
      (mode) => auth
          .academicDioForMode(mode)
          .post<dynamic>(
            auth.buildPortalUrl('/xtgl/index_cxDbsy.html', mode: mode),
            queryParameters: {'flag': '1'},
            options: Options(
              validateStatus: (status) => status != null && status < 1000,
              followRedirects: false,
              headers: {
                'Referer': auth.buildPortalUrl(
                  '/xtgl/index_initMenu.html',
                  queryParameters: {'jsdm': 'xs'},
                ),
                'X-Requested-With': 'XMLHttpRequest',
              },
            ),
          ),
      const ScheduleAuthExpiredException(),
    );

    final statusCode = resp.statusCode ?? 0;
    if (AcademicAuthGuard.isAuthExpiredResponse(resp)) {
      throw const ScheduleAuthExpiredException();
    }
    if (AcademicAuthGuard.responseRouteFailure(resp) case final failure?) {
      throw failure;
    }
    if (statusCode >= 400) {
      throw ScheduleRequestException('教学消息接口异常（状态码：$statusCode）');
    }

    final data = resp.data;
    if (data is String) {
      return extractScheduleChangeMessageEntriesFromAreaThreeHtml(data);
    }
    if (data is! Map<String, dynamic>) {
      final raw = data?.toString() ?? '';
      // 原始文本/HTML 只认严格的正方登录页：正常页面里出现「登录」字样
      //（教学消息、导航文案）不是会话失效，误判会撤销刚建立的会话。
      if (looksLikeZhengfangLoginHtml(raw)) {
        throw const ScheduleAuthExpiredException();
      }
      return const [];
    }

    final items = data['items'] as List<dynamic>? ?? const [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(
          (item) =>
              item['TKXX']?.toString() ??
              item['XXNR']?.toString() ??
              item['XXBT']?.toString() ??
              '',
        )
        .map((message) => _decodeHtmlEntities(message).trim())
        .where((message) => message.isNotEmpty)
        .map((message) => ScheduleChangeMessage(message: message))
        .toList();
  }
}
