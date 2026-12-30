import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:jni/jni.dart';

import '../logging/app_logger.dart';
import '../platform/android_jni_bridge.dart';
import '../platform/android_platform_bindings.dart';
import '../platform/safe_invoke.dart';

enum CampusWidgetSize {
  small('small', '小 2×2', '下一节课'),
  medium('medium', '中 4×2', '今日课表'),
  large('large', '大 4×4', '校园总览');

  const CampusWidgetSize(this.code, this.sizeLabel, this.contentLabel);

  final String code;
  final String sizeLabel;
  final String contentLabel;
}

enum CampusWidgetPinResult {
  requested,
  permissionDenied,
  unsupported,
  rejected,
  pickerOpened,
  error;

  static CampusWidgetPinResult fromPlatformValue(Object? value) {
    return switch (value) {
      'requested' => CampusWidgetPinResult.requested,
      'permission_denied' => CampusWidgetPinResult.permissionDenied,
      'unsupported' => CampusWidgetPinResult.unsupported,
      'rejected' => CampusWidgetPinResult.rejected,
      'picker_opened' => CampusWidgetPinResult.pickerOpened,
      _ => CampusWidgetPinResult.error,
    };
  }
}

class CampusWidgetStatus {
  const CampusWidgetStatus({
    required this.pinSupported,
    required this.installed,
    this.lastSnapshotAt,
  });

  static const unknown = CampusWidgetStatus(pinSupported: false, installed: {});

  final bool pinSupported;
  final Map<CampusWidgetSize, int> installed;
  final DateTime? lastSnapshotAt;

  int installedCount(CampusWidgetSize size) => installed[size] ?? 0;

  static CampusWidgetStatus fromPlatformValue(Object? value) {
    if (value is! Map) return unknown;

    final rawInstalled = value['installed'];
    final installed = <CampusWidgetSize, int>{};

    if (rawInstalled is Map) {
      for (final size in CampusWidgetSize.values) {
        final count = rawInstalled[size.code];
        if (count is num && count > 0) {
          installed[size] = count.toInt();
        }
      }
    }

    final rawLastMs = value['lastSnapshotAtMs'];
    DateTime? lastSnapshotAt;

    if (rawLastMs is num && rawLastMs > 0) {
      lastSnapshotAt = DateTime.fromMillisecondsSinceEpoch(rawLastMs.toInt());
    } else {
      final generatedAt = value['generated_at'] ?? value['generatedAt'];

      if (generatedAt is String) {
        lastSnapshotAt = DateTime.tryParse(generatedAt);
      }
    }

    return CampusWidgetStatus(
      pinSupported: value['pinSupported'] == true,
      installed: installed,
      lastSnapshotAt: lastSnapshotAt,
    );
  }
}

abstract interface class CampusWidgetGateway {
  Future<void> pushSnapshot(Map<String, Object?> projection);

  Future<CampusWidgetPinResult> requestPin(CampusWidgetSize size);

  Future<CampusWidgetStatus> getStatus();

  Future<Uint8List?> getPreview(CampusWidgetSize size, {required int widthPx});

  Future<bool> isSupported();
}

class _JniCampusWidgetGateway implements CampusWidgetGateway {
  const _JniCampusWidgetGateway();

  @override
  Future<void> pushSnapshot(Map<String, Object?> projection) async {
    final snapshotJson = jsonEncode(projection);

    AndroidJniBridge.withActivity<void>(
      (arena, activity) {
        final handler = WidgetChannelHandler(activity)..releasedBy(arena);
        final jJson = snapshotJson.toJString()..releasedBy(arena);
        handler.pushSnapshot(jJson);
      },
      unavailable: null,
      label: 'JNI 桌面组件投影推送',
      category: LogCategory.general,
    );
  }

  @override
  Future<CampusWidgetPinResult> requestPin(CampusWidgetSize size) async {
    return AndroidJniBridge.withActivity<CampusWidgetPinResult>(
      (arena, activity) {
        final handler = WidgetChannelHandler(activity)..releasedBy(arena);
        final jSize = size.code.toJString()..releasedBy(arena);

        final code = (handler.requestPin(
          jSize,
        )..releasedBy(arena)).toDartString();

        return CampusWidgetPinResult.fromPlatformValue(code);
      },
      unavailable: CampusWidgetPinResult.unsupported,
      failed: CampusWidgetPinResult.error,
      label: 'JNI 添加桌面组件',
      category: LogCategory.general,
    );
  }

  @override
  Future<CampusWidgetStatus> getStatus() async {
    return AndroidJniBridge.withActivity<CampusWidgetStatus>(
      (arena, activity) {
        final handler = WidgetChannelHandler(activity)..releasedBy(arena);
        final snapshot = handler.readStatusSnapshot()..releasedBy(arena);

        final installed = <CampusWidgetSize, int>{
          if (snapshot.smallCount > 0)
            CampusWidgetSize.small: snapshot.smallCount,
          if (snapshot.mediumCount > 0)
            CampusWidgetSize.medium: snapshot.mediumCount,
          if (snapshot.largeCount > 0)
            CampusWidgetSize.large: snapshot.largeCount,
        };

        final lastMs = snapshot.lastSnapshotAtMs;

        return CampusWidgetStatus(
          pinSupported: snapshot.pinSupported,
          installed: installed,
          lastSnapshotAt: lastMs > 0
              ? DateTime.fromMillisecondsSinceEpoch(lastMs)
              : null,
        );
      },
      unavailable: CampusWidgetStatus.unknown,
      label: 'JNI 读取桌面组件状态',
      category: LogCategory.general,
    );
  }

