import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jxu_campus_hub/core/auth/auth_failure.dart';
import 'package:jxu_campus_hub/core/auth/auth_operation_coordinator.dart';
import 'package:jxu_campus_hub/core/auth/auth_recovery_state_store.dart';
import 'package:jxu_campus_hub/core/auth/auth_session_persistence.dart';
import 'package:jxu_campus_hub/core/auth/captcha_challenge.dart';
import 'package:jxu_campus_hub/core/auth/credential_store.dart';
import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/core/network/dio_client.dart';
import 'package:jxu_campus_hub/core/network/network_settings.dart';

import '../../helpers/mock_http_client_adapter.dart';
import '../../helpers/credential_store_test_ext.dart';

const _modulus =
    '18vI4XcZMDybHwuQYgp+fxR8kAgAQWPnKFNLVDoTopVtDgtb1PlyJAmV85T1TVUmTVCGqw1adAmVgdDm3MaAO+CrS6bsfywyqMqT8yTNadF79hkFqf3DW0PUCWk59/vfc8QRnPyJBAIN6pNmukJxdL2Z4WLuQ4e63VivUoacFeE=';
const _exponent = 'AQAB';

final Uint8List _png = Uint8List.fromList(<int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  5,
  6,
  7,
  8,
]);

String _cookieHeader(RequestOptions options) {
  final lower = options.headers['cookie'];
  if (lower != null) return lower.toString();
  final upper = options.headers['Cookie'];
  return upper?.toString() ?? '';
}

String _fieldFromBody(Object? data, String name) {
  if (data is Map) return data[name]?.toString() ?? '';
  final text = data?.toString() ?? '';
  return RegExp('(?:^|&)$name=([^&]+)').firstMatch(text)?.group(1) ?? '';
}

ResponseBody _authenticatedMenuResponse() => ResponseBody.fromString(
  '<html><script>var sessionUserKey="x";</script>'
  '<a href="/jwglxt/kbcx/xskbcx_cxXskbcxIndex.html">课表</a></html>',
  200,
  headers: <String, List<String>>{
    Headers.contentTypeHeader: <String>['text/html; charset=utf-8'],
  },
);

