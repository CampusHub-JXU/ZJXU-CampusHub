import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/app/theme.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_api.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_ble.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_page.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_nearby_sheet.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_protocol.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_service.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_store.dart';
import 'package:material_ui/material_ui.dart';

const _session = QzxyBathSession(
  loginCode: 'LOGINCODE',
  userId: 'U1',
  accountId: 'A1',
  projectId: 'P1',
  telephone: '13800138000',
  name: '测试',
);

const _deviceInfo = QzxyBathDeviceInfo(
  deviceId: '123',
  deviceName: '热水-嘉兴大学-学生公寓HX6-1层-111房',
  macAddress: '001122334455',
  bigTypeId: '0',
  smallTypeId: '0',
);

class _PageFakeApi extends QzxyBathApi {
  _PageFakeApi() : super(dio: Dio());

  QzxyBathBalance balance = const QzxyBathBalance(money: '6.50');
  bool expireWallet = false;
  int loginCalls = 0;
  int rateOrderCalls = 0;
  bool failRateOrderWith204 = false;
  String? lastPhone;
  String? lastPassword;

  @override
  Future<void> sendSmsCode(String phone) async {}

  @override
  Future<QzxyBathSession> loginWithPassword(
    String phone,
    String password,
  ) async {
    loginCalls++;
    lastPhone = phone;
    lastPassword = password;
    return _session;
  }

  @override
  Future<QzxyBathSession> loginWithSms(String phone, String smsCode) async =>
      _session;

  @override
  Future<QzxyBathBalance> wallet(QzxyBathSession session) async {
    if (expireWallet) throw const QzxyBathSessionExpiredException();
    return balance;
  }

  @override
  Future<QzxyBathDeviceInfo?> deviceInfo(
    QzxyBathSession session,
    String macAddress,
  ) async => _deviceInfo;

  @override
  Future<QzxyBathRateOrderData> rateOrder(
    QzxyBathSession session,
    QzxyBathRateOrderRequest request, {
    bool useLegacyFieldNames = true,
  }) async {
    rateOrderCalls++;
    if (failRateOrderWith204) {
      throw const QzxyBathApiException('余额不足', errorCode: 204);
    }
    final frame = QzxyBathFrame.encode(QzxyBathCommand.downRate, [0x80, 1, 2]);
    return QzxyBathRateOrderData(
      downData: qzxyBathBytesToHex(QzxyBathFrame.wrap(frame)),
      preDeductMoney: '5000',
      orderNo: 'ORDER1',
    );
  }
}

class _PageFakeTransport implements QzxyBathBleTransport {
  String? _address;
  bool _connected = false;
  int? deviceState = 0;

  @override
  bool get isConnected => _connected;

  @override
  String? get connectedAddress => _connected ? _address : null;

  @override
  Future<void> connect(String address) async {
    _address = normalizeQzxyBathMac(address) ?? address;
    _connected = true;
  }

  @override
  Future<void> disconnect() async {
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
    );
    if (frame?.functionCode == QzxyBathCommand.downRate) {
      return _wrappedResponse(QzxyBathCommand.downRate, [0x80]);
    }
    if (frame?.functionCode != QzxyBathCommand.queryDevice) return null;
    final data = <int>[
      0x80,
      0,
      0,
      0,
      42,
      0,
      0,
      0,
      7,
      0,
      0,
      0,
      9,
      0x10,
      0x11,
      0x12,
      0x13,
      0x14,
      0x15,
      deviceState ?? 0,
      0x00,
      0x12,
      0x34,
      0x00,
      0x00,
    ];
    return _wrappedResponse(QzxyBathCommand.queryDevice, data);
  }

  Uint8List _wrappedResponse(int functionCode, List<int> payload) {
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
    return QzxyBathFrame.wrap(frame);
  }

  @override
  Future<List<QzxyBathNearbyDevice>> discover({
    Duration timeout = const Duration(seconds: 8),
  }) async => const [];

  @override
  Future<void> stopScan() async {}
}

QzxyBathService _buildService({
  required _PageFakeApi api,
  required QzxyBathPersistentStore store,
  _PageFakeTransport? transport,
}) {
  return QzxyBathService(
    api: api,
    store: store,
    transport: transport ?? _PageFakeTransport(),
    permissionRequester: () async => true,
  );
}

