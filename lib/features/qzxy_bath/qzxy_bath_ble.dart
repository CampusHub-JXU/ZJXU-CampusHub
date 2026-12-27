import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'qzxy_bath_protocol.dart';

String bathConnectionMessage(String error) {
  if (RegExp(r'timed?\s*out', caseSensitive: false).hasMatch(error)) {
    return '连接超时，请靠近水表';
  }
  if (error.contains('FlutterBluePlusException') ||
      error.contains('PlatformException')) {
    return '蓝牙连接失败，请重试';
  }
  return error;
}

class QzxyBathBleException implements Exception {
  const QzxyBathBleException(this.message);

  final String message;

  @override
  String toString() => message;
}

class QzxyBathNearbyDevice {
  const QzxyBathNearbyDevice({
    required this.address,
    required this.name,
    required this.rssi,
  });

  final String address;
  final String name;
  final int rssi;
}

/// 低功耗蓝牙传输层抽象；单测用假实现，不触发系统蓝牙。
abstract interface class QzxyBathBleTransport {
  set onDisconnected(void Function()? callback);

  bool get isConnected;

  String? get connectedAddress;

  Future<void> connect(String address, {bool Function()? shouldContinue});

  Future<void> disconnect();

  /// 发送 ASCII 数据并等待一条以 `\n` 结尾的回包；[accept] 可丢弃功能码不符的异步帧。
  Future<Uint8List?> exchange(
    List<int> payload, {
    Duration timeout = const Duration(seconds: 5),
    bool Function(Uint8List line)? accept,
  });

  Future<List<QzxyBathNearbyDevice>> discover({
    Duration timeout = const Duration(seconds: 8),
  });

  Future<void> stopScan();
}

/// 蓝牙权限由 flutter_blue_plus 在扫描/连接时向系统申请；保留这个入口给
/// 服务层和测试统一控制，避免再引入要求更高 compileSdk 的权限插件。
Future<bool> ensureQzxyBathBlePermissions() async => true;

bool _isBlePermissionError(Object error) {
  final text = error.toString().toLowerCase();
  return text.contains('permission') ||
      text.contains('securityexception') ||
      text.contains('location');
}

/// 真正连接水表的 GATT 通道（Microchip/ISSC 透传服务）。
///
/// 只使用已知的透传写入口与回包口；写回执、MTU 分包、收包缓冲与超时处理
/// 参考公开实现，真机连接/开阀仍需要用户实测确认。
class FlutterBluePlusTransport implements QzxyBathBleTransport {
  static const String serviceUuid = '49535343-fe7d-4ae5-8fa9-9fafd205e455';
  static const String writeUuid = '49535343-8841-43f4-a8d4-ecbe34729bb3';
  static const String notifyUuid = '49535343-1e4d-4bd9-ba61-23c647249616';
  // 仅从同一个业务服务取配对通道。Android 也可能把 1801/2A05 标成可写。
  static ({Guid write, Guid notify})? channelsFor(Guid service) {
    if (service == Guid(serviceUuid)) {
      return (write: Guid(writeUuid), notify: Guid(notifyUuid));
    }
    if (service == Guid('ff00')) {
      return (write: Guid('ff02'), notify: Guid('ff01'));
    }
    return null;
  }

  static const Duration _connectTimeout = Duration(seconds: 15);
  static const Duration _writeGap = Duration(milliseconds: 30);
  static const int _maxResponseBytes = 512;

  BluetoothDevice? _device;
  BluetoothCharacteristic? _writeCharacteristic;
  String? _address;
  StreamSubscription<List<int>>? _notifySubscription;
  StreamSubscription<BluetoothConnectionState>? _connectionSubscription;
  final BytesBuilder _buffer = BytesBuilder(copy: false);
  _LineWaiter? _waiter;
  bool _linkAlive = false;

  @override
  void Function()? onDisconnected;

  @override
  bool get isConnected =>
      _linkAlive && (_device?.isConnected ?? false) && _address != null;

  @override
  String? get connectedAddress => isConnected ? _address : null;

