import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart' show Guid;
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_api.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_ble.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_protocol.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_service.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_store.dart';

const _session = QzxyBathSession(
  loginCode: 'LOGINCODE',
  userId: 'U1',
  accountId: '9',
  projectId: '42',
  telephone: '13800138000',
  name: '测试',
);

const _deviceInfo = QzxyBathDeviceInfo(
  deviceId: '7',
  deviceName: '热水-嘉兴大学-学生公寓HX6-1层-111房',
  macAddress: '001122334455',
  bigTypeId: '0',
  smallTypeId: '0',
  buildingName: '学生公寓HX6',
  roomName: '111房',
);

final _boundDevice = QzxyBathBoundDevice(
  macAddress: 'C0:11:22:33:44:55',
  name: _deviceInfo.title,
  info: _deviceInfo,
);

Uint8List _responseFrame(int functionCode, List<int> payload) {
  final length = payload.length + 3;
  final frame = Uint8List(6 + payload.length + 2);
  frame[0] = 0x60;
  frame[1] = (length >> 8) & 0xff;
  frame[2] = length & 0xff;
  frame[3] = 0x81;
  frame[4] = functionCode;
  frame[5] = 0x00;
  frame.setRange(6, 6 + payload.length, payload);
  var sum = 0x81 + functionCode;
  for (final byte in payload) {
    sum += byte & 0xff;
  }
  frame[6 + payload.length] = sum & 0xff;
  frame[7 + payload.length] = 0x16;
  return frame;
}

Uint8List _wrappedResponse(int functionCode, List<int> payload) =>
    QzxyBathFrame.wrap(_responseFrame(functionCode, payload));

Uint8List _statePayload(int state) {
  final payload = Uint8List(25);
  payload[0] = 0x80;
  payload[4] = 0x2a;
  payload[8] = 0x07;
  payload[12] = 0x09;
  for (var i = 0; i < 6; i++) {
    payload[13 + i] = 0x10 + i;
  }
  payload[19] = state;
  payload[21] = 0x12;
  payload[22] = 0x34;
  payload[23] = 0x00;
  payload[24] = 0x00;
  return payload;
}

Uint8List _consumptionPayload() {
  final payload = Uint8List(42);
  payload[0] = 0x80;
  for (var i = 1; i < payload.length; i++) {
    payload[i] = i & 0xff;
  }
  ByteData.sublistView(payload)
    ..setUint32(7, 42)
    ..setUint32(11, 7)
    ..setUint32(15, 9);
  return payload;
}

String _downDataHex() {
  final frame = QzxyBathFrame.encode(QzxyBathCommand.downRate, [0x80, 1, 2]);
  return qzxyBathBytesToHex(QzxyBathFrame.wrap(frame));
}

class _FakeTransport implements QzxyBathBleTransport {
  @override
  void Function()? onDisconnected;
  String? _address;
  bool _connected = false;
  int connectCalls = 0;
  int disconnectCalls = 0;
  final List<(int, List<int>)> sent = [];
  Future<Uint8List?> Function(int functionCode, List<int> payload)? onExchange;
  List<QzxyBathNearbyDevice> nearby = const [];

  @override
  bool get isConnected => _connected;

  @override
  String? get connectedAddress => _connected ? _address : null;

  @override
  Future<void> connect(
    String address, {
    bool Function()? shouldContinue,
  }) async {
    if (shouldContinue != null && !shouldContinue()) {
      throw const QzxyBathBleException('页面已退到后台，已取消连接热水器');
    }
    connectCalls++;
    _address = normalizeQzxyBathMac(address) ?? address;
    _connected = true;
  }

  @override
  Future<void> disconnect() async {
    disconnectCalls++;
    _connected = false;
    _address = null;
  }

  @override
  Future<Uint8List?> exchange(
    List<int> payload, {
    Duration timeout = const Duration(seconds: 5),
    bool Function(Uint8List line)? accept,
  }) async {
    final text = ascii.decode(payload).trim();
    final frame = QzxyBathFrame.parseFrame(
      qzxyBathHexToBytes(text.startsWith('#') ? text.substring(1) : text)!,
    )!;
    sent.add((frame.functionCode, frame.payload.toList()));
    return onExchange?.call(frame.functionCode, frame.payload);
  }

  @override
  Future<List<QzxyBathNearbyDevice>> discover({
    Duration timeout = const Duration(seconds: 8),
  }) async => nearby;

  @override
  Future<void> stopScan() async {}
}

class _FakeApi extends QzxyBathApi {
  _FakeApi() : super(dio: Dio());

  QzxyBathBalance balance = const QzxyBathBalance(money: '6.500');
  QzxyBathDeviceInfo? info = _deviceInfo;
  int deviceInfoCalls = 0;
  bool expireWallet = false;
  int walletCalls = 0;
  Completer<void>? walletStarted;
  Completer<void>? walletGate;
  int uploadCalls = 0;
  int? uploadErrorCode;
  QzxyBathConsumeResult consumeResult = const QzxyBathConsumeResult(
    consumeMoney: '1234',
  );
  final List<bool> rateOrderLegacyAttempts = [];
  bool failLegacySignature = false;
  bool failRateOrder = false;
  Completer<void>? rateOrderStarted;
  Completer<void>? rateOrderGate;

  @override
  Future<void> sendSmsCode(String phone) async {}

  @override
  Future<QzxyBathSession> loginWithPassword(
    String phone,
    String password,
  ) async => _session;

