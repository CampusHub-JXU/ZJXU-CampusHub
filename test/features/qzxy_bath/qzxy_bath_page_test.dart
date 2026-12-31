import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/campus.dart';
import 'package:jxu_campus_hub/app/theme.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_api.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_bills.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_bills_page.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_ble.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_feedback_page.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_page.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_nearby_sheet.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_protocol.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_service.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_store.dart';
import 'package:jxu_campus_hub/features/settings/feedback_service.dart';
import 'package:material_ui/material_ui.dart';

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
);

Uint8List _consumptionPayload({int accountId = 9}) {
  final payload = Uint8List(42);
  payload[0] = 0x80;
  for (var i = 1; i < payload.length; i++) {
    payload[i] = i & 0xff;
  }
  ByteData.sublistView(payload)
    ..setUint32(7, 42)
    ..setUint32(11, 7)
    ..setUint32(15, accountId);
  return payload;
}

class _FakeFeedbackService extends FeedbackService {
  final List<FeedbackSubmission> submissions = [];

  @override
  Future<FeedbackEnvironment> collectEnvironment() async =>
      const FeedbackEnvironment(
        appVersion: 'v1.6.0+1',
        osInfo: 'test',
        buildMode: 'debug',
      );

  @override
  Future<FeedbackSubmitResult> submit(FeedbackSubmission submission) async {
    submissions.add(submission);
    return const FeedbackSubmitResult(
      issueNumber: 123,
      issueUrl: 'https://github.com/CampusHub-JXU/ZJXU-CampusHub/issues/123',
    );
  }
}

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

  int walletCalls = 0;
  int uploadCalls = 0;

  @override
  Future<QzxyBathBalance> wallet(QzxyBathSession session) async {
    walletCalls++;
    if (expireWallet) throw const QzxyBathSessionExpiredException();
    return balance;
  }

  @override
  Future<QzxyBathConsumeResult> uploadConsume(
    QzxyBathSession session, {
    required String xfData,
    required String randomNumber,
    required String protocolType,
  }) async {
    uploadCalls++;
    return const QzxyBathConsumeResult(consumeMoney: '1234');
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

  List<QzxyBathBill> bills = const [];
  String? lastBillMonth;
  int billListCalls = 0;
  int billDetailCalls = 0;
  int appealChecks = 0;
  QzxyBathAppealCheck appealCheck = const QzxyBathAppealCheck(
    canAppeal: false,
    reason: '该订单已超过 7 天，或已经提交过申诉，无法再次申诉',
  );

  @override
  Future<List<QzxyBathBill>> billList(
    QzxyBathSession session, {
    required String month,
    int billRequestType = 2,
  }) async {
    billListCalls++;
    lastBillMonth = month;
    return bills;
  }

  @override
  Future<QzxyBathBillDetail> billDetail(
    QzxyBathSession session, {
    required QzxyBathBill bill,
  }) async {
    billDetailCalls++;
    return QzxyBathBillDetail.fromData({
      'consumeBillDTO': {
        'orderNo': '20261225220324',
        'description': '热水-学生公寓HX6-1层-111房',
        'consumeMoney': '1.95',
        'originalConsumeMoney': '1.95',
        'preDeductMoney': '5.00',
        'consumeMoneyReal': '1.95',
        'consumeSceneType': 0,
        'tradeSettlement': 1,
        'runStatus': 1,
        'consumeDate': '2026-12-25 22:03:24',
        'uploadDate': '2026-12-25 22:13:00',
        'canComplain': 1,
      },
    }, base: bill);
  }

  @override
  Future<QzxyBathAppealCheck> checkBillAppeal(
    QzxyBathSession session, {
    required QzxyBathBillDetail detail,
  }) async {
    appealChecks++;
    return appealCheck;
  }
}

