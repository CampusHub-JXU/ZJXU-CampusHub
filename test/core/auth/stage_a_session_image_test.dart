import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/auth/auth_session_image.dart';
import 'package:jxu_campus_hub/core/auth/auth_session_persistence.dart';
import 'package:jxu_campus_hub/core/auth/credential_store.dart';
import 'package:jxu_campus_hub/core/network/campus_network_controller.dart';
import 'package:jxu_campus_hub/core/network/shared_persist_cookie_jar.dart';

class _LegacySession implements AuthSessionEnvelopeBackend {
  CredentialSessionEnvelope _state = const CredentialSessionEnvelope(
    account: 'synthetic-principal',
    active: true,
    epoch: 10,
  );

  @override
  Future<CredentialSessionEnvelope> read(CredentialSessionDomain _) async =>
      _state;

  @override
  Future<void> write(
    CredentialSessionDomain domain,
    CredentialSessionEnvelope envelope,
  ) async {
    _state = envelope;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late File target;
  final network = CampusNetworkController.instance;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('stage-a-session-');
    target = File('${directory.path}/auth_session_v3.json');
  });
  tearDown(() async {
    network.debugReset();
    await directory.delete(recursive: true);
  });

  test(
    'native cancellation before rename wins and after rename commits',
    () async {
      final image = AuthSessionImage(() async => directory);
      await target.writeAsString('{"fixture":"old"}');
      network.debugIsAndroidOverride = true;
      for (final committed in [false, true]) {
        final entered = Completer<void>();
        final cancelled = Completer<void>();
        final release = Completer<void>();
        final token = CancelToken();
        network.debugChannelInvoker = (method, raw) async {
          if (method == 'cancelSessionImage') {
            cancelled.complete();
            return !committed;
          }
          expect(method, 'publishSessionImage');
          final temporary = File(
            '${directory.path}/${(raw as Map)['temporaryName']}',
          );
          if (committed) await temporary.rename(target.path);
          entered.complete();
          await release.future;
          if (!committed) {
            throw PlatformException(code: 'session_publish_cancelled');
          }
          return null;
        };
        final publish = image.transaction(() async {
          image.cancelWith(token);
          image.write('fixture', 'new');
        });
        final assertion = committed
            ? expectLater(publish, completes)
            : expectLater(publish, throwsA(isA<DioException>()));
        await entered.future;
        token.cancel('fixture');
        await cancelled.future;
        release.complete();
        await assertion;
        expect(
          await image.read('fixture', () async => null),
          committed ? 'new' : 'old',
        );
      }
    },
  );

  test(
    'corrupt image blocks legacy identity and supports logout then login',
    () async {
      final legacy = _LegacySession();
      final sessions = AuthSessionPersistence.debugNew(
        backend: legacy,
        directoryProvider: () async => directory,
      );
      SharedPersistCookieJar('${directory.path}/legacy/', sessions: sessions);
      const domain = CredentialSessionDomain.academic;
      await target.writeAsString('{missing close');
      final broken = await sessions.read(domain);
      expect(broken.active, isFalse);
      expect(broken.epoch, greaterThan(10));
      expect(
        await sessions.sessionImage.read(
          'cookie/fixture',
          () async => 'legacy',
        ),
        isNull,
      );
      expect(
        await sessions.revoke(domain, expectedEpoch: broken.epoch),
        isTrue,
      );
      expect((await legacy.read(domain)).active, isFalse);
      final result = await sessions.commit(
        domain,
        account: 'synthetic-new-principal',
        expectedEpoch: broken.epoch + 1,
      );
      expect(result?.epoch, broken.epoch + 2);
      expect(
        await sessions.revoke(domain, expectedEpoch: broken.epoch),
        isFalse,
      );
    },
  );

  test(
    'cookie revocation is scoped and survives persisted corruption',
    () async {
      final sessions = AuthSessionPersistence.debugNew(
        backend: _LegacySession(),
        directoryProvider: () async => directory,
      );
      final jar = SharedPersistCookieJar(
        '${directory.path}/cookies',
        sessions: sessions,
      );
      final gateway = Uri.parse('https://webvpn.zjxu.edu.cn/');
      final academic = Uri.parse(
        'https://webvpn.zjxu.edu.cn/https/academic/index',
      );
      final unrelated = Uri.parse(
        'https://webvpn.zjxu.edu.cn/https/unrelated/index',
      );
      await jar.saveFromResponse(gateway, [
        Cookie('gateway', 'fixture')..path = '/',
        Cookie('academic', 'fixture')..path = '/https/academic',
        Cookie('unrelated', 'fixture')..path = '/https/unrelated',
      ]);

      await jar.revokeScope(
        'webvpn.zjxu.edu.cn',
        pathMatches: (path) => path.startsWith('/https/academic'),
      );

      expect(
        (await jar.loadForRequest(academic)).map((cookie) => cookie.name),
        unorderedEquals(['gateway']),
      );
      expect(
        (await jar.loadForRequest(unrelated)).map((cookie) => cookie.name),
        unorderedEquals(['gateway', 'unrelated']),
      );

      final corruptDirectory = '${directory.path}/corrupt';
      final legacyDirectory = Directory('$corruptDirectory/ie0_ps1')
        ..createSync(recursive: true);
      File('${legacyDirectory.path}${Platform.pathSeparator}webvpn.zjxu.edu.cn')
          .writeAsStringSync('{broken');
      File('${legacyDirectory.path}${Platform.pathSeparator}.domains')
          .writeAsStringSync('{broken');
      final recovered = SharedPersistCookieJar(
        corruptDirectory,
        sessions: sessions,
      );
      await expectLater(
        recovered.revokeScope(
          'webvpn.zjxu.edu.cn',
          pathMatches: (path) => path.startsWith('/https/academic'),
        ),
        completes,
      );
      await expectLater(recovered.revokeScope('webvpn.zjxu.edu.cn'), completes);
      expect(await recovered.loadForRequest(gateway), isEmpty);
    },
  );
}
