import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/auth/background_session_gate.dart';
import '../../core/auth/unified_auth.dart';
import '../../core/platform/foreground_monitor_channel.dart';
import '../../core/system_surface/system_settings_launcher.dart';
import 'second_classroom_auth.dart';
import 'second_classroom_enroll_gateway.dart';
import 'second_classroom_matcher.dart';
import 'second_classroom_model.dart';
import 'second_classroom_rapid_loop.dart';
import 'second_classroom_service.dart';
import 'second_classroom_subscription_service.dart';

/// Continuous monitoring on the same authenticated Flutter engine. The app
/// composition layer retains its cookie-jar ownership while the screen is off.
class SecondClassroomRapidService extends ChangeNotifier {
  SecondClassroomRapidService({
    ForegroundMonitorChannel? platform,
    SecondClassroomAuth? session,
    SecondClassroomService? activities,
    SecondClassroomEnrollGateway? gateway,
  }) : _platform = platform ?? ForegroundMonitorChannel(),
       _session = session ?? SecondClassroomAuth.instance,
       _activities = activities ?? SecondClassroomService.instance,
       _gateway = gateway ?? SecondClassroomEnrollGateway.instance {
    _platform.onStopped((lease) {
      if (lease == _generation) unawaited(stop('系统后台服务已停止'));
    });
  }
  static final instance = SecondClassroomRapidService();
  final ForegroundMonitorChannel _platform;
  final SecondClassroomAuth _session;
  final _subscriptions = SecondClassroomSubscriptionService.instance;
  final SecondClassroomService _activities;
  final SecondClassroomEnrollGateway _gateway;
  SecondClassroomRapidLoop? _loop;
  Timer? _poll;
  Timer? _heartbeat;
  Future<void>? _stopping;
  Completer<void>? _startupDone;
  bool _starting = false;
  bool _background = false;
  bool _heartbeatBusy = false;
  int _generation = 0;
  void Function()? _authListener;
  void Function()? _settingsListener;
  String _message = '尚未开启';
  String? _lastOutcome;
  List<SecondClassroomActivity>? _candidates;
  List<SecondClassroomActivity>? get candidates => _candidates;
  String get message => _message;
  String? get lastOutcome => _lastOutcome;
  bool get running => _loop != null;
  bool get starting => _starting || _stopping != null;

  /// App composition supplies low-frequency work to reuse this active engine.
  Future<void> Function()? maintenance;
  Future<void>? _maintenanceInFlight;
  DateTime? _nextMaintenance;

  void setBackground(bool value) => _background = value;

  Future<List<SecondClassroomActivity>> loadCandidates() async {
    final rules = await _subscriptions.loadRuleSubscriptions();
    if (rules.isEmpty) return [];
    return _matching(await _activities.fetchEnrollmentCandidates(), rules);
  }

  List<SecondClassroomActivity> _matching(
    List<SecondClassroomActivity> items,
    List<SecondClassroomRuleSubscription> rules,
  ) => items
      .where(
        (activity) => rules.any(
          (rule) =>
              secondClassroomMatchesKeywords(activity.title, rule.keywords),
        ),
      )
      .toList();

  Future<bool> _ruleAllows(SecondClassroomActivity activity) async {
    if (!await _subscriptions.isAutoEnrollEnabled()) return false;
    final rules = await _subscriptions.loadRuleSubscriptions();
    return _matching([activity], rules).isNotEmpty;
  }

  void _armNextTick(int lease, SecondClassroomRapidLoop loop) {
    _poll?.cancel();
    if (lease != _generation || !identical(_loop, loop) || !running) return;
    _poll = Timer(loop.nextAttemptDelay, () async {
      if (lease != _generation || !identical(_loop, loop)) return;
      await loop.tick();
      _armNextTick(lease, loop);
    });
  }

  void _update(String message) {
    _message = message;
    notifyListeners();
  }

