import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import '../../core/auth/background_auth_context.dart';
import '../../core/auth/unified_auth.dart';
import '../../core/notification/app_notification_service.dart';
import 'second_classroom_auth.dart';
import 'second_classroom_enroll_gateway.dart';
import 'second_classroom_matcher.dart';
import 'second_classroom_model.dart';
import 'second_classroom_rapid_loop.dart';
import 'second_classroom_service.dart';
import 'second_classroom_subscription_service.dart';

const enrollmentWork = 'secondClassroomAutoEnrollment';

/// One bounded pass shared by the foreground, scheduled work and hourly recovery.
class SecondClassroomRapidService {
  SecondClassroomRapidService({
    SecondClassroomAuth? session,
    SecondClassroomService? activities,
    SecondClassroomEnrollGateway? gateway,
    SecondClassroomSubscriptionService? subscriptions,
    Future<void> Function(DateTime)? schedule,
    SecondClassroomRecruitingNotifier? notify,
    DateTime Function()? now,
  }) : _session = session ?? SecondClassroomAuth.instance,
       _activities = activities ?? SecondClassroomService.instance,
       _gateway = gateway ?? SecondClassroomEnrollGateway.instance,
       _subscriptions =
           subscriptions ?? SecondClassroomSubscriptionService.instance,
       _schedule = schedule ?? _enqueue,
       _notify =
           notify ??
           AppNotificationService
               .instance
               .showSecondClassroomRecruitingNotification,
       _now = now ?? DateTime.now;

  static final instance = SecondClassroomRapidService();
  final SecondClassroomAuth _session;
  final SecondClassroomService _activities;
  final SecondClassroomEnrollGateway _gateway;
  final SecondClassroomSubscriptionService _subscriptions;
  final Future<void> Function(DateTime) _schedule;
  final SecondClassroomRecruitingNotifier _notify;
  final DateTime Function() _now;
  final status = ValueNotifier<String>('');
  static const _stateKey = 'second_classroom_auto_plan_v1';
  static const successId = 845200;
  Future<void>? _running;
  SecondClassroomRapidLoop? _active;
  DateTime? next;
  int _generation = 0;
  DateTime? _authRetry;

  static bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<void> _enqueue(DateTime due) async {
    if (!_android) return;
    final delay = due.difference(DateTime.now());
    // A distinct deadline must not replace the worker currently finishing.
    await Workmanager().registerOneOffTask(
      '$enrollmentWork.${due.millisecondsSinceEpoch}',
      enrollmentWork,
      tag: enrollmentWork,
      initialDelay: delay.isNegative ? Duration.zero : delay,
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingWorkPolicy.keep,
    );
  }

  Future<void> scheduleRecovery() =>
      _schedule(_now().add(const Duration(minutes: 1)));

  Future<void> cancelScheduled() async {
    _generation++;
    _authRetry = null;
    _active?.stop();
    next = null;
    status.value = '';
    try {
      await _running;
    } finally {
      await (await SharedPreferences.getInstance()).remove(_stateKey);
      if (_android && _schedule == _enqueue) {
        await Workmanager().cancelByTag(enrollmentWork);
      }
    }
  }

  Future<bool> enabled() async =>
      await _subscriptions.isAutoEnrollEnabled() &&
      (await _subscriptions.loadRuleSubscriptions()).isNotEmpty;

  Future<void> check() =>
      _running ??= _pass(_generation).whenComplete(() => _running = null);