  @override
  Future<void> connect(
    String address, {
    bool Function()? shouldContinue,
  }) async {
    final normalized = normalizeQzxyBathMac(address) ?? address;
    if (connectedAddress == normalized) return;
    await disconnect();
    _ensureConnectAllowed(shouldContinue);
    await _ensureBluetoothReady();

    final device = await _resolveDevice(normalized);
    _ensureConnectAllowed(shouldContinue);
    try {
      try {
        await device.connect(
          license: License.nonprofit,
          timeout: _connectTimeout,
          mtu: 247,
        );
      } catch (error) {
        if (error is QzxyBathBleException || _isBlePermissionError(error)) {
          rethrow;
        }
        // 个别机型/固件拒绝 MTU 协商，退回默认 MTU 再试一次。
        try {
          await device.disconnect();
        } catch (_) {}
        _ensureConnectAllowed(shouldContinue);
        await device.connect(
          license: License.nonprofit,
          timeout: _connectTimeout,
          mtu: null,
        );
      }
      _ensureConnectAllowed(shouldContinue);
      final services = await device.discoverServices(
        subscribeToServicesChanged: false,
      );
      BluetoothCharacteristic? writeChar;
      BluetoothCharacteristic? notifyChar;
      for (final service in services) {
        final pair = channelsFor(service.uuid);
        if (pair == null) continue;
        final writer = service.characteristics
            .where(
              (c) =>
                  c.uuid == pair.write &&
                  (c.properties.write || c.properties.writeWithoutResponse),
            )
            .firstOrNull;
        final reader = service.characteristics
            .where(
              (c) =>
                  c.uuid == pair.notify &&
                  (c.properties.notify || c.properties.indicate),
            )
            .firstOrNull;
        if (writer == null || reader == null) continue;
        writeChar = writer;
        notifyChar = reader;
        if (service.uuid == Guid(serviceUuid)) break;
      }
      if (writeChar == null || notifyChar == null) {
        throw const QzxyBathBleException('蓝牙已连接，未找到水表数据通道');
      }
      await notifyChar.setNotifyValue(true, timeout: 2);
      _ensureConnectAllowed(shouldContinue);
      _notifySubscription = notifyChar.onValueReceived.listen(_onNotification);

      _device = device;
      _writeCharacteristic = writeChar;
      _address = normalized;
      _linkAlive = true;
      _buffer.clear();
      _waiter = null;
      _connectionSubscription = device.connectionState.listen((state) {
        if (state == BluetoothConnectionState.disconnected &&
            _linkAlive &&
            identical(device, _device)) {
          _linkAlive = false;
          _completeWaiter(null);
          onDisconnected?.call();
        }
      });
    } catch (error) {
      try {
        await device.disconnect();
      } catch (_) {}
      await _cleanup();
      if (error is QzxyBathBleException) rethrow;
      if (_isBlePermissionError(error)) {
        throw const QzxyBathBleException('需要蓝牙/附近设备权限才能连接热水器，请在系统设置中允许后重试');
      }
      throw QzxyBathBleException(bathConnectionMessage('连接热水器失败：$error'));
    }
  }

  void _ensureConnectAllowed(bool Function()? shouldContinue) {
    if (shouldContinue != null && !shouldContinue()) {
      throw const QzxyBathBleException('页面已退到后台，已取消连接热水器');
    }
  }

  Future<void> _ensureBluetoothReady() async {
    if (!await FlutterBluePlus.isSupported) {
      throw const QzxyBathBleException('当前手机不支持低功耗蓝牙');
    }
    // adapterStateNow 只有订阅过 adapterState 后才会被平台状态填充；直接读它
    // 在刚进页面时永远是 unknown，会误报“请先打开系统蓝牙”。
    BluetoothAdapterState state;
    try {
      state = await FlutterBluePlus.adapterState.first.timeout(
        const Duration(seconds: 3),
      );
    } catch (_) {
      state = FlutterBluePlus.adapterStateNow;
    }
    if (state == BluetoothAdapterState.unavailable) {
      throw const QzxyBathBleException('当前手机不支持低功耗蓝牙');
    }
    if (state == BluetoothAdapterState.off ||
        state == BluetoothAdapterState.turningOff) {
      throw const QzxyBathBleException('请先打开系统蓝牙');
    }
    // unknown / unauthorized 交给 flutter_blue_plus 在扫描、连接时弹出系统授权。
  }

  Future<BluetoothDevice> _resolveDevice(String address) async {
    final target = normalizeQzxyBathMac(address) ?? address.toUpperCase();
    final targetHex = target.replaceAll(':', '').toUpperCase();
    final known = FlutterBluePlus.lastScanResults
        .where(
          (r) =>
              (normalizeQzxyBathMac(r.device.remoteId.str) ??
                      r.device.remoteId.str)
                  .toUpperCase() ==
              target,
        )
        .toList();
    if (known.isNotEmpty) return known.first.device;
    final exact = await _scanFor(
      withRemoteIds: [target],
      match: (result) =>
          (normalizeQzxyBathMac(result.device.remoteId.str) ??
                  result.device.remoteId.str)
              .toUpperCase() ==
          target,
    );
    if (exact != null) return exact;
    // 空口广播地址的首字节可能与台账不同（00→C0）；再扫一圈，用广播名最后
    // 12 位编号的后 10 位匹配，找到真实在广播的设备地址。
    final suffix = targetHex.length == 12 ? targetHex.substring(2) : targetHex;
    final named = await _scanFor(
      match: (result) {
        final name = result.advertisementData.advName.trim().isNotEmpty
            ? result.advertisementData.advName.trim()
            : result.device.platformName.trim();
        if (!isQzxyBathAdvertisedName(name)) return false;
        final advertised = parseQzxyBathQrMac(name);
        if (advertised == null) return false;
        final hex = advertised.replaceAll(':', '').toUpperCase();
        return hex == targetHex ||
            (hex.length == 12 &&
                suffix.length == 10 &&
                hex.substring(2) == suffix);
      },
    );
    if (named != null) return named;
    // 部分 Android 机型允许直接用 MAC 发起 BLE 连接；失败时 connect 会报错。
    return BluetoothDevice.fromId(target);
  }

