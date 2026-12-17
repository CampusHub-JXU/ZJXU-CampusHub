import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/auth/unified_auth.dart';
import '../../core/logging/app_logger.dart';
import '../../core/network/dio_client.dart';
import 'second_classroom_auth.dart';
import 'second_classroom_model.dart';
import 'second_classroom_route.dart';
import 'second_classroom_service.dart';

enum SecondClassroomEnrollResult {
  done,
  failed,
  pending,
  needsLogin,
  needsForm,
  unavailable,
  waiting,
  retryLater,
}

class SecondClassroomEnrollGateway {
  SecondClassroomEnrollGateway({
    SecondClassroomAuth? session,
    SecondClassroomService? activityService,
    this._dio,
  }) : _session = session ?? SecondClassroomAuth.instance,
       _activities = activityService ?? SecondClassroomService.instance;
  static final instance = SecondClassroomEnrollGateway();
  final SecondClassroomAuth _session;
  final SecondClassroomService _activities;
  final Dio? _dio;
  static const autoEnrollKey = 'second_classroom_auto_enroll';
  static const _prefix = 'second_classroom_enroll_v1_';
  String? lastFailureReason;
  static final _inFlight = <String, Future<SecondClassroomEnrollResult>>{};

  static bool isNotOpenResponse(String message) => [
    '未到报名时间',
    '未在报名时间',
    '不在报名时间',
    '不在活动报名时间',
    '不在报名的时间',
    '非报名时间',
    '报名尚未开始',
    '报名还未开始',
    '报名未开始',
    '尚未开放',
    '未开放报名',
    '预热中',
  ].any(message.contains);

  static bool _terminal(String message) =>
      !isNotOpenResponse(message) &&
      [
        '已结束',
        '已截止',
        '已招满',
        '已报满',
        '人数已满',
        '名额已满',
        '不符合报名',
        '不符合活动',
        '无报名资格',
        '非本学院',
        '不是本学院',
        '不在可参与学院',
        '不在允许报名的学院',
        '学院不符',
        '不符合学院',
        '学院名额已满',
        '学院名额已用完',
        '学院可报名人数已满',
        '不在报名学院范围',
        '不在可报名学院',
        '不属于可报名学院',
        '不在活动限定学院',
        '学院不在可',
        '学院不在允许',
        '学院不在报名',
        '不满足学院',
        '不符合该活动的学院',
        '不属于本学院',
        '超出学院名额',
        '学院报名人数已达',
        '学院报名人数已满',
        '学院报名名额已满',
        '学院已满',
        '学院无法报名',
        '学院不能报名',
        '学院不可报名',
        '仅限本院',
        '仅限本学院',
        '年级不符',
        '专业不符',
      ].any(message.contains);

  /// Read only current-account final decisions. No POST or detail request.
  Future<Map<int, String>> rejectedActivities(Iterable<int> ids) async {
    final auth = UnifiedAuthService.instance;
    final account = auth.verifiedAccount;
    if (account == null) return {};
    final prefix = '$_prefix${base64Url.encode(utf8.encode(account))}_';
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    if (account != auth.verifiedAccount) return {};
    final rejected = <int, String>{};
    for (final id in ids) {
      final raw = prefs.getString('$prefix$id');
      if (raw == null) continue;
      try {
        final entry = jsonDecode(raw);
        if (entry is! Map || entry['state'] != 'failed') continue;
        final reason = entry['reason'];
        if (reason is String && _terminal(reason)) rejected[id] = reason;
      } on FormatException {
        continue;
      }
    }
    return rejected;
  }