  @override
  Future<Uint8List?> getPreview(
    CampusWidgetSize size, {
    required int widthPx,
  }) async {
    return AndroidJniBridge.withActivity<Uint8List?>(
      (arena, activity) {
        final handler = WidgetChannelHandler(activity)..releasedBy(arena);
        final jSize = size.code.toJString()..releasedBy(arena);
        final jBytes = handler.getPreview(jSize, widthPx);

        if (jBytes == null) return null;

        jBytes.releasedBy(arena);

        final signed = jBytes.getRange(0, jBytes.length);

        return signed.buffer.asUint8List(
          signed.offsetInBytes,
          signed.lengthInBytes,
        );
      },
      unavailable: null,
      label: 'JNI 读取桌面组件预览',
      category: LogCategory.general,
    );
  }

  @override
  Future<bool> isSupported() async {
    return AndroidJniBridge.withActivity<bool>(
      (arena, activity) {
        final handler = WidgetChannelHandler(activity)..releasedBy(arena);
        return handler.isSupported;
      },
      unavailable: false,
      label: 'JNI 检查桌面组件固定支持',
      category: LogCategory.general,
    );
  }
}

class _IosCampusWidgetGateway implements CampusWidgetGateway {
  const _IosCampusWidgetGateway();

  static const _channel = MethodChannel('edu.zjxu.jxucampushub/widget');

  @override
  Future<void> pushSnapshot(Map<String, Object?> projection) async {
    try {
      await _channel.invokeMethod<void>('pushSnapshot', <String, Object?>{
        'snapshot': jsonEncode(projection),
      });
    } on MissingPluginException {
      // iOS channel 尚未注册时静默降级。
    } on PlatformException catch (error) {
      AppLogger.instance.log(
        LogLevel.warn,
        LogCategory.general,
        'iOS 桌面组件快照推送失败：${error.code} (${error.message ?? ''})',
      );
    }
  }

  @override
  Future<CampusWidgetPinResult> requestPin(CampusWidgetSize size) async {
    try {
      final value = await _channel.invokeMethod<Object?>(
        'requestPin',
        <String, Object?>{'size': size.code},
      );

      return CampusWidgetPinResult.fromPlatformValue(value);
    } on MissingPluginException {
      return CampusWidgetPinResult.unsupported;
    } on PlatformException {
      return CampusWidgetPinResult.error;
    }
  }

  @override
  Future<CampusWidgetStatus> getStatus() async {
    try {
      final value = await _channel.invokeMethod<Object?>('getStatus');
      return CampusWidgetStatus.fromPlatformValue(value);
    } on MissingPluginException {
      return CampusWidgetStatus.unknown;
    } on PlatformException {
      return CampusWidgetStatus.unknown;
    }
  }

  @override
  Future<Uint8List?> getPreview(
    CampusWidgetSize size, {
    required int widthPx,
  }) async {
    return null;
  }

  @override
  Future<bool> isSupported() async {
    try {
      final value = await _channel.invokeMethod<Object?>('isSupported');
      return value == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}

CampusWidgetGateway _defaultCampusWidgetGateway() {
  if (defaultTargetPlatform == TargetPlatform.iOS) {
    return const _IosCampusWidgetGateway();
  }

  return const _JniCampusWidgetGateway();
}

class CampusWidgetBridge {
  CampusWidgetBridge._() : _gateway = _defaultCampusWidgetGateway();

  static final CampusWidgetBridge instance = CampusWidgetBridge._();

  CampusWidgetGateway _gateway;

  @visibleForTesting
  void setGatewayForTesting(CampusWidgetGateway? gateway) {
    _gateway = gateway ?? _defaultCampusWidgetGateway();
  }

  Future<void> pushSnapshot(Map<String, Object?> projection) =>
      _gateway.pushSnapshot(projection);

  Future<int?> backgroundInstalledCount() => safeInvoke<int?, int?>(
    const MethodChannel('edu.zjxu.jxucampushub/widget_store'),
    'installedCount',
    map: (value) => value is int ? value : null,
    missing: null,
    failed: null,
    label: '后台组件实例数查询',
  );

  Future<bool> pushBackgroundSnapshot(Map<String, Object?> projection) =>
      safeInvoke<bool, bool>(
        const MethodChannel('edu.zjxu.jxucampushub/widget_store'),
        'push',
        arguments: <String, Object?>{'snapshot': projection},
        map: (value) => value == true,
        missing: false,
        failed: false,
        label: '后台组件快照推送',
      );

  Future<CampusWidgetPinResult> requestPin(CampusWidgetSize size) =>
      _gateway.requestPin(size);

  Future<CampusWidgetStatus> getStatus() => _gateway.getStatus();

  Future<Uint8List?> getPreview(
    CampusWidgetSize size, {
    required int widthPx,
  }) => _gateway.getPreview(size, widthPx: widthPx);

  Future<bool> isSupported() => _gateway.isSupported();
}
