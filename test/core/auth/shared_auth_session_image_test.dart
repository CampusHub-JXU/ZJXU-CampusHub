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
    var readImageCalls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'readImageVersion') {
            return {
              'available': true,
              'allowLegacyMigration': false,
              'version': 5,
            };
          }
          expect(call.method, 'readImage');
          readImageCalls++;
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
        debugForceChannel: true,
      ),
    );

    final value = await image.read('session/unified', () async => null);

    expect(value, 'active');
    expect(image.version, 1);
    expect(readImageCalls, 1);
    expect(
      await File(
        '${directory.path}${Platform.pathSeparator}auth_session_v3.json',
      ).readAsString(),
      '{"session/unified":"active"}',
    );

    // The unchanged version is served from the in-memory cache without
    // decrypting the full shared image again.
    expect(await image.read('session/unified', () async => null), 'active');
    expect(readImageCalls, 1);
  });

  test(
    'rejects a stale auth image write after exhausting conflict retries',
    () async {
      var version = 4;
      var value = '{}';
      var writeCalls = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'readImageVersion') {
              return {
                'available': true,
                'allowLegacyMigration': false,
                'version': version,
              };
            }
            if (call.method == 'readImage') {
              return {
                'available': true,
                'allowLegacyMigration': false,
                'version': version,
                'value': value,
              };
            }
            if (call.method == 'writeImage') {
              writeCalls++;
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
          debugForceChannel: true,
        ),
      );

      await expectLater(
        image.transaction(() async => image.write('session/unified', 'stale')),
        throwsA(isA<StateError>()),
      );
      expect(writeCalls, 4);
      expect(value, '{"session/unified":"newer"}');
      expect(
        await File(
          '${directory.path}${Platform.pathSeparator}auth_session_v3.json',
        ).readAsString(),
        '{"session/unified":"newer"}',
      );
    },
  );

  test('replays a transaction after another package commits', () async {
    var version = 4;
    var value = '{"session/unified":"old"}';
    final expectedVersions = <int>[];
    var conflicts = 1;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'readImageVersion') {
            return {
              'available': true,
              'allowLegacyMigration': false,
              'version': version,
            };
          }
          if (call.method == 'readImage') {
            return {
              'available': true,
              'allowLegacyMigration': false,
              'version': version,
              'value': value,
            };
          }
          if (call.method == 'writeImage') {
            final args = call.arguments as Map<Object?, Object?>;
            expectedVersions.add(args['expectedVersion'] as int);
            if (conflicts > 0) {
              conflicts--;
              version = 5;
              value = '{"session/unified":"newer"}';
              return {'available': true, 'written': false, 'version': version};
            }
            version++;
            value = args['value'] as String;
            return {'available': true, 'written': true, 'version': version};
          }
          fail('Unexpected shared auth operation: ${call.method}');
        });
    final image = AuthSessionImage(
      () async => directory,
      sharedStorage: SharedAuthStorage(
        fallback: const FlutterSecureStorage(),
        channel: channel,
        debugForceChannel: true,
      ),
    );

    await image.transaction(() async => image.write('session/unified', 'mine'));

    expect(expectedVersions, [4, 5]);
    expect(version, 6);
    expect(value, '{"session/unified":"mine"}');
  });

  test('rolls back the shared image and invalidates cache when local publish fails', () async {
    var version = 1;
    var value = '{"a":"old"}';
    final writes = <Map<Object?, Object?>>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'readImageVersion') {
            return {
              'available': true,
              'allowLegacyMigration': false,
              'version': version,
            };
          }
          if (call.method == 'readImage') {
            return {
              'available': true,
              'allowLegacyMigration': false,
              'version': version,
              'value': value,
            };
          }
          if (call.method == 'writeImage') {
            final args = call.arguments as Map<Object?, Object?>;
            writes.add(args);
            if (args['expectedVersion'] != version) {
              return {'available': true, 'written': false, 'version': version};
            }
            version++;
            value = args['value'] as String;
            return {'available': true, 'written': true, 'version': version};
          }
          fail('Unexpected shared auth operation: ${call.method}');
        });
    final image = AuthSessionImage(
      () async => directory,
      sharedStorage: SharedAuthStorage(
        fallback: const FlutterSecureStorage(),
        channel: channel,
        debugForceChannel: true,
      ),
    );
    var checkCount = 0;

    await expectLater(
      image.transaction(() async {
        image.require(() {
          checkCount++;
          if (checkCount >= 3) throw StateError('guard changed');
        });
        image.write('a', 'new');
      }),
      throwsA(isA<StateError>()),
    );

    expect(writes.map((write) => write['expectedVersion']), [1, 2]);
    expect(writes.last['value'], '{"a":"old"}');
    expect(version, 3);
    expect(value, '{"a":"old"}');
    expect(await image.read('a', () async => null), 'old');
  });
}
