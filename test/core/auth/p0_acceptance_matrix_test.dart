import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/auth/academic_auth_guard.dart';
import 'package:jxu_campus_hub/core/auth/auth_failure.dart';
import 'package:jxu_campus_hub/core/auth/auth_operation_coordinator.dart';
import 'package:jxu_campus_hub/core/auth/auth_recovery_state_store.dart';
import 'package:jxu_campus_hub/core/auth/auth_session_persistence.dart';
import 'package:jxu_campus_hub/core/auth/cas_routed_access.dart';
import 'package:jxu_campus_hub/core/auth/credential_store.dart';
import 'package:jxu_campus_hub/core/auth/isolated_auth_session.dart';
import 'package:jxu_campus_hub/core/auth/unified_auth.dart';
import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/core/network/dio_client.dart';

import '../../helpers/test_setup.dart';

const String _owner = '2025000001';
const String _casOrigin = 'https://newca.zjxu.edu.cn';
const String _academicOrigin = 'https://jwzx.zjxu.edu.cn';

class _ScenarioMetrics {
  const _ScenarioMetrics({
    required this.name,
    required this.httpRequests,
    required this.ticketIssuances,
    required this.maxInFlight,
    required this.cooldownIntervals,
    required this.finalState,
  });

  final String name;
  final int httpRequests;
  final int ticketIssuances;
  final int maxInFlight;
  final List<Duration> cooldownIntervals;
  final String finalState;

  void printSummary() {
    final intervals = cooldownIntervals.isEmpty
        ? 'none'
        : cooldownIntervals
              .map((duration) => '${duration.inMilliseconds}ms')
              .join(',');
    // ignore: avoid_print
    print(
      'METRICS scenario="$name" requests=$httpRequests tickets=$ticketIssuances '
      'maxInFlight=$maxInFlight cooldowns=[$intervals] '
      'final="$finalState"',
    );
  }
}

class _LocalFaultAdapter implements HttpClientAdapter {
  _LocalFaultAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options, int index)
  handler;
  final List<String> requests = <String>[];
  int inFlight = 0;
  int maxInFlight = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final index = requests.length;
    requests.add('${options.method} ${options.uri}');
    inFlight++;
    if (inFlight > maxInFlight) maxInFlight = inFlight;
    try {
      if (cancelFuture == null) return await handler(options, index);
      return await Future.any<ResponseBody>([
        handler(options, index),
        cancelFuture.then<ResponseBody>((_) {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.cancel,
            error: 'local cancellation',
          );
        }),
      ]);
    } finally {
      inFlight--;
    }
  }

  @override
  void close({bool force = false}) {}
}

class _CountingTicketStore {
  int issued = 0;

