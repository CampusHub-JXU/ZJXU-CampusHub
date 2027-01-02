import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  String read(String path) {
    final file = File(path);
    expect(file.existsSync(), isTrue, reason: 'Missing $path');
    return file.readAsStringSync();
  }

  test('Release provider only grants the pinned Debug signer', () {
    final manifest = read('android/app/src/release/AndroidManifest.xml');
    final signer = read('android/app/src/release/res/values/shared_auth.xml');
    final debugManifest = read('android/app/src/debug/AndroidManifest.xml');
    expect(
      manifest,
      contains('android:protectionLevel="signature|knownSigner"'),
    );
    expect(
      manifest,
      contains('android:knownCerts="@array/campushub_shared_auth_signers"'),
    );
    expect(manifest, contains('android:exported="true"'));
    expect(manifest, contains('android:readPermission='));
    expect(manifest, contains('android:writePermission='));
    expect(signer, contains('J0xaCJcqMNrkyPZ3Yq/t9CWaMrR6plvErDul/3cdfGE='));
    expect(
      debugManifest,
      contains('edu.zjxu.jxucampushub.permission.SHARED_AUTH_STORE'),
    );
    expect(debugManifest, contains('android.permission.INTERNET'));
  });

  test('Provider encrypts values and compares auth image revisions', () {
    final provider = read(
      'android/app/src/main/kotlin/edu/zjxu/jxucampushub/platform/auth/SharedAuthStoreProvider.kt',
    );
    expect(provider, contains('enforceCallingPermission'));
    expect(provider, contains('SharedAuthCallerPolicy.allows'));
    expect(provider, contains('AES/GCM/NoPadding'));
    expect(provider, contains('AndroidKeyStore'));
    expect(provider, contains('current != expected'));
    expect(provider, contains('MAX_VALUE_LENGTH'));
    expect(provider, contains('sealSessionEnvelope'));
    expect(provider, contains('openSessionEnvelope'));
    expect(provider, contains('readImageVersion'));
    final handler = read(
      'android/app/src/main/kotlin/edu/zjxu/jxucampushub/platform/auth/SharedAuthStoreChannelHandler.kt',
    );
    expect(handler, contains('"sealSessionEnvelope"'));
    expect(handler, contains('"openSessionEnvelope"'));
    expect(handler, contains('"readImageVersion"'));
    final policy = read(
      'android/app/src/main/kotlin/edu/zjxu/jxucampushub/platform/auth/SharedAuthCallerPolicy.kt',
    );
    expect(policy, contains('edu.zjxu.jxucampushub.dev'));
  });

  test('all module login secrets use the shared secure facade', () {
    for (final path in const [
      'lib/core/auth/credential_store.dart',
      'lib/features/campus_card/campus_card_service.dart',
      'lib/features/changxing_jiada/changxing_jiada_token_binding.dart',
      'lib/features/qzxy_bath/qzxy_bath_store.dart',
    ]) {
      expect(read(path), contains('SharedAuthStorage'));
    }
  });
}
