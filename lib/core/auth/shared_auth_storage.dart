import 'dart:io';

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
    this.debugForceChannel = false,
  });

  static const _channelName = 'edu.zjxu.jxucampushub/shared_auth_store';
  static final instance = SharedAuthStorage();

  final FlutterSecureStorage _fallback;
  final MethodChannel _channel;

  /// 测试中显式模拟 Android 共享通道时置为 true；默认在 FLUTTER_TEST
  /// 下跳过未 mock 的平台通道，避免 widget 测试的 fake-async 卡在通道调用。
  @visibleForTesting
  final bool debugForceChannel;

  Future<String?> read({required String key}) async {
    final Map<String, Object?>? response;
    try {
      response = await _invoke('read', key: key);
    } on SharedAuthAccessException {
      // The production provider explicitly denied access (for example a
      // regenerated debug keystore). Fail closed: never read another private
      // login state in its place.
      return null;
    }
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
    final Map<String, Object?>? migrated;
    try {
      migrated = await _invoke('write', key: key, value: legacy);
    } on SharedAuthAccessException {
      return null;
    }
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
    final Map<String, Object?>? response;
    try {
      response = await _invoke('delete', key: key);
    } on SharedAuthAccessException {
      // Access is denied; leaving the inaccessible shared record untouched is
      // safer than deleting an unrelated private fallback record.
      return;
    }
    if (response == null || response['available'] != true) {
      await _fallback.delete(key: key);
      return;
    }
    await _fallback.delete(key: key);
  }

  Future<SharedAuthImageSnapshot?> readImageVersion() async {
    final Map<String, Object?>? response;
    try {
      response = await _invoke('readImageVersion');
    } on SharedAuthAccessException {
      return const SharedAuthImageSnapshot(
        version: 0,
        allowLegacyMigration: false,
      );
    }
    if (response == null || response['available'] != true) return null;
    return SharedAuthImageSnapshot(
      version: response['version'] as int? ?? 0,
      allowLegacyMigration: response['allowLegacyMigration'] == true,
    );
  }

  Future<SharedAuthImageSnapshot?> readImage() async {
    final Map<String, Object?>? response;
    try {
      response = await _invoke('readImage');
    } on SharedAuthAccessException {
      return const SharedAuthImageSnapshot(
        version: 0,
        allowLegacyMigration: false,
      );
    }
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
    final Map<String, Object?>? response;
    try {
      response = await _invoke(
        'sealSessionEnvelope',
        key: domain,
        value: value,
      );
    } on SharedAuthAccessException {
      return null;
    }
    if (response == null || response['available'] != true) return null;
    return response['value'] as String?;
  }

  Future<String?> openSessionEnvelope({
    required String domain,
    required String value,
  }) async {
    final Map<String, Object?>? response;
    try {
      response = await _invoke(
        'openSessionEnvelope',
        key: domain,
        value: value,
      );
    } on SharedAuthAccessException {
      return null;
    }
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
    if (!debugForceChannel && Platform.environment['FLUTTER_TEST'] == 'true') {
      return null;
    }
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
    } on FlutterError {
      // 后台/测试 isolate 可能尚未初始化 Flutter binding；此时没有可用的
      // 平台通道，按共享存储不可用降级处理。
      return null;
    } on StateError {
      // 手动 spawn 的 isolate 未初始化 BackgroundIsolateBinaryMessenger；
      // 同样没有可用平台通道，按共享存储不可用降级。
      return null;
    } on PlatformException catch (error) {
      if (error.code == 'shared_auth_denied') {
        throw const SharedAuthAccessException('shared_auth_denied');
      }
      // Provider/Keystore/SQLite failures are degradable: callers fall back to
      // existing local behavior or fail closed as if the shared store were
      // unavailable, but platform exceptions never reach the UI layer.
      return null;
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