  Future<bool> isAutoEnrollEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return prefs.getBool(autoEnrollKey) ?? false;
  }

  Future<void> setAutoEnrollEnabled(bool enabled) async {
    if (!await (await SharedPreferences.getInstance()).setBool(
      autoEnrollKey,
      enabled,
    )) {
      throw StateError('自动报名设置保存失败');
    }
  }

  Future<SecondClassroomEnrollResult> submit(
    SecondClassroomActivity activity, {
    SecondClassroomActivityDetail? preparedDetail,
    Future<bool> Function()? maySubmit,
    CancelToken? cancelToken,
  }) {
    final auth = UnifiedAuthService.instance;
    final flightKey =
        '${auth.verifiedAccount}:${auth.sessionRevision}:${activity.id}';
    final existing = _inFlight[flightKey];
    if (existing != null) return existing;
    late final Future<SecondClassroomEnrollResult> request;
    request =
        _submit(
          activity,
          preparedDetail: preparedDetail,
          maySubmit: maySubmit,
          cancelToken: cancelToken,
        ).whenComplete(() {
          if (identical(_inFlight[flightKey], request)) {
            _inFlight.remove(flightKey);
          }
        });
    _inFlight[flightKey] = request;
    return request;
  }

  Future<SecondClassroomEnrollResult> _submit(
    SecondClassroomActivity activity, {
    SecondClassroomActivityDetail? preparedDetail,
    Future<bool> Function()? maySubmit,
    CancelToken? cancelToken,
  }) async {
    final auth = UnifiedAuthService.instance;
    lastFailureReason = null;
    if (auth.verifiedAccount == null) {
      await auth.restoreSession(syncWebViewCookies: false);
    }
    final account = auth.verifiedAccount;
    if (account == null || activity.id <= 0) {
      return SecondClassroomEnrollResult.needsLogin;
    }
    final revision = auth.sessionRevision;
    bool sameIdentity() =>
        auth.verifiedAccount == account && auth.sessionRevision == revision;
    final initialSessionState = await _session.ensureSession(
      force: preparedDetail == null,
    );
    if (!sameIdentity()) return SecondClassroomEnrollResult.unavailable;
    if (initialSessionState != SecondClassroomAuthState.authenticated) {
      if (initialSessionState != SecondClassroomAuthState.needsLogin) {
        return SecondClassroomEnrollResult.unavailable;
      }
      return SecondClassroomEnrollResult.needsLogin;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final key =
        '$_prefix${base64Url.encode(utf8.encode(account))}_${activity.id}';
    Map<String, dynamic>? record;
    final stored = prefs.getString(key);
    if (stored != null) {
      try {
        record = Map<String, dynamic>.from(jsonDecode(stored) as Map);
      } catch (_) {
        return SecondClassroomEnrollResult.unavailable;
      }
    }
    if (record?['state'] == 'done') return SecondClassroomEnrollResult.done;
    if (record?['state'] == 'failed') {
      final reason = record?['reason']?.toString() ?? '';
      // Migrate old cached early/auth failures; a preheat rejection is not final.
      if (isNotOpenResponse(reason) ||
          reason == '登录失效' ||
          (preparedDetail != null && !_terminal(reason))) {
        await prefs.remove(key);
        record = null;
      } else {
        lastFailureReason = reason;
        return SecondClassroomEnrollResult.failed;
      }
    }
    var postStarted = false;
    try {
      final detail =
          preparedDetail ??
          await _activities.fetchActivityDetail(
            activity.id,
            authenticated: true,
            cancelToken: cancelToken,
          );
      if (detail.activity.id != activity.id) {
        return SecondClassroomEnrollResult.unavailable;
      }
      if (!sameIdentity() || !_session.isAuthenticated) {
        return SecondClassroomEnrollResult.needsLogin;
      }
      if (detail.registrationState ==
          SecondClassroomRegistrationState.registered) {
        await _save(prefs, key, 'done');
        return SecondClassroomEnrollResult.done;
      }
      // An uncertain POST is only verified, even after the historical 15 minute
      // cache TTL. A late server commit must not cause a duplicate enrollment.
      if (record?['state'] == 'pending') {
        return SecondClassroomEnrollResult.pending;
      }
      if (detail.registrationState !=
              SecondClassroomRegistrationState.notRegistered ||
          detail.requiresRegistrationForm == null) {
        return SecondClassroomEnrollResult.unavailable;
      }
      if (detail.requiresRegistrationForm == true) {
        return SecondClassroomEnrollResult.needsForm;
      }
      if (_dio == null) await DioClient.instance.ensureInitialized();
      Future<Response<Object?>> post() async {
        Future<bool> allowed() async =>
            cancelToken?.isCancelled != true &&
            sameIdentity() &&
            _session.isAuthenticated &&
            (maySubmit == null || await maySubmit()) &&
            sameIdentity() &&
            cancelToken?.isCancelled != true;
        if (!await allowed()) throw StateError('报名已取消或身份已变化');
        final route = _session.authenticatedRoute;
        if (route == null) throw StateError('第二课堂会话已失效');
        await _save(prefs, key, 'pending');
        if (!await allowed()) throw StateError('报名已取消或身份已变化');
        final uri = route.uriFor(
          SecondClassroomRoute.mobileUri('bm', {'hdId': '${activity.id}'}),
        );
        postStarted = true;
        return (_dio ?? DioClient.instance.unifiedAuthDio).postUri<Object?>(
          uri,
          cancelToken: cancelToken,
          options: Options(
            responseType: ResponseType.json,
            followRedirects: false,
            validateStatus: (status) => status != null && status < 500,
            headers: route.xhrHeaders(uri),
          ),
        );
      }

      var response = await post();
      var payload = response.data;
      var message = SecondClassroomService.enrollmentMessage(payload);
      bool gatewayBounce() =>
          payload is Map &&
          payload['code'] == -1 &&
          (message.contains('登录成功') || message.contains('查验'));
      bool authBounce() =>
          gatewayBounce() ||
          SecondClassroomRoute.isLoginResponse(
            response,
            SecondClassroomRoute.redirectTarget(response),
          ) ||
          response.statusCode == 401;
      if (authBounce()) {
        // Keep the transaction pending until the authoritative activity detail
        // confirms the server did not enroll the student. A login redirect can
        // arrive after the server has already handled the POST.
        final currentRoute = _session.authenticatedRoute;
        final recoveryState = await _session.ensureSession(
          force: true,
          forceWebVpn: currentRoute == SecondClassroomRoute.webVpn,
        );
        if (!sameIdentity()) return SecondClassroomEnrollResult.unavailable;
        if (recoveryState != SecondClassroomAuthState.authenticated) {
          if (recoveryState != SecondClassroomAuthState.needsLogin) {
            return SecondClassroomEnrollResult.unavailable;
          }
          return SecondClassroomEnrollResult.needsLogin;
        }
        final afterBounce = await _activities.fetchActivityDetail(
          activity.id,
          authenticated: true,
          cancelToken: cancelToken,
        );
        if (!sameIdentity() || !_session.isAuthenticated) {
          return SecondClassroomEnrollResult.pending;
        }
        if (afterBounce.activity.id != activity.id) {
          return SecondClassroomEnrollResult.pending;
        }
        if (afterBounce.registrationState ==
            SecondClassroomRegistrationState.registered) {
          await _save(prefs, key, 'done');
          return SecondClassroomEnrollResult.done;
        }
        if (afterBounce.registrationState !=
            SecondClassroomRegistrationState.notRegistered) {
          return SecondClassroomEnrollResult.pending;
        }
        postStarted = false;
        response = await post();
        payload = response.data;
        message = SecondClassroomService.enrollmentMessage(payload);
        if (authBounce()) {
          return SecondClassroomEnrollResult.needsLogin;
        }
      }
      if (response.statusCode == 429) {
        await prefs.remove(key);
        return SecondClassroomEnrollResult.retryLater;
      }
      if (response.statusCode == 401) {
        await prefs.remove(key);
        return SecondClassroomEnrollResult.needsLogin;
      }
      if (response.statusCode == 403) {
        lastFailureReason = '学校拒绝了报名请求（HTTP 403）';
        await prefs.remove(key);
        return SecondClassroomEnrollResult.unavailable;
      }
      final rejected =
          payload is Map &&
          (payload['success'] == false ||
              (payload['code'] is num && payload['code'] != 0));
      if (rejected && isNotOpenResponse(message)) {
        lastFailureReason = message;
        await prefs.remove(key);
        return SecondClassroomEnrollResult.waiting;
      }
      if (rejected && _terminal(message)) {
        lastFailureReason = message;
        await _save(prefs, key, 'failed', reason: message);
        return SecondClassroomEnrollResult.failed;
      }
      final success =
          payload is Map && payload['code'] == 0 && payload['success'] == true;
      AppLogger.instance.storage(LogLevel.info, '第二课堂报名请求已返回，等待核验');
      final verified = await _activities.fetchActivityDetail(
        activity.id,
        authenticated: true,
        cancelToken: cancelToken,
      );
      if (!sameIdentity() || !_session.isAuthenticated) {
        return SecondClassroomEnrollResult.pending;
      }
      if (verified.registrationState ==
          SecondClassroomRegistrationState.registered) {
        await _save(prefs, key, 'done');
        return SecondClassroomEnrollResult.done;
      }
      if (success ||
          !rejected ||
          verified.registrationState ==
              SecondClassroomRegistrationState.unknown) {
        return SecondClassroomEnrollResult.pending;
      }
      lastFailureReason = message.isEmpty ? '学校未说明报名失败原因' : message;
      if (preparedDetail != null) {
        await prefs.remove(key); // Explicit refusal + verified not registered.
        return SecondClassroomEnrollResult.waiting;
      }
      await _save(prefs, key, 'failed', reason: lastFailureReason);
      return SecondClassroomEnrollResult.failed;
    } catch (_) {
      if (!postStarted && record?['state'] != 'pending') {
        await prefs.remove(key);
      }
      AppLogger.instance.storage(LogLevel.warn, '第二课堂报名或核验暂不可用');
      return SecondClassroomEnrollResult.unavailable;
    }
  }

  Future<void> _save(
    SharedPreferences prefs,
    String key,
    String state, {
    String? reason,
  }) async => prefs.setString(
    key,
    jsonEncode({
      'state': state,
      'at': DateTime.now().toIso8601String(),
      'reason': ?reason,
    }),
  );
}
