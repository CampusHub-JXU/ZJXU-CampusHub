import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Secure key/value storage that shares Android auth state with the signed
/// production package. Other platforms and older production builds retain the
/// existing flutter_secure_storage behavior.
class SharedAuthStorage {
  SharedAuthStorage({
    this._fallback = const FlutterSecureStorage(),
    this._channel = const MethodChannel(_channelName),
  });

  static const _channelName = 'edu.zjxu.jxucampushub/shared_auth_store';
  static final instance = SharedAuthStorage();

  final FlutterSecureStorage _fallback;
  final MethodChannel _channel;

  Future<String?> read({required String key}) async {
    final response = await _invoke('read', key: key);
    if (response == null || response['available'] != true) {
      return _fallback.read(key: key);
    }
    if (response['present'] == true) return response['value'] as String?;

    if (response['allowLegacyMigration'] != true) {
      await _fallback.delete(key: key);
      return null;
    }

    // Move existing credentials from the production package on first use.
    final legacy = await _fallback.read(key: key);
    if (legacy == null) return null;
    final migrated = await _invoke('write', key: key, value: legacy);
    if (migrated?['available'] == true) await _fallback.delete(key: key);
    return legacy;
  }

  Future<void> write({required String key, required String value}) async {
    final response = await _invoke('write', key: key, value: value);
    if (response == null || response['available'] != true) {
      await _fallback.write(key: key, value: value);
      return;
    }
    await _fallback.delete(key: key);
  }

  Future<void> delete({required String key}) async {
    final response = await _invoke('delete', key: key);
    if (response == null || response['available'] != true) {
      await _fallback.delete(key: key);
      return;
    }
    await _fallback.delete(key: key);
  }

  Future<SharedAuthImageSnapshot?> readImage() async {
    final response = await _invoke('readImage');
    if (response == null || response['available'] != true) return null;
    return SharedAuthImageSnapshot(
      version: response['version'] as int? ?? 0,
      value: response['value'] as String?,
      allowLegacyMigration: response['allowLegacyMigration'] == true,
    );
  }

  Future<SharedAuthImageWriteResult?> writeImage({
    required int expectedVersion,
    required String value,
  }) async {
    final response = await _invoke(
      'writeImage',
      expectedVersion: expectedVersion,
      value: value,
    );
    if (response == null || response['available'] != true) return null;
    return SharedAuthImageWriteResult(
      written: response['written'] == true,
      version: response['version'] as int? ?? expectedVersion,
    );
  }

  Future<String?> sealSessionEnvelope({
    required String domain,
    required String value,
  }) async {
    final response = await _invoke(
      'sealSessionEnvelope',
      key: domain,
      value: value,
    );
    if (response == null || response['available'] != true) return null;
    return response['value'] as String?;
  }

  Future<String?> openSessionEnvelope({
    required String domain,
    required String value,
  }) async {
    final response = await _invoke(
      'openSessionEnvelope',
      key: domain,
      value: value,
    );
    if (response == null || response['available'] != true) return null;
    return response['value'] as String?;
  }

  Future<Map<String, Object?>?> _invoke(
    String method, {
    String? key,
    String? value,
    int? expectedVersion,
  }) async {
    if (defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      final arguments = <String, Object?>{};
      if (key != null) arguments['key'] = key;
      if (value != null) arguments['value'] = value;
      if (expectedVersion != null) {
        arguments['expectedVersion'] = expectedVersion;
      }
      return await _channel.invokeMapMethod<String, Object?>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error) {
      throw SharedAuthAccessException(error.code);
    }
  }
}

class SharedAuthAccessException implements Exception {
  const SharedAuthAccessException(this.code);

  final String code;
}

class SharedAuthImageSnapshot {
  const SharedAuthImageSnapshot({
    required this.version,
    this.value,
    this.allowLegacyMigration = false,
  });

  final int version;
  final String? value;
  final bool allowLegacyMigration;
}

class SharedAuthImageWriteResult {
  const SharedAuthImageWriteResult({
    required this.written,
    required this.version,
  });

  final bool written;
  final int version;
}