  @override
  Future<QzxyBathSession> loginWithSms(String phone, String smsCode) async =>
      _session;

  @override
  Future<QzxyBathBalance> wallet(QzxyBathSession session) async {
    walletCalls++;
    if (expireWallet) {
      throw const QzxyBathSessionExpiredException();
    }
    walletStarted?.complete();
    final gate = walletGate;
    if (gate != null) await gate.future;
    return balance;
  }

  @override
  Future<QzxyBathDeviceInfo?> deviceInfo(
    QzxyBathSession session,
    String macAddress,
  ) async {
    deviceInfoCalls++;
    return info;
  }

  @override
  Future<QzxyBathRateOrderData> rateOrder(
    QzxyBathSession session,
    QzxyBathRateOrderRequest request, {
    bool useLegacyFieldNames = true,
  }) async {
    rateOrderLegacyAttempts.add(useLegacyFieldNames);
    if (useLegacyFieldNames && failLegacySignature) {
      throw const QzxyBathApiException('签名校验未通过', errorCode: 170);
    }
    rateOrderStarted?.complete();
    final gate = rateOrderGate;
    if (gate != null) await gate.future;
    if (failRateOrder) {
      throw const QzxyBathApiException('服务暂时不可用', errorCode: 500);
    }
    return QzxyBathRateOrderData(
      downData: _downDataHex(),
      preDeductMoney: '5000',
      orderNo: 'ORDER1',
      usedLegacyFields: useLegacyFieldNames,
    );
  }

  @override
  Future<QzxyBathConsumeResult> uploadConsume(
    QzxyBathSession session, {
    required String xfData,
    required String randomNumber,
    required String protocolType,
  }) async {
    uploadCalls++;
    if (uploadErrorCode != null) {
      throw QzxyBathApiException('结算未通过', errorCode: uploadErrorCode!);
    }
    return consumeResult;
  }
}

QzxyBathService _boundService({
  required _FakeApi api,
  required _FakeTransport transport,
  required MemoryQzxyBathStore store,
  Future<bool> Function()? permissionRequester,
}) {
  return QzxyBathService(
    api: api,
    store: store,
    transport: transport,
    permissionRequester: permissionRequester ?? () async => true,
  );
}

