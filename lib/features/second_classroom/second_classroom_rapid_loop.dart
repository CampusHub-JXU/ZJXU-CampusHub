import 'dart:async';

import 'package:dio/dio.dart';

import 'second_classroom_enroll_gateway.dart';
import 'second_classroom_model.dart';
import 'second_classroom_service.dart';

/// Continuous user-enabled monitoring, with no local opening-time/capacity gate.
/// The school decides availability. Cycles and enrollment requests never overlap.
class SecondClassroomRapidLoop {
  SecondClassroomRapidLoop({
    required this.authorized,
    required this.discover,
    required this.fetch,
    required this.submit,
    required this.update,
    required this.finish,
    this.outcome,
    DateTime Function()? now,
  }) : now = now ?? DateTime.now;

  static const interval = Duration(seconds: 25);
  final Future<bool> Function() authorized;
  final Future<List<SecondClassroomActivity>> Function(CancelToken) discover;
  final Future<SecondClassroomActivityDetail> Function(
    SecondClassroomActivity,
    CancelToken,
  )
  fetch;
  final Future<SecondClassroomEnrollResult> Function(
    SecondClassroomActivityDetail,
    CancelToken,
  )
  submit;
  final void Function(String) update;
  final void Function(String) finish;
  final void Function(String)? outcome;
  final DateTime Function() now;
  final CancelToken cancelToken = CancelToken();
  final _completed = <int>{};
  final _retryAt = <int, DateTime>{};
  bool _busy = false;
  bool _stopped = false;
  int _errors = 0;
  DateTime? _nextAttempt;
  Completer<void>? _idle;
  Future<void> get drained => _idle?.future ?? Future<void>.value();

  /// Delay until the next permitted cycle. The service uses this to arm one
  /// timer per cycle instead of waking every few seconds just to discover that
  /// the loop is still inside its interval/backoff window.
  Duration get nextAttemptDelay {
    final next = _nextAttempt;
    if (next == null) return Duration.zero;
    final delay = next.difference(now());
    return delay.isNegative ? Duration.zero : delay;
  }

  void stop() {
    _stopped = true;
    if (!cancelToken.isCancelled) cancelToken.cancel('后台监测已停止');
  }

  Future<bool> _check() async {
    if (_stopped) return false;
    final allowed = await authorized();
    if (_stopped) return false;
    if (!allowed) {
      stop();
      finish('账号、授权或自动报名设置已变化，监测已停止');
      return false;
    }
    return true;
  }

  Future<void> tick() async {
    if (_stopped ||
        _busy ||
        (_nextAttempt != null && now().isBefore(_nextAttempt!))) {
      return;
    }
    _busy = true;
    _idle = Completer<void>();
    _nextAttempt = now().add(interval);
    try {
      if (!await _check()) return;
      final activities = await discover(cancelToken);
      if (!await _check()) return;
      final targets = {
        for (final a in activities)
          if (a.id > 0) a.id: a,
      };
      _retryAt.removeWhere((id, _) => !targets.containsKey(id));
      var attempted = 0;
      var deferred = false;
      for (final activity in targets.values) {
        if (_completed.contains(activity.id)) continue;
        if (_retryAt[activity.id]?.isAfter(now()) ?? false) {
          deferred = true;
          continue;
        }
        if (!await _check()) return;
        try {
          final detail = await fetch(activity, cancelToken);
          if (!await _check()) return;
          if (detail.activity.id != activity.id) throw StateError('活动详情与请求不一致');
          if (detail.registrationState ==
              SecondClassroomRegistrationState.registered) {
            _completed.add(activity.id);
            continue;
          }
          // Form metadata remains necessary; timing, capacity and schedule checks
          // do not gate a server-side attempt.
          if (detail.requiresRegistrationForm == true) {
            _completed.add(activity.id);
            outcome?.call('《${activity.title}》需手动填表');
            continue;
          }
          if (detail.requiresRegistrationForm == null ||
              detail.registrationState ==
                  SecondClassroomRegistrationState.unknown) {
            deferred = true;
            continue;
          }
          final result = await submit(detail, cancelToken);
          if (_stopped) return;
          attempted++;
          switch (result) {
            case SecondClassroomEnrollResult.done:
              _completed.add(activity.id);
              outcome?.call('《${activity.title}》已确认报名成功');
            case SecondClassroomEnrollResult.failed:
            case SecondClassroomEnrollResult.needsForm:
              _completed.add(activity.id);
              outcome?.call('《${activity.title}》无法自动报名，请查看详情');
            case SecondClassroomEnrollResult.pending:
              // Gateway verifies uncertain submissions without repeating the POST.
              deferred = true;
              outcome?.call('《${activity.title}》报名结果待核验，不重复提交');
            case SecondClassroomEnrollResult.waiting:
              outcome?.call('《${activity.title}》学校暂未接受报名，等待后续检查');
            case SecondClassroomEnrollResult.retryLater:
              _nextAttempt = now().add(const Duration(minutes: 1));
              update('学校接口暂时限流，稍后自动继续');
              return;
            case SecondClassroomEnrollResult.needsLogin:
              _nextAttempt = now().add(const Duration(minutes: 1));
              update('登录暂不可用，等待会话恢复；监测保持开启');
              return;
            case SecondClassroomEnrollResult.unavailable:
              _retryAt[activity.id] = now().add(const Duration(minutes: 1));
              deferred = true;
          }
        } catch (error) {
          if (_stopped) return;
          if (error is SecondClassroomServiceException &&
              (error.statusCode == 429 ||
                  error.statusCode == 401 ||
                  error.statusCode == 403 ||
                  error.message.contains('登录'))) {
            rethrow;
          }
          // One broken activity must not starve the other matches.
          _retryAt[activity.id] = now().add(const Duration(minutes: 1));
          deferred = true;
        }
      }
      _errors = 0;
      update(
        '持续监测中：${targets.length} 个命中活动，本轮尝试 $attempted 个${deferred ? '，部分结果待核验或恢复' : ''}',
      );
    } catch (error) {
      if (_stopped) return;
      _errors = (_errors + 1).clamp(1, 4);
      final limited =
          error is SecondClassroomServiceException && error.statusCode == 429;
      _nextAttempt = now().add(
        Duration(seconds: limited ? 60 : 25 * (1 << _errors)),
      );
      update(limited ? '学校接口暂时限流，稍后自动继续' : '连接或登录暂不可用，稍后自动继续');
    } finally {
      _busy = false;
      _idle?.complete();
    }
  }
}
