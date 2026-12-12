import 'dart:async';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/auth/cas_auth_broker.dart';
import 'package:jxu_campus_hub/core/auth/isolated_auth_session.dart';
import 'package:jxu_campus_hub/core/network/android_direct_http_adapter.dart';
import 'package:jxu_campus_hub/core/network/campus_epoch_interceptor.dart';
import 'package:jxu_campus_hub/core/network/campus_network_controller.dart';
import 'package:jxu_campus_hub/core/network/campus_network_diagnostics.dart';
import 'package:jxu_campus_hub/core/network/campus_query_operation.dart';
import 'package:jxu_campus_hub/core/network/cookie_interceptor.dart';
import 'package:jxu_campus_hub/core/network/network_epoch.dart';
import 'package:jxu_campus_hub/core/network/route_failure.dart';

import '../../helpers/mock_http_client_adapter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'native generation_changed is not a Dio route connection failure',
    () async {
      addTearDown(CampusNetworkController.instance.debugReset);
      final dio = Dio()
        ..httpClientAdapter = AndroidDirectHttpAdapter(
          forceNativeChannelOnTests: true,
          channelInvoker: (_, _) async => throw PlatformException(
            code: 'generation_changed',
            details: {'generation': 4, 'requestHeadersStarted': true},
          ),
        );
      addTearDown(dio.close);
      await expectLater(
        dio.get<Object?>('https://jwzx.zjxu.edu.cn/'),
        throwsA(
          isA<DioException>().having(
            isRouteConnectionFailure,
            'connection failure',
            false,
          ),
        ),
      );
    },
  );

  test(
    'diagnostic error export preserves code and excludes dynamic details',
    () async {
      final report = await CampusNetworkDiagnostics.instance.run(
        isAndroidOverride: true,
        diagnosticsRunner: () async => throw PlatformException(
          code: 'generation_changed',
          message: 'ticket=secret',
          details: {'generation': 4, 'token': 'secret'},
        ),
      );
      final text = report.formatReport();
      expect(text, contains('generation_changed'));
      expect(text, contains('4'));
      expect(text, isNot(contains('secret')));
    },
  );

  test(
    'a late native snapshot cannot be returned as the current network',
    () async {
      final controller = CampusNetworkController.instance;
      addTearDown(controller.debugReset);
      controller.debugIsAndroidOverride = true;
      final old = Completer<Object?>();
      var reads = 0;
      controller.debugChannelInvoker = (_, _) =>
          ++reads == 1 ? old.future : Future.value({'generation': 4});
      final pending = controller.refreshSnapshot();
      expect((await controller.refreshSnapshot())?.generation, 4);
      old.complete({'generation': 3});
      expect((await pending)?.generation, 4);
    },
  );

  final controller = CampusNetworkController.instance;
  void network(int id, String transport) {
    controller.debugApplySnapshot(
      CampusNetworkSnapshot.fromMap({
        'generation': id,
        'hasPhysicalNetwork': transport != 'none',
        'transportType': transport,
      }),
      notifyRateLimiter: false,
    );
  }

  for (final directions in [('wifi', 'cellular'), ('cellular', 'wifi')]) {
    test(
      'read-only POST recovers once from ${directions.$1} to ${directions.$2}',
      () async {
        addTearDown(controller.debugReset);
        CampusQueryOperation.debugReset();
        network(3, directions.$1);
        final registered = Completer<void>();
        final oldReply = Completer<Object?>();
        final attempts = <int>[];
        final dio = Dio()
          ..httpClientAdapter = AndroidDirectHttpAdapter(
            forceNativeChannelOnTests: true,
            channelInvoker: (method, args) async {
              expect(method, 'send');
              final arguments = args! as Map;
              expect(arguments['method'], 'POST');
              final epoch = arguments['expectedGeneration'] as int;
              attempts.add(epoch);
              if (epoch == 3) {
                registered.complete();
                return oldReply.future;
              }
              return {'statusCode': 200, 'networkGeneration': epoch};
            },
          );
        dio.interceptors.add(buildCampusEpochInterceptor());
        addTearDown(dio.close);
        final query = CampusQueryOperation.read(
          () => dio.post<Object?>(
            'https://jwzx.zjxu.edu.cn/read',
            data: {'p': 1},
          ),
        );
        await registered.future;
        network(4, directions.$2);
        oldReply.completeError(
          PlatformException(
            code: 'generation_changed',
            details: {'generation': 4, 'requestHeadersStarted': true},
          ),
        );
        expect((await query).statusCode, 200);
        expect(attempts, [3, 4]);
      },
    );
  }

  test(
    'rapid switches use a single replay and reject a second retired result',
    () async {
      addTearDown(controller.debugReset);
      CampusQueryOperation.debugReset();
      network(10, 'wifi');
      final attempted = <int>[];
      final result = CampusQueryOperation.read(() async {
        final current = NetworkEpoch.scoped!;
        attempted.add(current.id);
        if (current.id == 10) {
          network(11, 'none');
          network(12, 'cellular');
        } else {
          network(13, 'wifi');
        }
        return 'old payload';
      });
      await expectLater(
        result,
        throwsA(
          isA<NetworkEpochChanged>()
              .having((e) => e.attempted, 'attempted', 12)
              .having((e) => e.observed, 'observed', 13),
        ),
      );
      expect(attempted, [10, 12]);
    },
  );

  testWidgets('offline replacement uses the original virtual deadline', (
    tester,
  ) async {
    addTearDown(controller.debugReset);
    CampusQueryOperation.debugReset();
    network(15, 'cellular');
    final clockStart = tester.binding.clock.now();
    var executions = 0;
    final result = CampusQueryOperation.read(() async {
      executions++;
      network(16, 'none');
      return 1;
    }, clock: tester.binding.clock.now);
    final checked = expectLater(result, throwsA(isA<TimeoutException>()));
    await tester.pump(const Duration(seconds: 24));
    expect(executions, 1);
    await tester.pump(const Duration(seconds: 1));
    await checked;
    expect(
      tester.binding.clock.now().difference(clockStart),
      const Duration(seconds: 25),
    );
    network(17, 'wifi');
    await tester.pump();
    expect(executions, 1);
  });

  test(
    'late successful unopted POST is rejected before Cookie commit',
    () async {
      addTearDown(controller.debugReset);
      network(20, 'wifi');
      final gate = Completer<ResponseBody>();
      final sent = Completer<void>();
      final target = Uri.https('newca.zjxu.edu.cn', '/cas/login');
      final jar = CookieJar();
      final dio = Dio()
        ..httpClientAdapter = (MockHttpClientAdapter()
          ..register('POST', target.path, (_) {
            sent.complete();
            return gate.future;
          }));
      dio.interceptors.add(buildCampusEpochInterceptor());
      dio.interceptors.add(
        buildCookieInterceptor(jar, responseOriginOnly: true),
      );
      addTearDown(dio.close);
      final response = dio.postUri<Object?>(target, data: {'test': 'fixture'});
      final check = expectLater(
        response,
        throwsA(
          isA<DioException>().having(
            NetworkEpochChanged.from,
            'network change',
            isA<NetworkEpochChanged>(),
          ),
        ),
      );
      await sent.future;
      network(21, 'cellular');
      gate.complete(
        ResponseBody.fromString(
          '',
          200,
          headers: {
            'set-cookie': ['sid=fixture; Path=/'],
          },
        ),
      );
      await check;
      expect(await jar.loadForRequest(target), isEmpty);
    },
  );

  test(
    'CAS resource rejects an old redirect before following its ticket',
    () async {
      addTearDown(controller.debugReset);
      network(30, 'cellular');
      final sent = Completer<void>();
      final gate = Completer<ResponseBody>();
      var callbacks = 0;
      final dio = Dio()
        ..httpClientAdapter = (MockHttpClientAdapter()
          ..register('GET', '/protected', (_) {
            sent.complete();
            return gate.future;
          })
          ..register('GET', '/callback', (_) async {
            callbacks++;
            return ResponseBody.fromString('unexpected', 200);
          }));
      addTearDown(dio.close);
      final response = CasAuthBroker.getResource(
        'https://jwc.zjxu.edu.cn/protected',
        dio: dio,
      );
      final checked = expectLater(
        response,
        throwsA(isA<NetworkEpochChanged>()),
      );
      await sent.future;
      network(31, 'wifi');
      gate.complete(
        ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': ['/callback?ticket=ST-fixture'],
          },
        ),
      );
      await checked;
      expect(callbacks, 0);
    },
  );

  test(
    'an isolated auth challenge cannot send or commit after its epoch retires',
    () async {
      addTearDown(controller.debugReset);
      network(35, 'wifi');
      final sent = Completer<void>();
      final reply = Completer<ResponseBody>();
      var requests = 0;
      final uri = Uri.https('newca.zjxu.edu.cn', '/cas/login');
      final shared = CookieJar();
      final template = Dio()
        ..httpClientAdapter = (MockHttpClientAdapter()
          ..register('POST', uri.path, (_) {
            requests++;
            sent.complete();
            return reply.future;
          }));
      addTearDown(template.close);
      final isolated = await IsolatedAuthSession.create(
        sourceJar: shared,
        seedUris: [uri],
        template: template,
      );
      Future<Response<Object?>> submit() => isolated.send<Object?>(
        label: 'fixture',
        request: (dio, token) => dio.postUri<Object?>(uri, cancelToken: token),
      );
      final sentBeforeSwitch = submit();
      final rejected = expectLater(
        sentBeforeSwitch,
        throwsA(
          predicate<Object>((error) => NetworkEpochChanged.from(error) != null),
        ),
      );
      await sent.future;
      network(36, 'cellular');
      reply.complete(
        ResponseBody.fromString(
          '',
          200,
          headers: {
            'set-cookie': ['sid=fixture; Path=/'],
          },
        ),
      );
      await rejected;
      await expectLater(submit(), throwsA(isA<NetworkEpochChanged>()));
      await expectLater(
        isolated.commitTo(shared),
        throwsA(isA<NetworkEpochChanged>()),
      );
      expect(requests, 1);
      expect(await shared.loadForRequest(uri), isEmpty);
    },
  );

  test(
    'diagnostics reject late probe bundle and can be started on the new epoch',
    () async {
      addTearDown(controller.debugReset);
      controller.debugIsAndroidOverride = true;
      network(41, 'wifi');
      final old = Completer<Object?>();
      var calls = 0;
      controller.debugChannelInvoker = (method, _) {
        expect(method, 'runDiagnostics');
        return ++calls == 1
            ? old.future
            : Future.value({
                'snapshot': {
                  'generation': 42,
                  'transportType': 'cellular',
                  'hasPhysicalNetwork': true,
                },
                'probes': <Object?>[],
              });
      };
      final pending = CampusNetworkDiagnostics.instance.run(
        isAndroidOverride: true,
      );
      network(42, 'cellular');
      old.complete({
        'snapshot': {'generation': 41},
        'probes': [
          {'target': 'old'},
        ],
      });
      final report = await pending;
      expect(report.probes, isEmpty);
      expect(report.failure?.record['attemptedEpoch'], 41);
      expect(report.failure?.record['observedEpoch'], 42);
      expect(
        CampusDiagnosticFailure.formatRecent(),
        contains('generation_changed'),
      );
      final next = await CampusNetworkDiagnostics.instance.run(
        isAndroidOverride: true,
      );
      expect(next.failure, isNull);
      expect(next.snapshot?.generation, 42);
    },
  );
}