  Future<AuthRecoveryTicket?> begin(
    AuthRecoveryStateStore store,
    AuthRecoveryDomain domain,
    String account,
  ) async {
    final ticket = await store.beginAttempt(domain, account: account);
    if (ticket != null) issued++;
    return ticket;
  }
}

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late AuthRecoveryStateStore recoveryStore;
  late AuthOperationCoordinator coordinator;
  late AuthRateLimiter limiter;
  var clock = DateTime.utc(2026, 12, 7, 10);

  setUp(() async {
    await resetTestEnvironment();
    clock = DateTime.utc(2026, 12, 7, 10);
    tempDir = await Directory.systemTemp.createTemp('p0_acceptance_matrix_');
    recoveryStore = AuthRecoveryStateStore.debugNew(
      directoryProvider: () async => tempDir,
    );
    limiter = AuthRateLimiter(
      directoryProvider: () async => tempDir,
      now: () => clock,
      jitter: (_) => 0,
      disableFilePersistence: true,
    );
    coordinator = AuthOperationCoordinator.debugNew(
      store: recoveryStore,
      rateLimiter: limiter,
      directoryProvider: () async => tempDir,
    );
    AuthSessionPersistence.instance
      ..debugDisableFileLock = true
      ..debugDirectoryProvider = () async => tempDir;
    DioClient.instance.debugUseMemoryCookieStorage = true;
    DioClient.instance.debugCookieDirectoryPathProvider = (folder) async =>
        '${tempDir.path}/$folder/';
    await DioClient.instance.ensureInitialized();
  });

  tearDown(() async {
    AcademicAuthGuard.debugAutomaticLoginOverride = null;
    AcademicAuthGuard.debugAutomaticLoginReceiptOverride = null;
    AcademicAuthGuard.clearRouteStickiness();
    AcademicAuthGuard.debugNow = DateTime.now;
    CasRoutedAccess.debugGatewayEnsurer = null;
    coordinator.debugReset();
    recoveryStore.debugReset();
    limiter.debugReset();
    UnifiedAuthService.instance.debugReset();
    ZhengfangAuth.instance.debugReset();
    AuthSessionPersistence.instance.debugReset();
    DioClient.instance.debugReset();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<void> enable(AuthRecoveryDomain domain) => recoveryStore.enable(
    domain,
    account: domain == AuthRecoveryDomain.cas ? 'CAS-owner' : _owner,
    credentialRevision: 0,
  );

  Future<SessionCommitResult?> commit(
    AuthRecoveryDomain domain,
    AuthRecoveryTicket ticket,
  ) async {
    final sessionDomain = domain == AuthRecoveryDomain.cas
        ? CredentialSessionDomain.unified
        : CredentialSessionDomain.academic;
    final expectedEpoch = await AuthSessionPersistence.instance.readEpoch(
      sessionDomain,
    );
    final sourceJar = CookieJar();
    final seedUri = Uri.parse(
      domain == AuthRecoveryDomain.cas
          ? '$_casOrigin/cas/login'
          : '$_academicOrigin/jwglxt/xtgl/index_initMenu.html',
    );
    await sourceJar.saveFromResponse(seedUri, [
      Cookie('P0_SESSION', 'local-fixture')..path = '/',
    ]);
    final isolated = await IsolatedAuthSession.create(
      sourceJar: sourceJar,
      seedUris: <Uri>[seedUri],
      template: Dio(),
    );
    final target = domain == AuthRecoveryDomain.cas
        ? DioClient.instance.unifiedAuthCookieJar
        : DioClient.instance.zhengfangCookieJar;
    return coordinator.commitIsolatedSessionForTicket(
      ticket,
      expectedSessionEpoch: expectedEpoch,
      sessionDomain: sessionDomain,
      session: isolated,
      target: target,
    );
  }

  test('cold-start and returning-user session recovery', () async {
    final initialEpoch = await AuthSessionPersistence.instance.readEpoch(
      CredentialSessionDomain.unified,
    );
    final coldCommit = await AuthSessionPersistence.instance.commit(
      CredentialSessionDomain.unified,
      account: 'CAS-owner',
      expectedEpoch: initialEpoch,
    );
    expect(coldCommit, isNotNull);

    UnifiedAuthService.instance.debugReset();
    await UnifiedAuthService.instance.restoreSession(syncWebViewCookies: false);
    expect(UnifiedAuthService.instance.isLoggedIn, isTrue);
    expect(UnifiedAuthService.instance.verifiedAccount, 'CAS-owner');
    expect(
      UnifiedAuthService.instance.durableEpoch,
      coldCommit!.epoch,
      reason: 'cold start must adopt the persisted durable epoch',
    );

    await recoveryStore.enable(
      AuthRecoveryDomain.cas,
      account: 'CAS-owner',
      credentialRevision: 0,
    );
    final recovered = await coordinator.runAutomatic<SessionCommitResult?>(
      domain: AuthRecoveryDomain.cas,
      account: 'CAS-owner',
      exchange: (ticket, _) async => commit(AuthRecoveryDomain.cas, ticket),
      receiptOf: (value) => value,
    );
    expect(recovered.decision, AuthRecoveryDecision.committed);
    expect(recovered.receipt, isNotNull);

    final metrics = _ScenarioMetrics(
      name: 'cold_start_returning_session',
      httpRequests: 0,
      ticketIssuances: 1,
      maxInFlight: 0,
      cooldownIntervals: const <Duration>[],
      finalState: 'restored cid=CAS-owner epoch=${recovered.receipt!.epoch}',
    );
    metrics.printSummary();
    expect(
      (await recoveryStore.read(AuthRecoveryDomain.cas)).activeAttempt,
      isNull,
    );
  });

  test('local cookie expiry recovers without exposing stale cookie', () async {
    const uri = '$_casOrigin/cas/login';
    await DioClient.instance.unifiedAuthCookieJar.saveFromResponse(
      Uri.parse(uri),
      <Cookie>[
        Cookie('EXPIRING', 'stale')
          ..path = '/'
          ..expires = DateTime.now().subtract(const Duration(minutes: 1)),
      ],
    );

    final visible = await DioClient.instance.unifiedAuthCookieJar
        .loadForRequest(Uri.parse(uri));
    expect(visible.map((cookie) => cookie.name), isNot(contains('EXPIRING')));

    await AuthSessionPersistence.instance.commit(
      CredentialSessionDomain.unified,
      account: 'CAS-owner',
      expectedEpoch: await AuthSessionPersistence.instance.readEpoch(
        CredentialSessionDomain.unified,
      ),
    );
    UnifiedAuthService.instance.debugReset();
    await UnifiedAuthService.instance.restoreSession(syncWebViewCookies: false);
    expect(UnifiedAuthService.instance.verifiedAccount, 'CAS-owner');

    await DioClient.instance.unifiedAuthCookieJar.saveFromResponse(
      Uri.parse(uri),
      <Cookie>[Cookie('RECOVERED', 'fresh')..path = '/'],
    );
    final recovered = await DioClient.instance.unifiedAuthCookieJar
        .loadForRequest(Uri.parse(uri));
    expect(recovered.map((cookie) => cookie.name), contains('RECOVERED'));
    expect(recovered.map((cookie) => cookie.name), isNot(contains('EXPIRING')));

    final metrics = _ScenarioMetrics(
      name: 'cookie_expiry_recovery',
      httpRequests: 0,
      ticketIssuances: 0,
      maxInFlight: 0,
      cooldownIntervals: const <Duration>[],
      finalState: 'identity=CAS-owner staleCookie=false freshCookie=true',
    );
    metrics.printSummary();
  });

  test('302 storm converges with one request and bounded cooldown', () async {
    final adapter = _LocalFaultAdapter((_, _) async {
      return ResponseBody.fromString(
        '',
        302,
        headers: const <String, List<String>>{
          'location': <String>['https://newca.zjxu.edu.cn/cas/login'],
        },
      );
    });
    DioClient.instance.dio.httpClientAdapter = adapter;

    final response = await DioClient.instance.dio.request<void>(
      '/jwglxt/storm-302',
      options: Options(validateStatus: (code) => code != null && code < 1000),
    );
    expect(response.statusCode, 302);
    expect(AcademicAuthGuard.isAuthExpiredResponse(response), isTrue);
    final cooldown = await limiter.recordFailure(
      AuthRecoveryDomain.academic,
      account: _owner,
      reason: 'login_bounce_302',
      failureKind: AuthFailureKind.academicSessionExpired,
    );
    for (var attempt = 0; attempt < 20; attempt++) {
      await expectLater(
        () => limiter.check(AuthRecoveryDomain.academic, account: _owner),
        throwsA(isA<AuthRateLimitException>()),
      );
    }

    final metrics = _ScenarioMetrics(
      name: 'storm_302',
      httpRequests: adapter.requests.length,
      ticketIssuances: 0,
      maxInFlight: adapter.maxInFlight,
      cooldownIntervals: <Duration>[cooldown],
      finalState: 'bounded cooldown; no automatic request during cooldown',
    );
    metrics.printSummary();
    expect(adapter.requests, hasLength(1));
    expect(
      limiter.remainingFor(AuthRecoveryDomain.academic, account: _owner),
      greaterThan(Duration.zero),
    );
  });

  for (final status in <int>[403, 429, 503]) {
    test('$status storm converges and records the correct cooldown', () async {
      final adapter = _LocalFaultAdapter((_, _) async {
        return ResponseBody.fromString(
          'fault $status',
          status,
          headers: status == 429 || status == 503
              ? const <String, List<String>>{
                  'retry-after': <String>['2'],
                }
              : const <String, List<String>>{},
        );
      });
      DioClient.instance.dio.httpClientAdapter = adapter;

      final kinds = <AuthFailureKind>[];
      final cooldownIntervals = <Duration>[];
      for (var attempt = 0; attempt < 8; attempt++) {
        try {
          limiter.check(
            AuthRecoveryDomain.academic,
            account: _owner,
            origin: AuthRequestOrigin.automatic,
          );
          final response = await DioClient.instance.dio.request<void>(
            '/jwglxt/storm-$status',
            options: Options(
              validateStatus: (code) => code != null && code < 1000,
            ),
          );
          final kind = AuthFailureClassifier.fromHttpResponse(
            response.statusCode,
            retryAfter: response.headers.value('retry-after'),
          );
          kinds.add(kind);
          if (kind == AuthFailureKind.serverRateLimited) {
            try {
              await limiter.enforceResponseRateLimit(
                response,
                domain: AuthRecoveryDomain.academic,
                account: _owner,
                origin: AuthRequestOrigin.automatic,
                stage: 'storm_$status',
              );
            } on AuthRateLimitException catch (error) {
              cooldownIntervals.add(error.remaining);
              kinds.add(error.failureKind);
              break;
            }
          }
        } on AuthRateLimitException {
          break;
        }
      }

      if (status == 429 || status == 503) {
        expect(adapter.requests.length, 1);
        expect(cooldownIntervals, isNotEmpty);
        expect(kinds, contains(AuthFailureKind.serverRateLimited));
        expect(
          limiter.remainingFor(
            AuthRecoveryDomain.academic,
            account: _owner,
            origin: AuthRequestOrigin.manual,
          ),
          greaterThan(Duration.zero),
        );
      } else {
        expect(status, 403);
        expect(kinds, everyElement(AuthFailureKind.unknown));
      }

      final metrics = _ScenarioMetrics(
        name: 'storm_$status',
        httpRequests: adapter.requests.length,
        ticketIssuances: 0,
        maxInFlight: adapter.maxInFlight,
        cooldownIntervals: cooldownIntervals,
        finalState: status == 403
            ? 'non-auth failure isolated; global CAS preserved'
            : 'server Retry-After cooldown preserved',
      );
      metrics.printSummary();
    });
  }

  test(
    'same CAS domain shares one exchange; other domains stay independent',
    () async {
      await enable(AuthRecoveryDomain.cas);
      final gate = Completer<void>();
      final started = Completer<void>();
      var exchangeCalls = 0;
      var unrelatedStarts = 0;
      final unrelatedGate = Completer<void>();
      final unrelatedStarted = Completer<void>();

      Future<AuthAutomaticOutcome<SessionCommitResult?>> recoverCas() {
        return coordinator.runAutomatic<SessionCommitResult?>(
          domain: AuthRecoveryDomain.cas,
          account: 'CAS-owner',
          exchange: (ticket, _) async {
            exchangeCalls++;
            started.complete();
            await gate.future;
            return commit(AuthRecoveryDomain.cas, ticket);
          },
          receiptOf: (value) => value,
        );
      }

      final first = recoverCas();
      await started.future;
      final second = recoverCas();
      final unrelated = () async {
        unrelatedStarts++;
        unrelatedStarted.complete();
        await unrelatedGate.future;
        return 'independent';
      }();
      await unrelatedStarted.future;

      expect(
        exchangeCalls,
        1,
        reason: 'same CAS domain must single-flight the automatic exchange',
      );
      expect(unrelatedStarts, 1);
      expect(unrelatedGate.isCompleted, isFalse);

      gate.complete();
      unrelatedGate.complete();
      final outcomes = await Future.wait([first, second]);
      expect(outcomes.first.decision, AuthRecoveryDecision.committed);
      expect(
        outcomes.last.decision,
        AuthRecoveryDecision.busy,
        reason:
            'a second same-domain transaction is rejected without another '
            'ticket or exchange',
      );
      expect(await unrelated, 'independent');

      var coalescedCalls = 0;
      final coalescedGate = Completer<void>();
      final coalescedAdapter = _LocalFaultAdapter((_, _) async {
        await coalescedGate.future;
        return ResponseBody.fromString('shared', 200);
      });
      DioClient.instance.dio.httpClientAdapter = coalescedAdapter;
      Future<int> coalescedRequest() => limiter.runSingleflight<int>(
        domain: AuthRecoveryDomain.cas,
        account: 'CAS-owner',
        flightKey: 'same-service-read',
        action: () async {
          coalescedCalls++;
          final response = await DioClient.instance.dio.get<String>('/shared');
          return response.statusCode!;
        },
      );
      final coalescedFirst = coalescedRequest();
      final coalescedSecond = coalescedRequest();
      coalescedGate.complete();
      expect(
        await Future.wait(<Future<int>>[coalescedFirst, coalescedSecond]),
        [200, 200],
      );
      expect(coalescedCalls, 1);
      expect(coalescedAdapter.requests, hasLength(1));

      final metrics = _ScenarioMetrics(
        name: 'same_domain_singleflight_independent_domain',
        httpRequests: coalescedAdapter.requests.length,
        ticketIssuances: exchangeCalls,
        maxInFlight: 2,
        cooldownIntervals: const <Duration>[],
        finalState:
            'one CAS exchange; request issued once; independent work completed',
      );
      metrics.printSummary();
      expect(exchangeCalls, 1);
    },
  );

  test(
    'generation switch rejects stale work and preserves server cooldown',
    () async {
      await enable(AuthRecoveryDomain.cas);
      final gate = Completer<void>();
      final started = Completer<void>();
      final pending = coordinator.runAutomatic<SessionCommitResult?>(
        domain: AuthRecoveryDomain.cas,
        account: 'CAS-owner',
        exchange: (_, token) async {
          started.complete();
          try {
            await Future.any<void>(<Future<void>>[
              gate.future,
              token.whenCancel,
            ]);
          } on DioException {
            rethrow;
          }
          if (token.isCancelled) throw token.cancelError!;
          throw TimeoutException('stale exchange resumed');
        },
        receiptOf: (value) => value,
        exchangeDeadline: const Duration(milliseconds: 200),
        exchangeAbortAfter: const Duration(seconds: 1),
      );
      await started.future;
      await limiter.recordFailure(
        AuthRecoveryDomain.cas,
        account: 'CAS-owner',
        reason: 'server_429',
        retryAfter: const Duration(seconds: 30),
        serverRateLimited: true,
        networkGeneration: 1,
      );
      final preserved = limiter.remainingFor(
        AuthRecoveryDomain.cas,
        account: 'CAS-owner',
        origin: AuthRequestOrigin.manual,
      );
      coordinator.onNetworkChanged(2);
      await Future<void>.delayed(Duration.zero);
      final replacementEpoch = await AuthSessionPersistence.instance.commit(
        CredentialSessionDomain.unified,
        account: 'CAS-owner',
        expectedEpoch: await AuthSessionPersistence.instance.readEpoch(
          CredentialSessionDomain.unified,
        ),
      );
      expect(replacementEpoch, isNotNull);
      gate.complete();
      final outcome = await pending;

      expect(
        outcome.decision,
        AuthRecoveryDecision.aborted,
        reason:
            'stale in-flight work is cancelled by the generation change and '
            'must not replace the new session',
      );
      expect(outcome.receipt, isNull);
      expect(
        await AuthSessionPersistence.instance.readEpoch(
          CredentialSessionDomain.unified,
        ),
        replacementEpoch!.epoch,
      );
      expect(
        limiter.remainingFor(
          AuthRecoveryDomain.cas,
          account: 'CAS-owner',
          origin: AuthRequestOrigin.manual,
        ),
        greaterThan(Duration.zero),
        reason:
            'server Retry-After survives network jitter and generation changes',
      );

      final metrics = _ScenarioMetrics(
        name: 'generation_switch_jitter_offline',
        httpRequests: 0,
        ticketIssuances: 1,
        maxInFlight: 1,
        cooldownIntervals: <Duration>[preserved],
        finalState: 'stale work aborted; server cooldown preserved',
      );
      metrics.printSummary();
    },
  );

  test('business 403 does not revoke CAS but global CAS expiry does', () async {
    UnifiedAuthService.instance.debugSetSession(
      active: true,
      account: 'CAS-owner',
    );
    DioClient.instance.unifiedAuthDio.httpClientAdapter = _LocalFaultAdapter(
      (_, _) async => ResponseBody.fromString('forbidden', 403),
    );
    final business = await DioClient.instance.unifiedAuthDio.request<String>(
      '/library/business',
      options: Options(validateStatus: (code) => code != null && code < 1000),
    );
    expect(business.statusCode, 403);
    expect(
      AuthFailureClassifier.fromHttpResponse(business.statusCode),
      AuthFailureKind.unknown,
    );
    expect(UnifiedAuthService.instance.isLoggedIn, isTrue);

    UnifiedAuthService.instance.debugSessionValidator = (_) async => false;
    expect(
      await UnifiedAuthService.instance.validateSession(
        syncWebViewCookies: false,
      ),
      isFalse,
    );
    expect(
      UnifiedAuthService.instance.isLoggedIn,
      isFalse,
      reason: 'explicit global CAS expiry is the only identity revocation here',
    );

    final metrics = _ScenarioMetrics(
      name: 'business_isolation_vs_global_cas_expiry',
      httpRequests: 1,
      ticketIssuances: 0,
      maxInFlight: 1,
      cooldownIntervals: const <Duration>[],
      finalState: '403 preserved CAS; validator=false revoked CAS',
    );
    metrics.printSummary();
  });

  test('non-idempotent POST is submitted once and never replayed', () async {
    await enable(AuthRecoveryDomain.cas);
    final ticketStore = _CountingTicketStore();
    final adapter = _LocalFaultAdapter((_, _) async {
      return ResponseBody.fromString(
        '{"accepted":false}',
        503,
        headers: const <String, List<String>>{
          Headers.contentTypeHeader: <String>['application/json'],
        },
      );
    });
    DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;
    var submits = 0;
    final outcome = await coordinator.runAutomatic<SessionCommitResult?>(
      domain: AuthRecoveryDomain.cas,
      account: 'CAS-owner',
      exchange: (ticket, token) async {
        await ticketStore.begin(
          recoveryStore,
          AuthRecoveryDomain.cas,
          'CAS-owner',
        );
        submits++;
        final response = await DioClient.instance.unifiedAuthDio.post<void>(
          '/cas/transactions/commit',
          cancelToken: token,
          options: Options(
            validateStatus: (code) => code != null && code < 1000,
          ),
        );
        expect(response.statusCode, 503);
        return null;
      },
      receiptOf: (value) => value,
    );

    expect(submits, 1);
    expect(adapter.requests, hasLength(1));
    expect(outcome.receipt, isNull);
    expect(outcome.decision, AuthRecoveryDecision.exchangeFailed);

    final metrics = _ScenarioMetrics(
      name: 'non_idempotent_no_replay',
      httpRequests: adapter.requests.length,
      ticketIssuances: ticketStore.issued,
      maxInFlight: adapter.maxInFlight,
      cooldownIntervals: const <Duration>[],
      finalState: 'single POST; no replay; no receipt',
    );
    metrics.printSummary();
  });
}
