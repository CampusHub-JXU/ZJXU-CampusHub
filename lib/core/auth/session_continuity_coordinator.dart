import 'dart:async';

import 'package:flutter/foundation.dart';

import '../logging/app_logger.dart';
import 'academic_auth_guard.dart';
import 'auth_expiry_notifier.dart';
import 'auth_recovery_state_store.dart';
import 'automatic_login.dart';
import 'unified_auth.dart';

enum UnifiedSessionContinuityOutcome {
  skipped,
  healthy,
  recovered,
  expired,
  recovering,
  unknown,
}

/// 确认过期后的收敛结果：决定提示、按已恢复处理，还是留给下一轮重试。
enum _ExpirySettlement { reported, superseded, unsettled }

@immutable
class UnifiedSessionContinuityResult {
  const UnifiedSessionContinuityResult(
    this.outcome, {
    this.account,
    this.retryable = false,
  });

  final UnifiedSessionContinuityOutcome outcome;
  final String? account;

  /// 本轮未恢复是否值得由后台/下一轮尽快重试（忙碌、冷却或瞬时失败）。
  final bool retryable;
}

typedef UnifiedSessionValidator = Future<bool?> Function({
  bool syncWebViewCookies,
  bool revokeOnInvalid,
});
typedef UnifiedSessionRecoverer = Future<AutomaticLoginAttemptResult> Function({
  String? expectedAccount,
});
typedef UnifiedRevisionReader = int Function();
typedef UnifiedEpochReader = Future<int> Function();
typedef UnifiedExpiredSessionRevoker =
    Future<ExpiredSessionRevocation> Function({
      required int revision,
      required String? account,
      required int expectedEpoch,
    });
typedef UnifiedExpiryReporter = Future<bool> Function({
  required AuthExpiryDomain domain,
  required String message,
  required String? account,
  required bool automaticRecoveryPaused,
});
typedef UnifiedRecoveryMarker = Future<void> Function(AuthExpiryDomain domain);
typedef AcademicSessionContinuityCheck = Future<bool> Function();

/// 主动续期与恢复的调度器。
///
/// 业务请求命中登录页时仍由各域 guard 负责首次恢复；本类补的是“用户尚未
/// 打开具体页面前”的空窗：
/// - 前台按节流周期验证 CAS / 教务会话，明确过期先静默自动登录；
/// - 后台维护与前台回台复用同一个 CAS 恢复流程；
/// - 只有服务端明确拒绝且自动恢复无法完成时才发统一失效提示。
///
/// 网络错误、超时、未知响应不会被当作过期，也不会清任何 Cookie。
class SessionContinuityCoordinator {
  SessionContinuityCoordinator({
    DateTime Function()? now,
    UnifiedSessionValidator? validateUnified,
    UnifiedSessionRecoverer? recoverUnified,
    bool Function()? unifiedLoggedIn,
    String? Function()? unifiedAccount,
    UnifiedRevisionReader? unifiedRevision,
    UnifiedEpochReader? unifiedEpoch,
    UnifiedExpiredSessionRevoker? revokeUnified,
    AcademicSessionContinuityCheck? checkAcademic,
    UnifiedExpiryReporter? reportExpiry,
    UnifiedRecoveryMarker? markRecovered,
    this.unifiedInterval = const Duration(minutes: 5),
    this.academicInterval = const Duration(minutes: 15),
  }) : _now = now ?? DateTime.now,
       _validateUnified =
           validateUnified ??
           (({bool syncWebViewCookies = false, bool revokeOnInvalid = true}) =>
               UnifiedAuthService.instance.validateSession(
                 syncWebViewCookies: syncWebViewCookies,
                 revokeOnInvalid: revokeOnInvalid,
               )),
       _recoverUnified =
           recoverUnified ??
           (({String? expectedAccount}) =>
               AutomaticLoginService.instance.attemptWithReceipt(
                 AuthRecoveryDomain.cas,
                 expectedAccount: expectedAccount,
               )),
       _unifiedLoggedIn =
           unifiedLoggedIn ?? (() => UnifiedAuthService.instance.isLoggedIn),
       _unifiedAccount =
           unifiedAccount ??
           (() => UnifiedAuthService.instance.verifiedAccount),
       _unifiedRevision =
           unifiedRevision ??
           (() => UnifiedAuthService.instance.sessionRevision),
       _unifiedEpoch =
           unifiedEpoch ??
           UnifiedAuthService.instance.durableUnifiedEpochOrUnknown,
       _revokeUnified =
           revokeUnified ??
           (({
             required int revision,
             required String? account,
             required int expectedEpoch,
           }) => UnifiedAuthService.instance.revokeExpiredSessionIfCurrent(
             revision: revision,
             account: account,
             expectedEpoch: expectedEpoch,
           )),
       _checkAcademic =
           checkAcademic ??
           (() async {
             try {
               return await AcademicAuthGuard.ensureSessionHealthy();
             } on AcademicAuthRecoveryPendingException {
               return false;
             } catch (error, stackTrace) {
               AppLogger.instance.auth(
                 LogLevel.warn,
                 '教务会话主动巡检失败',
                 error: error,
                 stackTrace: stackTrace,
               );
               return false;
             }
           }),
       _reportExpiry =
           reportExpiry ??
           (({
             required AuthExpiryDomain domain,
             required String message,
             required String? account,
             required bool automaticRecoveryPaused,
           }) => AuthExpiryNotifier.instance.report(
             domain: domain,
             message: message,
             account: account,
             automaticRecoveryPaused: automaticRecoveryPaused,
           )),
       _markRecovered =
           markRecovered ??
           ((domain) =>
               AuthExpiryNotifier.instance.markRecovered(domain: domain));