void main() {
  test('水表只接受明确的同服务通道，排除系统服务并兼容长短 UUID', () {
    expect(FlutterBluePlusTransport.channelsFor(Guid('1801')), isNull);
    expect(FlutterBluePlusTransport.channelsFor(Guid('1800')), isNull);
    final pair = FlutterBluePlusTransport.channelsFor(
      Guid('0000ff00-0000-1000-8000-00805f9b34fb'),
    )!;
    expect(pair.write, Guid('FF02'));
    expect(pair.notify, Guid('FF01'));
    final issc = FlutterBluePlusTransport.channelsFor(
      Guid(FlutterBluePlusTransport.serviceUuid),
    )!;
    expect(issc.write, Guid(FlutterBluePlusTransport.writeUuid));
    expect(issc.notify, Guid(FlutterBluePlusTransport.notifyUuid));
  });

  group('会话与绑定', () {
    test('restore 恢复已保存的会话和绑定设备', () async {
      final store = MemoryQzxyBathStore(
        state: QzxyBathStoredState(session: _session, device: _boundDevice),
      );
      final service = _boundService(
        api: _FakeApi(),
        transport: _FakeTransport(),
        store: store,
      );
      await service.restore();
      expect(service.snapshot.initializing, isFalse);
      expect(service.snapshot.session?.loginCode, 'LOGINCODE');
      expect(service.snapshot.device?.macAddress, 'C0:11:22:33:44:55');
      expect(service.snapshot.device?.info?.macAddress, '001122334455');
    });

    test('密码登录后保存会话并刷新余额', () async {
      final api = _FakeApi();
      final store = MemoryQzxyBathStore();
      final transport = _FakeTransport();
      final service = _boundService(
        api: api,
        transport: transport,
        store: store,
      );
      await service.restore();
      await service.loginWithPassword('13800138000', 'password');
      expect(service.snapshot.session?.userId, 'U1');
      expect(service.snapshot.device, isNull);
      expect(service.snapshot.balance?.text, '6.500');
      expect(store.state?.session?.loginCode, 'LOGINCODE');
      expect(api.walletCalls, 1);
    });

    test('bindByMac 保存 BLE 地址和服务端登记 MAC', () async {
      final api = _FakeApi();
      final store = MemoryQzxyBathStore(
        state: const QzxyBathStoredState(session: _session),
      );
      final service = _boundService(
        api: api,
        transport: _FakeTransport(),
        store: store,
      );
      await service.restore();
      final info = await service.bindByMac(
        'C0:11:22:33:44:55',
        confirm: (_) async => true,
      );
      expect(info?.deviceName, _deviceInfo.deviceName);
      expect(service.snapshot.device?.macAddress, 'C0:11:22:33:44:55');
      expect(service.snapshot.device?.info?.macAddress, '001122334455');
      expect(store.state?.device?.macAddress, 'C0:11:22:33:44:55');
    });

    test('服务端找不到设备时不保存绑定', () async {
      final api = _FakeApi()..info = null;
      final store = MemoryQzxyBathStore(
        state: const QzxyBathStoredState(session: _session),
      );
      final service = _boundService(
        api: api,
        transport: _FakeTransport(),
        store: store,
      );
      await service.restore();
      await expectLater(
        service.bindByMac('C0:11:22:33:44:55', confirm: (_) async => true),
        throwsA(isA<QzxyBathApiException>()),
      );
      expect(service.snapshot.device, isNull);
      expect(service.snapshot.busy, isFalse);
    });

    test('设备信息解析并保存服务端 realMac', () {
      final info = QzxyBathDeviceInfo.fromJson({
        'deviceName': '热水-测试',
        'macAddress': '00:00:00:00:02:14',
        'realMac': 'C0:AA:BB:CC:DD:EE',
      });
      expect(info?.macAddress, '00:00:00:00:02:14');
      expect(info?.realMac, 'C0:AA:BB:CC:DD:EE');
      expect(info?.toJson()['realMac'], 'C0:AA:BB:CC:DD:EE');
    });

    test('公寓项目码不能保存为水表，旧占位记录不连接、不下单', () async {
      final project = parseQzxyBathQrMac('KLCXKJ-Water,G,000000000214')!;
      final transport = _FakeTransport();
      final api = _FakeApi();
      final store = MemoryQzxyBathStore(
        state: QzxyBathStoredState(
          session: _session,
          device: QzxyBathBoundDevice(
            macAddress: project,
            name: '热水-绑定项目专用-请勿登记',
          ),
        ),
      );
      final service = _boundService(
        api: api,
        transport: transport,
        store: store,
      );
      await service.restore();
      await service.refresh();
      expect(service.snapshot.needsMeter, isTrue);
      expect(transport.connectedAddress, isNull);
      expect(api.deviceInfoCalls, 0);
      await expectLater(
        service.bindByMac(project, confirm: (_) async => true),
        throwsA(isA<QzxyBathApiException>()),
      );
      await expectLater(
        service.startWater(),
        throwsA(isA<QzxyBathApiException>()),
      );
      expect(transport.connectedAddress, isNull);
      expect(store.state?.device?.macAddress, project);
    });

    test('拒绝不相干的设备，用户取消时不覆盖绑定', () async {
      final store = MemoryQzxyBathStore(
        state: const QzxyBathStoredState(session: _session),
      );
      final service = _boundService(
        api: _FakeApi(),
        transport: _FakeTransport(),
        store: store,
      );
      await service.restore();
      await expectLater(
        service.bindByMac('AA:BB:CC:DD:EE:01', confirm: (_) async => true),
        throwsA(isA<QzxyBathApiException>()),
      );
      expect(
        await service.bindByMac(
          'C0:11:22:33:44:55',
          confirm: (_) async => false,
        ),
        isNull,
      );
      expect(store.state?.device, isNull);
      expect(
        parseQzxyBathQrMac(
          'https://example.org/?macAddress=AA%3ABB%3ACC%3ADD%3AEE%3AFF&other=123456789012',
        ),
        'AA:BB:CC:DD:EE:FF',
      );
      expect(parseQzxyBathQrMac('001122334455,112233445566'), isNull);
    });

    test('台账 MAC 缺少 realMac 时换算为 C0 广播地址连接', () async {
      const info = QzxyBathDeviceInfo(
        deviceName: '热水-学生公寓测试房间',
        macAddress: '001122334455',
      );
      final transport = _FakeTransport()
        ..onExchange = (functionCode, payload) async {
          if (functionCode == QzxyBathCommand.queryDevice) {
            return _wrappedResponse(functionCode, _statePayload(0));
          }
          return null;
        };
      final store = MemoryQzxyBathStore(
        state: const QzxyBathStoredState(
          session: _session,
          device: QzxyBathBoundDevice(
            macAddress: '00:11:22:33:44:55',
            name: '热水-学生公寓测试房间',
            info: info,
            boundAtMillis: 1,
          ),
        ),
      );
      final service = _boundService(
        api: _FakeApi()..info = info,
        transport: transport,
        store: store,
      );
      await service.restore();
      await service.refresh();
      expect(service.snapshot.bleState?.deviceState, 0);
      expect(service.readyToStart, isTrue);
      expect(transport.connectCalls, 1);
      expect(transport.connectedAddress, isNull);
    });

    test('旧绑定记录刷新时补查 realMac 并用于蓝牙连接', () async {
      const oldInfo = QzxyBathDeviceInfo(
        deviceName: '旧设备名',
        macAddress: '001122334455',
      );
      const newInfo = QzxyBathDeviceInfo(
        deviceName: '热水-新设备名',
        macAddress: '001122334455',
        realMac: 'C0:AA:BB:CC:DD:EE',
      );
      final transport = _FakeTransport()
        ..onExchange = (functionCode, payload) async {
          if (functionCode == QzxyBathCommand.queryDevice) {
            return _wrappedResponse(functionCode, _statePayload(0));
          }
          return null;
        };
      final store = MemoryQzxyBathStore(
        state: const QzxyBathStoredState(
          session: _session,
          device: QzxyBathBoundDevice(
            macAddress: '00:11:22:33:44:55',
            name: '旧设备名',
            info: oldInfo,
            boundAtMillis: 1,
          ),
        ),
      );
      final api = _FakeApi()..info = newInfo;
      final service = _boundService(
        api: api,
        transport: transport,
        store: store,
      );
      await service.restore();
      await service.refresh();
      expect(api.deviceInfoCalls, 1);
      expect(service.snapshot.device?.name, '热水-新设备名');
      expect(service.snapshot.device?.info?.realMac, 'C0:AA:BB:CC:DD:EE');
      expect(store.state?.device?.info?.realMac, 'C0:AA:BB:CC:DD:EE');
      expect(service.snapshot.bleState?.deviceState, 0);
      expect(transport.connectCalls, 1);
      expect(transport.connectedAddress, isNull);
    });

    test('刷新时读取余额和蓝牙设备状态', () async {
      final api = _FakeApi();
      final transport = _FakeTransport()
        ..onExchange = (functionCode, payload) async {
          if (functionCode == QzxyBathCommand.queryDevice) {
            return _wrappedResponse(functionCode, _statePayload(0));
          }
          return null;
        };
      final store = MemoryQzxyBathStore(
        state: QzxyBathStoredState(session: _session, device: _boundDevice),
      );
      final service = _boundService(
        api: api,
        transport: transport,
        store: store,
      );
      await service.restore();
      await service.refresh();
      expect(service.snapshot.balance?.text, '6.500');
      expect(service.snapshot.updatedAt, isNotNull);
      expect(service.snapshot.bleState?.deviceState, 0);
      expect(service.snapshot.bleError, isNull);
      expect(service.snapshot.refreshing, isFalse);
      expect(service.readyToStart, isTrue);
      expect(transport.connectedAddress, isNull);
    });

    test('余额接口返回登录失效时清空会话', () async {
      final api = _FakeApi()..expireWallet = true;
      final store = MemoryQzxyBathStore(
        state: QzxyBathStoredState(session: _session, device: _boundDevice),
      );
      final service = _boundService(
        api: api,
        transport: _FakeTransport(),
        store: store,
      );
      await service.restore();
      await service.refresh();
      expect(service.snapshot.session, isNull);
      expect(service.snapshot.device, isNull);
      expect(service.snapshot.sessionExpired, isTrue);
      expect(store.state, isNull);
    });

    test('搜索附近水表返回广播设备', () async {
      final transport = _FakeTransport()
        ..nearby = const [
          QzxyBathNearbyDevice(
            address: 'C0:11:22:33:44:55',
            name: 'KLCXKJ-Water,G,490067305242',
            rssi: -55,
          ),
        ];
      final store = MemoryQzxyBathStore(
        state: const QzxyBathStoredState(session: _session),
      );
      final service = _boundService(
        api: _FakeApi(),
        transport: transport,
        store: store,
      );
      await service.restore();
      final devices = await service.scanNearby();
      expect(devices.single.address, 'C0:11:22:33:44:55');
    });
  });

  group('开关水流程', () {
    test('开始用水成功进入用水中，并可在签名 170 时回退新口径', () async {
      final api = _FakeApi()..failLegacySignature = true;
      var deviceState = 0;
      final transport = _FakeTransport()
        ..onExchange = (functionCode, payload) async {
          switch (functionCode) {
            case QzxyBathCommand.queryDevice:
              return _wrappedResponse(functionCode, _statePayload(deviceState));
            case QzxyBathCommand.downRate:
              deviceState = 1;
              return _wrappedResponse(functionCode, [0x80]);
          }
          return null;
        };
      final store = MemoryQzxyBathStore(
        state: QzxyBathStoredState(session: _session, device: _boundDevice),
      );
      final service = _boundService(
        api: api,
        transport: transport,
        store: store,
      );
      await service.restore();
      await service.startWater();
      expect(api.rateOrderLegacyAttempts, [true, false]);
      expect(service.snapshot.inUse, isTrue);
      expect(service.snapshot.hasPendingOpen, isFalse);
      expect(service.snapshot.matchesMeterAccount, isTrue);
      expect(transport.connectedAddress, isNotNull);
      expect(
        transport.sent.any((item) => item.$1 == QzxyBathCommand.downRate),
        isTrue,
      );
      await service.refresh();
      expect(service.snapshot.inUse, isTrue);
      expect(service.snapshot.bleState?.deviceState, 1);
      expect(transport.connectedAddress, isNotNull);
    });

    test('水表留着上一位记录时，开始用水先自动补结算并清除旧记录再开阀', () async {
      final api = _FakeApi();
      var deviceState = 3;
      final transport = _FakeTransport()
        ..onExchange = (code, payload) async {
          switch (code) {
            case QzxyBathCommand.queryDevice:
              return _wrappedResponse(code, _statePayload(deviceState));
            case QzxyBathCommand.collectConsume:
              final foreign = _consumptionPayload();
              foreign[18] = 10;
              return _wrappedResponse(code, foreign);
            case QzxyBathCommand.clearConsume:
              deviceState = 0;
              return _wrappedResponse(code, [0x80]);
            case QzxyBathCommand.downRate:
              deviceState = 1;
              return _wrappedResponse(code, [0x80]);
          }
          return null;
        };
      final service = _boundService(
        api: api,
        transport: transport,
        store: MemoryQzxyBathStore(
          state: QzxyBathStoredState(session: _session, device: _boundDevice),
        ),
      );
      await service.restore();
      await service.startWater();
      expect(api.uploadCalls, 1);
      expect(service.snapshot.inUse, isTrue);
      final clearIndex = transport.sent.indexWhere(
        (item) => item.$1 == QzxyBathCommand.clearConsume,
      );
      final openIndex = transport.sent.indexWhere(
        (item) => item.$1 == QzxyBathCommand.downRate,
      );
      expect(clearIndex, isNonNegative);
      expect(openIndex, greaterThan(clearIndex));
      expect(service.snapshot.lastConsumeYuan, isNull);
      await service.refresh();
    });

    test('旧记录消费账号不同时，结束用水仍上传结算并清除，但不记为本账号消费', () async {
      final api = _FakeApi();
      var deviceState = 3;
      final transport = _FakeTransport()
        ..onExchange = (code, payload) async {
          switch (code) {
            case QzxyBathCommand.queryDevice:
              return _wrappedResponse(code, _statePayload(deviceState));
            case QzxyBathCommand.collectConsume:
              final foreign = _consumptionPayload();
              foreign[18] = 10;
              return _wrappedResponse(code, foreign);
            case QzxyBathCommand.clearConsume:
              deviceState = 0;
              return _wrappedResponse(code, [0x80]);
          }
          fail('旧记录应走采集上报清除，不发送其他水表指令');
        };
      final service = _boundService(
        api: api,
        transport: transport,
        store: MemoryQzxyBathStore(
          state: QzxyBathStoredState(session: _session, device: _boundDevice),
        ),
      );
      await service.restore();
      final report = await service.stopWater();
      expect(report.uploaded, isTrue);
      expect(report.cleared, isTrue);
      expect(report.foreignRecord, isTrue);
      expect(api.uploadCalls, 1);
      expect(
        transport.sent
            .where((r) => r.$1 == QzxyBathCommand.clearConsume)
            .length,
        1,
      );
      expect(service.snapshot.lastConsumeYuan, isNull);
      expect(service.snapshot.bleState?.deviceState, 0);
      await service.refresh();
    });

    test('手动清除仍要求记录归属，消费账号不同时不处理', () async {
      final api = _FakeApi();
      final transport = _FakeTransport()
        ..onExchange = (code, payload) async {
          if (code == QzxyBathCommand.queryDevice) {
            return _wrappedResponse(code, _statePayload(3));
          }
          if (code == QzxyBathCommand.collectConsume) {
            final foreign = _consumptionPayload();
            foreign[18] = 10;
            return _wrappedResponse(code, foreign);
          }
          fail('归属不符时不能清除或上传');
        };
      final service = _boundService(
        api: api,
        transport: transport,
        store: MemoryQzxyBathStore(
          state: QzxyBathStoredState(session: _session, device: _boundDevice),
        ),
      );
      await service.restore();
      await expectLater(
        service.clearDeviceRecord(),
        throwsA(
          isA<QzxyBathApiException>().having(
            (error) => error.message,
            'message',
            contains('归属未核实'),
          ),
        ),
      );
      expect(api.uploadCalls, 0);
      expect(
        transport.sent.where((r) => r.$1 == QzxyBathCommand.clearConsume),
        isEmpty,
      );
      expect(transport.connectedAddress, isNull);
    });

    test('结束用水状态 3 直接采集上报并清记录', () async {
      var deviceState = 3;
      final api = _FakeApi();
      final transport = _FakeTransport()
        ..onExchange = (functionCode, payload) async {
          switch (functionCode) {
            case QzxyBathCommand.queryDevice:
              return _wrappedResponse(functionCode, _statePayload(deviceState));
            case QzxyBathCommand.collectConsume:
              return _wrappedResponse(functionCode, _consumptionPayload());
            case QzxyBathCommand.clearConsume:
              deviceState = 0;
              return _wrappedResponse(functionCode, [0x80]);
          }
          return null;
        };
      final store = MemoryQzxyBathStore(
        state: QzxyBathStoredState(session: _session, device: _boundDevice),
      );
      final service = _boundService(
        api: api,
        transport: transport,
        store: store,
      );
      await service.restore();
      final report = await service.stopWater();
      expect(report.uploaded, isTrue);
      expect(report.cleared, isTrue);
      expect(report.consumeYuan, closeTo(1.234, 0.0001));
      expect(service.snapshot.inUse, isFalse);
      expect(service.snapshot.lastConsumeYuan, closeTo(1.234, 0.0001));
      expect(service.snapshot.bleState?.deviceState, 0);
      expect(api.uploadCalls, 1);
      await service.refresh();
      expect(transport.connectedAddress, isNull);
    });

    test('上报 226 重试后仍失败时保留设备记录并返回失败报告', () async {
      final api = _FakeApi()..uploadErrorCode = 226;
      final transport = _FakeTransport()
        ..onExchange = (functionCode, payload) async {
          switch (functionCode) {
            case QzxyBathCommand.queryDevice:
              return _wrappedResponse(functionCode, _statePayload(3));
            case QzxyBathCommand.collectConsume:
              return _wrappedResponse(functionCode, _consumptionPayload());
            case QzxyBathCommand.clearConsume:
              return _wrappedResponse(functionCode, [0x80]);
          }
          return null;
        };
      final store = MemoryQzxyBathStore(
        state: QzxyBathStoredState(session: _session, device: _boundDevice),
      );
      final service = _boundService(
        api: api,
        transport: transport,
        store: store,
      );
      await service.restore();
      final report = await service.stopWater();
      expect(report.uploaded, isFalse);
      expect(report.cleared, isFalse);
      expect(report.uploadError, isNotNull);
      expect(api.uploadCalls, 2);
      expect(
        transport.sent.where((item) => item.$1 == QzxyBathCommand.clearConsume),
        isEmpty,
      );
      expect(service.snapshot.inUse, isFalse);
      expect(transport.connectedAddress, isNull);
    });

    test('未授权蓝牙时刷新记录连接提示，开阀抛出权限提示', () async {
      final transport = _FakeTransport();
      final store = MemoryQzxyBathStore(
        state: QzxyBathStoredState(session: _session, device: _boundDevice),
      );
      final service = _boundService(
        api: _FakeApi(),
        transport: transport,
        store: store,
        permissionRequester: () async => false,
      );
      await service.restore();
      await service.refresh();
      expect(service.snapshot.bleState, isNull);
      expect(service.snapshot.bleError, contains('蓝牙权限'));
      await expectLater(
        service.startWater(),
        throwsA(
          isA<QzxyBathApiException>().having(
            (error) => error.message,
            'message',
            contains('蓝牙权限'),
          ),
        ),
      );
      expect(transport.connectCalls, 0);
    });

    test('退出登录清除会话与绑定', () async {
      final store = MemoryQzxyBathStore(
        state: QzxyBathStoredState(session: _session, device: _boundDevice),
      );
      final service = _boundService(
        api: _FakeApi(),
        transport: _FakeTransport(),
        store: store,
      );
      await service.restore();
      await service.logout();
      expect(service.snapshot.session, isNull);
      expect(service.snapshot.device, isNull);
      expect(store.state, isNull);
    });
  });

  group('共享水表连接生命周期', () {
    _FakeTransport stateTransport({required int Function() readState}) {
      return _FakeTransport()
        ..onExchange = (functionCode, payload) async {
          if (functionCode == QzxyBathCommand.queryDevice) {
            return _wrappedResponse(functionCode, _statePayload(readState()));
          }
          if (functionCode == QzxyBathCommand.downRate) {
            return _wrappedResponse(functionCode, [0x80]);
          }
          return null;
        };
    }

    test('开阀回包超时先保留连接，重发成功后继续用水且不中断连接', () async {
      final api = _FakeApi();
      var state = 0;
      var failDownRate = true;
      final transport = _FakeTransport()
        ..onExchange = (functionCode, payload) async {
          if (functionCode == QzxyBathCommand.queryDevice) {
            return _wrappedResponse(functionCode, _statePayload(state));
          }
          if (functionCode == QzxyBathCommand.downRate) {
            if (failDownRate) return null;
            state = 1;
            return _wrappedResponse(functionCode, [0x80]);
          }
          return null;
        };
      final service = _boundService(
        api: api,
        transport: transport,
        store: MemoryQzxyBathStore(
          state: QzxyBathStoredState(session: _session, device: _boundDevice),
        ),
      );
      await service.restore();
      await expectLater(
        service.startWater(),
        throwsA(isA<QzxyBathApiException>()),
      );
      expect(service.snapshot.hasPendingOpen, isTrue);
      expect(transport.connectedAddress, isNotNull);
      expect(transport.disconnectCalls, 0);

      failDownRate = false;
      await service.resendOpen();
      expect(service.snapshot.inUse, isTrue);
      expect(service.snapshot.hasPendingOpen, isFalse);
      expect(transport.connectedAddress, isNotNull);
      expect(transport.disconnectCalls, 0);

      await service.handlePageClosed();
      expect(service.snapshot.inUse, isTrue);
      expect(transport.connectedAddress, isNotNull);
      expect(transport.disconnectCalls, 0);
    });

    test('待重发开阀时退出页面会释放空闲连接', () async {
      final transport = _FakeTransport()
        ..onExchange = (functionCode, payload) async {
          if (functionCode == QzxyBathCommand.queryDevice) {
            return _wrappedResponse(functionCode, _statePayload(0));
          }
          if (functionCode == QzxyBathCommand.downRate) return null;
          return null;
        };
      final service = _boundService(
        api: _FakeApi(),
        transport: transport,
        store: MemoryQzxyBathStore(
          state: QzxyBathStoredState(session: _session, device: _boundDevice),
        ),
      );
      await service.restore();
      await expectLater(
        service.startWater(),
        throwsA(isA<QzxyBathApiException>()),
      );
      expect(service.snapshot.hasPendingOpen, isTrue);
      expect(transport.connectedAddress, isNotNull);

      await service.handlePageClosed();
      expect(service.snapshot.inUse, isFalse);
      expect(service.snapshot.hasPendingOpen, isTrue);
      expect(transport.connectedAddress, isNull);
    });

    test('清除设备记录后立即断开蓝牙', () async {
      var state = 3;
      final transport = _FakeTransport()
        ..onExchange = (functionCode, payload) async {
          switch (functionCode) {
            case QzxyBathCommand.queryDevice:
              return _wrappedResponse(functionCode, _statePayload(state));
            case QzxyBathCommand.collectConsume:
              return _wrappedResponse(functionCode, _consumptionPayload());
            case QzxyBathCommand.clearConsume:
              state = 0;
              return _wrappedResponse(functionCode, [0x80]);
          }
          return null;
        };
      final service = _boundService(
        api: _FakeApi(),
        transport: transport,
        store: MemoryQzxyBathStore(
          state: QzxyBathStoredState(session: _session, device: _boundDevice),
        ),
      );
      await service.restore();
      await service.clearDeviceRecord();
      expect(service.snapshot.bleState?.deviceState, 0);
      expect(service.snapshot.inUse, isFalse);
      expect(transport.connectedAddress, isNull);
    });

    test('用水中切后台、退出页面和恢复刷新都不释放连接，结算成功后才释放', () async {
      var state = 0;
      final transport = _FakeTransport()
        ..onExchange = (functionCode, payload) async {
          switch (functionCode) {
            case QzxyBathCommand.queryDevice:
              return _wrappedResponse(functionCode, _statePayload(state));
            case QzxyBathCommand.downRate:
              state = 1;
              return _wrappedResponse(functionCode, [0x80]);
            case QzxyBathCommand.endRate:
              state = 3;
              return _wrappedResponse(functionCode, [0x80]);
            case QzxyBathCommand.collectConsume:
              return _wrappedResponse(functionCode, _consumptionPayload());
            case QzxyBathCommand.clearConsume:
              state = 0;
              return _wrappedResponse(functionCode, [0x80]);
          }
          return null;
        };
      final service = _boundService(
        api: _FakeApi(),
        transport: transport,
        store: MemoryQzxyBathStore(
          state: QzxyBathStoredState(session: _session, device: _boundDevice),
        ),
      );
      await service.restore();
      await service.startWater();
      expect(service.snapshot.inUse, isTrue);
      expect(transport.connectedAddress, isNotNull);
      expect(transport.disconnectCalls, 0);

      await service.refresh();
      expect(service.snapshot.inUse, isTrue);
      expect(service.snapshot.bleState?.deviceState, 1);
      expect(transport.connectedAddress, isNotNull);
      expect(transport.disconnectCalls, 0);

      // 用水期间切后台/锁屏/退出页面：必须保持蓝牙连接，不能停水。
      await service.handlePageClosed();
      expect(service.snapshot.inUse, isTrue);
      expect(transport.connectedAddress, isNotNull);
      expect(transport.disconnectCalls, 0);

      // 回到前台刷新状态仍应保持连接。
      service.handlePageOpened();
      await service.refreshAfterResume();
      expect(service.snapshot.inUse, isTrue);
      expect(service.snapshot.bleState?.deviceState, 1);
      expect(transport.connectedAddress, isNotNull);
      expect(transport.disconnectCalls, 0);

      // 停阀、采集、上报、清记录全部完成后才释放连接。
      final report = await service.stopWater();
      expect(report.uploaded, isTrue);
      expect(service.snapshot.inUse, isFalse);
      expect(transport.connectedAddress, isNull);
      expect(transport.disconnectCalls, greaterThan(0));
      await service.refresh();
      expect(service.snapshot.inUse, isFalse);
      expect(transport.connectedAddress, isNull);
    });

    test('停阀失败后仍在用水态时不释放连接，重试结算成功后才释放', () async {
      var state = 0;
      var failQuery = false;
      final transport = _FakeTransport()
        ..onExchange = (functionCode, payload) async {
          switch (functionCode) {
            case QzxyBathCommand.queryDevice:
              if (failQuery) return null;
              return _wrappedResponse(functionCode, _statePayload(state));
            case QzxyBathCommand.downRate:
              state = 1;
              return _wrappedResponse(functionCode, [0x80]);
            case QzxyBathCommand.endRate:
              state = 3;
              return _wrappedResponse(functionCode, [0x80]);
            case QzxyBathCommand.collectConsume:
              return _wrappedResponse(functionCode, _consumptionPayload());
            case QzxyBathCommand.clearConsume:
              state = 0;
              return _wrappedResponse(functionCode, [0x80]);
          }
          return null;
        };
      final service = _boundService(
        api: _FakeApi(),
        transport: transport,
        store: MemoryQzxyBathStore(
          state: QzxyBathStoredState(session: _session, device: _boundDevice),
        ),
      );
      await service.restore();
      await service.startWater();
      expect(service.snapshot.inUse, isTrue);
      expect(transport.connectedAddress, isNotNull);
      expect(transport.disconnectCalls, 0);

      failQuery = true;
      await expectLater(
        service.stopWater(),
        throwsA(isA<QzxyBathApiException>()),
      );
      expect(service.snapshot.inUse, isTrue);
      expect(transport.connectedAddress, isNotNull);
      expect(transport.disconnectCalls, 0);

      failQuery = false;
      final report = await service.stopWater();
      expect(report.uploaded, isTrue);
      expect(service.snapshot.inUse, isFalse);
      expect(transport.connectedAddress, isNull);
      await service.refresh();
      expect(transport.connectedAddress, isNull);
    });

    test('用水中禁止退出登录、解绑和清除记录，不会切断连接', () async {
      var state = 0;
      final transport = _FakeTransport()
        ..onExchange = (functionCode, payload) async {
          if (functionCode == QzxyBathCommand.queryDevice) {
            return _wrappedResponse(functionCode, _statePayload(state));
          }
          if (functionCode == QzxyBathCommand.downRate) {
            state = 1;
            return _wrappedResponse(functionCode, [0x80]);
          }
          return null;
        };
      final service = _boundService(
        api: _FakeApi(),
        transport: transport,
        store: MemoryQzxyBathStore(
          state: QzxyBathStoredState(session: _session, device: _boundDevice),
        ),
      );
      await service.restore();
      await service.startWater();
      expect(service.snapshot.inUse, isTrue);
      expect(transport.connectedAddress, isNotNull);
      expect(transport.disconnectCalls, 0);

      await expectLater(service.logout(), throwsA(isA<QzxyBathApiException>()));
      await expectLater(
        service.unbindDevice(),
        throwsA(isA<QzxyBathApiException>()),
      );
      await expectLater(
        service.clearDeviceRecord(),
        throwsA(isA<QzxyBathApiException>()),
      );
      expect(service.snapshot.inUse, isTrue);
      expect(service.snapshot.session, isNotNull);
      expect(service.snapshot.device, isNotNull);
      expect(transport.connectedAddress, isNotNull);
      expect(transport.disconnectCalls, 0);
    });

    test('用水中登录态失效时也不断开连接、不清空会话，停阀结算后再处理', () async {
      var state = 0;
      final api = _FakeApi();
      final transport = _FakeTransport()
        ..onExchange = (functionCode, payload) async {
          switch (functionCode) {
            case QzxyBathCommand.queryDevice:
              return _wrappedResponse(functionCode, _statePayload(state));
            case QzxyBathCommand.downRate:
              state = 1;
              return _wrappedResponse(functionCode, [0x80]);
            case QzxyBathCommand.endRate:
              state = 3;
              return _wrappedResponse(functionCode, [0x80]);
            case QzxyBathCommand.collectConsume:
              return _wrappedResponse(functionCode, _consumptionPayload());
            case QzxyBathCommand.clearConsume:
              state = 0;
              return _wrappedResponse(functionCode, [0x80]);
          }
          return null;
        };
      final service = _boundService(
        api: api,
        transport: transport,
        store: MemoryQzxyBathStore(
          state: QzxyBathStoredState(session: _session, device: _boundDevice),
        ),
      );
      await service.restore();
      await service.startWater();
      expect(service.snapshot.inUse, isTrue);
      expect(transport.connectedAddress, isNotNull);
      expect(transport.disconnectCalls, 0);

      api.expireWallet = true;
      await service.refresh();
      expect(service.snapshot.inUse, isTrue);
      expect(service.snapshot.session, isNotNull);
      expect(service.snapshot.device, isNotNull);
      expect(transport.connectedAddress, isNotNull);
      expect(transport.disconnectCalls, 0);

      final report = await service.stopWater();
      expect(report.uploaded, isTrue);
      expect(service.snapshot.inUse, isFalse);
      expect(transport.connectedAddress, isNull);

      await service.refresh();
      expect(service.snapshot.sessionExpired, isTrue);
      expect(service.snapshot.session, isNull);
    });

    test('开阀流程进行中关闭页面，开阀成功后保持连接', () async {
      final started = Completer<void>();
      final gate = Completer<void>();
      final api = _FakeApi()
        ..rateOrderStarted = started
        ..rateOrderGate = gate;
      final transport = stateTransport(readState: () => 0);
      final service = _boundService(
        api: api,
        transport: transport,
        store: MemoryQzxyBathStore(
          state: QzxyBathStoredState(session: _session, device: _boundDevice),
        ),
      );
      await service.restore();
      final starting = service.startWater();
      await started.future;
      expect(service.snapshot.busy, isTrue);
      expect(transport.connectedAddress, isNotNull);

      final closing = service.handlePageClosed();
      gate.complete();
      await starting;
      await closing;
      expect(service.snapshot.inUse, isTrue);
      expect(transport.connectedAddress, isNotNull);
      expect(transport.disconnectCalls, 0);
    });

    test('开阀流程进行中关闭页面，开阀失败后释放连接', () async {
      final started = Completer<void>();
      final gate = Completer<void>();
      final api = _FakeApi()
        ..failRateOrder = true
        ..rateOrderStarted = started
        ..rateOrderGate = gate;
      final transport = stateTransport(readState: () => 0);
      final service = _boundService(
        api: api,
        transport: transport,
        store: MemoryQzxyBathStore(
          state: QzxyBathStoredState(session: _session, device: _boundDevice),
        ),
      );
      await service.restore();
      final starting = service.startWater();
      await started.future;
      expect(service.snapshot.busy, isTrue);
      expect(transport.connectedAddress, isNotNull);

      final closing = service.handlePageClosed();
      gate.complete();
      await expectLater(starting, throwsA(isA<QzxyBathApiException>()));
      await closing;
      expect(service.snapshot.inUse, isFalse);
      expect(transport.connectedAddress, isNull);
    });

    test('刷新在余额阶段时关闭页面，后续不再连接水表', () async {
      final started = Completer<void>();
      final gate = Completer<void>();
      final api = _FakeApi()
        ..walletStarted = started
        ..walletGate = gate;
      final transport = stateTransport(readState: () => 0);
      final service = _boundService(
        api: api,
        transport: transport,
        store: MemoryQzxyBathStore(
          state: QzxyBathStoredState(session: _session, device: _boundDevice),
        ),
      );
      await service.restore();
      final refreshing = service.refresh();
      await started.future;
      expect(transport.connectedAddress, isNull);

      final closing = service.handlePageClosed();
      gate.complete();
      await refreshing;
      await closing;
      expect(transport.connectCalls, 0);
      expect(transport.connectedAddress, isNull);

      service.handlePageOpened();
      await service.refreshAfterResume();
      expect(transport.connectCalls, 1);
      expect(service.snapshot.bleState?.deviceState, 0);
      expect(transport.connectedAddress, isNull);
    });

    test('页面退到后台后底层链路不会再发起新连接', () async {
      final transport = _FakeTransport();
      final link = QzxyBathBleDeviceLink(
        transport: transport,
        address: 'C0:11:22:33:44:55',
        canConnect: () => false,
      );
      expect(await link.reconnect(), isFalse);
      expect(transport.connectCalls, 0);
      expect(transport.connectedAddress, isNull);
      expect(link.lastConnectError, contains('后台'));
    });
  });
}