  Future<BluetoothDevice?> _scanFor({
    List<String> withRemoteIds = const [],
    Duration timeout = const Duration(seconds: 4),
    required bool Function(ScanResult result) match,
  }) async {
    final completer = Completer<BluetoothDevice?>();
    final subscription = FlutterBluePlus.scanResults.listen((results) {
      for (final result in results) {
        if (!match(result)) continue;
        if (!completer.isCompleted) completer.complete(result.device);
        return;
      }
    });
    try {
      await FlutterBluePlus.startScan(
        withRemoteIds: withRemoteIds,
        timeout: timeout,
        androidScanMode: AndroidScanMode.lowLatency,
      );
      return await completer.future.timeout(timeout, onTimeout: () => null);
    } catch (_) {
      return null;
    } finally {
      await subscription.cancel();
      try {
        await FlutterBluePlus.stopScan();
      } catch (_) {}
    }
  }

  void _onNotification(List<int> chunk) {
    if (chunk.isEmpty) return;
    _buffer.add(chunk);
    while (true) {
      final current = _buffer.toBytes();
      final newline = current.indexOf(0x0a);
      if (newline < 0) {
        if (current.length > _maxResponseBytes) {
          _buffer.clear();
          _completeWaiter(null);
        }
        return;
      }
      final line = Uint8List.fromList(current.sublist(0, newline + 1));
      _buffer.clear();
      final rest = current.sublist(newline + 1);
      if (rest.isNotEmpty) _buffer.add(rest);
      final waiter = _waiter;
      if (waiter == null) continue;
      if (waiter.accept == null || waiter.accept!(line)) {
        _completeWaiter(line);
        return;
      }
    }
  }

  void _completeWaiter(Uint8List? line) {
    final waiter = _waiter;
    _waiter = null;
    if (waiter != null && !waiter.completer.isCompleted) {
      waiter.completer.complete(line);
    }
  }

  @override
  Future<Uint8List?> exchange(
    List<int> payload, {
    Duration timeout = const Duration(seconds: 5),
    bool Function(Uint8List line)? accept,
  }) async {
    final device = _device;
    final characteristic = _writeCharacteristic;
    if (!isConnected || device == null || characteristic == null) {
      return null;
    }
    // 丢弃上一轮遗留的通知，避免把旧回包当成本次应答。
    _buffer.clear();
    final waiter = _LineWaiter(accept, Completer<Uint8List?>());
    _waiter = waiter;
    try {
      final chunkSize = (device.mtuNow - 3).clamp(20, 512);
      var offset = 0;
      while (offset < payload.length) {
        final end = (offset + chunkSize) < payload.length
            ? offset + chunkSize
            : payload.length;
        final chunk = payload.sublist(offset, end);
        await characteristic.write(
          chunk,
          withoutResponse: !characteristic.properties.write,
          timeout: 5,
        );
        offset = end;
        if (offset < payload.length) {
          await Future<void>.delayed(_writeGap);
        }
      }
      final line = await waiter.completer.future.timeout(
        timeout,
        onTimeout: () {
          if (identical(_waiter, waiter)) _waiter = null;
          return null;
        },
      );
      if (line == null) {
        await disconnect();
      }
      return line;
    } catch (_) {
      if (identical(_waiter, waiter)) _waiter = null;
      await disconnect();
      return null;
    }
  }