  static final SessionContinuityCoordinator instance =
      SessionContinuityCoordinator();

  final Duration unifiedInterval;
  final Duration academicInterval;

  final DateTime Function() _now;
  final UnifiedSessionValidator _validateUnified;
  final UnifiedSessionRecoverer _recoverUnified;
  final bool Function() _unifiedLoggedIn;
  final String? Function() _unifiedAccount;
  final UnifiedRevisionReader _unifiedRevision;
  final UnifiedEpochReader _unifiedEpoch;
  final UnifiedExpiredSessionRevoker _revokeUnified;
  final AcademicSessionContinuityCheck _checkAcademic;
  final UnifiedExpiryReporter _reportExpiry;
  final UnifiedRecoveryMarker _markRecovered;

  DateTime? _lastUnifiedCheckAt;
  DateTime? _lastAcademicCheckAt;
  Future<void>? _running;
  Future<UnifiedSessionContinuityResult>? _unifiedInFlight;
  bool _foreground = true;
  bool _hasPendingUnifiedRecovery = false;
  bool _pendingUnifiedConfirmed = false;
  String? _pendingUnifiedAccount;
  int? _pendingUnifiedRevision;
  int? _pendingUnifiedEpoch;

  bool get hasPendingUnifiedRecovery => _hasPendingUnifiedRecovery;

  /// 按节流周期检查两域会话。并发调用共享同一轮。
  Future<void> checkDue({bool force = false}) {
    if (!_foreground) return Future<void>.value();
    final active = _running;
    if (active != null) return active;

    final now = _now();
    final unifiedDue =
        force || _isDue(_lastUnifiedCheckAt, unifiedInterval, now);
    final academicDue =
        force || _isDue(_lastAcademicCheckAt, academicInterval, now);
    if (!unifiedDue && !academicDue) return Future<void>.value();

    late final Future<void> future;
    future = _runDue(unifiedDue: unifiedDue, academicDue: academicDue, now: now)
        .whenComplete(() {
          if (identical(_running, future)) _running = null;
        });
    _running = future;
    return future;
  }

  bool _isDue(DateTime? last, Duration interval, DateTime now) {
    if (last == null || now.isBefore(last)) return true;
    return now.difference(last) >= interval;
  }