Future<void> _pumpPage(WidgetTester tester, QzxyBathService service) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.lightTheme,
      home: QzxyBathPage(service: service),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('水表名称和附近列表只显示地址尾号', () {
    expect(macSuffix('C0:11:22:33:44:55'), '尾号 4455');
    expect(bathDeviceLabel('热水-C01122334455'), '热水-尾号 4455');
    expect(bathDeviceLabel('热水-C0:11:22:33:44:55'), '热水-尾号 4455');
  });

  testWidgets('未登录时显示登录表单，并可切换到验证码登录', (tester) async {
    final api = _PageFakeApi();
    final service = _buildService(api: api, store: MemoryQzxyBathStore());
    await _pumpPage(tester, service);

    expect(find.text('登录趣智校园'), findsOneWidget);
    expect(find.text('密码登录'), findsOneWidget);
    expect(find.text('获取验证码'), findsNothing);
    expect(find.textContaining('非官方协议'), findsNothing);
    expect(find.textContaining('登录态与官方互斥'), findsNothing);

    await tester.tap(find.text('验证码登录').first);
    await tester.pumpAndSettle();
    expect(find.text('获取验证码'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('输入手机号和密码登录后进入未绑定设备页', (tester) async {
    final api = _PageFakeApi();
    final store = MemoryQzxyBathStore();
    final service = _buildService(api: api, store: store);
    await _pumpPage(tester, service);

    await tester.enterText(find.byType(TextField).at(0), '13800138000');
    await tester.enterText(find.byType(TextField).at(1), 'password');
    await tester.tap(find.widgetWithText(FilledButton, '登录'));
    await tester.pumpAndSettle();

    expect(api.loginCalls, 1);
    expect(api.lastPhone, '13800138000');
    expect(api.lastPassword, 'password');
    expect(find.text('热水余额'), findsOneWidget);
    expect(find.text('6.50'), findsOneWidget);
    expect(find.text('还没有绑定宿舍热水器'), findsOneWidget);
    expect(find.text('扫码绑定'), findsOneWidget);
    expect(find.text('搜索附近水表'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('手动输入水表编号'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('手动输入水表编号'), findsOneWidget);
    expect(store.state?.session?.loginCode, 'LOGINCODE');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('已绑定设备时显示设备信息与开始用水，确认后取消不操作', (tester) async {
    final api = _PageFakeApi();
    final store = MemoryQzxyBathStore(
      state: const QzxyBathStoredState(
        session: _session,
        device: QzxyBathBoundDevice(
          macAddress: 'C0:11:22:33:44:55',
          name: '热水-嘉兴大学-学生公寓HX6-1层-111房',
          info: _deviceInfo,
        ),
      ),
    );
    final service = _buildService(api: api, store: store);
    await _pumpPage(tester, service);

    expect(find.text('热水余额'), findsOneWidget);
    expect(find.text('6.50'), findsOneWidget);
    expect(find.text('热水-嘉兴大学-学生公寓HX6-1层-111房'), findsOneWidget);
    expect(find.text('设备空闲'), findsOneWidget);
    expect(find.text('开始用水'), findsOneWidget);
    expect(find.text('更换设备'), findsOneWidget);
    expect(find.textContaining('按实际用水量计费'), findsNothing);
    expect(find.textContaining('开始前会再确认'), findsNothing);
    expect(find.textContaining('C0:11:22:33:44:55'), findsNothing);
    await tester.tap(find.text('更换'));
    await tester.pumpAndSettle();
    expect(find.textContaining('C0:11:22:33:44:55'), findsNothing);
    await tester.tap(find.text('设备详情'));
    await tester.pumpAndSettle();
    expect(find.textContaining('C0:11:22:33:44:55'), findsOneWidget);
    Navigator.of(tester.element(find.text('设备详情'))).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.text('开始用水'));
    await tester.pumpAndSettle();
    expect(find.text('开始用水？'), findsOneWidget);
    expect(find.textContaining('余额不足'), findsNothing);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('设备空闲'), findsOneWidget);
    expect(api.rateOrderCalls, 0);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('余额低于 10 元时不再弹前置提示，确认后正常开阀', (tester) async {
    final api = _PageFakeApi();
    final store = MemoryQzxyBathStore(
      state: const QzxyBathStoredState(
        session: _session,
        device: QzxyBathBoundDevice(
          macAddress: 'C0:11:22:33:44:55',
          name: '热水-嘉兴大学-学生公寓HX6-1层-111房',
          info: _deviceInfo,
        ),
      ),
    );
    final service = _buildService(api: api, store: store);
    await _pumpPage(tester, service);

    expect(find.text('6.50'), findsOneWidget);
    await tester.tap(find.text('开始用水'));
    await tester.pumpAndSettle();
    expect(find.text('开始用水？'), findsOneWidget);
    expect(find.textContaining('余额不足'), findsNothing);
    expect(find.text('继续使用'), findsNothing);
    await tester.tap(find.text('开始用水').last);
    await tester.pumpAndSettle();
    expect(api.rateOrderCalls, 1);
    expect(find.text('服务端提示余额不足'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('服务端返回 204 时允许取消或继续重试一次', (tester) async {
    final api = _PageFakeApi()
      ..balance = const QzxyBathBalance(money: '12.00')
      ..failRateOrderWith204 = true;
    final store = MemoryQzxyBathStore(
      state: const QzxyBathStoredState(
        session: _session,
        device: QzxyBathBoundDevice(
          macAddress: 'C0:11:22:33:44:55',
          name: '热水-嘉兴大学-学生公寓HX6-1层-111房',
          info: _deviceInfo,
        ),
      ),
    );
    final service = _buildService(api: api, store: store);
    await _pumpPage(tester, service);

    await tester.tap(find.text('开始用水'));
    await tester.pumpAndSettle();
    expect(find.text('开始用水？'), findsOneWidget);
    await tester.tap(find.text('开始用水').last);
    await tester.pumpAndSettle();
    expect(find.text('服务端提示余额不足'), findsOneWidget);
    expect(find.text('继续使用'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    expect(api.rateOrderCalls, 1);

    await tester.tap(find.text('继续使用'));
    await tester.pumpAndSettle();
    expect(api.rateOrderCalls, 2);
    expect(find.text('服务端提示余额不足'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('登录过期时显示重新登录提示', (tester) async {
    final api = _PageFakeApi()..expireWallet = true;
    final store = MemoryQzxyBathStore(
      state: const QzxyBathStoredState(session: _session),
    );
    final service = _buildService(api: api, store: store);
    await _pumpPage(tester, service);

    expect(find.text('登录已过期，请重新登录趣智校园账号'), findsOneWidget);
    expect(find.text('登录趣智校园'), findsOneWidget);
    expect(store.state, isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