  Future<void> start() async {
    if (starting || running) return;
    _starting = true;
    final startupDone = _startupDone = Completer<void>();
    final lease = ++_generation;
    _lastOutcome = null;
    _candidates = null;
    notifyListeners();
    final auth = UnifiedAuthService.instance;
    final owner = auth.verifiedAccount;
    final revision = auth.sessionRevision;
    bool sameIdentity() =>
        owner != null &&
        auth.verifiedAccount == owner &&
        auth.sessionRevision == revision;
    try {
      final status = await SystemSettingsLauncher.instance.getStatus();
      if (status.notificationsEnabled != true ||
          status.ignoringBatteryOptimizations != true) {
        throw StateError('请先开启通知，并允许应用不受电池优化限制');
      }
      if (!sameIdentity() ||
          !await _subscriptions.isAutoEnrollEnabled() ||
          (await _subscriptions.loadRuleSubscriptions()).isEmpty) {
        throw StateError('请先登录、添加关键词规则并开启自动报名');
      }
      if (await _session.ensureSession() !=
              SecondClassroomAuthState.authenticated ||
          !sameIdentity()) {
        throw StateError('请先完成第二课堂登录');
      }
      if (_background ||
          lease != _generation ||
          !await _platform.start(lease)) {
        throw StateError('请在应用前台开启后台监测');
      }
      if (!sameIdentity() || lease != _generation || _background) {
        throw StateError('状态已变化，未启动监测');
      }
      await BackgroundSessionGate.instance.enterForeground();
      Future<bool> authorized() async =>
          lease == _generation &&
          sameIdentity() &&
          await _subscriptions.isAutoEnrollEnabled() &&
          (await _subscriptions.loadRuleSubscriptions()).isNotEmpty &&
          lease == _generation &&
          sameIdentity();
      if (!await authorized()) throw StateError('账号或规则已变化，未启动监测');
      _loop = SecondClassroomRapidLoop(
        authorized: authorized,
        discover: (token) async {
          final state = await _session.ensureSession();
          if (state != SecondClassroomAuthState.authenticated) {
            throw const SecondClassroomServiceException('登录或网络暂不可用');
          }
          if (!await authorized()) return [];
          final rules = await _subscriptions.loadRuleSubscriptions();
          final items = await _activities.fetchEnrollmentCandidates(
            cancelToken: token,
          );
          if (!await authorized()) return [];
          return _candidates = List.unmodifiable(_matching(items, rules));
        },
        fetch: (activity, token) => _activities.fetchActivityDetail(
          activity.id,
          authenticated: true,
          cancelToken: token,
        ),
        submit: (detail, token) => _gateway.submit(
          detail.activity,
          preparedDetail: detail,
          maySubmit: () async =>
              lease == _generation &&
              sameIdentity() &&
              await _ruleAllows(detail.activity) &&
              lease == _generation &&
              sameIdentity(),
          cancelToken: token,
        ),
        update: (message) {
          if (lease == _generation && running) _update(message);
        },
        outcome: (message) {
          if (lease == _generation && running) {
            _lastOutcome = message;
            notifyListeners();
          }
        },
        finish: (message) {
          if (lease == _generation) unawaited(stop(message));
        },
      );
      _authListener = () {
        if (!sameIdentity()) {
          _lastOutcome = null;
          _candidates = null;
          unawaited(stop('账号已变化，监测已停止'));
        }
      };
      auth.addListener(_authListener!);
      _settingsListener = () {
        unawaited(() async {
          try {
            final rules = await _subscriptions.loadRuleSubscriptions();
            final enabled = await _subscriptions.isAutoEnrollEnabled();
            if (lease != _generation || !running) return;
            if (rules.isEmpty || !enabled) {
              await stop('关键词规则或自动报名已关闭，监测已停止');
            } else {
              final candidates = _candidates;
              if (candidates != null) {
                _candidates = List.unmodifiable(_matching(candidates, rules));
              }
              notifyListeners();
            }
          } catch (_) {
            if (lease == _generation) {
              await stop('无法确认关键词规则，监测已停止');
            }
          }
        }());
      };
      _subscriptions.addListener(_settingsListener!);
      _message = '持续监测已开启，每约 25 秒检查命中活动';
      _nextMaintenance = null;
      final loop = _loop!;
      _heartbeat = Timer.periodic(const Duration(seconds: 20), (_) {
        unawaited(_checkService(lease));
      });
      unawaited(() async {
        await loop.tick();
        _armNextTick(lease, loop);
      }());
    } catch (error) {
      if (lease == _generation) {
        _message = error is StateError
            ? error.message.toString()
            : '无法开启后台监测，请检查系统设置';
      }
      if (!running) {
        try {
          await _platform.stop(lease);
        } catch (_) {
          /* Native lease expires without Dart. */
        }
        if (_background && _stopping == null) {
          await BackgroundSessionGate.instance.leaveForeground();
        }
      }
    } finally {
      _starting = false;
      startupDone.complete();
      if (identical(_startupDone, startupDone)) _startupDone = null;
      notifyListeners();
    }
  }

  Future<void> _checkService(int lease) async {
    if (_heartbeatBusy || !running || lease != _generation) return;
    _heartbeatBusy = true;
    try {
      if (!await _platform.heartbeat(lease) && lease == _generation) {
        await stop('后台授权或服务已失效');
      }
      if (lease == _generation &&
          running &&
          maintenance != null &&
          _maintenanceInFlight == null &&
          (_nextMaintenance == null ||
              !DateTime.now().isBefore(_nextMaintenance!))) {
        _nextMaintenance = DateTime.now().add(const Duration(hours: 1));
        late final Future<void> work;
        work = maintenance!()
            .catchError((Object error) {
              // Failure must not stop enrollment or renew the native lease less often.
            })
            .whenComplete(() {
              if (identical(_maintenanceInFlight, work)) {
                _maintenanceInFlight = null;
              }
            });
        _maintenanceInFlight = work;
      }
    } catch (_) {
      if (lease == _generation) await stop('无法确认系统后台服务状态');
    } finally {
      _heartbeatBusy = false;
    }
  }

  Future<void> stop([String message = '已关闭后台监测']) {
    final existing = _stopping;
    if (existing != null) return existing;
    final lease = _generation;
    ++_generation;
    final wasRunning = running;
    final startupDone = _startupDone?.future;
    final loop = _loop;
    loop?.stop();
    _loop = null;
    _poll?.cancel();
    _heartbeat?.cancel();
    if (_authListener != null) {
      UnifiedAuthService.instance.removeListener(_authListener!);
    }
    _authListener = null;
    if (_settingsListener != null) {
      _subscriptions.removeListener(_settingsListener!);
    }
    _settingsListener = null;
    if (wasRunning || _starting) _message = message;
    late final Future<void> request;
    request =
        (() async {
          // Keep shared-cookie ownership until canceled/authentication work has
          // actually drained, including auth requests without a CancelToken.
          await loop?.drained;
          await startupDone;
          await _maintenanceInFlight;
          try {
            await _platform.stop(lease);
          } catch (_) {
            /* Native watchdog cleans up. */
          }
          if (_background) {
            await BackgroundSessionGate.instance.leaveForeground();
          }
        })().whenComplete(() {
          if (identical(_stopping, request)) _stopping = null;
          notifyListeners();
        });
    _stopping = request;
    notifyListeners();
    return request;
  }
}