/// 有状态教务 mock：登录页签发 csrf nonce（token 与 ZF_SESSION cookie 同源），
/// POST 只有二者一致才成功，用于证明 A/B challenge 的 jar 不混。
class _ChallengeZfAdapter extends MockHttpClientAdapter {
  _ChallengeZfAdapter({
    this.beforePost,
    this.firstCaptchaGate,
    this.onFirstCaptcha,
    this.menuHandler,
    this.pathPrefix = '',
  }) {
    var nonce = 0;
    // 登录后会话校验（隔离会话 GET 受信菜单入口）：默认返回已认证菜单页。
    register('GET', '$pathPrefix/jwglxt/xtgl/index_initMenu.html', (
      options,
    ) async {
      menuChecks++;
      menuUris.add(options.uri);
      final custom = menuHandler;
      if (custom != null) return custom(options);
      return _authenticatedMenuResponse();
    });
    register('GET', '$pathPrefix/jwglxt/xtgl/login_slogin.html', (
      options,
    ) async {
      final n = 'n${nonce++}';
      return ResponseBody.fromString(
        '<html><input type="hidden" id="csrftoken" name="csrftoken" '
        'value="csrf-$n" /></html>',
        200,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>['text/html; charset=utf-8'],
          'set-cookie': <String>['ZF_SESSION=$n; Path=/'],
        },
      );
    });
    register('GET', '$pathPrefix/jwglxt/kaptcha', (options) async {
      final isFirst = _captchaCount++ == 0;
      if (isFirst) onFirstCaptcha?.call();
      if (isFirst && firstCaptchaGate != null) {
        await firstCaptchaGate!.future;
      }
      return ResponseBody.fromBytes(
        _png,
        200,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>['image/png'],
        },
      );
    });
    registerJson('GET', '$pathPrefix/jwglxt/xtgl/login_getPublicKey.html', {
      'modulus': _modulus,
      'exponent': _exponent,
    });
    register('POST', '$pathPrefix/jwglxt/xtgl/login_slogin.html', (
      options,
    ) async {
      loginPosts++;
      if (beforePost != null) await beforePost!();
      final csrf = _fieldFromBody(options.data, 'csrftoken');
      final session = RegExp(r'ZF_SESSION=([^;]+)')
          .firstMatch(_cookieHeader(options))
          ?.group(1);
      final expected = csrf.startsWith('csrf-') ? csrf.substring(5) : '';
      if (expected.isEmpty || session != expected) {
        sessionMismatches++;
      }
      return ResponseBody.fromString(
        '',
        302,
        headers: <String, List<String>>{
          'location': <String>[
            '$pathPrefix/jwglxt/xtgl/index_initMenu.html?jsdm=xs',
          ],
        },
      );
    });
  }

  final String pathPrefix;
  final List<Uri> menuUris = <Uri>[];
  final Future<void> Function()? beforePost;
  final Completer<void>? firstCaptchaGate;
  final void Function()? onFirstCaptcha;
  final RequestHandler? menuHandler;
  int menuChecks = 0;
  int sessionMismatches = 0;
  int loginPosts = 0;
  int _captchaCount = 0;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ZhengfangAuth auth;
  late Directory lockDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    NetworkSettings.instance.debugReset();
    DioClient.instance.debugReset();
    DioClient.instance.debugUseMemoryCookieStorage = true;
    DioClient.instance.debugCookieDirectoryPathProvider = (folderName) async =>
        '${Directory.systemTemp.path}/jxuc_zf_challenge_test/$folderName/';
    auth = ZhengfangAuth.instance;
    auth.debugReset();
    AuthSessionPersistence.instance.debugReset();
    lockDir = await Directory.systemTemp.createTemp('zf_challenge_test_');
    AuthSessionPersistence.instance.debugDirectoryProvider = () async =>
        lockDir;
    AuthRecoveryStateStore.instance
      ..debugReset()
      ..debugDirectoryProvider = () async => lockDir;
    AuthOperationCoordinator.instance.debugReset();
    auth.setMode(ZhengfangMode.direct);
    await DioClient.instance.ensureInitialized();
  });

  tearDown(() async {
    auth.setMode(ZhengfangMode.direct);
    auth.debugReset();
    AuthSessionPersistence.instance.debugReset();
    AuthRecoveryStateStore.instance.debugReset();
    AuthOperationCoordinator.instance.debugReset();
    DioClient.instance.debugReset();
    NetworkSettings.instance.debugReset();
    if (await lockDir.exists()) await lockDir.delete(recursive: true);
  });

  test('sessionRevision is exposed and only bumps on identity change', () {
    final initial = auth.sessionRevision;
    auth.debugSetSession(active: true, studentId: 'A');
    final afterLogin = auth.sessionRevision;
    expect(afterLogin, greaterThan(initial));

    auth.debugSetSession(active: true, studentId: 'A');
    expect(auth.sessionRevision, afterLogin);

    auth.debugSetSession(active: true, studentId: 'B');
    expect(auth.sessionRevision, greaterThan(afterLogin));
  });

  test('prepare then submit succeeds once', () async {
    DioClient.instance.dio.httpClientAdapter = _ChallengeZfAdapter();

    final challenge = await auth.prepareCaptchaChallenge();
    expect(challenge.domain, CaptchaChallengeDomain.zhengfang);
    expect(challenge.bytes, isNotEmpty);
    expect(auth.hasActiveCaptchaChallenge, isTrue);

    final result = await auth.submitCaptchaChallenge(
      challengeId: challenge.id,
      username: '2024001',
      password: 'pw',
      captcha: '2468',
    );

    expect(result, isA<LoginSuccess>());
    expect(auth.isLoggedIn, isTrue);
    expect(auth.currentStudentId, '2024001');
  });

  test(
    'interleaved prepare A/B never mixes csrf and session cookies',
    () async {
      final gate = Completer<void>();
      final firstCaptchaStarted = Completer<void>();
      final adapter = _ChallengeZfAdapter(
        firstCaptchaGate: gate,
        onFirstCaptcha: () {
          if (!firstCaptchaStarted.isCompleted) firstCaptchaStarted.complete();
        },
      );
      DioClient.instance.dio.httpClientAdapter = adapter;

      final prepareA = auth.prepareCaptchaChallenge();
      await firstCaptchaStarted.future;
      await auth.prepareCaptchaChallenge();
      gate.complete();
      final a = await prepareA;

      final resultA = await auth.submitCaptchaChallenge(
        challengeId: a.id,
        username: '2024001',
        password: 'pw',
        captcha: '1',
      );

      expect(resultA, isA<LoginSuccess>());
      expect(adapter.sessionMismatches, 0);
    },
  );

  // ── 登录后会话校验：POST 判成功后、提交前必须在隔离会话里确认会话被保留 ──

  Future<bool> envelopeActive() async =>
      (await CredentialStore.instance.readSessionEnvelope(
        CredentialSessionDomain.academic,
      )).active;

  ResponseBody menuRedirect(String location) => ResponseBody.fromString(
    '',
    302,
    headers: <String, List<String>>{
      'location': <String>[location],
    },
  );

  Future<LoginResult> submitFresh() async {
    final challenge = await auth.prepareCaptchaChallenge();
    return auth.submitCaptchaChallenge(
      challengeId: challenge.id,
      username: '2024001',
      password: 'pw',
      captcha: '2468',
    );
  }

  test('POST ok + verification ok commits the session', () async {
    final adapter = _ChallengeZfAdapter();
    DioClient.instance.dio.httpClientAdapter = adapter;

    final result = await submitFresh();

    expect(result, isA<LoginSuccess>());
    expect(adapter.menuChecks, 1, reason: '提交前必须校验一次');
    expect(auth.isLoggedIn, isTrue);
    expect(await envelopeActive(), isTrue);
  });

  test('POST ok + verification bounced to login: not committed, sessionNotRetained', () async {
    final adapter = _ChallengeZfAdapter(
      menuHandler: (_) async =>
          menuRedirect('/jwglxt/xtgl/login_slogin.html?x=1'),
    );
    DioClient.instance.dio.httpClientAdapter = adapter;
    var notifications = 0;
    void listener() => notifications++;
    auth.addListener(listener);
    addTearDown(() => auth.removeListener(listener));
    final revisionBefore = auth.sessionRevision;

    final result = await submitFresh();

    expect(result, isA<LoginFailure>());
    final failure = result as LoginFailure;
    expect(failure.kind, AuthFailureKind.sessionNotRetained);
    expect(failure.message, contains('登录未生效'));
    expect(auth.isLoggedIn, isFalse);
    expect(auth.currentStudentId, isNull);
    expect(auth.sessionRevision, revisionBefore);
    expect(notifications, 0, reason: '未提交不得通知页面已登录');
    expect(await envelopeActive(), isFalse);
  });

  test('verification 901 is a bounce', () async {
    DioClient.instance.dio.httpClientAdapter = _ChallengeZfAdapter(
      menuHandler: (_) async => ResponseBody.fromString('', 901),
    );

    final result = await submitFresh();

    expect((result as LoginFailure).kind, AuthFailureKind.sessionNotRetained);
    expect(auth.isLoggedIn, isFalse);
  });

  test('verification network error fails closed without committing', () async {
    DioClient.instance.dio.httpClientAdapter = _ChallengeZfAdapter(
      menuHandler: (options) async => throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
        error: 'down',
      ),
    );

    final result = await submitFresh();

    final failure = result as LoginFailure;
    expect(failure.kind, AuthFailureKind.networkUnavailable);
    expect(failure.message, contains('无法确认'));
    expect(auth.isLoggedIn, isFalse);
    expect(await envelopeActive(), isFalse);
  });

  test(
    'verification redirecting to the gateway login reports gateway expiry',
    () async {
      DioClient.instance.dio.httpClientAdapter = _ChallengeZfAdapter(
        menuHandler: (_) async =>
            menuRedirect('https://webvpn.zjxu.edu.cn/login'),
      );

      final result = await submitFresh();

      final failure = result as LoginFailure;
      expect(failure.kind, isNot(AuthFailureKind.sessionNotRetained));
      expect(failure.message, contains('WebVPN'));
      expect(auth.isLoggedIn, isFalse);
    },
  );

  test(
    'unrecognised-but-not-bounced verification response still commits',
    () async {
      // 无正向签名也无失效证据：与 validateSession 的 unknown 语义一致，不阻断。
      DioClient.instance.dio.httpClientAdapter = _ChallengeZfAdapter(
        menuHandler: (_) async => ResponseBody.fromString(
          '<html>ok</html>',
          200,
          headers: <String, List<String>>{
            Headers.contentTypeHeader: <String>['text/html; charset=utf-8'],
          },
        ),
      );

      final result = await submitFresh();

      expect(result, isA<LoginSuccess>());
      expect(auth.isLoggedIn, isTrue);
    },
  );

  test('verification 5xx / 404 cannot be confirmed: network failure, not committed', () async {
    for (final status in <int>[500, 503, 404]) {
      auth.debugReset();
      AuthSessionPersistence.instance.debugReset();
      AuthSessionPersistence.instance.debugDirectoryProvider = () async =>
          lockDir;
      DioClient.instance.dio.httpClientAdapter = _ChallengeZfAdapter(
        menuHandler: (_) async =>
            ResponseBody.fromString('<html>error</html>', status),
      );

      final result = await submitFresh();

      final failure = result as LoginFailure;
      expect(
        failure.kind,
        AuthFailureKind.networkUnavailable,
        reason: '$status',
      );
      expect(failure.message, contains('登录结果无法确认'), reason: '$status');
      expect(auth.isLoggedIn, isFalse, reason: '$status');
      expect(await envelopeActive(), isFalse, reason: '$status');
    }
  });

  group('WebVPN mode verification', () {
    const webVpnPrefix =
        '/https/77726476706e69737468656265737421fae05b84692a62486b468ca88d1b203b';

    Future<LoginResult> submitWebVpn() async {
      final challenge = await auth.prepareCaptchaChallenge(
        mode: ZhengfangMode.webVpn,
      );
      return auth.submitCaptchaChallenge(
        challengeId: challenge.id,
        username: '2024001',
        password: 'pw',
        captcha: '2468',
      );
    }

    test(
      'GET goes to the WebVPN proxied menu entry; verified commits',
      () async {
        final adapter = _ChallengeZfAdapter(pathPrefix: webVpnPrefix);
        DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;

        final result = await submitWebVpn();

        expect(result, isA<LoginSuccess>());
        expect(adapter.menuUris, hasLength(1));
        final uri = adapter.menuUris.single;
        expect(uri.host, 'webvpn.zjxu.edu.cn');
        expect(uri.path, '$webVpnPrefix/jwglxt/xtgl/index_initMenu.html');
        expect(uri.queryParameters['jsdm'], 'xs');
        expect(auth.isLoggedIn, isTrue);
        expect(auth.currentStudentId, '2024001');
        expect(await envelopeActive(), isTrue);
      },
    );

    test('bounce to the gateway / CAS login reports WebVPN expiry, nothing committed', () async {
      for (final location in <String>[
        'https://webvpn.zjxu.edu.cn/login',
        'https://webvpn.zjxu.edu.cn/https/abc/cas/login?service=x',
      ]) {
        auth.debugReset();
        AuthSessionPersistence.instance.debugReset();
        AuthSessionPersistence.instance.debugDirectoryProvider = () async =>
            lockDir;
        final adapter = _ChallengeZfAdapter(
          pathPrefix: webVpnPrefix,
          menuHandler: (_) async => menuRedirect(location),
        );
        DioClient.instance.unifiedAuthDio.httpClientAdapter = adapter;
        var notifications = 0;
        void listener() => notifications++;
        auth.addListener(listener);

        final result = await submitWebVpn();
        auth.removeListener(listener);

        final failure = result as LoginFailure;
        expect(adapter.menuChecks, 1, reason: location);
        expect(failure.message, contains('WebVPN 认证已过期'), reason: location);
        expect(failure.kind, isNot(AuthFailureKind.sessionNotRetained));
        expect(auth.isLoggedIn, isFalse, reason: location);
        expect(auth.currentStudentId, isNull, reason: location);
        expect(notifications, 0, reason: location);
        expect(await envelopeActive(), isFalse, reason: location);
      }
    });
  });

  test('cancel during the verification GET is a quiet stale result', () async {
    final gate = Completer<void>();
    final reached = Completer<void>();
    DioClient.instance.dio.httpClientAdapter = _ChallengeZfAdapter(
      menuHandler: (_) async {
        if (!reached.isCompleted) reached.complete();
        await gate.future;
        return _authenticatedMenuResponse();
      },
    );
    final challenge = await auth.prepareCaptchaChallenge();
    final token = CancelToken();
    final pending = auth.submitCaptchaChallenge(
      challengeId: challenge.id,
      username: '2024001',
      password: 'pw',
      captcha: '1',
      cancelToken: token,
    );
    await reached.future;
    token.cancel('manual takeover');

    final result = await pending;
    gate.complete();

    expect((result as LoginFailure).kind, AuthFailureKind.staleOperation);
    expect(auth.isLoggedIn, isFalse);
    expect(auth.currentStudentId, isNull);
    expect(await envelopeActive(), isFalse);
  });

  test(
    'session revision change during verification: stale, not committed',
    () async {
      DioClient.instance.dio.httpClientAdapter = _ChallengeZfAdapter(
        menuHandler: (_) async {
          // 校验期间另一条路径落定了别的身份（revision 推进）。
          auth.debugSetSession(active: true, studentId: 'OTHER');
          return _authenticatedMenuResponse();
        },
      );

      final result = await submitFresh();

      expect((result as LoginFailure).kind, AuthFailureKind.staleOperation);
      expect(auth.currentStudentId, 'OTHER', reason: '不得覆盖新会话');
      expect(await envelopeActive(), isFalse, reason: '本事务不得写入 envelope');
    },
  );

  test('session epoch change between verification and commit: stale, nothing committed', () async {
    DioClient.instance.dio.httpClientAdapter = _ChallengeZfAdapter(
      menuHandler: (_) async {
        // 模拟跨 isolate 的更新提交：只推进持久 epoch，本 isolate revision 不变。
        await AuthSessionPersistence.instance.commit(
          CredentialSessionDomain.academic,
          account: 'OTHER',
          expectedEpoch: 0,
        );
        return _authenticatedMenuResponse();
      },
    );

    final result = await submitFresh();

    expect((result as LoginFailure).kind, AuthFailureKind.staleOperation);
    expect(auth.isLoggedIn, isFalse);
    final envelope = await CredentialStore.instance.readSessionEnvelope(
      CredentialSessionDomain.academic,
    );
    expect(envelope.account, 'OTHER', reason: '胜出的提交不得被本事务改写');
  });

  test('cancel during the login POST is a quiet stale result', () async {
    final gate = Completer<void>();
    DioClient.instance.dio.httpClientAdapter = _ChallengeZfAdapter(
      beforePost: () => gate.future,
    );
    final challenge = await auth.prepareCaptchaChallenge();
    final token = CancelToken();
    final pending = auth.submitCaptchaChallenge(
      challengeId: challenge.id,
      username: '2024001',
      password: 'pw',
      captcha: '1',
      cancelToken: token,
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    token.cancel('manual takeover');

    final result = await pending;

    expect((result as LoginFailure).kind, AuthFailureKind.staleOperation);
    expect(auth.isLoggedIn, isFalse);
    gate.complete();
  });

  test('automatic path: sessionNotRetained is transient, never an identity failure', () async {
    DioClient.instance.dio.httpClientAdapter = _ChallengeZfAdapter(
      menuHandler: (_) async => menuRedirect('/jwglxt/xtgl/login_slogin.html'),
    );
    await AuthRecoveryStateStore.instance.enable(
      AuthRecoveryDomain.academic,
      account: '2024001',
      credentialRevision: 0,
    );

    final outcome = await AuthOperationCoordinator.instance
        .runAutomatic<LoginResult>(
          domain: AuthRecoveryDomain.academic,
          account: '2024001',
          exchange: (ticket, token) async {
            final challenge = await auth.prepareCaptchaChallenge(
              cancelToken: token,
              automatic: true,
            );
            return auth.submitCaptchaChallenge(
              challengeId: challenge.id,
              username: '2024001',
              password: 'pw',
              captcha: '2468',
              cancelToken: token,
              recoveryTicket: ticket,
            );
          },
          receiptOf: (value) => value is LoginSuccess ? value.receipt : null,
          failureOf: (value) =>
              value is LoginFailure ? value.kind : AuthFailureKind.unknown,
        );

    expect(outcome.decision, AuthRecoveryDecision.exchangeFailed);
    expect(outcome.didCommit, isFalse);
    expect(auth.isLoggedIn, isFalse);
    expect(await envelopeActive(), isFalse);
    final record = await AuthRecoveryStateStore.instance.read(
      AuthRecoveryDomain.academic,
    );
    expect(record.lastFailure, AuthFailureKind.sessionNotRetained);
    expect(record.failureCount, 0, reason: '不得计入 3 次身份失败暂停');
  });

  test('a submitted challenge cannot be replayed', () async {
    DioClient.instance.dio.httpClientAdapter = _ChallengeZfAdapter();
    final challenge = await auth.prepareCaptchaChallenge();

    await auth.submitCaptchaChallenge(
      challengeId: challenge.id,
      username: '2024001',
      password: 'pw',
      captcha: '2468',
    );
    final replay = await auth.submitCaptchaChallenge(
      challengeId: challenge.id,
      username: '2024001',
      password: 'pw',
      captcha: '2468',
    );
    expect(replay, isA<LoginFailure>());
    expect((replay as LoginFailure).kind, AuthFailureKind.staleOperation);
  });

  test('invalidateChallenge by id does not clear a newer challenge', () async {
    DioClient.instance.dio.httpClientAdapter = _ChallengeZfAdapter();
    final a = await auth.prepareCaptchaChallenge();
    final b = await auth.prepareCaptchaChallenge();

    auth.invalidateChallenge(challengeId: a.id);
    expect(auth.hasActiveCaptchaChallenge, isTrue);

    final resultB = await auth.submitCaptchaChallenge(
      challengeId: b.id,
      username: '2024001',
      password: 'pw',
      captcha: '1',
    );
    expect(resultB, isA<LoginSuccess>());
  });

  test('refresh during submit discards the in-flight result', () async {
    final postGate = Completer<void>();
    DioClient.instance.dio.httpClientAdapter = _ChallengeZfAdapter(
      beforePost: () => postGate.future,
    );
    final challenge = await auth.prepareCaptchaChallenge();

    final pending = auth.submitCaptchaChallenge(
      challengeId: challenge.id,
      username: '2024001',
      password: 'pw',
      captcha: '2468',
    );
    await Future<void>.delayed(Duration.zero);
    await auth.fetchCaptcha();
    postGate.complete();

    final result = await pending;
    expect((result as LoginFailure).kind, AuthFailureKind.staleOperation);
    expect(auth.isLoggedIn, isFalse);
  });

  test('logout during submit must not write success metadata', () async {
    final postGate = Completer<void>();
    DioClient.instance.dio.httpClientAdapter = _ChallengeZfAdapter(
      beforePost: () => postGate.future,
    );
    final challenge = await auth.prepareCaptchaChallenge();

    final notifications = <int>[];
    auth.addListener(() => notifications.add(1));

    final pending = auth.submitCaptchaChallenge(
      challengeId: challenge.id,
      username: '2024001',
      password: 'pw',
      captcha: '2468',
    );
    await Future<void>.delayed(Duration.zero);
    await auth.markLoggedOut();
    postGate.complete();

    final result = await pending;
    expect((result as LoginFailure).kind, AuthFailureKind.staleOperation);
    expect(auth.isLoggedIn, isFalse);
    expect(auth.currentStudentId, isNull);
    expect(notifications.length, 1);
  });

  test(
    'global mode change after prepare keeps the challenge on its own mode',
    () async {
      // 后台恢复 / guard 并发切全局模式，不得让用户正在填的验证码作废；
      // 事务按 prepare 时绑定的模式提交，成功后全局模式收敛回该模式。
      final adapter = _ChallengeZfAdapter();
      DioClient.instance.dio.httpClientAdapter = adapter;
      final challenge = await auth.prepareCaptchaChallenge(
        mode: ZhengfangMode.direct,
      );

      auth.setMode(ZhengfangMode.webVpn);
      expect(auth.hasActiveCaptchaChallenge, isTrue);

      final result = await auth.submitCaptchaChallenge(
        challengeId: challenge.id,
        username: '2024001',
        password: 'pw',
        captcha: '2468',
      );
      expect(result, isA<LoginSuccess>());
      expect(adapter.sessionMismatches, 0);
      expect(auth.isLoggedIn, isTrue);
      expect(auth.mode, ZhengfangMode.direct);
    },
  );

  test('automatic challenge lane does not replace the manual one', () async {
    DioClient.instance.dio.httpClientAdapter = _ChallengeZfAdapter();
    final manual = await auth.prepareCaptchaChallenge();

    // 自动恢复在人工登录期间 arm 了自己的 challenge（旧实现单槽会顶掉人工）。
    final automatic = await auth.prepareCaptchaChallenge(automatic: true);
    expect(automatic.id, isNot(manual.id));

    final result = await auth.submitCaptchaChallenge(
      challengeId: manual.id,
      username: '2024001',
      password: 'pw',
      captcha: '2468',
    );
    expect(result, isA<LoginSuccess>());
    expect(auth.currentStudentId, '2024001');
  });

  test('captcha failure html classifies as captchaRejected', () async {
    final adapter = MockHttpClientAdapter();
    var nonce = 0;
    adapter.register('GET', '/jwglxt/xtgl/login_slogin.html', (options) async {
      final n = 'n${nonce++}';
      return ResponseBody.fromString(
        '<html><input type="hidden" id="csrftoken" name="csrftoken" '
        'value="csrf-$n" /></html>',
        200,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>['text/html; charset=utf-8'],
          'set-cookie': <String>['ZF_SESSION=$n; Path=/'],
        },
      );
    });
    adapter.register('GET', '/jwglxt/kaptcha', (options) async {
      return ResponseBody.fromBytes(
        _png,
        200,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>['image/png'],
        },
      );
    });
    adapter.registerJson('GET', '/jwglxt/xtgl/login_getPublicKey.html', {
      'modulus': _modulus,
      'exponent': _exponent,
    });
    adapter.register('POST', '/jwglxt/xtgl/login_slogin.html', (options) async {
      return ResponseBody.fromString(
        '<div id="tips">验证码错误或已过期</div>',
        200,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>['text/html; charset=utf-8'],
        },
      );
    });
    DioClient.instance.dio.httpClientAdapter = adapter;

    final challenge = await auth.prepareCaptchaChallenge();
    final result = await auth.submitCaptchaChallenge(
      challengeId: challenge.id,
      username: '2024001',
      password: 'pw',
      captcha: '0000',
    );
    expect((result as LoginFailure).kind, AuthFailureKind.captchaRejected);
  });

  test('manual login compat consumes only the current challenge', () async {
    DioClient.instance.dio.httpClientAdapter = _ChallengeZfAdapter();

    final noChallenge = await auth.login('2024001', 'pw', '2468');
    expect((noChallenge as LoginFailure).kind, AuthFailureKind.staleOperation);

    await auth.prepareCaptchaChallenge();
    final result = await auth.login('2024001', 'pw', '2468');
    expect(result, isA<LoginSuccess>());
    expect(auth.isLoggedIn, isTrue);
  });

  test(
    'durable epoch is bound at prepare: external revoke makes submit stale',
    () async {
      DioClient.instance.dio.httpClientAdapter = _ChallengeZfAdapter();
      final challenge = await auth.prepareCaptchaChallenge();
      final revisionBefore = auth.sessionRevision;

      await CredentialStore.instance.clearZhengfangSession();
      expect(
        auth.sessionRevision,
        revisionBefore,
        reason: '内存 revision 不变，必须靠 prepare 固定的持久 epoch 拒绝',
      );

      final result = await auth.submitCaptchaChallenge(
        challengeId: challenge.id,
        username: '2024001',
        password: 'pw',
        captcha: '1',
      );
      expect((result as LoginFailure).kind, AuthFailureKind.staleOperation);
      expect(await CredentialStore.instance.loadZhengfangSession(), isNull);
      expect(auth.isLoggedIn, isFalse);
    },
  );

  test('a winning newer session is not revoked by a stale submit', () async {
    DioClient.instance.dio.httpClientAdapter = _ChallengeZfAdapter();
    final challenge = await auth.prepareCaptchaChallenge();

    await CredentialStore.instance.saveZhengfangSession('B');

    final result = await auth.submitCaptchaChallenge(
      challengeId: challenge.id,
      username: 'A',
      password: 'pw',
      captcha: '1',
    );
    expect((result as LoginFailure).kind, AuthFailureKind.staleOperation);
    final envelope = await CredentialStore.instance.readSessionEnvelope(
      CredentialSessionDomain.academic,
    );
    expect(envelope.active, isTrue);
    expect(envelope.account, 'B');
  });

  test('isLoggedIn requires a non-empty student id', () {
    auth.debugSetSession(active: true);
    expect(auth.isLoggedIn, isFalse);

    auth.debugSetSession(active: true, studentId: '2024001');
    expect(auth.isLoggedIn, isTrue);
  });

  test(
    'unknown existing session that survives a reset fails without binding',
    () async {
      final adapter = _existingSessionZfAdapter();
      DioClient.instance.dio.httpClientAdapter = adapter;

      await expectLater(
        auth.prepareCaptchaChallenge(),
        throwsA(isA<CaptchaException>()),
      );
      // 只重置一次：两次登录页请求，不循环。
      expect(
        adapter.requestLog
            .where((r) => r == 'GET /jwglxt/xtgl/login_slogin.html')
            .length,
        2,
      );
      expect(auth.hasActiveCaptchaChallenge, isFalse);
      expect(auth.isLoggedIn, isFalse);
      expect(auth.currentStudentId, isNull);
    },
  );

  test(
    'stale direct session without trusted identity is reset and can log in',
    () async {
      // 共享 jar 里残留服务端仍有效的会话：登录页只会跳首页。
      await DioClient.instance.zhengfangCookieJar.saveFromResponse(
        Uri.parse('https://jwzx.zjxu.edu.cn/jwglxt/'),
        [Cookie('ZF_SESSION', 'stale')..path = '/'],
      );
      final adapter = _ChallengeZfAdapter();
      adapter.register('GET', '/jwglxt/xtgl/login_slogin.html', (
        options,
      ) async {
        if (_cookieHeader(options).contains('ZF_SESSION=stale')) {
          return ResponseBody.fromString(
            '',
            302,
            headers: <String, List<String>>{
              'location': <String>['/jwglxt/xtgl/index_initMenu.html?jsdm=xs'],
            },
          );
        }
        return ResponseBody.fromString(
          '<html><input type="hidden" id="csrftoken" name="csrftoken" '
          'value="csrf-fresh" /></html>',
          200,
          headers: <String, List<String>>{
            Headers.contentTypeHeader: <String>['text/html; charset=utf-8'],
            'set-cookie': <String>['ZF_SESSION=fresh; Path=/'],
          },
        );
      });
      DioClient.instance.dio.httpClientAdapter = adapter;

      final challenge = await auth.prepareCaptchaChallenge();
      final result = await auth.submitCaptchaChallenge(
        challengeId: challenge.id,
        username: '2024001',
        password: 'pw',
        captcha: '2468',
      );

      expect(result, isA<LoginSuccess>());
      expect(adapter.sessionMismatches, 0);
      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentStudentId, '2024001');
    },
  );

  test(
    'existing session short-circuits only for trusted same account',
    () async {
      auth.debugSetSession(active: true, studentId: '2024001');
      DioClient.instance.dio.httpClientAdapter = _existingSessionZfAdapter();
      final challenge = await auth.prepareCaptchaChallenge();

      final result = await auth.submitCaptchaChallenge(
        challengeId: challenge.id,
        username: '2024001',
        password: 'pw',
        captcha: '1',
      );
      expect(result, isA<LoginSuccess>());
      expect(auth.currentStudentId, '2024001');
      expect(auth.isLoggedIn, isTrue);
    },
  );

  test(
    'existing session does not short-circuit a different username',
    () async {
      auth.debugSetSession(active: true, studentId: 'A');
      DioClient.instance.dio.httpClientAdapter = _existingSessionZfAdapter();
      final challenge = await auth.prepareCaptchaChallenge();

      final result = await auth.submitCaptchaChallenge(
        challengeId: challenge.id,
        username: 'B',
        password: 'pw',
        captcha: '1',
      );
      expect((result as LoginFailure).kind, AuthFailureKind.protocolChanged);
      expect(auth.currentStudentId, 'A');
    },
  );

  // ── 自动恢复：真实 challenge 提交 → typed ticket commit → runAutomatic ──

  Future<void> enableAcademicOptIn() => AuthRecoveryStateStore.instance.enable(
    AuthRecoveryDomain.academic,
    account: '2024001',
    credentialRevision: 0,
  );

  test(
    'automatic recovery commits once through the real challenge submit',
    () async {
      final adapter = _ChallengeZfAdapter();
      DioClient.instance.dio.httpClientAdapter = adapter;
      await enableAcademicOptIn();
      final epochBefore = await AuthSessionPersistence.instance.readEpoch(
        CredentialSessionDomain.academic,
      );

      final outcome = await AuthOperationCoordinator.instance
          .runAutomatic<LoginResult>(
            domain: AuthRecoveryDomain.academic,
            account: '2024001',
            exchange: (ticket, token) async {
              final challenge = await auth.prepareCaptchaChallenge(
                cancelToken: token,
              );
              return auth.submitCaptchaChallenge(
                challengeId: challenge.id,
                username: '2024001',
                password: 'pw',
                captcha: '2468',
                cancelToken: token,
                recoveryTicket: ticket,
              );
            },
            receiptOf: (value) => value is LoginSuccess ? value.receipt : null,
          );

      expect(outcome.decision, AuthRecoveryDecision.committed);
      expect(outcome.didCommit, isTrue);
      expect(outcome.receipt, isNotNull);
      expect(outcome.receipt!.account, '2024001');
      expect(outcome.receipt!.epoch, epochBefore + 1);
      expect(adapter.loginPosts, 1, reason: '真实 challenge 只提交一次');
      expect(adapter.sessionMismatches, 0);

      final envelope = await CredentialStore.instance.readSessionEnvelope(
        CredentialSessionDomain.academic,
      );
      expect(envelope.active, isTrue);
      expect(envelope.account, '2024001');
      expect(
        envelope.epoch,
        epochBefore + 1,
        reason: '唯一提交点只 merge/推进 epoch 一次',
      );
      expect(auth.isLoggedIn, isTrue);
      final record = await AuthRecoveryStateStore.instance.read(
        AuthRecoveryDomain.academic,
      );
      expect(record.activeAttempt, isNull);
      expect(record.manualHoldUntil, isNull);
    },
  );

  test(
    'opt-in disabled before submit never merges the academic session',
    () async {
      final adapter = _ChallengeZfAdapter();
      DioClient.instance.dio.httpClientAdapter = adapter;
      await enableAcademicOptIn();
      final epochBefore = await AuthSessionPersistence.instance.readEpoch(
        CredentialSessionDomain.academic,
      );

      final outcome = await AuthOperationCoordinator.instance
          .runAutomatic<LoginResult>(
            domain: AuthRecoveryDomain.academic,
            account: '2024001',
            exchange: (ticket, token) async {
              final challenge = await auth.prepareCaptchaChallenge(
                cancelToken: token,
              );
              await AuthRecoveryStateStore.instance.disable(
                AuthRecoveryDomain.academic,
              );
              return auth.submitCaptchaChallenge(
                challengeId: challenge.id,
                username: '2024001',
                password: 'pw',
                captcha: '2468',
                cancelToken: token,
                recoveryTicket: ticket,
              );
            },
            receiptOf: (value) => value is LoginSuccess ? value.receipt : null,
          );

      expect(outcome.didCommit, isFalse);
      expect(
        (await CredentialStore.instance.readSessionEnvelope(
          CredentialSessionDomain.academic,
        )).active,
        isFalse,
      );
      expect(
        await AuthSessionPersistence.instance.readEpoch(
          CredentialSessionDomain.academic,
        ),
        epochBefore,
      );
      expect(auth.isLoggedIn, isFalse);
    },
  );

  // ── P1：成功提交的同账号重登必须推进 revision 并通知页面 ──

  test('active A 成功再提交同账号（不先 inactive）：revision 前进并通知页面', () async {
    DioClient.instance.dio.httpClientAdapter = _ChallengeZfAdapter();
    auth.debugSetSession(active: true, studentId: '2024001');
    final revisionBefore = auth.sessionRevision;
    var notifications = 0;
    void listener() => notifications++;
    auth.addListener(listener);
    addTearDown(() => auth.removeListener(listener));

    final challenge = await auth.prepareCaptchaChallenge();
    final result = await auth.submitCaptchaChallenge(
      challengeId: challenge.id,
      username: '2024001',
      password: 'pw',
      captcha: '1',
    );

    expect(result, isA<LoginSuccess>());
    expect(auth.isLoggedIn, isTrue);
    expect(auth.currentStudentId, '2024001');
    expect(
      auth.sessionRevision,
      greaterThan(revisionBefore),
      reason: '同账号重登成功必须推进 revision，使旧在途结果失效',
    );
    expect(notifications, greaterThan(0), reason: '成功提交必须通知页面');
  });

  test('同账号真实重登推进 revision 后，旧在途提交被丢弃且不撤销新会话', () async {
    final firstPostGate = Completer<void>();
    var postCount = 0;
    final adapter = _ChallengeZfAdapter(
      beforePost: () async {
        postCount++;
        if (postCount == 1) await firstPostGate.future;
      },
    );
    DioClient.instance.dio.httpClientAdapter = adapter;
    auth.debugSetSession(active: true, studentId: '2024001');

    final first = await auth.prepareCaptchaChallenge();
    final pending = auth.submitCaptchaChallenge(
      challengeId: first.id,
      username: '2024001',
      password: 'pw',
      captcha: '1',
    );
    await Future<void>.delayed(Duration.zero);

    // 同账号真实重登：不先 inactive，直接成功提交一个新会话。
    final second = await auth.prepareCaptchaChallenge();
    final relogin = await auth.submitCaptchaChallenge(
      challengeId: second.id,
      username: '2024001',
      password: 'pw',
      captcha: '2',
    );
    expect(relogin, isA<LoginSuccess>());
    final revisionAfterRelogin = auth.sessionRevision;

    firstPostGate.complete();
    final result = await pending;
    expect((result as LoginFailure).kind, AuthFailureKind.staleOperation);
    expect(auth.isLoggedIn, isTrue);
    expect(auth.currentStudentId, '2024001');
    expect(
      auth.sessionRevision,
      revisionAfterRelogin,
      reason: '旧在途提交不得撤销或改写新会话',
    );
  });

  test('revokeSessionIfCurrent 仅在 revision+account+epoch 全匹配时条件撤销', () async {
    auth.debugSetSession(active: true, studentId: 'A');
    final revision = auth.sessionRevision;
    final receipt = await AuthSessionPersistence.instance.commit(
      CredentialSessionDomain.academic,
      account: 'A',
      expectedEpoch: 0,
    );
    expect(receipt, isNotNull);

    expect(
      await auth.revokeSessionIfCurrent(
        revision: revision,
        account: 'B',
        expectedEpoch: receipt!.epoch,
      ),
      isFalse,
      reason: '账号不匹配不得撤销',
    );
    expect(auth.isLoggedIn, isTrue);

    expect(
      await auth.revokeSessionIfCurrent(
        revision: revision - 1,
        account: 'A',
        expectedEpoch: receipt.epoch,
      ),
      isFalse,
      reason: 'revision 不匹配不得撤销',
    );
    expect(auth.isLoggedIn, isTrue);

    expect(
      await auth.revokeSessionIfCurrent(
        revision: revision,
        account: 'A',
        expectedEpoch: receipt.epoch - 1,
      ),
      isFalse,
      reason: 'epoch 不匹配不得撤销',
    );
    expect(auth.isLoggedIn, isTrue);
    expect(
      (await CredentialStore.instance.readSessionEnvelope(
        CredentialSessionDomain.academic,
      )).active,
      isTrue,
    );

    expect(
      await auth.revokeSessionIfCurrent(
        revision: revision,
        account: 'A',
        expectedEpoch: receipt.epoch,
      ),
      isTrue,
    );
    expect(auth.isLoggedIn, isFalse);
    expect(
      (await CredentialStore.instance.readSessionEnvelope(
        CredentialSessionDomain.academic,
      )).active,
      isFalse,
    );
  });

  test('同账号重登推进 epoch：旧撤销 no-op，内存与 disk envelope 保留', () async {
    auth.debugSetSession(active: true, studentId: 'A');
    final revision = auth.sessionRevision;
    final stale = await AuthSessionPersistence.instance.commit(
      CredentialSessionDomain.academic,
      account: 'A',
      expectedEpoch: 0,
    );
    final newer = await AuthSessionPersistence.instance.commit(
      CredentialSessionDomain.academic,
      account: 'A',
      expectedEpoch: stale!.epoch,
    );
    expect(newer, isNotNull);

    final revoked = await auth.revokeSessionIfCurrent(
      revision: revision,
      account: 'A',
      expectedEpoch: stale.epoch,
    );
    expect(revoked, isFalse);
    expect(auth.isLoggedIn, isTrue, reason: '内存 A 不得被误清');
    final envelope = await CredentialStore.instance.readSessionEnvelope(
      CredentialSessionDomain.academic,
    );
    expect(envelope.active, isTrue);
    expect(envelope.account, 'A');
    expect(envelope.epoch, newer!.epoch);
  });

  test('跨 isolate 换号 B：旧撤销 no-op，B 的 disk envelope 保留', () async {
    auth.debugSetSession(active: true, studentId: 'A');
    final revision = auth.sessionRevision;
    final stale = await AuthSessionPersistence.instance.commit(
      CredentialSessionDomain.academic,
      account: 'A',
      expectedEpoch: 0,
    );
    // 模拟跨 isolate B 提交（本 isolate 内存仍是 A）。
    final bReceipt = await AuthSessionPersistence.instance.commit(
      CredentialSessionDomain.academic,
      account: 'B',
      expectedEpoch: stale!.epoch,
    );
    expect(bReceipt, isNotNull);

    final revoked = await auth.revokeSessionIfCurrent(
      revision: revision,
      account: 'A',
      expectedEpoch: stale.epoch,
    );
    expect(revoked, isFalse, reason: '不得撤销属于别的账号的持久会话');
    final envelope = await CredentialStore.instance.readSessionEnvelope(
      CredentialSessionDomain.academic,
    );
    expect(envelope.active, isTrue);
    expect(envelope.account, 'B');
  });

  test('无可信 epoch：revokeExpiredSessionIfCurrent 只条件清旧内存，不持久撤销', () async {
    auth.debugSetSession(active: true, studentId: 'A');
    final revision = auth.sessionRevision;
    final committed = await AuthSessionPersistence.instance.commit(
      CredentialSessionDomain.academic,
      account: 'A',
      expectedEpoch: 0,
    );
    expect(committed, isNotNull);

    final revoked = await auth.revokeExpiredSessionIfCurrent(
      revision: revision,
      account: 'A',
      expectedEpoch: -1,
    );
    expect(revoked, isFalse);
    expect(auth.isLoggedIn, isFalse, reason: '无可信 epoch 时至多条件清旧内存');
    final envelope = await CredentialStore.instance.readSessionEnvelope(
      CredentialSessionDomain.academic,
    );
    expect(envelope.active, isTrue, reason: '绝不无条件持久 revoke');
    expect(envelope.account, 'A');
  });

  test('无账号：revokeExpiredSessionIfCurrent 不持久撤销，也不误清当前会话', () async {
    auth.debugSetSession(active: true, studentId: 'A');
    final revision = auth.sessionRevision;
    final committed = await AuthSessionPersistence.instance.commit(
      CredentialSessionDomain.academic,
      account: 'A',
      expectedEpoch: 0,
    );
    expect(committed, isNotNull);

    final revoked = await auth.revokeExpiredSessionIfCurrent(
      revision: revision,
      account: null,
      expectedEpoch: committed!.epoch,
    );
    expect(revoked, isFalse);
    // account null 与当前 A 不符：不得误清。
    expect(auth.isLoggedIn, isTrue);
    expect(
      (await CredentialStore.instance.readSessionEnvelope(
        CredentialSessionDomain.academic,
      )).active,
      isTrue,
    );
  });

  test('prepare 期间切号：WebVPN 网关失效响应不登出新会话', () async {
    final gate = Completer<void>();
    final adapter = MockHttpClientAdapter()
      ..register('GET', '/jwglxt/xtgl/login_slogin.html', (options) async {
        await gate.future;
        return ResponseBody.fromString(
          '',
          302,
          headers: <String, List<String>>{
            'location': <String>['https://webvpn.zjxu.edu.cn/login'],
          },
        );
      });
    DioClient.instance.dio.httpClientAdapter = adapter;
    auth.debugSetSession(active: true, studentId: 'A');

    final pending = auth.prepareCaptchaChallenge();
    await Future<void>.delayed(Duration.zero);
    auth.debugSetSession(active: true, studentId: 'B');
    gate.complete();

    await expectLater(pending, throwsA(isA<CaptchaException>()));
    expect(auth.isLoggedIn, isTrue);
    expect(auth.currentStudentId, 'B');
  });

  test('跨线路切号 B：清除直连教务 Cookie 且保留 WebVPN 网关票据', () async {
    final directAdapter = _ChallengeZfAdapter();
    DioClient.instance.dio.httpClientAdapter = directAdapter;
    final chA = await auth.prepareCaptchaChallenge(mode: ZhengfangMode.direct);
    final resA = await auth.submitCaptchaChallenge(
      challengeId: chA.id,
      username: 'A',
      password: 'pw',
      captcha: '2468',
    );
    expect(resA, isA<LoginSuccess>());
    final directUri = Uri.parse('https://jwzx.zjxu.edu.cn/jwglxt/');
    expect(
      await DioClient.instance.zhengfangCookieJar.loadForRequest(directUri),
      isNotEmpty,
    );

    // 切到 WebVPN 并以 B 登录；预先写入网关票据 + 旧 WebVPN 教务 Cookie。
    final webVpnGatewayUri = Uri.parse('https://webvpn.zjxu.edu.cn/');
    await DioClient.instance.unifiedAuthCookieJar.saveFromResponse(
      webVpnGatewayUri,
      [Cookie('wengine_vpn_ticket', 'gw-ticket')..path = '/'],
    );
    const webVpnPrefix =
        '/https/77726476706e69737468656265737421fae05b84692a62486b468ca88d1b203b';
    final webVpnAdapter = _ChallengeZfAdapter(pathPrefix: webVpnPrefix);
    DioClient.instance.unifiedAuthDio.httpClientAdapter = webVpnAdapter;
    final chB = await auth.prepareCaptchaChallenge(mode: ZhengfangMode.webVpn);
    final resB = await auth.submitCaptchaChallenge(
      challengeId: chB.id,
      username: 'B',
      password: 'pw',
      captcha: '2468',
    );
    expect(resB, isA<LoginSuccess>());
    expect(auth.currentStudentId, 'B');
    expect(
      await DioClient.instance.zhengfangCookieJar.loadForRequest(directUri),
      isEmpty,
      reason: '切号 B 后直连教务 Cookie 必须已清理',
    );
    final gwCookies = await DioClient.instance.unifiedAuthCookieJar
        .loadForRequest(webVpnGatewayUri);
    expect(
      gwCookies.any((c) => c.name == 'wengine_vpn_ticket'),
      isTrue,
      reason: 'WebVPN 网关票据不得被误删',
    );
  });
}

/// 访问登录入口却重定向到首页的适配器：用于验证未知会话不得绑定输入账号。
MockHttpClientAdapter _existingSessionZfAdapter() {
  return MockHttpClientAdapter()
    ..register('GET', '/jwglxt/xtgl/login_slogin.html', (options) async {
      return ResponseBody.fromString(
        '',
        302,
        headers: <String, List<String>>{
          'location': <String>['/jwglxt/xtgl/index_initMenu.html?jsdm=xs'],
        },
      );
    })
    ..register('GET', '/jwglxt/kaptcha', (options) async {
      return ResponseBody.fromBytes(
        _png,
        200,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>['image/png'],
        },
      );
    });
}
