import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/auth/auth_failure.dart';
import 'package:jxu_campus_hub/core/auth/auth_rate_limiter.dart';
import 'package:jxu_campus_hub/core/auth/auth_recovery_state_store.dart';

void main() {
  test(
    'exponential backoff, Full Jitter, and circuit break at 5th failure',
    () async {
      var elapsed = Duration.zero;
      var wall = DateTime.utc(2026, 12, 6, 10, 0, 0);
      final limiter = AuthRateLimiter(
        elapsed: () => elapsed,
        now: () => wall,
        jitter: (_) => 0,
        disableFilePersistence: true,
      );

      final expectedSeconds = [1, 2, 4, 8, 300, 300];
      for (var i = 0; i < expectedSeconds.length; i++) {
        await limiter.check(AuthRecoveryDomain.academic, account: '20250001');
        final delay = await limiter.recordFailure(
          AuthRecoveryDomain.academic,
          account: '20250001',
          reason: 'webvpn_302',
        );
        expect(delay, Duration(seconds: expectedSeconds[i]));

        for (var j = 0; j < 20; j++) {
          await expectLater(
            () =>
                limiter.check(AuthRecoveryDomain.academic, account: '20250001'),
            throwsA(
              isA<AuthRateLimitException>().having(
                (e) => e.circuitOpen,
                'circuitOpen',
                i >= 4,
              ),
            ),
          );
        }
        elapsed += delay;
        wall = wall.add(delay);
      }

      await limiter.reset(AuthRecoveryDomain.academic, account: '20250001');
      final afterReset = await limiter.recordFailure(
        AuthRecoveryDomain.academic,
        account: '20250001',
        reason: 'webvpn_302',
      );
      expect(afterReset, const Duration(seconds: 1));
    },
  );

  test('Full Jitter can use the entire exponential window', () async {
    var elapsed = Duration.zero;
    var wall = DateTime.utc(2026, 12, 6, 10, 0, 0);
    final limiter = AuthRateLimiter(
      elapsed: () => elapsed,
      now: () => wall,
      jitter: (bound) => bound - 1,
      disableFilePersistence: true,
    );

    final delay = await limiter.recordFailure(
      AuthRecoveryDomain.academic,
      account: 'u1',
      reason: 'test',
    );
    expect(delay, Duration.zero);
    expect(limiter.computeBackoff(4), Duration.zero);
    await limiter.check(AuthRecoveryDomain.academic, account: 'u1');
  });

  test('exponential backoff caps at 60s when round limit > 7', () async {
    final limiter = AuthRateLimiter(
      jitter: (_) => 0,
      maxFailuresBeforeCircuitBreak: 10,
      disableFilePersistence: true,
    );
    final expected = [1, 2, 4, 8, 16, 32, 60, 60];
    for (var i = 0; i < expected.length; i++) {
      expect(limiter.computeBackoff(i + 1), Duration(seconds: expected[i]));
    }
  });

  test('parses Retry-After integer seconds and HTTP-date', () {
    final now = DateTime.utc(2026, 12, 6, 10, 0, 0);
    expect(
      AuthRateLimiter.parseRetryAfter('45', now: now),
      const Duration(seconds: 45),
    );
    expect(AuthRateLimiter.parseRetryAfter('0', now: now), isNull);
    expect(
      AuthRateLimiter.parseRetryAfter('999999', now: now),
      AuthRateLimiter.maxRetryAfter,
    );
    final httpDate = HttpDate.format(now.add(const Duration(seconds: 90)));
    expect(
      AuthRateLimiter.parseRetryAfter(httpDate, now: now),
      const Duration(seconds: 90),
    );
  });

  test(
    'singleflight coalesces concurrent calls and isolates cancels',
    () async {
      final limiter = AuthRateLimiter(disableFilePersistence: true);
      var invocations = 0;
      final gate = Completer<String>();

      Future<String> call({CancelToken? token}) => limiter.runSingleflight(
        domain: AuthRecoveryDomain.academic,
        account: 'u1',
        flightKey: 'test',
        cancelToken: token,
        action: () {
          invocations++;
          return gate.future;
        },
      );

      final cancelToken = CancelToken();
      final f1 = call();
      final f2 = call(token: cancelToken);
      final f3 = call();
      cancelToken.cancel('caller 2 left');

      await expectLater(f2, throwsA(isA<DioException>()));
      gate.complete('ok');
      expect(await f1, 'ok');
      expect(await f3, 'ok');
      expect(invocations, 1);
    },
  );

  test(
    'cross-isolate persistence shares cooldown and isolates accounts',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('auth_rl_');
      addTearDown(() => tempDir.delete(recursive: true));

      final wall = DateTime.utc(2026, 12, 6, 10, 0, 0);
      final isolateA = AuthRateLimiter(
        now: () => wall,
        jitter: (_) => 0,
        directoryProvider: () async => tempDir,
      );
      await isolateA.recordFailure(
        AuthRecoveryDomain.academic,
        account: 'accountA',
        reason: 'http_429',
        retryAfter: const Duration(seconds: 30),
      );

      final isolateB = AuthRateLimiter(
        now: () => wall.add(const Duration(seconds: 10)),
        jitter: (_) => 0,
        directoryProvider: () async => tempDir,
      );

      await expectLater(
        () => isolateB.check(AuthRecoveryDomain.academic, account: 'accountA'),
        throwsA(
          isA<AuthRateLimitException>().having(
            (e) => e.remaining,
            'remaining',
            const Duration(seconds: 20),
          ),
        ),
      );

      // Different account is not blocked.
      await isolateB.check(AuthRecoveryDomain.academic, account: 'accountB');

      // After cooldown expires on wall clock, accountA is allowed again.
      final isolateBAfter = AuthRateLimiter(
        now: () => wall.add(const Duration(seconds: 31)),
        jitter: (_) => 0,
        directoryProvider: () async => tempDir,
      );
      await isolateBAfter.check(
        AuthRecoveryDomain.academic,
        account: 'accountA',
      );
    },
  );

  test('automatic circuit breaker does not block manual login, while server 429/503 blocks both', () async {
    var elapsed = Duration.zero;
    var wall = DateTime.utc(2026, 12, 6, 10, 0, 0);
    final limiter = AuthRateLimiter(
      elapsed: () => elapsed,
      now: () => wall,
      jitter: (_) => 0,
      disableFilePersistence: true,
    );

    // 5 consecutive automatic failures open the 5-minute automatic breaker.
    for (var i = 0; i < 5; i++) {
      await limiter.recordFailure(
        AuthRecoveryDomain.academic,
        account: '20250001',
        reason: 'auto_failed_$i',
        origin: AuthRequestOrigin.automatic,
      );
    }

    // Automatic requests are blocked with circuitOpen == true.
    await expectLater(
      () => limiter.check(
        AuthRecoveryDomain.academic,
        account: '20250001',
        origin: AuthRequestOrigin.automatic,
      ),
      throwsA(
        isA<AuthRateLimitException>().having(
          (e) => e.circuitOpen,
          'circuitOpen',
          isTrue,
        ),
      ),
    );

    // Manual requests are NOT blocked by the automatic breaker!
    await limiter.check(
      AuthRecoveryDomain.academic,
      account: '20250001',
      origin: AuthRequestOrigin.manual,
    );
    expect(
      limiter.remainingFor(
        AuthRecoveryDomain.academic,
        account: '20250001',
        origin: AuthRequestOrigin.manual,
      ),
      Duration.zero,
    );

    // Manual transient failures do not poison the rate limiter.
    final manualDelay = await limiter.recordFailure(
      AuthRecoveryDomain.academic,
      account: '20250001',
      reason: 'auth_expired_unifiedAuth',
      origin: AuthRequestOrigin.manual,
    );
    expect(manualDelay, Duration.zero);
    await limiter.check(
      AuthRecoveryDomain.academic,
      account: '20250001',
      origin: AuthRequestOrigin.manual,
    );

    // Real server 429/503 Retry-After blocks both manual and automatic requests.
    await limiter.recordFailure(
      AuthRecoveryDomain.academic,
      account: '20250001',
      reason: 'login_page_http_429',
      retryAfter: const Duration(seconds: 40),
      origin: AuthRequestOrigin.manual,
      serverRateLimited: true,
    );
    await expectLater(
      () => limiter.check(
        AuthRecoveryDomain.academic,
        account: '20250001',
        origin: AuthRequestOrigin.manual,
      ),
      throwsA(
        isA<AuthRateLimitException>()
            .having((e) => e.remaining.inSeconds, 'remaining', 40)
            .having((e) => e.circuitOpen, 'circuitOpen', isFalse),
      ),
    );

    // Client reset leaves the school's Retry-After in force.
    await limiter.reset(AuthRecoveryDomain.academic, account: '20250001');
    expect(
      limiter.isAutoCircuitOpen(
        AuthRecoveryDomain.academic,
        account: '20250001',
      ),
      isFalse,
    );
    expect(
      limiter.remainingFor(
        AuthRecoveryDomain.academic,
        account: '20250001',
        origin: AuthRequestOrigin.manual,
      ),
      const Duration(seconds: 40),
    );
    elapsed += const Duration(seconds: 40);
    await limiter.check(
      AuthRecoveryDomain.academic,
      account: '20250001',
      origin: AuthRequestOrigin.manual,
    );
  });

  test(
    'server 429/503 does not open automatic circuit & account reset is scoped',
    () async {
      var elapsed = Duration.zero;
      final limiter = AuthRateLimiter(
        elapsed: () => elapsed,
        jitter: (_) => 0,
        disableFilePersistence: true,
      );

      // Anonymous failure before username is known.
      await limiter.recordFailure(
        AuthRecoveryDomain.cas,
        reason: 'pre_login_fail',
        origin: AuthRequestOrigin.automatic,
      );
      expect(
        limiter.remainingFor(
          AuthRecoveryDomain.cas,
          origin: AuthRequestOrigin.automatic,
        ),
        greaterThan(Duration.zero),
      );
      await limiter.reset(AuthRecoveryDomain.cas, account: 'u100');
      expect(
        limiter.remainingFor(
          AuthRecoveryDomain.cas,
          origin: AuthRequestOrigin.automatic,
        ),
        greaterThan(Duration.zero),
      );

      // 6 repeated HTTP 429s must NOT trip circuitOpen=true or jump to 5-min auto circuit break.
      for (var i = 0; i < 6; i++) {
        final delay = await limiter.recordFailure(
          AuthRecoveryDomain.academic,
          account: 'u100',
          reason: 'http_429',
          serverRateLimited: true,
          origin: AuthRequestOrigin.automatic,
        );
        expect(delay, lessThanOrEqualTo(const Duration(seconds: 60)));
        expect(
          limiter.isAutoCircuitOpen(
            AuthRecoveryDomain.academic,
            account: 'u100',
          ),
          isFalse,
        );
        final ex = limiter.buildException(
          AuthRecoveryDomain.academic,
          account: 'u100',
          reason: 'http_429',
          serverRateLimited: true,
        );
        expect(ex.circuitOpen, isFalse);
        expect(ex.serverRateLimited, isTrue);
        elapsed += delay;
      }
    },
  );

  test(
    'network change preserves persisted network circuit and other causes',
    () async {
      final dir = await Directory.systemTemp.createTemp('auth_network_limits_');
      addTearDown(() => dir.delete(recursive: true));
      final now = DateTime.utc(2026, 1, 1);
      AuthRateLimiter limiter() => AuthRateLimiter(
        directoryProvider: () async => dir,
        jitter: (_) => 0,
        now: () => now,
        maxFailuresBeforeCircuitBreak: 2,
      );
      const domain = AuthRecoveryDomain.cas;
      final original = limiter()..initializeNetworkGeneration(1);
      for (var i = 0; i < 2; i++) {
        await original.recordFailure(
          domain,
          account: 'a',
          reason: 'dns',
          failureKind: AuthFailureKind.dnsOrConnectionFailed,
        );
        await original.recordFailure(
          domain,
          account: 'b',
          reason: 'outage',
          failureKind: AuthFailureKind.serverError,
        );
      }
      await original.recordFailure(
        domain,
        account: 'a',
        reason: 'captcha',
        failureKind: AuthFailureKind.captchaRejected,
      );
      await original.recordFailure(
        domain,
        account: 'a',
        reason: '429',
        serverRateLimited: true,
        retryAfter: const Duration(seconds: 30),
      );

      final recovering = limiter();
      await recovering.onNetworkChanged(2);
      expect(
        await recovering.recordFailure(
          domain,
          account: 'c',
          reason: 'late',
          failureKind: AuthFailureKind.timeout,
          networkGeneration: 1,
        ),
        Duration.zero,
      );
      final reopened = limiter();
      await expectLater(
        reopened.check(domain, account: 'a', origin: AuthRequestOrigin.manual),
        throwsA(
          isA<AuthRateLimitException>().having(
            (e) => e.failureKind,
            'kind',
            AuthFailureKind.serverRateLimited,
          ),
        ),
      );
      await expectLater(
        reopened.check(domain, account: 'a'),
        throwsA(isA<AuthRateLimitException>()),
      );
      expect(reopened.isAutoCircuitOpen(domain, account: 'a'), isTrue);
      await expectLater(
        reopened.check(domain, account: 'b'),
        throwsA(isA<AuthRateLimitException>()),
      );
      expect(reopened.isAutoCircuitOpen(domain, account: 'b'), isTrue);
      await reopened.check(domain, account: 'c');
    },
  );

  test('reused generation after Android restart retains Retry-After and drops old DNS cooldown', () async {
    final dir = await Directory.systemTemp.createTemp('auth_epoch_authority_');
    addTearDown(() => dir.delete(recursive: true));
    final now = DateTime.utc(2026, 12, 10);
    AuthRateLimiter limiter(String authority) =>
        AuthRateLimiter(
            directoryProvider: () async => dir,
            jitter: (_) => 0,
            now: () => now,
          )
          ..observeNetworkAuthority(authority)
          ..initializeNetworkGeneration(1);
    const domain = AuthRecoveryDomain.cas;
    final prior = limiter('first-process');
    await prior.recordFailure(
      domain,
      account: 'dns',
      reason: 'dns',
      failureKind: AuthFailureKind.dnsOrConnectionFailed,
    );
    await prior.recordFailure(
      domain,
      account: 'server',
      reason: '429',
      serverRateLimited: true,
      retryAfter: const Duration(seconds: 30),
    );
    await expectLater(
      limiter('first-process').check(domain, account: 'dns'),
      throwsA(isA<AuthRateLimitException>()),
    );
    final restarted = limiter('second-process');
    await restarted.check(domain, account: 'dns');
    await expectLater(
      restarted.check(domain, account: 'server'),
      throwsA(
        isA<AuthRateLimitException>().having(
          (e) => e.serverRateLimited,
          'server rate limited',
          true,
        ),
      ),
    );
  });

  test('onNetworkChanged clears network-related backoff while preserving server 429 and non-network limits', () async {
    final limiter = AuthRateLimiter(
      jitter: (_) => 0,
      disableFilePersistence: true,
    );

    await limiter.recordFailure(
      AuthRecoveryDomain.academic,
      account: 'netUser',
      reason: 'dns_fail',
      origin: AuthRequestOrigin.automatic,
      failureKind: AuthFailureKind.dnsOrConnectionFailed,
      networkGeneration: 1,
    );
    await limiter.recordFailure(
      AuthRecoveryDomain.cas,
      account: 'serverUser',
      reason: 'http_429',
      retryAfter: const Duration(seconds: 45),
      origin: AuthRequestOrigin.automatic,
      serverRateLimited: true,
    );
    await limiter.recordFailure(
      AuthRecoveryDomain.cas,
      account: 'captchaUser',
      reason: 'captcha',
      origin: AuthRequestOrigin.automatic,
      failureKind: AuthFailureKind.captchaRejected,
    );

    await limiter.onNetworkChanged(2);

    expect(
      limiter.remainingFor(
        AuthRecoveryDomain.academic,
        account: 'netUser',
        origin: AuthRequestOrigin.automatic,
      ),
      Duration.zero,
    );
    expect(
      limiter.remainingFor(
        AuthRecoveryDomain.cas,
        account: 'serverUser',
        origin: AuthRequestOrigin.manual,
      ),
      greaterThan(const Duration(seconds: 40)),
    );
    expect(
      limiter.remainingFor(
        AuthRecoveryDomain.cas,
        account: 'captchaUser',
        origin: AuthRequestOrigin.automatic,
      ),
      greaterThan(Duration.zero),
    );
  });
}
