import 'dart:async';

import 'package:dio/dio.dart';

import 'second_classroom_enroll_gateway.dart';
import 'second_classroom_model.dart';
import 'second_classroom_service.dart';

/// Discover new matches independently of per-activity opening checks.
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
    this.failureReason,
    this.activityOutcome,
    this.onSuccess,
    CancelToken? token,
    DateTime Function()? now,
  }) : cancelToken = token ?? CancelToken(),
       now = now ?? DateTime.now;

  static const discoveryInterval = Duration(minutes: 10);
  static const focusInterval = Duration(minutes: 3);
  final _targets = <int, SecondClassroomActivity>{};
  DateTime? _discoverAt;
  bool _discoveryDeferred = false;
  DateTime? _blockedUntil;

  void refreshRules() {
    _discoverAt = null;
    _discoveryDeferred = true;
    _nextAttempt = _blockedUntil;
  }

  void _schedule() {
    DateTime next = _discoverAt ?? now();
    for (final entry in _targets.entries) {
      if (_completed.contains(entry.key)) continue;
      final due = _retryAt[entry.key] ?? now();
      if (due.isBefore(next)) next = due;
    }
    final blocked = _blockedUntil;
    _nextAttempt = blocked != null && blocked.isAfter(next) ? blocked : next;
  }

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
  final String? Function()? failureReason;
  final void Function(int, String)? activityOutcome;
  final DateTime Function() now;
  final CancelToken cancelToken;
  final void Function(SecondClassroomActivity)? onSuccess;

  // A background worker exits after each pass. Keep only the fields needed
  // for rechecking a match, never the full activity response.
  Map<String, Object?> snapshot() => {
    'scan': _discoverAt?.millisecondsSinceEpoch,
    'blocked': _blockedUntil?.millisecondsSinceEpoch,
    'errors': _errors,
    'targets': [
      for (final a in _targets.values)
        {
          'id': a.id,
          'title': a.title,
          'registrationStartAt': a.registrationStartAt?.toIso8601String(),
          'due': _retryAt[a.id]?.millisecondsSinceEpoch,
          'done': _completed.contains(a.id),
          'pending': _pending.contains(a.id),
        },
    ],
  };

  void restore(Map<String, dynamic> data) {
    DateTime? time(Object? value) =>
        value is int ? DateTime.fromMillisecondsSinceEpoch(value) : null;
    _discoverAt = time(data['scan']);
    _blockedUntil = time(data['blocked']);
    _errors = (data['errors'] as int? ?? 0).clamp(0, 4);
    for (final entry
        in (data['targets'] as List).whereType<Map<String, dynamic>>()) {
      final a = SecondClassroomActivity.fromStoredJson(entry);
      if (a.id <= 0) continue;
      _targets[a.id] = a;
      if (entry['pending'] == true) _pending.add(a.id);
      if (entry['done'] == true) _completed.add(a.id);
      final due = time(entry['due']);
      if (due != null) _retryAt[a.id] = due;
    }
    _schedule();
  }

  bool get hasPendingMatches =>
      _targets.keys.any((id) => !_completed.contains(id));
  DateTime get nextCheck => _nextAttempt ?? now();
  final _pending = <int>{};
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
    _blockedUntil = null;
    try {
      if (!await _check()) return;
      // If a scheduled check coincides with a scan, give known matches
      // one turn first. The overdue scan runs immediately afterwards.
      final due = _targets.keys.any(
        (id) =>
            !_completed.contains(id) && !(_retryAt[id]?.isAfter(now()) ?? true),
      );
      final scanDue = !(_discoverAt?.isAfter(now()) ?? false);
      if (scanDue && due && !_discoveryDeferred) {
        _discoveryDeferred = true;
      } else if (scanDue) {
        _discoveryDeferred = false;
        _discoverAt = now().add(discoveryInterval);
        try {
          final activities = await discover(cancelToken);
          if (!await _check()) return;
          _targets.clear();
          for (final activity in activities) {
            if (activity.id <= 0) continue;
            _targets[activity.id] = activity;
            final start = activity.registrationStartAt;
            final retry = _retryAt[activity.id];
            if (retry != null &&
                start != null &&
                start.isAfter(now()) &&
                start.isBefore(retry)) {
              _retryAt[activity.id] = start;
            }
          }
          _retryAt.removeWhere((id, _) => !_targets.containsKey(id));
        } catch (_) {
          _discoverAt = null;
          rethrow;
        }
      }
      final targets = _targets;
      var attempted = 0;
      var deferred = false;
      for (final activity in targets.values) {
        if (_completed.contains(activity.id)) continue;
        void report(String text) {
          activityOutcome?.call(activity.id, text);
          outcome?.call('《${activity.title}》$text');
        }

        if (_retryAt[activity.id]?.isAfter(now()) ?? false) {
          continue;
        }
        if (!await _check()) return;
        try {
          _retryAt[activity.id] = now().add(focusInterval);
          final detail = await fetch(activity, cancelToken);
          if (!await _check()) return;
          if (detail.activity.id != activity.id) throw StateError('活动详情与请求不一致');
          if (detail.registrationState ==
              SecondClassroomRegistrationState.registered) {
            _completed.add(activity.id);
            if (_pending.remove(activity.id)) {
              onSuccess?.call(activity);
              report('已确认报名成功');
            } else {
              activityOutcome?.call(activity.id, '已报名');
            }
            continue;
          }
          // Prefer fresh detail over the cached list. Check for early opening
          // without posting repeatedly during a long advertised warm-up.
          final start =
              detail.activity.registrationStartAt ??
              activity.registrationStartAt;
          if (start != null &&
              start.isAfter(now()) &&
              !detail.isInRegistrationTime) {
            if (start.isBefore(_retryAt[activity.id]!)) {
              _retryAt[activity.id] = start;
            }
            continue;
          }
          if (detail.requiresRegistrationForm == true) {
            _completed.add(activity.id);
            report('需手动填表');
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
              onSuccess?.call(activity);
              report('已确认报名成功');
            case SecondClassroomEnrollResult.failed:
              _completed.add(activity.id);
              report(failureReason?.call() ?? '学校未说明报名失败原因');
            case SecondClassroomEnrollResult.needsForm:
              _completed.add(activity.id);
              report('需手动填表');
            case SecondClassroomEnrollResult.pending:
              _pending.add(activity.id);
              // Gateway verifies uncertain submissions without repeating the POST.
              deferred = true;
              report('报名结果待核验，不重复提交');
            case SecondClassroomEnrollResult.waiting:
              report('${failureReason?.call() ?? "学校暂未接受报名"}，等待后续检查');
            case SecondClassroomEnrollResult.retryLater:
              _blockedUntil = now().add(const Duration(minutes: 1));
              _retryAt[activity.id] = _blockedUntil!;
              update('学校接口暂时限流，稍后自动继续');
              return;
            case SecondClassroomEnrollResult.needsLogin:
              _blockedUntil = now().add(const Duration(minutes: 1));
              _retryAt[activity.id] = _blockedUntil!;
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
            _retryAt[activity.id] = now().add(const Duration(minutes: 1));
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
      _blockedUntil = now().add(Duration(minutes: 1 << (_errors - 1)));
      update(limited ? '学校接口暂时限流，稍后自动继续' : '连接或登录暂不可用，稍后自动继续');
    } finally {
      _schedule();
      _busy = false;
      _idle?.complete();
    }
  }
}
