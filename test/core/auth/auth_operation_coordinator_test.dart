import 'dart:async';
import 'dart:io';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/auth/auth_failure.dart';
import 'package:jxu_campus_hub/core/auth/auth_operation_coordinator.dart';
import 'package:jxu_campus_hub/core/auth/auth_rate_limiter.dart';
import 'package:jxu_campus_hub/core/auth/auth_recovery_state_store.dart';
import 'package:jxu_campus_hub/core/auth/auth_session_persistence.dart';
import 'package:jxu_campus_hub/core/auth/credential_store.dart';
import 'package:jxu_campus_hub/core/auth/isolated_auth_session.dart';
import 'package:jxu_campus_hub/core/network/campus_transport_exception.dart';

Future<Directory> _tempDir() =>
    Directory.systemTemp.createTemp('auth_op_coordinator_test_');

/// 通过协调器的 typed ticket commit 走一次真实的隔离会话提交，返回 receipt。
/// 这是自动恢复路径唯一允许的登录提交点；测试用它模拟真实 challenge 提交。
Future<SessionCommitResult?> _typedCommit(
  AuthOperationCoordinator coordinator,
  AuthRecoveryTicket ticket, {
  required CredentialSessionDomain domain,
  required int expectedEpoch,
}) async {
  final session = await IsolatedAuthSession.create(
    sourceJar: CookieJar(),
    seedUris: [Uri.parse('https://newca.zjxu.edu.cn/')],
    template: Dio(),
  );
  return coordinator.commitIsolatedSessionForTicket(
    ticket,
    expectedSessionEpoch: expectedEpoch,
    sessionDomain: domain,
    session: session,
    target: CookieJar(),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late AuthRecoveryStateStore store;
  late AuthOperationCoordinator coordinator;
  late Duration limiterElapsed;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    AuthSessionPersistence.instance
      ..debugReset()
      ..debugDisableFileLock = true;
    dir = await _tempDir();
    store = AuthRecoveryStateStore.debugNew(directoryProvider: () async => dir);
    limiterElapsed = Duration.zero;
    final wall = DateTime.now();
    coordinator = AuthOperationCoordinator.debugNew(
      store: store,
      directoryProvider: () async => dir,
      rateLimiter: AuthRateLimiter(
        directoryProvider: () async => dir,
        elapsed: () => limiterElapsed,
        now: () => wall.add(limiterElapsed),
      ),
    );
  });

  tearDown(() async {
    AuthSessionPersistence.instance.debugReset();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<void> enable() =>
      store.enable(AuthRecoveryDomain.cas, account: 'A', credentialRevision: 0);

  test(
    'network change preserves persisted domain cooldown and identity lock',
    () async {
      final now = DateTime.now();
      await enable();
      await store.recordTransientFailure(
        AuthRecoveryDomain.cas,
        kind: AuthFailureKind.dnsOrConnectionFailed,
        now: now,
        cooldown: const Duration(minutes: 5),
      );
      await store.enable(
        AuthRecoveryDomain.academic,
        account: 'A',
        credentialRevision: 0,
      );
      for (
        var i = 0;
        i < AuthRecoveryStateStore.identityFailurePauseThreshold;
        i++
      ) {
        await store.recordIdentityFailure(
          AuthRecoveryDomain.academic,
          kind: AuthFailureKind.invalidCredentials,
          now: now,
        );
      }
      expect(
        await coordinator.automaticEligibility(
          AuthRecoveryDomain.cas,
          account: 'A',
        ),
        AuthRecoveryDecision.cooldown,
      );
      coordinator.onNetworkChanged(2);
      expect(
        await coordinator.automaticEligibility(
          AuthRecoveryDomain.cas,
          account: 'A',
        ),
        AuthRecoveryDecision.cooldown,
      );
      expect(
        await coordinator.automaticEligibility(
          AuthRecoveryDomain.academic,
          account: 'A',
        ),
        AuthRecoveryDecision.manualRequired,
      );
      expect(
        (await store.read(AuthRecoveryDomain.cas)).cooldownUntil,
        isNotNull,
      );
      await coordinator.recordSuccess(
        AuthRecoveryDomain.academic,
        account: 'B',
      );
      expect(
        await coordinator.automaticEligibility(
          AuthRecoveryDomain.academic,
          account: 'A',
        ),
        AuthRecoveryDecision.manualRequired,
      );
    },
  );

  Future<SessionCommitResult?> commitViaExchange(
    AuthRecoveryTicket ticket,
  ) async {
    final epoch = await AuthSessionPersistence.instance.readEpoch(
      CredentialSessionDomain.unified,
    );
    return _typedCommit(
      coordinator,
      ticket,
      domain: CredentialSessionDomain.unified,
      expectedEpoch: epoch,
    );
  }

  test('enable requires saved credentials for the matching domain', () async {
    coordinator.debugCredentialLoader = (_) async => null;
    expect(
      await coordinator.enableAutomaticRecovery(AuthRecoveryDomain.cas),
      AuthRecoveryEnableResult.credentialsMissing,
    );

    coordinator.debugCredentialLoader = (_) async => ('A', 'pw');
    expect(
      await coordinator.enableAutomaticRecovery(
        AuthRecoveryDomain.cas,
        expectedAccount: 'B',
      ),
      AuthRecoveryEnableResult.accountMismatch,
    );
    expect(
      await coordinator.enableAutomaticRecovery(AuthRecoveryDomain.cas),
      AuthRecoveryEnableResult.enabled,
    );
    expect((await store.read(AuthRecoveryDomain.cas)).optIn, isTrue);
  });

  test('eligibility reflects disabled/revoked/manual hold', () async {
    expect(
      await coordinator.automaticEligibility(
        AuthRecoveryDomain.cas,
        account: 'A',
      ),
      AuthRecoveryDecision.disabled,
    );

    await enable();
    expect(
      await coordinator.automaticEligibility(
        AuthRecoveryDomain.cas,
        account: 'A',
      ),
      AuthRecoveryDecision.proceed,
    );

    await coordinator.beginManualAttempt(AuthRecoveryDomain.cas);
    expect(
      await coordinator.automaticEligibility(
        AuthRecoveryDomain.cas,
        account: 'A',
      ),
      AuthRecoveryDecision.manualHoldActive,
    );
    await coordinator.endManualAttempt(AuthRecoveryDomain.cas);

    await coordinator.recordLogout(
      AuthRecoveryDomain.cas,
      kind: AuthLogoutKind.explicitUserLogout,
    );
    expect(
      await coordinator.automaticEligibility(
        AuthRecoveryDomain.cas,
        account: 'A',
      ),
      AuthRecoveryDecision.revoked,
    );
  });

  test('skips when disabled without calling exchange', () async {
    var exchangeCalls = 0;
    final outcome = await coordinator.runAutomatic<SessionCommitResult?>(
      domain: AuthRecoveryDomain.cas,
      account: 'A',
      exchange: (_, _) async {
        exchangeCalls++;
        return null;
      },
      receiptOf: (value) => value,
    );
    expect(outcome.decision, AuthRecoveryDecision.disabled);
    expect(outcome.didCommit, isFalse);
    expect(exchangeCalls, 0);
  });

  test(
    'manual release drains pending hold persistence before ending',
    () async {
      final persistStarted = Completer<void>();
      final allowPersist = Completer<void>();
      coordinator.debugBeforeManualHoldPersist = (_) async {
        persistStarted.complete();
        await allowPersist.future;
      };

      final release = coordinator.acquireManualAttempt(AuthRecoveryDomain.cas);
      await persistStarted.future;

      var released = false;
      final releaseDone = release().then((_) => released = true);
      await Future<void>.delayed(Duration.zero);
      expect(released, isFalse, reason: '人工持有窗口的持久化未完成时不得提前释放');

      allowPersist.complete();
      await releaseDone;
      expect(
        (await store.read(AuthRecoveryDomain.cas)).manualHoldUntil,
        isNull,
      );
    },
  );

  test(
    'commits only for a real receipt produced inside the exchange',
    () async {
      await enable();

      AuthRecoveryTicket? seenTicket;
      var verifiedBeforeExchange = false;
      final outcome = await coordinator.runAutomatic<SessionCommitResult?>(
        domain: AuthRecoveryDomain.cas,
        account: 'A',
        exchange: (ticket, token) async {
          seenTicket = ticket;
          expect(token.isCancelled, isFalse);
          verifiedBeforeExchange = await coordinator.verifyTicketForCommit(
            ticket,
          );
          return commitViaExchange(ticket);
        },
        receiptOf: (value) => value,
      );

      expect(outcome.decision, AuthRecoveryDecision.committed);
      expect(outcome.didCommit, isTrue);
      expect(outcome.receipt, isNotNull);
      expect(outcome.receipt!.account, 'A');
      expect(seenTicket, isNotNull);
      expect(verifiedBeforeExchange, isTrue);
      expect(
        (await CredentialStore.instance.readSessionEnvelope(
          CredentialSessionDomain.unified,
        )).active,
        isTrue,
      );
      final record = await store.read(AuthRecoveryDomain.cas);
      expect(record.activeAttempt, isNull);
      expect(record.manualHoldUntil, isNull);
    },
  );

  test('revocation mid-exchange rejects the commit', () async {
    await enable();

    final outcome = await coordinator.runAutomatic<SessionCommitResult?>(
      domain: AuthRecoveryDomain.cas,
      account: 'A',
      exchange: (ticket, token) async {
        await coordinator.recordLogout(
          AuthRecoveryDomain.cas,
          kind: AuthLogoutKind.explicitUserLogout,
        );
        // typed commit 在状态锁内重新校验 ticket：撤销后返回 null（无 receipt）。
        return commitViaExchange(ticket);
      },
      receiptOf: (value) => value,
    );

    expect(outcome.decision, AuthRecoveryDecision.ticketRejected);
    expect(outcome.didCommit, isFalse);
    expect(outcome.receipt, isNull);
    expect(
      (await CredentialStore.instance.readSessionEnvelope(
        CredentialSessionDomain.unified,
      )).active,
      isFalse,
      reason: '被撤销的 ticket 不得写入会话',
    );
    expect((await store.read(AuthRecoveryDomain.cas)).activeAttempt, isNull);
  });

  test('unsuccessful exchange is a separate exchangeFailed outcome', () async {
    await enable();
    final epochBefore = await AuthSessionPersistence.instance.readEpoch(
      CredentialSessionDomain.unified,
    );
    final outcome = await coordinator.runAutomatic<SessionCommitResult?>(
      domain: AuthRecoveryDomain.cas,
      account: 'A',
      exchange: (_, _) async => null,
      receiptOf: (value) => value,
    );
    expect(outcome.decision, AuthRecoveryDecision.exchangeFailed);
    expect(outcome.didCommit, isFalse);
    expect(outcome.value, isNull);
    expect(
      (await CredentialStore.instance.readSessionEnvelope(
        CredentialSessionDomain.unified,
      )).active,
      isFalse,
    );
    expect(
      await AuthSessionPersistence.instance.readEpoch(
        CredentialSessionDomain.unified,
      ),
      epochBefore,
      reason: 'runAutomatic 不得自己二次提交 metadata',
    );
    expect((await store.read(AuthRecoveryDomain.cas)).failureCount, 0);
    expect(
      (await store.read(AuthRecoveryDomain.cas)).cooldownUntil,
      isNotNull,
      reason: '瞬时/未知失败只退避，不计身份失败',
    );
  });

  test(
    'exchange throw becomes exchangeFailed unless rethrow requested',
    () async {
      await enable();
      final outcome = await coordinator.runAutomatic<SessionCommitResult?>(
        domain: AuthRecoveryDomain.cas,
        account: 'A',
        exchange: (_, _) async => throw StateError('boom'),
        receiptOf: (value) => value,
      );
      expect(outcome.decision, AuthRecoveryDecision.exchangeFailed);
      expect(outcome.error, isA<StateError>());
      expect((await store.read(AuthRecoveryDomain.cas)).activeAttempt, isNull);

      limiterElapsed += const Duration(minutes: 6);
      await expectLater(
        coordinator.runAutomatic<SessionCommitResult?>(
          domain: AuthRecoveryDomain.cas,
          account: 'A',
          exchange: (_, _) async => throw StateError('boom'),
          receiptOf: (value) => value,
          rethrowExchangeErrors: true,
          now: DateTime.now().add(const Duration(minutes: 6)),
        ),
        throwsA(isA<StateError>()),
      );
    },
  );

  test('a concurrent run in the same isolate is busy', () async {
    await enable();
    final gate = Completer<void>();
    final started = Completer<void>();
    var exchangeStarts = 0;
    Future<SessionCommitResult?> heldExchange(
      AuthRecoveryTicket ticket,
      CancelToken token,
    ) async {
      exchangeStarts++;
      if (!started.isCompleted) started.complete();
      await gate.future;
      return commitViaExchange(ticket);
    }

    final firstFuture = coordinator.runAutomatic<SessionCommitResult?>(
      domain: AuthRecoveryDomain.cas,
      account: 'A',
      exchange: heldExchange,
      receiptOf: (value) => value,
      exchangeDeadline: const Duration(seconds: 5),
    );
    await started.future;

    final second = await coordinator.runAutomatic<SessionCommitResult?>(
      domain: AuthRecoveryDomain.cas,
      account: 'A',
      exchange: (_, _) async => null,
      receiptOf: (value) => value,
    );
    expect(second.decision, AuthRecoveryDecision.busy);
    final differentOwner = await coordinator.runAutomatic<SessionCommitResult?>(
      domain: AuthRecoveryDomain.cas,
      account: 'B',
      exchange: heldExchange,
      receiptOf: (value) => value,
    );
    expect(differentOwner.decision, AuthRecoveryDecision.accountMismatch);
    expect(exchangeStarts, 1, reason: '同 isolate 不得并发第二次交换');

    gate.complete();
    final first = await firstFuture;
    expect(first.decision, AuthRecoveryDecision.committed);
  });

  test('local backpressure ends a recovery ticket without retry or failure accounting', () async {
    await enable();
    var exchanges = 0;
    final outcome = await coordinator.runAutomatic<SessionCommitResult?>(
      domain: AuthRecoveryDomain.cas,
      account: 'A',
      exchange: (_, _) async {
        exchanges++;
        throw DioException(
          requestOptions: RequestOptions(),
          error: const CampusTransportException(
            kind: CampusTransportErrorKind.localBackpressure,
            message: 'local queue full',
          ),
        );
      },
      receiptOf: (value) => value,
    );
    expect(exchanges, 1);
    expect(outcome.decision, AuthRecoveryDecision.busy);
    expect(
      AuthFailureClassifier.fromTransport(outcome.error),
      AuthFailureKind.localBackpressure,
    );
    final record = await store.read(AuthRecoveryDomain.cas);
    expect(record.failureCount, 0);
    expect(record.activeAttempt, isNull);
    expect(record.cooldownUntil, isNull);
    expect(
      await coordinator.automaticEligibility(
        AuthRecoveryDomain.cas,
        account: 'A',
      ),
      AuthRecoveryDecision.proceed,
    );
  });

  test('exchange deadline cancels the token and fails the exchange', () async {
    await enable();
    final outcome = await coordinator.runAutomatic<SessionCommitResult?>(
      domain: AuthRecoveryDomain.cas,
      account: 'A',
      exchange: (ticket, token) {
        final completer = Completer<SessionCommitResult?>();
        token.whenCancel.then((_) {
          if (!completer.isCompleted) {
            completer.completeError(StateError('cancelled'));
          }
        });
        return completer.future;
      },
      receiptOf: (value) => value,
      exchangeDeadline: const Duration(milliseconds: 30),
    );
    expect(outcome.decision, AuthRecoveryDecision.exchangeFailed);
    expect(outcome.error, isA<StateError>());
  });

  group('manual login preempts an in-flight automatic exchange', () {
    Future<void> expectNoFailureRecorded() async {
      final record = await store.read(AuthRecoveryDomain.cas);
      expect(record.failureCount, 0);
      expect(record.cooldownActiveAt(DateTime.now()), isFalse);
      expect(record.activeAttempt, isNull);
    }

    test('throwing exchange is aborted without failure or cooldown', () async {
      await enable();
      final started = Completer<void>();
      CancelToken? exchangeToken;
      final pending = coordinator.runAutomatic<SessionCommitResult?>(
        domain: AuthRecoveryDomain.cas,
        account: 'A',
        exchange: (ticket, token) {
          exchangeToken = token;
          final completer = Completer<SessionCommitResult?>();
          token.whenCancel.then((error) {
            if (!completer.isCompleted) completer.completeError(error);
          });
          started.complete();
          return completer.future;
        },
        receiptOf: (value) => value,
      );
      await started.future;

      final release = coordinator.acquireManualAttempt(AuthRecoveryDomain.cas);
      final outcome = await pending;

      expect(exchangeToken!.isCancelled, isTrue);
      expect(outcome.decision, AuthRecoveryDecision.aborted);
      await expectNoFailureRecorded();
      await release();
    });

    test(
      'exchange that swallows cancellation is still not a failure',
      () async {
        await enable();
        final started = Completer<void>();
        final pending = coordinator.runAutomatic<SessionCommitResult?>(
          domain: AuthRecoveryDomain.cas,
          account: 'A',
          exchange: (ticket, token) async {
            started.complete();
            // 模拟真实 submit：取消被映射成 staleOperation 的 LoginFailure 返回。
            await token.whenCancel;
            return null;
          },
          receiptOf: (value) => value,
          failureOf: (_) => AuthFailureKind.staleOperation,
        );
        await started.future;

        final release = coordinator.acquireManualAttempt(
          AuthRecoveryDomain.cas,
        );
        final outcome = await pending;

        expect(outcome.decision, AuthRecoveryDecision.aborted);
        await expectNoFailureRecorded();
        await release();
      },
    );
  });

  test(
    'commitIsolatedSessionForTicket re-verifies and commits conditionally',
    () async {
      await enable();
      final ticket = await store.beginAttempt(
        AuthRecoveryDomain.cas,
        account: 'A',
      );
      expect(ticket, isNotNull);
      final sessionEpoch = await AuthSessionPersistence.instance.readEpoch(
        CredentialSessionDomain.unified,
      );

      final result = await _typedCommit(
        coordinator,
        ticket!,
        domain: CredentialSessionDomain.unified,
        expectedEpoch: sessionEpoch,
      );
      expect(result, isNotNull);
      expect(result!.account, 'A');
      expect(result.epoch, sessionEpoch + 1);
      final envelope = await CredentialStore.instance.readSessionEnvelope(
        CredentialSessionDomain.unified,
      );
      expect(envelope.active, isTrue);
      expect(envelope.account, 'A');

      // 域与 ticket 不一致：拒绝，且不改写会话。
      final epochBeforeMismatch = await AuthSessionPersistence.instance
          .readEpoch(CredentialSessionDomain.unified);
      final mismatched = await _typedCommit(
        coordinator,
        ticket,
        domain: CredentialSessionDomain.academic,
        expectedEpoch: epochBeforeMismatch,
      );
      expect(mismatched, isNull);
      expect(
        await AuthSessionPersistence.instance.readEpoch(
          CredentialSessionDomain.unified,
        ),
        epochBeforeMismatch,
      );

      // 撤销恢复后 ticket 失效：再次提交必须拒绝且不改写会话。
      await store.recordLogout(
        AuthRecoveryDomain.cas,
        kind: AuthLogoutKind.explicitUserLogout,
      );
      final epochBefore = await AuthSessionPersistence.instance.readEpoch(
        CredentialSessionDomain.unified,
      );
      final rejected = await _typedCommit(
        coordinator,
        ticket,
        domain: CredentialSessionDomain.unified,
        expectedEpoch: epochBefore,
      );
      expect(rejected, isNull);
      expect(
        await AuthSessionPersistence.instance.readEpoch(
          CredentialSessionDomain.unified,
        ),
        epochBefore,
      );
    },
  );

  test('runAutomatic never writes metadata itself without a receipt', () async {
    await enable();
    final epochBefore = await AuthSessionPersistence.instance.readEpoch(
      CredentialSessionDomain.unified,
    );
    final outcome = await coordinator.runAutomatic<SessionCommitResult?>(
      domain: AuthRecoveryDomain.cas,
      account: 'A',
      exchange: (_, _) async => null,
      receiptOf: (value) => value,
    );
    expect(outcome.decision, AuthRecoveryDecision.exchangeFailed);
    expect(outcome.didCommit, isFalse);
    expect(
      await AuthSessionPersistence.instance.readEpoch(
        CredentialSessionDomain.unified,
      ),
      epochBefore,
    );
  });

  test('terminal completion does not clear a superseding ticket', () async {
    await enable();
    final stale = await store.beginAttempt(
      AuthRecoveryDomain.cas,
      account: 'A',
    );
    expect(stale, isNotNull);
    // 模拟 lease 过期接管：更新的 ticket 取代旧 ticket。
    final fresh = await store.beginAttempt(
      AuthRecoveryDomain.cas,
      account: 'A',
      now: stale!.expiresAt,
    );
    expect(fresh, isNotNull);
    expect(fresh!.id, isNot(stale.id));

    await store.completeAttempt(
      AuthRecoveryDomain.cas,
      ticketId: stale.id,
      success: true,
      scope: AuthFailureScope.transient,
    );

    final record = await store.read(AuthRecoveryDomain.cas);
    expect(record.activeAttempt?.id, fresh.id);
    expect(record.optIn, isTrue);
  });

  test(
    'cancel-ignoring exchange aborts at abort window and blocks re-entry',
    () async {
      await enable();
      final gate = Completer<void>();
      var exchangeStarts = 0;
      Future<SessionCommitResult?> slowExchange(
        AuthRecoveryTicket ticket,
        CancelToken token,
      ) async {
        exchangeStarts++;
        await gate.future; // 故意忽略取消 token
        return null;
      }

      final first = await coordinator.runAutomatic<SessionCommitResult?>(
        domain: AuthRecoveryDomain.cas,
        account: 'A',
        exchange: slowExchange,
        receiptOf: (value) => value,
        recoveryCooldown: const Duration(minutes: 1),
        exchangeDeadline: const Duration(milliseconds: 10),
        exchangeAbortAfter: const Duration(milliseconds: 50),
      );
      expect(first.decision, AuthRecoveryDecision.aborted);

      // abort 窗口已过，但交换仍在运行：同 isolate 不得并发第二次。
      final second = await coordinator.runAutomatic<SessionCommitResult?>(
        domain: AuthRecoveryDomain.cas,
        account: 'A',
        exchange: slowExchange,
        receiptOf: (value) => value,
        exchangeDeadline: const Duration(milliseconds: 10),
        exchangeAbortAfter: const Duration(milliseconds: 50),
      );
      expect(second.decision, AuthRecoveryDecision.cooldown);
      limiterElapsed += const Duration(minutes: 6);
      final stillRunning = await coordinator.runAutomatic<SessionCommitResult?>(
        domain: AuthRecoveryDomain.cas,
        account: 'A',
        exchange: slowExchange,
        receiptOf: (value) => value,
        now: DateTime.now().add(const Duration(minutes: 6)),
      );
      expect(stillRunning.decision, AuthRecoveryDecision.busy);
      expect(exchangeStarts, 1, reason: '取消不合作的交换仍在运行，不得开始第二次交换');

      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      final third = await coordinator.runAutomatic<SessionCommitResult?>(
        domain: AuthRecoveryDomain.cas,
        account: 'A',
        exchange: (ticket, _) => commitViaExchange(ticket),
        receiptOf: (value) => value,
        now: DateTime.now().add(const Duration(minutes: 6)),
      );
      expect(third.decision, AuthRecoveryDecision.committed);
      expect(exchangeStarts, 1);
    },
  );

  test(
    'repeated transient failures only back off and never require manual login',
    () async {
      await enable();
      // OCR 认错 / 验证码被拒连续 3 次：只退避，不转 manualRequired。
      for (var i = 0; i < 3; i++) {
        await coordinator.recordTransientFailure(
          AuthRecoveryDomain.cas,
          kind: AuthFailureKind.captchaRejected,
        );
      }
      final record = await store.read(AuthRecoveryDomain.cas);
      expect(record.failureCount, 0, reason: 'OCR 认错 ≠ 身份错');
      expect(
        await coordinator.automaticEligibility(
          AuthRecoveryDomain.cas,
          account: 'A',
          now: DateTime.now().add(const Duration(minutes: 6)),
        ),
        AuthRecoveryDecision.proceed,
        reason: '退避结束后仍可自动登录',
      );
    },
  );

  test(
    'identity failures pause automatic recovery as manualRequired',
    () async {
      await enable();
      for (var i = 0; i < 3; i++) {
        await coordinator.recordIdentityFailure(
          AuthRecoveryDomain.cas,
          kind: AuthFailureKind.invalidCredentials,
        );
      }
      expect(
        await coordinator.automaticEligibility(
          AuthRecoveryDomain.cas,
          account: 'A',
          now: DateTime.now().add(const Duration(hours: 1)),
        ),
        AuthRecoveryDecision.manualRequired,
        reason: '明确凭据错误达阈值后必须提示手动登录，不得静默重试',
      );

      final outcome = await coordinator.runAutomatic<SessionCommitResult?>(
        domain: AuthRecoveryDomain.cas,
        account: 'A',
        exchange: (_, _) async => throw StateError('must not run'),
        receiptOf: (value) => value,
      );
      expect(outcome.decision, AuthRecoveryDecision.manualRequired);
    },
  );

  test('manual success re-arms automatic recovery', () async {
    await enable();
    for (var i = 0; i < 3; i++) {
      await coordinator.recordIdentityFailure(
        AuthRecoveryDomain.cas,
        kind: AuthFailureKind.invalidCredentials,
      );
    }
    expect(
      await coordinator.automaticEligibility(
        AuthRecoveryDomain.cas,
        account: 'A',
      ),
      AuthRecoveryDecision.manualRequired,
    );

    await coordinator.recordSuccess(AuthRecoveryDomain.cas);
    expect(
      await coordinator.automaticEligibility(
        AuthRecoveryDomain.cas,
        account: 'A',
      ),
      AuthRecoveryDecision.proceed,
    );
  });
}
