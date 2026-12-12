import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/auth/auth_session_persistence.dart';
import 'package:jxu_campus_hub/core/auth/connect_mode_resolver.dart';
import 'package:jxu_campus_hub/core/auth/cas_routed_access.dart';
import 'package:jxu_campus_hub/core/auth/unified_auth.dart';
import 'package:jxu_campus_hub/core/network/dio_client.dart';
import 'package:jxu_campus_hub/core/network/webvpn_compat.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jxu_campus_hub/core/auth/credential_store.dart';
import 'package:jxu_campus_hub/core/auth/isolated_auth_session.dart';
import 'package:jxu_campus_hub/core/network/android_direct_http_adapter.dart';
import 'package:jxu_campus_hub/core/network/campus_network_controller.dart';
import 'package:jxu_campus_hub/core/network/campus_query_operation.dart';
import 'package:jxu_campus_hub/core/network/network_epoch.dart';
import 'package:jxu_campus_hub/core/network/shared_persist_cookie_jar.dart';

import '../../helpers/mock_http_client_adapter.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final network = CampusNetworkController.instance;
  const channel = MethodChannel(CampusNetworkController.channelName);
  final origin = Uri.https('jwzx.zjxu.edu.cn', '/login');

  void publish(int generation) => network.debugApplySnapshot(
    CampusNetworkSnapshot.fromMap({
      'generation': generation,
      'hasPhysicalNetwork': true,
      'transportType': generation.isOdd ? 'wifi' : 'cellular',
    }),
    notifyRateLimiter: false,
  );

  setUp(() {
    CampusQueryOperation.debugReset();
    network.debugIsAndroidOverride = true;
    publish(3);
  });
  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    ConnectModeResolver.instance.debugReset();
    network.debugReset();
  });

  test(
    'native refusal retires old work before a usable snapshot arrives',
    () async {
      final old = network.epoch;
      final dio = Dio()
        ..httpClientAdapter = AndroidDirectHttpAdapter(
          forceNativeChannelOnTests: true,
          channelInvoker: (_, _) async => throw PlatformException(
            code: 'generation_changed',
            details: {'generation': 4, 'attemptedGeneration': 3},
          ),
        );
      addTearDown(dio.close);
      await expectLater(
        dio.getUri<void>(origin),
        throwsA(
          predicate<Object>(
            (error) => NetworkEpochChanged.from(error)?.observed == 4,
          ),
        ),
      );
      expect(old.isCurrent, isFalse);
      expect(network.snapshot.value?.generation, isNot(4));
      final next = network.usableAfter(old, const Duration(seconds: 1));
      publish(4);
      expect((await next)?.id, 4);
    },
  );

  test(
    'production route probe uses the campus channel and keeps 302',
    () async {
      final sent = <Uri>[];
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        final args = call.arguments as Map;
        expect(call.method, 'send');
        expect(args['expectedGeneration'], 3);
        final uri = Uri.parse(args['url'] as String);
        sent.add(uri);
        return {
          'statusCode': 302,
          'networkGeneration': 3,
          'headers': {
            'location': ['https://webvpn.zjxu.edu.cn/login'],
          },
          'body': Uint8List(0),
        };
      });
      final verdict = await HttpOverrides.runZoned(
        () => ConnectModeResolver.instance.probeDirect(origin),
        createHttpClient: (_) => throw StateError('system route intercepted'),
      );
      expect(verdict, RouteVerdict.webVpnRedirected);
      expect(sent, [origin]);
    },
  );

  test(
    'WebVPN managed route propagates a native-first generation change',
    () async {
      SharedPreferences.setMockInitialValues({});
      final client = DioClient.instance;
      addTearDown(client.debugReset);
      client.debugCookieDirectoryPathProvider = (_) async => 'fixture';
      client.debugUseMemoryCookieStorage = true;
      final auth = UnifiedAuthService.instance;
      auth.debugSetSession(active: true, account: 'fixture');
      addTearDown(auth.debugReset);
      CasRoutedAccess.debugGatewayEnsurer = (_, _) =>
          throw StateError('must not authenticate');
      addTearDown(() => CasRoutedAccess.debugGatewayEnsurer = null);
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'cancel') return true;
        expect(call.method, 'send');
        throw PlatformException(
          code: 'generation_changed',
          details: {'attemptedGeneration': 3, 'generation': 4},
        );
      });
      await expectLater(
        WebVpnCompat.instance.ensureGatewaySessionResult(
          targetUrl: origin.toString(),
          syncWebViewCookies: false,
        ),
        throwsA(isA<NetworkEpochChanged>()),
      );
      expect(auth.isLoggedIn, isTrue);
      expect(network.snapshot.value, isNull);
    },
  );

  for (final retire in [true, false]) {
    test(
      'session publication is fenced by ${retire ? 'retirement' : 'cancellation'}',
      () async {
        final dir = await Directory.systemTemp.createTemp('campus-auth-fence');
        addTearDown(() => dir.delete(recursive: true));
        AuthSessionPersistence open() => AuthSessionPersistence.debugNew(
          backend: _LegacyEnvelope(),
          directoryProvider: () async => dir,
        );
        final store = open();
        final target = SharedPersistCookieJar(
          '${dir.path}/jar',
          sessions: store,
        );
        await target.saveFromResponse(origin, [
          Cookie('sid', 'old')..path = '/',
        ]);
        final fixture = MockHttpClientAdapter()
          ..register(
            'GET',
            '/login',
            (_) async => ResponseBody.fromString(
              '',
              200,
              headers: {
                'set-cookie': ['sid=new; Path=/'],
              },
            ),
          );
        final template = Dio()..httpClientAdapter = fixture;
        addTearDown(template.close);
        final staged = await IsolatedAuthSession.create(
          sourceJar: target,
          seedUris: [origin],
          template: template,
        );
        await staged.send<void>(
          label: 'fixture',
          request: (dio, token) => dio.getUri<void>(origin, cancelToken: token),
        );
        final ready = Completer<void>();
        final release = Completer<void>();
        final token = CancelToken();
        store.debugBeforePublish = () async {
          ready.complete();
          await release.future;
        };
        final commit = store.commitWithIsolatedSession(
          CredentialSessionDomain.academic,
          account: 'updated',
          expectedEpoch: 1,
          session: staged,
          target: target,
          cancelToken: token,
        );
        final rejected = expectLater(
          commit,
          throwsA(retire ? isA<NetworkEpochChanged>() : isA<DioException>()),
        );
        await ready.future;
        if (retire) {
          publish(4);
        } else {
          token.cancel('fixture');
        }
        release.complete();
        await rejected;
        final fresh = open();
        final reader = SharedPersistCookieJar(
          '${dir.path}/jar',
          sessions: fresh,
        );
        expect((await reader.loadForRequest(origin)).single.value, 'old');
        expect(
          (await fresh.read(CredentialSessionDomain.academic)).account,
          'fixture',
        );
      },
    );
  }

  testWidgets(
    'external cancellation interrupts a pending network replacement',
    (tester) async {
      final token = CancelToken();
      var attempts = 0;
      network.debugChannelInvoker = (_, _) => Completer<Object?>().future;
      final result = CampusQueryOperation.read<void>(
        () async {
          attempts++;
          network.observeNativeGeneration(4);
          NetworkEpoch.scoped!.check();
        },
        clock: tester.binding.clock.now,
        cancelToken: token,
      );
      final rejected = expectLater(
        result,
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.cancel,
          ),
        ),
      );
      await tester.pump();
      token.cancel('fixture');
      await tester.pump();
      await rejected;
      publish(4);
      await tester.pump();
      expect(attempts, 1);
    },
  );

  test(
    'envelope write failure leaves the previously committed cookie',
    () async {
      final dir = await Directory.systemTemp.createTemp('campus-auth-rollback');
      addTearDown(() => dir.delete(recursive: true));
      final sessions = AuthSessionPersistence.debugNew(
        backend: _LegacyEnvelope(),
        directoryProvider: () async => dir,
      );
      final jar = SharedPersistCookieJar(
        '${dir.path}/jar/',
        sessions: sessions,
      );
      await jar.saveFromResponse(origin, [Cookie('sid', 'old')..path = '/']);
      final template = Dio()
        ..httpClientAdapter = (MockHttpClientAdapter()
          ..register(
            'GET',
            '/login',
            (_) async => ResponseBody.fromString(
              '',
              200,
              headers: {
                'set-cookie': ['sid=new; Path=/'],
              },
            ),
          ));
      addTearDown(template.close);
      final isolated = await IsolatedAuthSession.create(
        sourceJar: jar,
        seedUris: [origin],
        template: template,
      );
      await isolated.send<void>(
        label: 'fixture',
        request: (dio, token) => dio.getUri<void>(origin, cancelToken: token),
      );
      sessions.debugBeforePublish = () async {
        throw const FileSystemException('injected disk failure');
      };
      await expectLater(
        sessions.commitWithIsolatedSession(
          CredentialSessionDomain.academic,
          account: 'fixture',
          expectedEpoch: 1,
          session: isolated,
          target: jar,
        ),
        throwsA(isA<FileSystemException>()),
      );
      final restarted = SharedPersistCookieJar(
        '${dir.path}/jar/',
        sessions: sessions,
      );
      expect((await restarted.loadForRequest(origin)).single.value, 'old');
    },
  );

  testWidgets('missing Android channel ends replacement wait immediately', (
    tester,
  ) async {
    network.debugChannelInvoker = (_, _) async =>
        throw MissingPluginException();
    var settled = false;
    final run =
        CampusQueryOperation.read<void>(() async {
          network.observeNativeGeneration(4);
          NetworkEpoch.scoped!.check();
        }, clock: tester.binding.clock.now).then<void>(
          (_) {},
          onError: (Object error) {
            settled = error is NetworkEpochChanged;
          },
        );
    await tester.pump();
    final settledImmediately = settled;
    await tester.pump(const Duration(seconds: 25));
    await run;
    expect(settledImmediately, isTrue);
  });

  test(
    'recovery sees only the committed image after a process exits',
    () async {
      const crashDirectory = 'JXU_TEST_SESSION_CRASH_DIRECTORY';
      const label =
          'recovery sees only the committed image after a process exits';
      const domain = CredentialSessionDomain.academic;
      final childDirectory = Platform.environment[crashDirectory];
      AuthSessionPersistence open(Directory dir) =>
          AuthSessionPersistence.debugNew(
            backend: _LegacyEnvelope(),
            directoryProvider: () async => dir,
          )..debugForceFileLock = true;
      if (childDirectory != null) {
        final store = open(Directory(childDirectory));
        SharedPersistCookieJar('$childDirectory/jar', sessions: store);
        store.debugBeforePublish = () async => exit(42);
        await store.commit(domain, account: 'staged', expectedEpoch: 1);
        fail('child must terminate before publication');
      }
      final dir = await Directory.systemTemp.createTemp('campus-session-crash');
      addTearDown(() => dir.delete(recursive: true));
      final store = open(dir);
      final jar = SharedPersistCookieJar('${dir.path}/jar', sessions: store);
      await jar.saveFromResponse(origin, [
        Cookie('sid', 'committed')..path = '/',
      ]);
      final flutterRoot = Platform.environment['FLUTTER_ROOT'];
      final command = flutterRoot == null
          ? 'flutter'
          : '$flutterRoot/bin/flutter${Platform.isWindows ? '.bat' : ''}';
      final crashed = await Process.run(
        command,
        [
          'test',
          '--no-pub',
          '--no-test-assets',
          '--reporter',
          'expanded',
          '--plain-name',
          label,
          'test/core/network/neon_audit_regression_test.dart',
        ],
        environment: {crashDirectory: dir.path},
        runInShell: Platform.isWindows,
      );
      expect(
        crashed.exitCode,
        isNonZero,
        reason: '${crashed.stdout} ${crashed.stderr}',
      );
      final orphan = (await dir.list().toList()).whereType<File>().where(
        (file) => file.path.endsWith('.tmp'),
      );
      expect(orphan, hasLength(1));
      final restarted = open(dir);
      final recovered = SharedPersistCookieJar(
        '${dir.path}/jar',
        sessions: restarted,
      );
      expect((await restarted.read(domain)).account, 'fixture');
      // Simulate the lock recovery window without a wall-clock minute in CI.
      for (final file in (await dir.list().toList()).whereType<File>()) {
        if (file.path.endsWith('.lock')) {
          await file.setLastModified(
            DateTime.now().subtract(const Duration(minutes: 2)),
          );
        }
      }
      expect(
        (await recovered.loadForRequest(origin)).single.value,
        'committed',
      );
      expect(
        await restarted.commit(
          domain,
          account: 'after-restart',
          expectedEpoch: 1,
        ),
        isNotNull,
      );
      expect((await restarted.read(domain)).account, 'after-restart');
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets(
    'non Android query does not wait 25 seconds for native snapshot',
    (tester) async {
      network.debugReset();
      network.debugIsAndroidOverride = false;
      var settled = false;
      final result = CampusQueryOperation.read<void>(() async {
        throw const NetworkEpochChanged(attempted: 0, observed: 1);
      }, clock: tester.binding.clock.now);
      final checking = result.then<void>(
        (_) {},
        onError: (Object error) {
          settled = error is NetworkEpochChanged;
        },
      );
      await tester.pump();
      final settledImmediately = settled;
      await tester.pump(const Duration(seconds: 25));
      await checking;
      expect(settledImmediately, isTrue);
    },
  );
}

class _LegacyEnvelope implements AuthSessionEnvelopeBackend {
  @override
  Future<CredentialSessionEnvelope> read(
    CredentialSessionDomain domain,
  ) async => const CredentialSessionEnvelope(
    account: 'fixture',
    active: true,
    epoch: 1,
  );

  @override
  Future<void> write(
    CredentialSessionDomain domain,
    CredentialSessionEnvelope envelope,
  ) async {
    throw const FileSystemException('injected disk failure');
  }
}