  @override
  Future<List<QzxyBathNearbyDevice>> discover({
    Duration timeout = const Duration(seconds: 8),
  }) async {
    await _ensureBluetoothReady();
    final found = <String, QzxyBathNearbyDevice>{};
    final subscription = FlutterBluePlus.scanResults.listen((results) {
      for (final result in results) {
        final name = result.advertisementData.advName.trim().isNotEmpty
            ? result.advertisementData.advName.trim()
            : result.device.platformName.trim();
        if (!isQzxyBathAdvertisedName(name)) continue;
        final address = normalizeQzxyBathMac(result.device.remoteId.str);
        if (address == null) continue;
        final existing = found[address];
        if (existing == null || result.rssi > existing.rssi) {
          found[address] = QzxyBathNearbyDevice(
            address: address,
            name: name,
            rssi: result.rssi,
          );
        }
      }
    });
    try {
      await FlutterBluePlus.startScan(
        timeout: timeout,
        androidScanMode: AndroidScanMode.lowLatency,
      );
      await Future<void>.delayed(timeout + const Duration(milliseconds: 300));
      await FlutterBluePlus.stopScan();
    } catch (error) {
      try {
        await FlutterBluePlus.stopScan();
      } catch (_) {}
      if (_isBlePermissionError(error)) {
        throw const QzxyBathBleException('需要蓝牙/附近设备权限才能搜索水表，请在系统设置中允许后重试');
      }
      throw QzxyBathBleException('搜索蓝牙设备失败：$error');
    } finally {
      await subscription.cancel();
    }
    final list = found.values.toList()
      ..sort((a, b) => b.rssi.compareTo(a.rssi));
    return list;
  }

  @override
  Future<void> stopScan() async {
    try {
      await FlutterBluePlus.stopScan();
    } catch (_) {}
  }

  @override
  Future<void> disconnect() async {
    final device = _device;
    _linkAlive = false;
    _completeWaiter(null);
    await _notifySubscription?.cancel();
    _notifySubscription = null;
    await _connectionSubscription?.cancel();
    _connectionSubscription = null;
    try {
      await device?.disconnect(timeout: 5, androidDelay: 0);
    } catch (_) {}
    await _cleanup();
  }

  Future<void> _cleanup() async {
    _device = null;
    _writeCharacteristic = null;
    _address = null;
    _buffer.clear();
    _waiter = null;
  }
}

class _LineWaiter {
  _LineWaiter(this.accept, this.completer);

  final bool Function(Uint8List line)? accept;
  final Completer<Uint8List?> completer;
}

/// 流程层最小 Link 接口（与 QzxyBathWaterFlow 对应）。
abstract interface class QzxyBathDeviceLink {
  Future<Uint8List?> request(
    int functionCode,
    List<int> payload,
    int timeoutMillis,
  );

  Future<Uint8List?> sendWire(
    int functionCode,
    List<int> wire,
    int timeoutMillis,
  );

  Future<bool> reconnect();
}

/// 把字节流传输层适配成流程层要的「发帧 → 校验功能码 → 返回原始回包」。
class QzxyBathBleDeviceLink implements QzxyBathDeviceLink {
  QzxyBathBleDeviceLink({
    required this.transport,
    required this.address,
    this.canConnect,
  });

  final QzxyBathBleTransport transport;
  final String address;
  final bool Function()? canConnect;
  String? lastConnectError;

  Future<bool> ensureConnected() => _ensureConnected();

  Future<bool> _ensureConnected() async {
    if (transport.connectedAddress?.toUpperCase() == address.toUpperCase()) {
      return true;
    }
    if (canConnect != null && !canConnect!()) {
      lastConnectError = '页面已退到后台，已停止连接热水器';
      return false;
    }
    try {
      await transport.connect(address, shouldContinue: canConnect);
      if (canConnect != null && !canConnect!()) {
        await transport.disconnect();
        lastConnectError = '页面已退到后台，已停止连接热水器';
        return false;
      }
      lastConnectError = null;
      return true;
    } catch (error) {
      lastConnectError = error is QzxyBathBleException
          ? error.message
          : error.toString();
      return false;
    }
  }

  bool _accept(int expectedFunctionCode, Uint8List line) {
    final frame = QzxyBathFrame.unwrap(line);
    if (frame == null) return false;
    final parsed = QzxyBathFrame.parseFrame(frame);
    return parsed != null && parsed.functionCode == expectedFunctionCode;
  }

  @override
  Future<Uint8List?> request(
    int functionCode,
    List<int> payload,
    int timeoutMillis,
  ) async {
    if (!await _ensureConnected()) return null;
    final frame = QzxyBathFrame.encode(functionCode, payload);
    return transport.exchange(
      QzxyBathFrame.wrap(frame),
      timeout: Duration(milliseconds: timeoutMillis),
      accept: (line) => _accept(functionCode, line),
    );
  }

  @override
  Future<Uint8List?> sendWire(
    int functionCode,
    List<int> wire,
    int timeoutMillis,
  ) async {
    if (!await _ensureConnected()) return null;
    return transport.exchange(
      wire,
      timeout: Duration(milliseconds: timeoutMillis),
      accept: (line) => _accept(functionCode, line),
    );
  }

  @override
  Future<bool> reconnect() async {
    await transport.disconnect();
    return _ensureConnected();
  }
}
