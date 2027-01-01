import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:jxu_campus_hub/core/auth/auth_session_image.dart';
import 'package:jxu_campus_hub/core/auth/shared_auth_storage.dart';

void main() {
  const channel = MethodChannel('edu.zjxu.jxucampushub/shared_auth_store');
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    directory = await Directory.systemTemp.createTemp('campushub-auth-image-');
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('loads and mirrors the release-owned auth image', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'readImage');
          return {
            'available': true,
            'allowLegacyMigration': false,
            'version': 5,
            'value': '{"session/unified":"active"}',
          };
        });
    final image = AuthSessionImage(
      () async => directory,
      sharedStorage: SharedAuthStorage(
        fallback: const FlutterSecureStorage(),
        channel: channel,
      ),
    );

    final value = await image.read('session/unified', () async => null);

    expect(value, 'active');
    expect(image.version, 1);
    expect(
      await File(
        '${directory.path}${Platform.pathSeparator}auth_session_v3.json',
      ).readAsString(),
      '{"session/unified":"active"}',
    );
  });

  test(
    'rejects a stale auth image write after another package commits',
    () async {
      var version = 4;
      var value = '{}';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'readImage') {
              return {
                'available': true,
                'allowLegacyMigration': false,
                'version': version,
                'value': value,
              };
            }
            if (call.method == 'writeImage') {
              version = 5;
              value = '{"session/unified":"newer"}';
              return {'available': true, 'written': false, 'version': version};
            }
            fail('Unexpected shared auth operation: ${call.method}');
          });
      final image = AuthSessionImage(
        () async => directory,
        sharedStorage: SharedAuthStorage(
          fallback: const FlutterSecureStorage(),
          channel: channel,
        ),
      );

      await expectLater(
        image.transaction(() async => image.write('session/unified', 'stale')),
        throwsA(isA<StateError>()),
      );
      expect(value, '{"session/unified":"newer"}');
      expect(
        await File(
          '${directory.path}${Platform.pathSeparator}auth_session_v3.json',
        ).readAsString(),
        '{}',
      );
    },
  );
}