class _PageFakeTransport implements QzxyBathBleTransport {
  @override
  void Function()? onDisconnected;
  String? _address;
  bool _connected = false;
  int? deviceState = 0;
  int meterAccount = 9;
  int consumptionAccount = 9;
  final List<int> sentFunctions = [];
  int exchanges = 0;
  String? connectionFailure;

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
    if (connectionFailure case final String failure) {
      throw QzxyBathBleException(failure);
    }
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
    exchanges++;
    final text = ascii.decode(payload).trim();
    final frame = QzxyBathFrame.parseFrame(
      qzxyBathHexToBytes(text.startsWith('#') ? text.substring(1) : text)!,
    );
    if (frame != null) sentFunctions.add(frame.functionCode);
    if (frame?.functionCode == QzxyBathCommand.downRate) {
      deviceState = 1;
      return _wrappedResponse(QzxyBathCommand.downRate, [0x80]);
    }
    if (frame?.functionCode == QzxyBathCommand.collectConsume) {
      return _wrappedResponse(
        QzxyBathCommand.collectConsume,
        _consumptionPayload(accountId: consumptionAccount),
      );
    }
    if (frame?.functionCode == QzxyBathCommand.clearConsume) {
      deviceState = 0;
      return _wrappedResponse(QzxyBathCommand.clearConsume, [0x80]);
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
      meterAccount,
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
  tester.view.physicalSize = const Size(800, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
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
    await tester.tap(find.widgetWithText(CampusButton, '登录'));
    await tester.pumpAndSettle();

    expect(api.loginCalls, 1);
    expect(api.lastPhone, '13800138000');
    expect(api.lastPassword, 'password');
    expect(find.text('热水余额'), findsOneWidget);
    expect(find.text('6.50'), findsOneWidget);
    expect(find.text('还没有绑定宿舍热水器'), findsOneWidget);
    final before = api.walletCalls;
    await tester.drag(find.text('热水余额'), const Offset(0, 40));
    await tester.pumpAndSettle();
    expect(api.walletCalls, before);
    await tester.drag(find.text('热水余额'), const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(api.walletCalls, before + 1);
    expect(api.rateOrderCalls, 0);
    expect(find.text('扫码绑定'), findsOneWidget);
    expect(find.text('搜索水表'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('手动输入'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('手动输入'), findsOneWidget);
    expect(store.state?.session?.loginCode, 'LOGINCODE');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('手动输入水表弹层在退场动画期间不访问已销毁的输入控制器', (tester) async {
    final api = _PageFakeApi();
    final service = _buildService(api: api, store: MemoryQzxyBathStore());
    await _pumpPage(tester, service);

    await tester.enterText(find.byType(TextField).at(0), '13800138000');
    await tester.enterText(find.byType(TextField).at(1), 'password');
    await tester.tap(find.widgetWithText(CampusButton, '登录'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('手动输入'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('手动输入'));
    await tester.pumpAndSettle();
    expect(find.text('手动输入水表编号'), findsOneWidget);

    await tester.enterText(find.byType(TextField).last, '123456789012');
    await tester.pump();

    // 触发关闭后逐帧推进弹簧退场动画（用户也可通过点遮罩/返回键走同一路径）。
    Navigator.of(tester.element(find.text('查询并绑定'))).pop('123456789012');
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(tester.takeException(), isNull);
    expect(find.text('手动输入水表编号'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('旧项目绑定进入选表页，下拉查询余额不连接占位设备', (tester) async {
    final api = _PageFakeApi();
    final transport = _PageFakeTransport();
    final service = _buildService(
      api: api,
      transport: transport,
      store: MemoryQzxyBathStore(
        state: const QzxyBathStoredState(
          session: _session,
          device: QzxyBathBoundDevice(
            macAddress: '00:00:00:00:02:14',
            name: '热水-绑定项目专用-请勿登记',
          ),
        ),
      ),
    );
    await _pumpPage(tester, service);
    expect(find.text('已绑定项目，待选择水表'), findsOneWidget);
    expect(find.text('搜索水表'), findsOneWidget);
    expect(find.text('开始用水'), findsNothing);
    final before = api.walletCalls;
    await tester.drag(find.text('热水余额'), const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(api.walletCalls, before + 1);
    expect(transport.connectedAddress, isNull);
    expect(api.rateOrderCalls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('长设备名与连接状态对齐，蓝牙超时仅显示一次且可重连', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const name = '热水-嘉兴大学-学生公寓HX6-1层-111房';
    final transport = _PageFakeTransport()
      ..connectionFailure =
          '连接热水器失败：FlutterBluePlusException | connect | fbp-code: 1 | Timed out after 15s';
    final api = _PageFakeApi();
    final service = _buildService(
      transport: transport,
      api: api,
      store: MemoryQzxyBathStore(
        state: const QzxyBathStoredState(
          session: _session,
          device: QzxyBathBoundDevice(
            macAddress: 'C0:11:22:33:44:55',
            name: name,
            info: _deviceInfo,
          ),
        ),
      ),
    );
    await _pumpPage(tester, service);
    expect(
      tester.getTopLeft(find.text(name)).dx,
      tester.getTopLeft(find.text('未连接热水器')).dx,
    );
    expect(
      tester.getCenter(find.byIcon(Icons.shower_outlined)).dy,
      closeTo(tester.getCenter(find.text('更换')).dy, 1),
    );
    expect(find.textContaining('已绑定'), findsOneWidget);
    expect(find.text('开始用水'), findsNothing);
    expect(find.text('连接水表'), findsOneWidget);
    expect(find.textContaining('FlutterBluePlusException'), findsNothing);
    expect(find.textContaining('超时'), findsOneWidget);
    transport.connectionFailure = null;
    await tester.tap(find.text('连接水表'));
    await tester.pumpAndSettle();
    expect(find.text('设备空闲'), findsOneWidget);
    expect(find.text('蓝牙已释放，用时再连'), findsOneWidget);
    expect(find.text('开始用水'), findsOneWidget);
    expect(transport.connectedAddress, isNull);
    await transport.disconnect();
    transport.onDisconnected!();
    await tester.pump();
    expect(find.text('连接水表'), findsOneWidget);
    expect(find.text('开始用水'), findsNothing);
    expect(find.text('蓝牙已断开'), findsOneWidget);
    expect(api.rateOrderCalls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  for (final account in [0, 8]) {
    testWidgets('待结算记录属于其他账号（$account）时提供结算旧记录并用水入口', (tester) async {
      final transport = _PageFakeTransport()
        ..deviceState = 3
        ..meterAccount = account;
      final api = _PageFakeApi();
      final service = _buildService(
        api: api,
        transport: transport,
        store: MemoryQzxyBathStore(
          state: const QzxyBathStoredState(
            session: _session,
            device: QzxyBathBoundDevice(
              macAddress: 'C0:11:22:33:44:55',
              name: '测试水表',
              info: _deviceInfo,
            ),
          ),
        ),
      );
      await _pumpPage(tester, service);
      expect(find.text('有待结算的消费记录'), findsOneWidget);
      expect(find.text('上一位使用者的记录，结算后可继续用水'), findsOneWidget);
      expect(find.text('结算旧记录并用水'), findsOneWidget);
      expect(find.text('核对结算'), findsNothing);
      expect(find.text('结束用水'), findsNothing);
      expect(find.text('开始用水'), findsNothing);
      expect(find.text('清除设备记录'), findsNothing);
      expect(find.text('刷新状态'), findsOneWidget);
      expect(api.rateOrderCalls, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('确认处理旧记录后自动结算清除并开阀，不把旧消费计到当前账号', (tester) async {
    final transport = _PageFakeTransport()
      ..deviceState = 3
      ..meterAccount = 8
      ..consumptionAccount = 10;
    final api = _PageFakeApi();
    final service = _buildService(
      api: api,
      transport: transport,
      store: MemoryQzxyBathStore(
        state: const QzxyBathStoredState(
          session: _session,
          device: QzxyBathBoundDevice(
            macAddress: 'C0:11:22:33:44:55',
            name: '测试水表',
            info: _deviceInfo,
          ),
        ),
      ),
    );
    await _pumpPage(tester, service);
    await tester.ensureVisible(find.text('结算旧记录并用水'));
    await tester.tap(find.text('结算旧记录并用水'));
    await tester.pumpAndSettle();
    expect(find.text('处理旧记录并开始用水？'), findsOneWidget);
    await tester.tap(find.text('处理并开始'));
    await tester.pumpAndSettle();

    expect(api.uploadCalls, 1);
    expect(api.rateOrderCalls, 1);
    expect(transport.deviceState, 1);
    final clearIndex = transport.sentFunctions.indexOf(
      QzxyBathCommand.clearConsume,
    );
    final openIndex = transport.sentFunctions.indexOf(QzxyBathCommand.downRate);
    expect(clearIndex, isNonNegative);
    expect(openIndex, greaterThan(clearIndex));
    expect(service.snapshot.lastConsumeYuan, isNull);
    expect(service.snapshot.inUse, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('已有待结算记录只显示核对入口，取消后不发送结算指令', (tester) async {
    final transport = _PageFakeTransport()..deviceState = 3;
    final api = _PageFakeApi();
    final service = _buildService(
      api: api,
      transport: transport,
      store: MemoryQzxyBathStore(
        state: const QzxyBathStoredState(
          session: _session,
          device: QzxyBathBoundDevice(
            macAddress: 'C0:11:22:33:44:55',
            name: '测试水表',
            info: _deviceInfo,
          ),
        ),
      ),
    );
    await _pumpPage(tester, service);
    expect(find.textContaining('水表账号匹配'), findsOneWidget);
    expect(find.text('结束用水'), findsNothing);
    expect(find.text('开始用水'), findsNothing);
    final before = transport.exchanges;
    await tester.ensureVisible(find.text('核对结算'));
    await tester.tap(find.text('核对结算'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(transport.exchanges, before);
    expect(api.rateOrderCalls, 0);
    expect(find.text('有待结算的消费记录'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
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

  testWidgets('设备信息包含运营商、可用时段与计费方式时在洗澡页展示', (tester) async {
    const info = QzxyBathDeviceInfo(
      deviceId: '7',
      deviceName: '热水-嘉兴大学-学生公寓HX6-1层-111房',
      macAddress: '001122334455',
      realMac: '001122334455',
      bigTypeId: '0',
      smallTypeId: '0',
      operatorName: '浙江正蓝节能科技股份有限公司',
      availableTimeText: '06:30-08:30，11:30-13:30，16:30-23:30',
      billingModeText: '按使用量计费',
    );
    final api = _PageFakeApi();
    final service = _buildService(
      api: api,
      store: MemoryQzxyBathStore(
        state: const QzxyBathStoredState(
          session: _session,
          device: QzxyBathBoundDevice(
            macAddress: 'C0:11:22:33:44:55',
            name: '热水-嘉兴大学-学生公寓HX6-1层-111房',
            info: info,
          ),
        ),
      ),
    );
    await _pumpPage(tester, service);
    expect(find.text('浙江正蓝节能科技股份有限公司'), findsOneWidget);
    expect(find.text('可使用时间段'), findsOneWidget);
    expect(find.text('06:30-08:30，11:30-13:30，16:30-23:30'), findsOneWidget);
    expect(find.text('按使用量计费'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('页面空闲时切后台释放蓝牙，回前台刷新后再次释放', (tester) async {
    final api = _PageFakeApi();
    final transport = _PageFakeTransport();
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
    final service = _buildService(api: api, transport: transport, store: store);
    await _pumpPage(tester, service);
    expect(find.text('设备空闲'), findsOneWidget);
    expect(find.text('蓝牙已释放，用时再连'), findsOneWidget);
    expect(transport.connectedAddress, isNull);
    final exchangesBefore = transport.exchanges;

    // 模拟底层仍被占用，验证切后台会真正释放连接。
    await transport.connect('C0:11:22:33:44:55');
    expect(transport.connectedAddress, isNotNull);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(transport.connectedAddress, isNull);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(transport.exchanges, greaterThan(exchangesBefore));
    expect(find.text('设备空闲'), findsOneWidget);
    expect(transport.connectedAddress, isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('设备信息缺失时洗澡页展示本校默认的运营商、时段与计费方式', (tester) async {
    final api = _PageFakeApi();
    final service = _buildService(
      api: api,
      store: MemoryQzxyBathStore(
        state: const QzxyBathStoredState(
          session: _session,
          device: QzxyBathBoundDevice(
            macAddress: 'C0:11:22:33:44:55',
            name: '热水-嘉兴大学-学生公寓HX6-1层-111房',
            info: _deviceInfo,
          ),
        ),
      ),
    );
    await _pumpPage(tester, service);
    expect(find.text('运营商家'), findsOneWidget);
    expect(find.text('浙江正蓝节能科技股份有限公司'), findsOneWidget);
    expect(find.text('可使用时间段'), findsOneWidget);
    expect(find.text('06:30-08:30 11:30-13:30 16:30-23:30'), findsOneWidget);
    expect(find.text('按使用量计费'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('确认水表弹窗展示设备名称，不显示难辨认的尾号', (tester) async {
    const info = QzxyBathDeviceInfo(
      deviceId: '7',
      deviceName: '热水-嘉兴大学-学生公寓HX6-1层-111房',
      macAddress: '001122334455',
      bigTypeId: '0',
      smallTypeId: '0',
    );
    late Future<bool> pending;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () {
              pending = confirmBathMeter(context, info);
            },
            child: const Text('打开确认'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开确认'));
    await tester.pumpAndSettle();
    expect(find.text('确认宿舍水表'), findsOneWidget);
    expect(find.text('热水-嘉兴大学-学生公寓HX6-1层-111房'), findsOneWidget);
    expect(find.textContaining('尾号'), findsNothing);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(await pending, isFalse);
  });

  testWidgets('洗澡页底部入口可打开使用帮助与问题反馈', (tester) async {
    final api = _PageFakeApi();
    final service = _buildService(
      api: api,
      store: MemoryQzxyBathStore(
        state: const QzxyBathStoredState(
          session: _session,
          device: QzxyBathBoundDevice(
            macAddress: 'C0:11:22:33:44:55',
            name: '测试水表',
            info: _deviceInfo,
          ),
        ),
      ),
    );
    await _pumpPage(tester, service);
    await tester.scrollUntilVisible(
      find.text('搜索不到设备怎么办？'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('历史账单'), findsOneWidget);
    expect(find.text('问题反馈与故障报修'), findsOneWidget);
    await tester.ensureVisible(find.text('搜索不到设备怎么办？'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('搜索不到设备怎么办？'));
    await tester.pumpAndSettle();
    expect(find.text('使用帮助'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('15915345825'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('15915345825'), findsOneWidget);
    expect(find.textContaining('下一位同学连接水表时会先上传并结算'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('历史账单按月加载、筛选消费/充值并可打开详情查看申诉', (tester) async {
    final consume = QzxyBathBill.fromEntry({
      'consumeBillDTO': {
        'orderId': '20261225220324',
        'consumeDate': '2026-12-25 22:03:24',
        'description': '热水-学生公寓HX6-1层-111房',
        'consumeMoney': '1.95',
        'tradeSettlement': 1,
        'runStatus': 1,
        'consumeSceneType': 0,
      },
    })!;
    final recharge = QzxyBathBill.fromEntry({
      'rechargeBillDTO': {
        'orderId': 'R20261220',
        'dealDate': '2026-12-20 10:00:00',
        'dealMoney': '15.00',
        'description': '微信充值',
      },
    })!;
    final api = _PageFakeApi()..bills = [consume, recharge];
    final service = _buildService(
      api: api,
      store: MemoryQzxyBathStore(
        state: const QzxyBathStoredState(session: _session, device: null),
      ),
    );
    await service.restore();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: QzxyBathBillsPage(
          service: service,
          now: () => DateTime(2026, 12, 25),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(api.lastBillMonth, '2026-12');
    expect(find.text('历史账单'), findsOneWidget);
    expect(find.text('2026年12月'), findsOneWidget);
    expect(find.text('订单号：20261225220324'), findsOneWidget);
    expect(find.text('-1.95元'), findsOneWidget);
    expect(find.text('微信充值'), findsNothing);

    await tester.tap(find.text('充值'));
    await tester.pumpAndSettle();
    expect(find.text('订单号：R20261220'), findsOneWidget);
    expect(find.text('+15.00元'), findsOneWidget);
    expect(find.text('微信充值'), findsOneWidget);

    await tester.tap(find.text('消费'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('热水-学生公寓HX6-1层-111房'));
    await tester.pumpAndSettle();
    expect(api.billDetailCalls, 1);
    expect(find.text('账单详情'), findsOneWidget);
    expect(find.text('已支付,已完成'), findsOneWidget);
    expect(find.text('5.00元（已结算）'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('对此订单发起申诉'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('对此订单发起申诉'));
    await tester.pumpAndSettle();
    expect(api.appealChecks, 1);
    expect(find.text('暂不可申诉'), findsOneWidget);
    expect(find.textContaining('无法再次申诉'), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('故障报修默认不预填手机号，显式填入后随 Issue 提交', (tester) async {
    final api = _PageFakeApi();
    final service = _buildService(
      api: api,
      store: MemoryQzxyBathStore(
        state: const QzxyBathStoredState(
          session: _session,
          device: QzxyBathBoundDevice(
            macAddress: 'C0:11:22:33:44:55',
            name: '热水-嘉兴大学-学生公寓HX6-1层-111房',
            info: _deviceInfo,
          ),
        ),
      ),
    );
    await service.restore();
    final feedback = _FakeFeedbackService();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: QzxyBathFeedbackPage(service: service, feedbackService: feedback),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('问题反馈'), findsOneWidget);
    final fields = tester
        .widgetList<TextField>(find.byType(TextField))
        .toList();
    expect(fields[0].controller?.text, '热水-嘉兴大学-学生公寓HX6-1层-111房');
    expect(fields[1].controller?.text, contains('学生公寓HX6'));
    expect(fields[3].controller?.text, isEmpty);

    await tester.enterText(find.byType(TextField).at(2), '水表不出热水');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('bath-feedback-submit')),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.byKey(const Key('bath-feedback-submit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('bath-feedback-submit')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('确认提交反馈'), findsOneWidget);
    await tester.tap(find.text('确认提交'));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(feedback.submissions, hasLength(1));
    final fault = feedback.submissions.single;
    expect(fault.type, FeedbackType.bug);
    expect(fault.title, contains('[洗澡故障报修] 洗澡'));
    expect(fault.description, contains('故障设备：热水-嘉兴大学-学生公寓HX6-1层-111房'));
    expect(fault.description, contains('故障描述：水表不出热水'));
    expect(fault.description, isNot(contains('联系电话：')));
    expect(find.text('提交成功'), findsOneWidget);
    expect(find.textContaining('#123'), findsOneWidget);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('意见反馈'),
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('意见反馈'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('意见反馈'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), '希望增加用水时长统计');
    await tester.ensureVisible(
      find.byKey(const Key('bath-fill-account-phone')),
    );
    await tester.tap(find.byKey(const Key('bath-fill-account-phone')));
    await tester.pump();
    expect(
      tester
          .widgetList<TextField>(find.byType(TextField))
          .last
          .controller
          ?.text,
      '13800138000',
    );
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('bath-feedback-submit')),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.byKey(const Key('bath-feedback-submit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('bath-feedback-submit')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('确认提交反馈'), findsOneWidget);
    await tester.tap(find.text('确认提交'));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(feedback.submissions, hasLength(2));
    final opinion = feedback.submissions.last;
    expect(opinion.type, FeedbackType.feature);
    expect(opinion.title, contains('[洗澡意见反馈]'));
    expect(opinion.description, contains('意见内容：希望增加用水时长统计'));
    expect(opinion.description, contains('联系电话：13800138000'));
    expect(find.text('提交成功'), findsOneWidget);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('用水中切后台、回前台和退出页面都不释放蓝牙连接', (tester) async {
    final api = _PageFakeApi();
    final transport = _PageFakeTransport();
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
    final service = _buildService(api: api, transport: transport, store: store);
    await _pumpPage(tester, service);
    expect(find.text('设备空闲'), findsOneWidget);
    expect(transport.connectedAddress, isNull);

    await service.startWater();
    await tester.pumpAndSettle();
    expect(service.snapshot.inUse, isTrue);
    expect(find.text('用水中'), findsOneWidget);
    expect(find.textContaining('保持蓝牙连接中'), findsOneWidget);
    expect(transport.connectedAddress, isNotNull);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(transport.connectedAddress, isNotNull);
    expect(service.snapshot.inUse, isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(service.snapshot.inUse, isTrue);
    expect(find.text('用水中'), findsOneWidget);
    expect(transport.connectedAddress, isNotNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    // 退出页面时仍在用水，连接必须保留到「结束用水」结算完成。
    expect(transport.connectedAddress, isNotNull);
  });
}
