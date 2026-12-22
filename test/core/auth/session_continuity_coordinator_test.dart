import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/auth/auth_expiry_notifier.dart';
import 'package:jxu_campus_hub/core/auth/automatic_login.dart';
import 'package:jxu_campus_hub/core/auth/session_continuity_coordinator.dart';
import 'package:jxu_campus_hub/core/auth/unified_auth.dart';

void main() {
  test(
    'foreground checks are throttled per domain and shared while active',
    () async {
      var now = DateTime(2026, 12, 22, 10);
      var unifiedChecks = 0;
      var academicChecks = 0;
      final coordinator = SessionContinuityCoordinator(
        now: () => now,
        unifiedLoggedIn: () => true,
        unifiedAccount: () => 'fixture-account',
        unifiedRevision: () => 1,
        unifiedEpoch: () async => 1,
        validateUnified:
            ({syncWebViewCookies = false, revokeOnInvalid = true}) async {
              unifiedChecks++;
              return true;
            },
        recoverUnified: ({expectedAccount}) async =>
            const AutomaticLoginAttemptResult(
              outcome: AutomaticLoginOutcome.failed,
            ),
        checkAcademic: () async {
          academicChecks++;
          return true;
        },
        reportExpiry: ({
          required domain,
          required message,
          required account,
          required automaticRecoveryPaused,
        }) async => true,
        markRecovered: (_) async {},
      );

      await coordinator.checkDue();
      expect((unifiedChecks, academicChecks), (1, 1));

      await coordinator.checkDue();
      expect((unifiedChecks, academicChecks), (1, 1));

      now = now.add(const Duration(minutes: 4, seconds: 59));
      await coordinator.checkDue();
      expect((unifiedChecks, academicChecks), (1, 1));

      now = now.add(const Duration(seconds: 1));
      await coordinator.checkDue();
      expect((unifiedChecks, academicChecks), (2, 1));

      now = now.add(const Duration(minutes: 10));
      await coordinator.checkDue();
      expect((unifiedChecks, academicChecks), (3, 2));
    },
  );

  test('confirmed expiry recovers silently without an expiry report', () async {
    var loggedIn = true;
    var recoveredMarkers = 0;
    final coordinator = SessionContinuityCoordinator(
      unifiedLoggedIn: () => loggedIn,
      unifiedAccount: () => 'fixture-account',
      unifiedRevision: () => 1,
      unifiedEpoch: () async => 1,
      validateUnified: ({
        syncWebViewCookies = false,
        revokeOnInvalid = true,
      }) async => false,
      recoverUnified: ({expectedAccount}) async {
        expect(expectedAccount, 'fixture-account');
        loggedIn = true;
        return const AutomaticLoginAttemptResult(
          outcome: AutomaticLoginOutcome.committed,
        );
      },
      reportExpiry:
          ({
            required domain,
            required message,
            required account,
            required automaticRecoveryPaused,
          }) async {
            fail('可自动恢复时不应发失效提示');
          },
      markRecovered: (domain) async {
        expect(domain, AuthExpiryDomain.unified);
        recoveredMarkers++;
      },
    );

    final result = await coordinator.checkUnifiedSession();
    expect(result.outcome, UnifiedSessionContinuityOutcome.recovered);
    expect(recoveredMarkers, 1);
  });

  test(
    'temporary recovery failure reports once and retries after throttle',
    () async {
      var now = DateTime(2026, 12, 22, 10);
      var loggedIn = true;
      var recoveryCalls = 0;
      var recoveredMarkers = 0;
      final reports = <({String message, bool paused})>[];
      final coordinator = SessionContinuityCoordinator(
        now: () => now,
        unifiedLoggedIn: () => loggedIn,
        unifiedAccount: () => 'fixture-account',
        unifiedRevision: () => 1,
        unifiedEpoch: () async => 1,
        revokeUnified:
            ({
              required revision,
              required account,
              required expectedEpoch,
            }) async {
              expect(
                (revision, account, expectedEpoch),
                (1, 'fixture-account', 1),
              );
              loggedIn = false;
              return ExpiredSessionRevocation.revoked;
            },
        validateUnified: ({
          syncWebViewCookies = false,
          revokeOnInvalid = true,
        }) async => false,
        recoverUnified: ({expectedAccount}) async {
          recoveryCalls++;
          if (recoveryCalls == 1) {
            return const AutomaticLoginAttemptResult(
              outcome: AutomaticLoginOutcome.cooldown,
            );
          }
          loggedIn = true;
          return const AutomaticLoginAttemptResult(
            outcome: AutomaticLoginOutcome.committed,
          );
        },
        checkAcademic: () async => true,
        reportExpiry:
            ({
              required domain,
              required message,
              required account,
              required automaticRecoveryPaused,
            }) async {
              reports.add((message: message, paused: automaticRecoveryPaused));
              return true;
            },
        markRecovered: (_) async {
          recoveredMarkers++;
        },
      );

      await coordinator.checkDue();
      expect(recoveryCalls, 1);
      expect(reports, hasLength(1));
      expect(reports.single.message, contains('自动恢复暂不可用'));

      now = now.add(const Duration(minutes: 5));
      await coordinator.checkDue();
      expect(recoveryCalls, 2);
      expect(reports, hasLength(1));
      expect(recoveredMarkers, 1);
    },
  );

  test(
    'manual-required expiry reports pause and does not auto retry',
    () async {
      var now = DateTime(2026, 12, 22, 10);
      var loggedIn = true;
      var recoveryCalls = 0;
      var paused = false;
      final coordinator = SessionContinuityCoordinator(
        now: () => now,
        unifiedLoggedIn: () => loggedIn,
        unifiedAccount: () => 'fixture-account',
        unifiedRevision: () => 1,
        unifiedEpoch: () async => 1,
        revokeUnified:
            ({
              required revision,
              required account,
              required expectedEpoch,
            }) async {
              loggedIn = false;
              return ExpiredSessionRevocation.revoked;
            },
        validateUnified: ({
          syncWebViewCookies = false,
          revokeOnInvalid = true,
        }) async => false,
        recoverUnified: ({expectedAccount}) async {
          recoveryCalls++;
          return const AutomaticLoginAttemptResult(
            outcome: AutomaticLoginOutcome.manualRequired,
          );
        },
        checkAcademic: () async => true,
        reportExpiry:
            ({
              required domain,
              required message,
              required account,
              required automaticRecoveryPaused,
            }) async {
              paused = automaticRecoveryPaused;
              return true;
            },
        markRecovered: (_) async {},
      );

      await coordinator.checkDue();
      expect(recoveryCalls, 1);
      expect(paused, isTrue);

      now = now.add(const Duration(minutes: 10));
      await coordinator.checkDue();
      expect(recoveryCalls, 1);
    },
  );

  test('unknown validation never recovers, revokes, or reports', () async {
    var recoverCalls = 0;
    final coordinator = SessionContinuityCoordinator(
      unifiedLoggedIn: () => true,
      unifiedAccount: () => 'fixture-account',
      unifiedRevision: () => 1,
      unifiedEpoch: () async => 1,
      validateUnified: ({
        syncWebViewCookies = false,
        revokeOnInvalid = true,
      }) async => null,
      recoverUnified: ({expectedAccount}) async {
        recoverCalls++;
        return const AutomaticLoginAttemptResult(
          outcome: AutomaticLoginOutcome.committed,
        );
      },
      reportExpiry: ({
        required domain,
        required message,
        required account,
        required automaticRecoveryPaused,
      }) async => fail('网络/未知状态不得报告过期'),
      markRecovered: (_) async {},
    );

    final result = await coordinator.checkUnifiedSession();
    expect(result.outcome, UnifiedSessionContinuityOutcome.unknown);
    expect(recoverCalls, 0);
  });

  test(
    'background handoff triggers recovery even after local logout',
    () async {
      var loggedIn = false;
      var recoveryCalls = 0;
      var recoveredMarkers = 0;
      final coordinator = SessionContinuityCoordinator(
        unifiedLoggedIn: () => loggedIn,
        unifiedAccount: () => null,
        validateUnified: ({
          syncWebViewCookies = false,
          revokeOnInvalid = true,
        }) async => fail('本地已撤销时不应重复验证'),
        recoverUnified: ({expectedAccount}) async {
          recoveryCalls++;
          expect(expectedAccount, 'fixture-account');
          loggedIn = true;
          return const AutomaticLoginAttemptResult(
            outcome: AutomaticLoginOutcome.committed,
          );
        },
        checkAcademic: () async => true,
        reportExpiry: ({
          required domain,
          required message,
          required account,
          required automaticRecoveryPaused,
        }) async => fail('恢复成功不得提示'),
        markRecovered: (_) async {
          recoveredMarkers++;
        },
      );

      coordinator.noteUnifiedExpiry(account: 'fixture-account');
      await coordinator.checkDue();
      expect(recoveryCalls, 1);
      expect(recoveredMarkers, 1);
    },
  );

  test('unified check failure does not skip the academic check', () async {
    var academicChecks = 0;
    final coordinator = SessionContinuityCoordinator(
      unifiedLoggedIn: () => true,
      unifiedAccount: () => 'fixture-account',
      unifiedRevision: () => 1,
      unifiedEpoch: () async => 1,
      validateUnified:
          ({syncWebViewCookies = false, revokeOnInvalid = true}) async {
            throw StateError('fixture transport failure');
          },
      checkAcademic: () async {
        academicChecks++;
        return true;
      },
      markRecovered: (_) async {},
    );

    await coordinator.checkDue();
    expect(academicChecks, 1);
  });

  test(
    'silent recovery keeps current identity active and never revokes first',
    () async {
      var loggedIn = true;
      var revokeCalls = 0;
      var recoveredMarkers = 0;
      final coordinator = SessionContinuityCoordinator(
        unifiedLoggedIn: () => loggedIn,
        unifiedAccount: () => 'fixture-account',
        unifiedRevision: () => 3,
        unifiedEpoch: () async => 7,
        validateUnified:
            ({syncWebViewCookies = false, revokeOnInvalid = true}) async {
              expect(revokeOnInvalid, isFalse);
              return false;
            },
        recoverUnified: ({expectedAccount}) async {
          expect(expectedAccount, 'fixture-account');
          return const AutomaticLoginAttemptResult(
            outcome: AutomaticLoginOutcome.committed,
          );
        },
        revokeUnified:
            ({
              required revision,
              required account,
              required expectedEpoch,
            }) async {
              revokeCalls++;
              loggedIn = false;
              return ExpiredSessionRevocation.revoked;
            },
        reportExpiry: ({
          required domain,
          required message,
          required account,
          required automaticRecoveryPaused,
        }) async => fail('恢复成功不得提示'),
        markRecovered: (_) async {
          recoveredMarkers++;
        },
      );

      final result = await coordinator.checkUnifiedSession();
      expect(result.outcome, UnifiedSessionContinuityOutcome.recovered);
      expect(revokeCalls, 0);
      expect(loggedIn, isTrue);
      expect(recoveredMarkers, 1);
    },
  );

  test('terminal recovery failure revokes before reporting expiry', () async {
    var loggedIn = true;
    final events = <String>[];
    final coordinator = SessionContinuityCoordinator(
      unifiedLoggedIn: () => loggedIn,
      unifiedAccount: () => 'fixture-account',
      unifiedRevision: () => 4,
      unifiedEpoch: () async => 9,
      validateUnified: ({
        syncWebViewCookies = false,
        revokeOnInvalid = true,
      }) async => false,
      recoverUnified: ({expectedAccount}) async =>
          const AutomaticLoginAttemptResult(
            outcome: AutomaticLoginOutcome.manualRequired,
          ),
      revokeUnified:
          ({
            required revision,
            required account,
            required expectedEpoch,
          }) async {
            expect(
              (revision, account, expectedEpoch),
              (4, 'fixture-account', 9),
            );
            events.add('revoke');
            loggedIn = false;
            return ExpiredSessionRevocation.revoked;
          },
      reportExpiry:
          ({
            required domain,
            required message,
            required account,
            required automaticRecoveryPaused,
          }) async {
            expect(automaticRecoveryPaused, isTrue);
            events.add('report');
            return true;
          },
      markRecovered: (_) async {},
    );

    final result = await coordinator.checkUnifiedSession();
    expect(result.outcome, UnifiedSessionContinuityOutcome.expired);
    expect(events, ['revoke', 'report']);
  });

  test(
    'backgrounding defers recovery and resume retries immediately',
    () async {
      var loggedIn = true;
      var recoverCalls = 0;
      var recoveredMarkers = 0;
      final coordinator = SessionContinuityCoordinator(
        unifiedLoggedIn: () => loggedIn,
        unifiedAccount: () => 'fixture-account',
        unifiedRevision: () => 5,
        unifiedEpoch: () async => 11,
        validateUnified: ({
          syncWebViewCookies = false,
          revokeOnInvalid = true,
        }) async => false,
        recoverUnified: ({expectedAccount}) async {
          recoverCalls++;
          return const AutomaticLoginAttemptResult(
            outcome: AutomaticLoginOutcome.committed,
          );
        },
        checkAcademic: () async => true,
        revokeUnified: ({
          required revision,
          required account,
          required expectedEpoch,
        }) async => fail('退后台后不得撤销或报告'),
        reportExpiry: ({
          required domain,
          required message,
          required account,
          required automaticRecoveryPaused,
        }) async => fail('退后台后不得提示'),
        markRecovered: (_) async {
          recoveredMarkers++;
        },
      );

      coordinator.setForeground(false);
      final paused = await coordinator.checkUnifiedSession();
      expect(paused.outcome, UnifiedSessionContinuityOutcome.recovering);
      expect(recoverCalls, 0);
      expect(recoveredMarkers, 0);
      expect(loggedIn, isTrue);

      coordinator.setForeground(true);
      await coordinator.checkDue();
      expect(recoverCalls, 1);
      expect(recoveredMarkers, 1);
    },
  );

  test(
    'background handoff still reports expiry when foreground recovery fails',
    () async {
      var loggedIn = false;
      var recoveredMarkers = 0;
      final reports = <({String message, bool paused})>[];
      final coordinator = SessionContinuityCoordinator(
        unifiedLoggedIn: () => loggedIn,
        unifiedAccount: () => null,
        validateUnified: ({
          syncWebViewCookies = false,
          revokeOnInvalid = true,
        }) async => fail('本地已撤销时不应重复验证'),
        recoverUnified: ({expectedAccount}) async {
          expect(expectedAccount, 'fixture-account');
          return const AutomaticLoginAttemptResult(
            outcome: AutomaticLoginOutcome.manualRequired,
          );
        },
        checkAcademic: () async => true,
        reportExpiry:
            ({
              required domain,
              required message,
              required account,
              required automaticRecoveryPaused,
            }) async {
              expect(domain, AuthExpiryDomain.unified);
              expect(account, 'fixture-account');
              reports.add((message: message, paused: automaticRecoveryPaused));
              return true;
            },
        markRecovered: (_) async {
          recoveredMarkers++;
        },
      );

      coordinator.noteUnifiedExpiry(account: 'fixture-account');
      final result = await coordinator.checkUnifiedSession();

      expect(result.outcome, UnifiedSessionContinuityOutcome.expired);
      expect(reports, hasLength(1));
      expect(reports.single.paused, isTrue);
      expect(recoveredMarkers, 0);
      expect(coordinator.hasPendingUnifiedRecovery, isFalse);
    },
  );

  test('superseded old session during recovery never reports expiry', () async {
    var loggedIn = true;
    var revision = 2;
    var recoveredMarkers = 0;
    final coordinator = SessionContinuityCoordinator(
      unifiedLoggedIn: () => loggedIn,
      unifiedAccount: () => 'fixture-account',
      unifiedRevision: () => revision,
      unifiedEpoch: () async => 3,
      validateUnified: ({
        syncWebViewCookies = false,
        revokeOnInvalid = true,
      }) async => false,
      recoverUnified: ({expectedAccount}) async {
        // 恢复期间用户手动重登：revision 推进，新会话仍在。
        revision++;
        return const AutomaticLoginAttemptResult(
          outcome: AutomaticLoginOutcome.manualRequired,
        );
      },
      revokeUnified: ({
        required revision,
        required account,
        required expectedEpoch,
      }) async => ExpiredSessionRevocation.superseded,
      checkAcademic: () async => true,
      reportExpiry: ({
        required domain,
        required message,
        required account,
        required automaticRecoveryPaused,
      }) async => fail('已被新登录取代时不得提示旧过期'),
      markRecovered: (_) async {
        recoveredMarkers++;
      },
    );

    final result = await coordinator.checkUnifiedSession();
    expect(result.outcome, UnifiedSessionContinuityOutcome.recovered);
    expect(recoveredMarkers, 1);
    expect(loggedIn, isTrue);
  });

  test('backgrounding mid-recovery defers settlement until resume', () async {
    var loggedIn = true;
    var recoverCalls = 0;
    late SessionContinuityCoordinator coordinator;
    coordinator = SessionContinuityCoordinator(
      unifiedLoggedIn: () => loggedIn,
      unifiedAccount: () => 'fixture-account',
      unifiedRevision: () => 5,
      unifiedEpoch: () async => 11,
      validateUnified: ({
        syncWebViewCookies = false,
        revokeOnInvalid = true,
      }) async => false,
      recoverUnified: ({expectedAccount}) async {
        recoverCalls++;
        if (recoverCalls == 1) {
          coordinator.setForeground(false);
          return const AutomaticLoginAttemptResult(
            outcome: AutomaticLoginOutcome.failed,
          );
        }
        loggedIn = true;
        return const AutomaticLoginAttemptResult(
          outcome: AutomaticLoginOutcome.committed,
        );
      },
      revokeUnified: ({
        required revision,
        required account,
        required expectedEpoch,
      }) async => fail('退后台打断的恢复不得撤销'),
      reportExpiry: ({
        required domain,
        required message,
        required account,
        required automaticRecoveryPaused,
      }) async => fail('退后台打断的恢复不得提示'),
      checkAcademic: () async => true,
      markRecovered: (_) async {},
    );

    final interrupted = await coordinator.checkUnifiedSession();
    expect(interrupted.outcome, UnifiedSessionContinuityOutcome.recovering);
    expect(interrupted.retryable, isTrue);
    expect(loggedIn, isTrue);

    coordinator.setForeground(true);
    await coordinator.checkDue();
    expect(recoverCalls, 2);
    expect(coordinator.hasPendingUnifiedRecovery, isFalse);
  });

  test(
    'transient settlement failure retries and reports exactly once',
    () async {
      var loggedIn = true;
      var revokeCalls = 0;
      final reports = <String>[];
      final coordinator = SessionContinuityCoordinator(
        unifiedLoggedIn: () => loggedIn,
        unifiedAccount: () => 'fixture-account',
        unifiedRevision: () => 4,
        unifiedEpoch: () async => 9,
        validateUnified: ({
          syncWebViewCookies = false,
          revokeOnInvalid = true,
        }) async => false,
        recoverUnified: ({expectedAccount}) async =>
            const AutomaticLoginAttemptResult(
              outcome: AutomaticLoginOutcome.cooldown,
            ),
        revokeUnified:
            ({
              required revision,
              required account,
              required expectedEpoch,
            }) async {
              revokeCalls++;
              if (revokeCalls == 1) {
                throw StateError('fixture persistence error');
              }
              loggedIn = false;
              return ExpiredSessionRevocation.revoked;
            },
        checkAcademic: () async => true,
        reportExpiry:
            ({
              required domain,
              required message,
              required account,
              required automaticRecoveryPaused,
            }) async {
              reports.add(message);
              return true;
            },
        markRecovered: (_) async {},
      );

      final first = await coordinator.checkUnifiedSession();
      expect(first.outcome, UnifiedSessionContinuityOutcome.unknown);
      expect(first.retryable, isTrue);
      expect(reports, isEmpty);

      final second = await coordinator.checkUnifiedSession();
      expect(second.outcome, UnifiedSessionContinuityOutcome.expired);
      expect(second.retryable, isTrue);
      expect(reports, hasLength(1));

      await coordinator.checkUnifiedSession();
      expect(reports, hasLength(1), reason: '已提示后重试不得重复提示');
    },
  );
}
