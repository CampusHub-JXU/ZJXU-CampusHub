import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/auth/auth_session_persistence.dart';
import 'package:jxu_campus_hub/core/auth/credential_store.dart';
import 'package:jxu_campus_hub/core/auth/isolated_auth_session.dart';
import 'package:jxu_campus_hub/core/network/cookie_interceptor.dart';
import 'package:jxu_campus_hub/core/network/shared_persist_cookie_jar.dart';

import '../../helpers/mock_http_client_adapter.dart';

final _origin = Uri.parse('https://service.example.test/probe');

class _FileEnvelopes implements AuthSessionEnvelopeBackend {
  _FileEnvelopes(this.directory);

  final String directory;

  File _file(CredentialSessionDomain domain) =>
      File('$directory/${domain.name}.json');

  @override
  Future<CredentialSessionEnvelope> read(CredentialSessionDomain domain) async {
    final file = _file(domain);
    if (!await file.exists()) return const CredentialSessionEnvelope();
    return CredentialSessionEnvelope.tryParse(await file.readAsString())!;
  }

  @override
  Future<void> write(
    CredentialSessionDomain domain,
    CredentialSessionEnvelope envelope,
  ) => _file(domain).writeAsString(jsonEncode(envelope.toJson()), flush: true);
}

AuthSessionPersistence _sessions(String directory) =>
    AuthSessionPersistence.debugNew(
      backend: _FileEnvelopes(directory),
      directoryProvider: () async => Directory(directory),
    )..debugForceFileLock = true;

Dio _client(SharedPersistCookieJar jar, MockHttpClientAdapter adapter) =>
    Dio(BaseOptions(baseUrl: _origin.origin))
      ..httpClientAdapter = adapter
      ..interceptors.add(buildCookieInterceptor(jar, responseOriginOnly: true));

ResponseBody _response(String name, {int status = 200}) =>
    ResponseBody.fromString(
      '',
      status,
      headers: {
        HttpHeaders.setCookieHeader: [
          '$name=1; Path=/',
          '$name-domain=1; Domain=example.test; Path=/',
        ],
      },
    );

Future<void> _background((String, SendPort) args) async {
  final (path, parent) = args;
  final commands = ReceivePort();
  final release = Completer<void>();
  final jar = SharedPersistCookieJar('$path/jar', sessions: _sessions(path));
  final adapter = MockHttpClientAdapter();
  adapter.register('GET', '/probe', (_) async {
    parent.send('in-flight');
    await release.future;
    return _response('background');
  });
  parent.send(commands.sendPort);
  final request = _client(jar, adapter).get<void>('/probe');
  await commands.first;
  release.complete();
  await request;
  parent.send('finished');
}

void main() {
  for (final change in ['none', 'commit', 'revoke', 'delete']) {
    test('two isolates share cookie files with $change during HTTP', () async {
      final directory = await Directory.systemTemp.createTemp(
        'shared_cookies_',
      );
      addTearDown(() => directory.delete(recursive: true));
      final path = directory.path;
      final sessions = _sessions(path);
      final jar = SharedPersistCookieJar('$path/jar', sessions: sessions);
      const domain = CredentialSessionDomain.academic;
      await jar.saveFromResponse(_origin, [
        Cookie('original', '1')..path = '/',
      ]);

      final messages = ReceivePort();
      final events = StreamIterator(messages);
      addTearDown(messages.close);
      final worker = await Isolate.spawn(_background, (
        path,
        messages.sendPort,
      ));
      addTearDown(worker.kill);

      Future<Object?> next() async {
        expect(
          await events.moveNext().timeout(const Duration(seconds: 12)),
          isTrue,
        );
        return events.current;
      }

      final commands = await next() as SendPort;
      expect(await next(), 'in-flight');

      final adapter = MockHttpClientAdapter();
      adapter.register('GET', '/probe', (_) async => _response('foreground'));
      await _client(jar, adapter).get<void>('/probe');
      if (change == 'commit') {
        final fixture = MockHttpClientAdapter();
        fixture.register('GET', '/probe', (_) async => _response('session'));
        final isolated = await IsolatedAuthSession.create(
          sourceJar: jar,
          seedUris: [_origin],
          template: Dio(BaseOptions(baseUrl: _origin.origin))
            ..httpClientAdapter = fixture,
        );
        await isolated.send<void>(
          label: 'local fixture',
          request: (dio, token) => dio.get<void>('/probe', cancelToken: token),
        );
        expect(
          await sessions.commitWithIsolatedSession(
            domain,
            account: 'local-fixture',
            expectedEpoch: 0,
            session: isolated,
            target: jar,
          ),
          isNotNull,
        );
      } else if (change == 'revoke') {
        await sessions.revoke(domain);
      } else if (change == 'delete') {
        await jar.deleteAll();
      }

      commands.send(null);
      expect(await next(), 'finished');

      final cookies = (await jar.loadForRequest(_origin)).map((c) => c.name);
      expect(
        cookies,
        unorderedEquals([
          if (change != 'delete') ...[
            'original',
            'foreground',
            'foreground-domain',
          ],
          if (change == 'none') ...['background', 'background-domain'],
          if (change == 'commit') ...['session', 'session-domain'],
        ]),
      );
    });
  }
}
