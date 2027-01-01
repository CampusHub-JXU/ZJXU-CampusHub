import 'dart:convert';

import '../../core/auth/shared_auth_storage.dart';

import 'qzxy_bath_api.dart';
import 'qzxy_bath_protocol.dart';

/// 已绑定的宿舍热水器（地址 + 展示名 + 最近一次服务端设备信息）。
class QzxyBathBoundDevice {
  const QzxyBathBoundDevice({
    required this.macAddress,
    required this.name,
    this.info,
    this.boundAtMillis,
  });

  final String macAddress;
  final String name;
  final QzxyBathDeviceInfo? info;
  final int? boundAtMillis;

  bool get projectOnly =>
      isQzxyProjectCode(macAddress) ||
      isQzxyProjectName(name) ||
      info?.projectOnly == true;

  QzxyBathBoundDevice copyWith({String? name, QzxyBathDeviceInfo? info}) =>
      QzxyBathBoundDevice(
        macAddress: macAddress,
        name: name ?? this.name,
        info: info ?? this.info,
        boundAtMillis: boundAtMillis,
      );

  Map<String, dynamic> toJson() => {
    'macAddress': macAddress,
    'name': name,
    'info': info?.toJson(),
    'boundAtMillis': boundAtMillis,
  };

  static QzxyBathBoundDevice? fromJson(dynamic value) {
    if (value is! Map) return null;
    final map = value.map((key, item) => MapEntry(key.toString(), item));
    final address = map['macAddress']?.toString().trim() ?? '';
    if (address.isEmpty) return null;
    final rawAt = map['boundAtMillis'];
    return QzxyBathBoundDevice(
      macAddress: address,
      name: map['name']?.toString().trim().isNotEmpty == true
          ? map['name'].toString().trim()
          : '宿舍热水器',
      info: QzxyBathDeviceInfo.fromJson(map['info']),
      boundAtMillis: rawAt is int
          ? rawAt
          : int.tryParse(rawAt?.toString() ?? ''),
    );
  }
}

/// 本次登录的会话与绑定设备同存一处：换号登录或退出时不会把上一账号的设备带过去。
class QzxyBathStoredState {
  const QzxyBathStoredState({this.session, this.device});

  final QzxyBathSession? session;
  final QzxyBathBoundDevice? device;

  Map<String, dynamic> toJson() => {
    'session': session?.toJson(),
    'device': device?.toJson(),
  };

  static QzxyBathStoredState? fromJson(dynamic value) {
    if (value is! Map) return null;
    final map = value.map((key, item) => MapEntry(key.toString(), item));
    final session = QzxyBathSession.fromJson(map['session']);
    if (session == null) return null;
    return QzxyBathStoredState(
      session: session,
      device: QzxyBathBoundDevice.fromJson(map['device']),
    );
  }
}

abstract interface class QzxyBathPersistentStore {
  Future<QzxyBathStoredState?> read();

  Future<void> write(QzxyBathStoredState state);

  Future<void> clear();
}

class SecureQzxyBathStore implements QzxyBathPersistentStore {
  SecureQzxyBathStore({SharedAuthStorage? storage})
    : storage = storage ?? SharedAuthStorage.instance;

  static const String _key = 'qzxy_bath_qzxy_state_v1';

  final SharedAuthStorage storage;

  @override
  Future<QzxyBathStoredState?> read() async {
    final raw = await storage.read(key: _key);
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      return QzxyBathStoredState.fromJson(jsonDecode(raw));
    } catch (_) {
      // 旧格式或损坏的登录态不阻塞页面，直接当作未登录。
      return null;
    }
  }

  @override
  Future<void> write(QzxyBathStoredState state) {
    return storage.write(key: _key, value: jsonEncode(state.toJson()));
  }

  @override
  Future<void> clear() => storage.delete(key: _key);
}

class MemoryQzxyBathStore implements QzxyBathPersistentStore {
  QzxyBathStoredState? state;

  MemoryQzxyBathStore({this.state});

  @override
  Future<QzxyBathStoredState?> read() async => state;

  @override
  Future<void> write(QzxyBathStoredState state) async {
    this.state = state;
  }

  @override
  Future<void> clear() async {
    state = null;
  }
}
