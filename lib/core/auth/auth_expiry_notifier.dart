import 'dart:async';

import 'package:flutter/foundation.dart';

import '../logging/app_logger.dart';
import '../notification/app_notification_service.dart';
import 'background_session_gate.dart';
import 'unified_auth.dart';
import 'zhengfang_auth.dart';

/// 明确失效的登录域。只用于提示与状态收敛，不代表网络或协议暂时不可用。
enum AuthExpiryDomain { unified, academic, secondClassroom }

@immutable
class AuthExpiryNotice {
  const AuthExpiryNotice({
    required this.domain,
    required this.message,
    required this.occurredAt,
    this.account,
    this.automaticRecoveryPaused = false,
  });

  final AuthExpiryDomain domain;
  final String message;
  final DateTime occurredAt;
  final String? account;
  final bool automaticRecoveryPaused;
}

/// 统一承接明确登录失效，避免各业务各自发通知或静默吞掉。
///
/// - 前台：只更新 [notice]，由应用壳层展示一次全局提示；
/// - 后台：复用登录状态通知渠道发一条系统通知；
/// - 同一域短时间去重，登录恢复后清空去重与持久提示节流。
class AuthExpiryNotifier {
  AuthExpiryNotifier._();

  static final AuthExpiryNotifier instance = AuthExpiryNotifier._();

  static const int _systemNotificationId = 302;
  static const Duration _foregroundDedupeWindow = Duration(minutes: 5);

  final ValueNotifier<AuthExpiryNotice?> notice = ValueNotifier(null);
  final Map<String, DateTime> _reportedAt = {};
  AuthExpiryNotice? _lastNotice;

  bool _started = false;
  bool _lastCasLoggedIn = false;
  bool _lastAcademicLoggedIn = false;
  int _lastCasRevision = 0;
  int _lastAcademicRevision = 0;

  /// 绑定两域登录状态：恢复成功后清除过期提示和后台提示节流。
  void start() {
    if (_started) return;
    _started = true;
    _lastCasLoggedIn = UnifiedAuthService.instance.isLoggedIn;
    _lastAcademicLoggedIn = ZhengfangAuth.instance.isLoggedIn;
    _lastCasRevision = UnifiedAuthService.instance.sessionRevision;
    _lastAcademicRevision = ZhengfangAuth.instance.sessionRevision;
    UnifiedAuthService.instance.addListener(_onAuthChanged);
    ZhengfangAuth.instance.addListener(_onAuthChanged);
  }

  void _onAuthChanged() {
    final casLoggedIn = UnifiedAuthService.instance.isLoggedIn;
    final academicLoggedIn = ZhengfangAuth.instance.isLoggedIn;
    final casRevision = UnifiedAuthService.instance.sessionRevision;
    final academicRevision = ZhengfangAuth.instance.sessionRevision;
    final casRecovered =
        casLoggedIn && (!_lastCasLoggedIn || casRevision != _lastCasRevision);
    final academicRecovered =
        academicLoggedIn &&
        (!_lastAcademicLoggedIn || academicRevision != _lastAcademicRevision);
    _lastCasLoggedIn = casLoggedIn;
    _lastAcademicLoggedIn = academicLoggedIn;
    _lastCasRevision = casRevision;
    _lastAcademicRevision = academicRevision;
    if (casRecovered) {
      unawaited(markRecovered(domain: AuthExpiryDomain.unified));
    }
    if (academicRecovered) {
      unawaited(markRecovered(domain: AuthExpiryDomain.academic));
    }
  }

  Future<bool> report({
    required AuthExpiryDomain domain,
    required String message,
    String? account,
    bool automaticRecoveryPaused = false,
  }) async {
    final now = DateTime.now();
    final previous = _lastNotice;
    if (domain == AuthExpiryDomain.academic &&
        previous?.domain == AuthExpiryDomain.unified &&
        now.difference(previous!.occurredAt) < _foregroundDedupeWindow &&
        (previous.account?.trim() ?? '') == (account?.trim() ?? '')) {
      return false;
    }
    final key = '${domain.name}:${account?.trim() ?? ''}';
    final last = _reportedAt[key];
    if (last != null && now.difference(last) < _foregroundDedupeWindow) {
      return false;
    }
    _reportedAt[key] = now;
    final event = AuthExpiryNotice(
      domain: domain,
      message: message,
      occurredAt: now,
      account: account,
      automaticRecoveryPaused: automaticRecoveryPaused,
    );
    _lastNotice = event;
    notice.value = event;

    final gate = BackgroundSessionGate.instance;
    if (await gate.isForegroundActive()) return true;
    if (!await gate.claimExpiredPrompt(domain: domain.name)) return true;
    try {
      await AppNotificationService.instance.showAppNotification(
        id: _systemNotificationId,
        title: _titleFor(domain),
        body: message,
        payload: 'my',
        priority: AppNotificationPriority.high,
        channel: AppNotificationChannel.auth,
      );
      return true;
    } catch (error, stackTrace) {
      await gate.rollbackExpiredPrompt();
      AppLogger.instance.auth(
        LogLevel.warn,
        '登录失效提醒发送失败',
        error: error,
        stackTrace: stackTrace,
      );
      return false;
    }
  }

  Future<void> markRecovered({AuthExpiryDomain? domain}) async {
    final previous = _lastNotice;
    if (domain == null) {
      _reportedAt.clear();
      notice.value = null;
      _lastNotice = null;
    } else {
      _reportedAt.removeWhere((key, _) => key.startsWith('${domain.name}:'));
      if (notice.value?.domain == domain) notice.value = null;
      if (previous?.domain == domain ||
          (domain == AuthExpiryDomain.unified &&
              previous?.domain == AuthExpiryDomain.academic)) {
        _lastNotice = null;
      }
    }
    // 仍有未处理的失效提示时不得撤销系统通知；恢复一个域不能把另一个
    // 仍在等待处理的域的提醒一并清掉。
    if (notice.value != null || _lastNotice != null) return;
    final hadSystemPrompt = await BackgroundSessionGate.instance
        .clearExpiredPrompt(domain: domain?.name);
    if (!hadSystemPrompt) return;
    try {
      await AppNotificationService.instance.cancelAppNotification(
        _systemNotificationId,
      );
    } catch (error, stackTrace) {
      AppLogger.instance.auth(
        LogLevel.warn,
        '撤销已恢复登录状态提醒失败',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  void consume(AuthExpiryNotice event) {
    if (identical(notice.value, event)) notice.value = null;
  }

  String _titleFor(AuthExpiryDomain domain) => switch (domain) {
    AuthExpiryDomain.unified => '统一认证需要重新登录',
    AuthExpiryDomain.academic => '教务系统需要重新登录',
    AuthExpiryDomain.secondClassroom => '第二课堂需要重新登录',
  };

  @visibleForTesting
  void debugReset() {
    if (_started) {
      UnifiedAuthService.instance.removeListener(_onAuthChanged);
      ZhengfangAuth.instance.removeListener(_onAuthChanged);
    }
    _started = false;
    _lastCasLoggedIn = false;
    _lastAcademicLoggedIn = false;
    _lastCasRevision = 0;
    _lastAcademicRevision = 0;
    _reportedAt.clear();
    _lastNotice = null;
    notice.value = null;
  }
}
