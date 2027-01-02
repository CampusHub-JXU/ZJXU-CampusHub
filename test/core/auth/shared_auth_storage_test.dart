import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/auth/shared_auth_storage.dart';

void main() {
  const channel = MethodChannel('edu.zjxu.jxucampushub/shared_auth_store');
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('reads a secret from the production-owned shared store', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'read');
          expect(call.arguments, {'key': 'zjxu_ua_session_v2'});
          return {
            'available': true,
            'present': true,
            'value': 'shared-session',
          };
        });

    final value = await SharedAuthStorage.instance.read(
      key: 'zjxu_ua_session_v2',
    );

    expect(value, 'shared-session');
  });

  test('writes a session image with compare-and-swap version', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'writeImage');
          expect(call.arguments, {
            'expectedVersion': 7,
            'value': '{"session/unified":"sealed"}',
          });
          return {'available': true, 'written': true, 'version': 8};
        });

    final result = await SharedAuthStorage.instance.writeImage(
      expectedVersion: 7,
      value: '{"session/unified":"sealed"}',
    );

    expect(result?.written, isTrue);
    expect(result?.version, 8);
  });

  test(
    'seals and opens session envelopes through the shared provider',
    () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return {
              'available': true,
              'value': call.method == 'sealSessionEnvelope'
                  ? 'shared-ciphertext'
                  : '{"account":"shared"}',
            };
          });

      final storage = SharedAuthStorage.instance;
      final sealed = await storage.sealSessionEnvelope(
        domain: 'session/unified',
        value: '{"account":"shared"}',
      );
      expect(sealed, 'shared-ciphertext');
      final opened = await storage.openSessionEnvelope(
        domain: 'session/unified',
        value: sealed!,
      );

      expect(opened, '{"account":"shared"}');
      expect(calls.map((call) => call.method), [
        'sealSessionEnvelope',
        'openSessionEnvelope',
      ]);
      expect(
        calls.every((call) => call.arguments['key'] == 'session/unified'),
        isTrue,
      );
    },
  );

  test('reads only the auth image version for the fast path', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'readImageVersion');
          return {
            'available': true,
            'allowLegacyMigration': true,
            'version': 9,
          };
        });

    final snapshot = await SharedAuthStorage.instance.readImageVersion();

    expect(snapshot?.version, 9);
    expect(snapshot?.value, isNull);
    expect(snapshot?.allowLegacyMigration, isTrue);
  });

  test('permission denial fails closed without private fallback', () async {
    FlutterSecureStorage.setMockInitialValues({
      'zjxu_ua_session_v2': 'private-fallback',
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async {
          throw PlatformException(code: 'shared_auth_denied');
        });

    expect(
      await SharedAuthStorage.instance.read(key: 'zjxu_ua_session_v2'),
      isNull,
    );
    final image = await SharedAuthStorage.instance.readImage();
    expect(image?.version, 0);
    expect(image?.value, isNull);
    expect(image?.allowLegacyMigration, isFalse);
  });

  test('generic provider failure degrades to local fallback', () async {
    FlutterSecureStorage.setMockInitialValues({
      'zjxu_ua_session_v2': 'private-fallback',
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async {
          throw PlatformException(code: 'shared_auth_failure');
        });

    expect(
      await SharedAuthStorage.instance.read(key: 'zjxu_ua_session_v2'),
      'private-fallback',
    );
  });

  test('denied write still fails closed', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async {
          throw PlatformException(code: 'shared_auth_denied');
        });

    await expectLater(
      SharedAuthStorage.instance.write(key: 'zjxu_username', value: 'u'),
      throwsA(isA<SharedAuthAccessException>()),
    );
  });
}