  Future<void> _runDue({
    required bool unifiedDue,
    required bool academicDue,
    required DateTime now,
  }) async {
    if (unifiedDue) {
      _lastUnifiedCheckAt = now;
      try {
        await checkUnifiedSession();
      } catch (error, stackTrace) {
        AppLogger.instance.auth(
          LogLevel.warn,
          '统一认证主动巡检失败',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
    if (academicDue) {
      _lastAcademicCheckAt = _now();
      try {
        await _checkAcademic();
      } catch (error, stackTrace) {
        AppLogger.instance.auth(
          LogLevel.warn,
          '教务主动巡检失败',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
  }

  /// 验证统一认证；明确过期时尝试一次静默恢复。
  ///
  /// [retryWhenLoggedOut] 供后台巡检重试此前已撤销但尚未恢复的会话；前台
  /// 普通轮次只处理本地仍记录为登录的会话，或由 [noteUnifiedExpiry] 明确
  /// 交接过来的失效会话。
  Future<UnifiedSessionContinuityResult> checkUnifiedSession({
    bool retryWhenLoggedOut = false,
  }) {
    final active = _unifiedInFlight;
    if (active != null) return active;
    late final Future<UnifiedSessionContinuityResult> future;
    future = _checkUnifiedSession(retryWhenLoggedOut: retryWhenLoggedOut)
        .whenComplete(() {
          if (identical(_unifiedInFlight, future)) _unifiedInFlight = null;
        });
    _unifiedInFlight = future;
    return future;
  }

  Future<UnifiedSessionContinuityResult> _checkUnifiedSession({
    required bool retryWhenLoggedOut,
  }) async {
    if (_unifiedLoggedIn()) {
      final account = _normalizedAccount(_unifiedAccount());
      final revision = _unifiedRevision();
      final epoch = await _unifiedEpoch();
      if (!_unifiedLoggedIn() ||
          _unifiedRevision() != revision ||
          _normalizedAccount(_unifiedAccount()) != account) {
        return const UnifiedSessionContinuityResult(
          UnifiedSessionContinuityOutcome.unknown,
        );
      }
      final validated = await _validateUnified(
        syncWebViewCookies: false,
        revokeOnInvalid: false,
      );
      if (validated == true) {
        _clearPendingUnified();
        await _markRecovered(AuthExpiryDomain.unified);
        return UnifiedSessionContinuityResult(
          UnifiedSessionContinuityOutcome.healthy,
          account: account,
        );
      }
      if (validated == null) {
        return UnifiedSessionContinuityResult(
          UnifiedSessionContinuityOutcome.unknown,
          account: account,
        );
      }
      _hasPendingUnifiedRecovery = true;
      _pendingUnifiedConfirmed = true;
      _pendingUnifiedAccount = account;
      _pendingUnifiedRevision = revision;
      _pendingUnifiedEpoch = epoch;
      if (!_foreground) {
        return UnifiedSessionContinuityResult(
          UnifiedSessionContinuityOutcome.recovering,
          account: account,
          retryable: true,
        );
      }
    } else if (!_hasPendingUnifiedRecovery) {
      if (!retryWhenLoggedOut) {
        return const UnifiedSessionContinuityResult(
          UnifiedSessionContinuityOutcome.skipped,
        );
      }
      final retry = await _recoverUnified(expectedAccount: null);
      if (retry.outcome == AutomaticLoginOutcome.committed) {
        _clearPendingUnified();
        await _markRecovered(AuthExpiryDomain.unified);
        return const UnifiedSessionContinuityResult(
          UnifiedSessionContinuityOutcome.recovered,
        );
      }
      return UnifiedSessionContinuityResult(
        UnifiedSessionContinuityOutcome.skipped,
        retryable:
            retry.outcome == AutomaticLoginOutcome.busy ||
            retry.outcome == AutomaticLoginOutcome.cooldown ||
            retry.outcome == AutomaticLoginOutcome.failed,
      );
    }

    final expectedAccount = _pendingUnifiedAccount;
    final confirmedExpired = _pendingUnifiedConfirmed;
    final attempt = await _recoverUnified(expectedAccount: expectedAccount);
    switch (attempt.outcome) {
      case AutomaticLoginOutcome.committed:
        _clearPendingUnified();
        await _markRecovered(AuthExpiryDomain.unified);
        return UnifiedSessionContinuityResult(
          UnifiedSessionContinuityOutcome.recovered,
          account: expectedAccount,
        );
      case AutomaticLoginOutcome.busy:
        return UnifiedSessionContinuityResult(
          UnifiedSessionContinuityOutcome.recovering,
          account: expectedAccount,
          retryable: true,
        );
      case AutomaticLoginOutcome.manualRequired:
        return _handleTerminalRecovery(
          confirmedExpired: confirmedExpired,
          account: expectedAccount,
          message: '自动登录已暂停，请手动登录一次',
          automaticRecoveryPaused: true,
          retryable: false,
          keepPendingForRetry: false,
        );
      case AutomaticLoginOutcome.notEligible:
        return _handleTerminalRecovery(
          confirmedExpired: confirmedExpired,
          account: expectedAccount,
          message: '统一认证登录已过期，请重新登录',
          automaticRecoveryPaused: false,
          retryable: false,
          keepPendingForRetry: false,
        );
      case AutomaticLoginOutcome.cooldown:
      case AutomaticLoginOutcome.failed:
        return _handleTerminalRecovery(
          confirmedExpired: confirmedExpired,
          account: expectedAccount,
          message: '统一认证登录已过期，自动恢复暂不可用，请重新登录',
          automaticRecoveryPaused: false,
          retryable: true,
          keepPendingForRetry: true,
        );
    }
  }

  Future<UnifiedSessionContinuityResult> _handleTerminalRecovery({
    required bool confirmedExpired,
    required String? account,
    required String message,
    required bool automaticRecoveryPaused,
    required bool retryable,
    required bool keepPendingForRetry,
  }) async {
    if (!_foreground) {
      // 退后台打断了本轮恢复：不撤销、不提示，回到前台立即续上。
      return UnifiedSessionContinuityResult(
        UnifiedSessionContinuityOutcome.recovering,
        account: account,
        retryable: true,
      );
    }
    if (!confirmedExpired) {
      // 本轮之前已经确认并提示过，只保留待恢复状态等待重试。
      if (!keepPendingForRetry) _clearPendingUnified();
      return UnifiedSessionContinuityResult(
        UnifiedSessionContinuityOutcome.expired,
        account: account,
        retryable: retryable,
      );
    }
    final settlement = await _settleConfirmedExpiryAndReport(
      account: account,
      message: message,
      automaticRecoveryPaused: automaticRecoveryPaused,
    );
    switch (settlement) {
      case _ExpirySettlement.reported:
        if (keepPendingForRetry) {
          _pendingUnifiedConfirmed = false;
        } else {
          _clearPendingUnified();
        }
        return UnifiedSessionContinuityResult(
          UnifiedSessionContinuityOutcome.expired,
          account: account,
          retryable: retryable,
        );
      case _ExpirySettlement.superseded:
        // 旧会话已被显式登出、换号或新登录取代：绝不提示旧过期。
        _clearPendingUnified();
        if (_unifiedLoggedIn()) {
          await _markRecovered(AuthExpiryDomain.unified);
          return UnifiedSessionContinuityResult(
            UnifiedSessionContinuityOutcome.recovered,
            account: _normalizedAccount(_unifiedAccount()),
          );
        }
        return const UnifiedSessionContinuityResult(
          UnifiedSessionContinuityOutcome.skipped,
        );
      case _ExpirySettlement.unsettled:
        // 条件撤销暂时失败：保留“已确认过期”标记，下一轮或后台重试继续收敛。
        return UnifiedSessionContinuityResult(
          UnifiedSessionContinuityOutcome.unknown,
          account: account,
          retryable: true,
        );
    }
  }

  /// 后台已确认会话失效、但尚未恢复时，交给前台继续尝试。
  ///
  /// 只标记待恢复；前台刷新协调器随即按节流执行一次恢复。恢复成功不提示，
  /// 仍无法恢复才走统一提示。
  void noteUnifiedExpiry({String? account}) {
    _hasPendingUnifiedRecovery = true;
    _pendingUnifiedConfirmed = true;
    _pendingUnifiedAccount = _normalizedAccount(account);
    _pendingUnifiedRevision = null;
    _pendingUnifiedEpoch = null;
    _lastUnifiedCheckAt = null;
  }

  void setForeground(bool foreground) {
    if (_foreground == foreground) return;
    _foreground = foreground;
    if (foreground && _hasPendingUnifiedRecovery) {
      _lastUnifiedCheckAt = null;
    }
  }

  /// 网络变化或新的网络可用代际出现后，允许下一轮立即重新验证。
  void invalidateThrottle({bool unified = true, bool academic = true}) {
    if (unified) _lastUnifiedCheckAt = null;
    if (academic) _lastAcademicCheckAt = null;
  }

  String? _normalizedAccount(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  void _clearPendingUnified() {
    _hasPendingUnifiedRecovery = false;
    _pendingUnifiedConfirmed = false;
    _pendingUnifiedAccount = null;
    _pendingUnifiedRevision = null;
    _pendingUnifiedEpoch = null;
  }

  Future<_ExpirySettlement> _settleConfirmedExpiryAndReport({
    required String? account,
    required String message,
    required bool automaticRecoveryPaused,
  }) async {
    final revision = _pendingUnifiedRevision;
    final epoch = _pendingUnifiedEpoch;
    if (revision != null && epoch != null) {
      ExpiredSessionRevocation settlement;
      try {
        settlement = await _revokeUnified(
          revision: revision,
          account: account,
          expectedEpoch: epoch,
        );
      } catch (error, stackTrace) {
        AppLogger.instance.auth(
          LogLevel.warn,
          '统一认证确认过期后条件撤销失败',
          error: error,
          stackTrace: stackTrace,
        );
        return _ExpirySettlement.unsettled;
      }
      switch (settlement) {
        case ExpiredSessionRevocation.superseded:
          return _ExpirySettlement.superseded;
        case ExpiredSessionRevocation.failed:
          return _ExpirySettlement.unsettled;
        case ExpiredSessionRevocation.revoked:
        case ExpiredSessionRevocation.clearedInMemoryOnly:
          break;
      }
    } else if (_unifiedLoggedIn()) {
      // 后台交接的旧会话已在后台撤销；期间出现的新登录说明用户已自行恢复。
      return _ExpirySettlement.superseded;
    }
    if (_unifiedLoggedIn()) return _ExpirySettlement.superseded;
    await _reportExpiry(
      domain: AuthExpiryDomain.unified,
      message: message,
      account: account,
      automaticRecoveryPaused: automaticRecoveryPaused,
    );
    return _ExpirySettlement.reported;
  }

  @visibleForTesting
  void debugReset() {
    _foreground = true;
    _lastUnifiedCheckAt = null;
    _lastAcademicCheckAt = null;
    _running = null;
    _unifiedInFlight = null;
    _clearPendingUnified();
  }
}