  Future<void> _pass(int generation) async {
    final background = BackgroundAuthContext.current;
    bool current() =>
        generation == _generation &&
        background?.cancelToken.isCancelled != true;
    if (!await enabled() || !current()) return;
    final previous = _authRetry;
    next = null;
    final auth = UnifiedAuthService.instance;
    if (auth.verifiedAccount == null && background != null) {
      await auth.restoreSession(syncWebViewCookies: false);
    }
    if (!current()) return;
    Future<bool> authenticate() async {
      if (previous != null && previous.isAfter(_now())) {
        next = previous;
        return false;
      }
      if (await _session.ensureSession() !=
          SecondClassroomAuthState.authenticated) {
        if (current()) {
          status.value = '登录或网络暂不可用，稍后重试';
          next = _authRetry = _now().add(const Duration(minutes: 5));
          await _schedule(next!);
        }
        return false;
      }
      _authRetry = null;
      return current();
    }

    final needsRestore = auth.verifiedAccount == null;
    if (needsRestore && !await authenticate()) return;
    final owner = auth.verifiedAccount;
    final revision = auth.sessionRevision;
    bool same() =>
        current() &&
        owner != null &&
        auth.verifiedAccount == owner &&
        auth.sessionRevision == revision;
    if (!same()) return;
    final rules = await _subscriptions.loadRuleSubscriptions();
    if (rules.isEmpty || !same()) return;
    bool matches(
      SecondClassroomActivity a,
      List<SecondClassroomRuleSubscription> list,
    ) => list.any((r) => secondClassroomMatchesKeywords(a.title, r.keywords));
    final key = sha256
        .convert(
          utf8.encode(jsonEncode([owner, for (final r in rules) r.keywords])),
        )
        .toString();
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    if (!same()) return;
    final successes = <SecondClassroomActivity>[];
    String? outcome;
    Future<bool> allowed() async =>
        same() && await _subscriptions.isAutoEnrollEnabled() && same();
    final loop = SecondClassroomRapidLoop(
      now: _now,
      token: background?.cancelToken,
      authorized: allowed,
      discover: (token) async {
        final items = await _activities.fetchEnrollmentCandidates(
          cancelToken: token,
        );
        final matched = items.where((a) => matches(a, rules)).toList();
        final rejected = await _gateway.rejectedActivities(
          matched.map((a) => a.id),
        );
        return matched.where((a) => !rejected.containsKey(a.id)).toList();
      },
      fetch: (activity, token) => _activities.fetchActivityDetail(
        activity.id,
        authenticated: true,
        cancelToken: token,
      ),
      submit: (detail, token) => _gateway.submit(
        detail.activity,
        preparedDetail: detail,
        cancelToken: token,
        maySubmit: () async =>
            await allowed() &&
            matches(
              detail.activity,
              await _subscriptions.loadRuleSubscriptions(),
            ) &&
            (background == null || await background.allowed()) &&
            same(),
      ),
      failureReason: () => _gateway.lastFailureReason,
      onSuccess: successes.add,
      outcome: (text) => outcome = text,
      update: (text) {
        if (same()) status.value = outcome ?? text;
      },
      finish: (_) {},
    );
    final raw = prefs.getString(_stateKey);
    if (raw != null) {
      try {
        final state = jsonDecode(raw) as Map<String, dynamic>;
        if (state['key'] == key) {
          loop.restore(state);
          if (state['status'] is String) {
            status.value = state['status'] as String;
          }
          if (state['outcome'] is String) outcome = state['outcome'] as String;
        } else {
          status.value = '';
        }
      } catch (_) {
        loop.refreshRules();
      }
    }
    if (loop.nextAttemptDelay > Duration.zero) {
      next = loop.nextCheck;
      await _schedule(next!);
      return;
    }
    if (!needsRestore && !await authenticate()) return;
    if (!same()) return;
    _active = loop;
    try {
      await loop.tick();
      if (same() && loop.nextAttemptDelay == Duration.zero) await loop.tick();
      if (!await allowed()) return;
      next = loop.nextCheck;
      await prefs.setString(
        _stateKey,
        jsonEncode({
          ...loop.snapshot(),
          'key': key,
          'status': status.value,
          'outcome': outcome,
        }),
      );
      if (!same()) return;
      try {
        if (successes.isNotEmpty && same()) {
          final last = successes.last;
          await _notify(
            id: successId,
            title: '第二课堂报名成功',
            body: successes.length == 1
                ? '《${last.title}》已确认报名'
                : '《${last.title}》等 ${successes.length} 项活动已确认报名',
            payload: 'second-classroom?id=${last.id}',
          );
        }
      } finally {
        if (same()) await _schedule(next!);
      }
    } finally {
      _active = null;
    }
  }
}
