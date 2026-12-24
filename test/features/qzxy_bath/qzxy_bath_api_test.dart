import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_api.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_protocol.dart';

class _CapturedRequest {
  _CapturedRequest(this.options);

  final RequestOptions options;

  String get path => options.path;
  String get method => options.method;
  Map<String, dynamic> get query =>
      Map<String, dynamic>.from(options.queryParameters);
  Map<String, dynamic> get data =>
      Map<String, dynamic>.from(options.data as Map);
  Map<String, dynamic> get headers =>
      Map<String, dynamic>.from(options.headers);
}

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  final Future<Map<String, dynamic>> Function(_CapturedRequest request) handler;
  final List<_CapturedRequest> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final captured = _CapturedRequest(options);
    requests.add(captured);
    final body = await handler(captured);
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

QzxyBathApi _apiWith(_FakeAdapter adapter) {
  final dio = Dio()..httpClientAdapter = adapter;
  return QzxyBathApi(dio: dio, baseUrl: 'https://example.test/');
}

QzxyBathSession _session() => const QzxyBathSession(
  loginCode: 'LOGINCODE',
  userId: 'U1',
  accountId: 'A1',
  projectId: 'P1',
  telephone: '13800138000',
  name: '测试',
);

Map<String, dynamic> _ok(dynamic data) => {
  'success': true,
  'errorCode': 0,
  'data': data,
};

void main() {
  group('登录接口', () {
    test('密码登录提交 MD5 末十位密码且首屏不带 Config 头', () async {
      final adapter = _FakeAdapter((_) async {
        return _ok({
          'loginCode': 'LOGINCODE',
          'userId': 'U1',
          'accountId': 'A1',
          'projectId': 'P1',
          'telephone': '13800138000',
          'name': '小明',
        });
      });
      final session = await _apiWith(adapter)
          .loginWithPassword('13800138000', 'password');
      expect(session.loginCode, 'LOGINCODE');
      expect(session.projectId, 'P1');
      expect(session.telephone, '13800138000');
      expect(session.name, '小明');
      final request = adapter.requests.single;
      expect(request.method, 'POST');
      expect(request.path, 'https://example.test/user/login');
      expect(request.data['telephone'], '13800138000');
      expect(request.data['password'], 'DEB882CF99');
      expect(request.data['type'], '0');
      expect(request.data['version'], qzxyBathClientVersion);
      expect(request.headers.containsKey('Config-Project'), isFalse);
      expect(request.headers.containsKey('Config-Keys'), isFalse);
    });

    test('登录响应包在 userAccount 下也能收敛', () async {
      final adapter = _FakeAdapter((_) async {
        return _ok({
          'loginCode': 'LC2',
          'telPhone': '13800138000',
          'userAccount': {
            'userId': 'U2',
            'accountId': 'A2',
            'projectId': 'P2',
            'name': '新形态',
          },
        });
      });
      final session = await _apiWith(adapter)
          .loginWithSms('13800138000', '123456');
      expect(session.loginCode, 'LC2');
      expect(session.userId, 'U2');
      expect(session.accountId, 'A2');
      expect(session.projectId, 'P2');
      expect(adapter.requests.single.data['smsCode'], '123456');
      expect(adapter.requests.single.data['type'], '5');
    });

    test('发送验证码带手机号 secret', () async {
      final adapter = _FakeAdapter((_) async => _ok(null));
      await _apiWith(adapter).sendSmsCode('13800138000');
      final request = adapter.requests.single;
      expect(request.method, 'GET');
      expect(request.path, 'https://example.test/user/verification/code/get');
      expect(request.query['telephone'], '13800138000');
      expect(request.query['secret'], 'f000554d9cb90c44bd0ae2ded9a847aa');
      expect(request.query['typeId'], '3');
      expect(request.query['platform'], '1');
    });

    test('登录缺少项目标识时报错', () async {
      final adapter = _FakeAdapter((_) async {
        return _ok({'loginCode': 'LC', 'userId': 'U1'});
      });
      expect(
        () => _apiWith(adapter).loginWithPassword('13800138000', 'x'),
        throwsA(isA<QzxyBathApiException>()),
      );
    });
  });

  group('余额与设备', () {
    test('余额请求携带认证参数与 6.5.31 配置头', () async {
      final adapter = _FakeAdapter((_) async {
        return _ok({
          'money': '6.500',
          'accountRealMoney': 6.5,
          'accountGivenMoney': 0,
        });
      });
      final balance = await _apiWith(adapter).wallet(_session());
      expect(balance.text, '6.500');
      expect(balance.yuan, 6.5);
      final request = adapter.requests.single;
      expect(request.path, 'https://example.test/account/wallet');
      expect(request.query['loginCode'], 'LOGINCODE');
      expect(request.query['projectId'], 'P1');
      expect(request.query['telephone'], '13800138000');
      expect(request.query['telPhone'], '13800138000');
      expect(request.query['phoneSystem'], 'android');
      expect(request.query['version'], '6.5.31');
      expect(request.headers['Config-Project'], 'P1');
      expect(request.headers['Config-Keys'], qzxyBathConfigKeys);
    });

    test('C0 开头 MAC 先尝试换成 00 前缀再回退原值', () async {
      final adapter = _FakeAdapter((request) async {
        final mac = request.query['macAddress'];
        if (mac == '001122334455') {
          return {'success': false, 'errorCode': 519, 'message': '未找到设备'};
        }
        return _ok({
          'deviceId': 123,
          'deviceName': '热水-嘉兴大学-学生公寓HX6-1层-111房',
          'macAddress': '001122334455',
          'bigTypeId': '0',
          'smallTypeId': '0',
          'buildingName': '学生公寓HX6',
          'roomName': '111房',
        });
      });
      final info = await _apiWith(adapter)
          .deviceInfo(_session(), 'C0:11:22:33:44:55');
      expect(info, isNotNull);
      expect(info!.deviceId, '123');
      expect(info.deviceName, contains('111房'));
      expect(adapter.requests.length, 2);
      expect(adapter.requests[0].query['macAddress'], '001122334455');
      expect(adapter.requests[1].query['macAddress'], 'C01122334455');
      expect(adapter.requests.first.query['isNew'], '1');
    });

    test('会话失效错误码转成 SessionExpiredException', () async {
      final adapter = _FakeAdapter((_) async {
        return {'success': false, 'errorCode': 8, 'message': '登录已失效，请重新登录'};
      });
      expect(
        () => _apiWith(adapter).wallet(_session()),
        throwsA(isA<QzxyBathSessionExpiredException>()),
      );
    });
  });

  group('蓝牙下单与结算', () {
    final request = const QzxyBathRateOrderRequest(
      macAddress: '001122334455',
      macTypeHex: '0001',
      protocolType: '02',
      deviceId: '123',
      bigTypeId: '0',
      smallTypeId: '1',
      randomNumber: 'aabbccdd',
    );

    test('rateOrder 旧口径字段与签名符合协议', () async {
      final adapter = _FakeAdapter((_) async {
        return _ok({
          'downData': '23363030303438313231',
          'randomNumber': 'aabbccdd',
          'preDeductMoney': '5000',
          'orderNo': 'ORDER1',
        });
      });
      final data = await _apiWith(adapter).rateOrder(_session(), request);
      expect(data.downData, '23363030303438313231');
      expect(data.preDeductMoney, '5000');
      expect(data.usedLegacyFields, isTrue);
      final captured = adapter.requests.single;
      expect(
        captured.path,
        'https://example.test/order/bluetooth/app/downRate/rateOrder',
      );
      expect(captured.data['macAddress'], '001122334455');
      expect(captured.data['bigTypeId'], '0');
      expect(captured.data['smallTypeId'], '1');
      expect(captured.data['macType'], '0001');
      expect(captured.data['protocolType'], '02');
      expect(
        captured.data['signature'],
        qzxyBathSign({
          'telephone': '13800138000',
          'deviceId': '123',
          'xfModel': '0',
          'randomNumber': 'aabbccdd',
        }, 'LOGINCODE'),
      );
      expect(captured.headers['Config-Project'], 'P1');
    });

    test('rateOrder 新口径改用 deviceMac/mainTypeId 并签 telPhone', () async {
      final adapter = _FakeAdapter((_) async {
        return _ok({'downData': '23363030303438313231'});
      });
      await _apiWith(adapter)
          .rateOrder(_session(), request, useLegacyFieldNames: false);
      final captured = adapter.requests.single;
      expect(captured.data['deviceMac'], '001122334455');
      expect(captured.data['mainTypeId'], '0');
      expect(captured.data.containsKey('macAddress'), isFalse);
      expect(
        captured.data['signature'],
        qzxyBathSign({
          'telPhone': '13800138000',
          'deviceId': '123',
          'xfModel': '0',
          'randomNumber': 'aabbccdd',
        }, 'LOGINCODE'),
      );
    });

    test('uploadConsume 只认强成功，206 作为失败抛出', () async {
      final adapter = _FakeAdapter((request) async {
        return {
          'success': true,
          'errorCode': 206,
          'message': '未找到订单',
          'data': {'consumeMoney': '100'},
        };
      });
      await expectLater(
        _apiWith(adapter).uploadConsume(
          _session(),
          xfData: '#6000048580001234',
          randomNumber: 'aabbccdd',
          protocolType: '02',
        ),
        throwsA(
          isA<QzxyBathApiException>().having((e) => e.errorCode, 'code', 206),
        ),
      );
      final captured = adapter.requests.single;
      expect(
        captured.path,
        'https://example.test/order/bluetooth/app/upload/data',
      );
      expect(captured.data['xfData'], '#6000048580001234');
      expect(
        captured.data['signature'],
        qzxyBathSign({
          'loginCode': 'LOGINCODE',
          'telephone': '13800138000',
          'xfData': '#6000048580001234',
        }, 'LOGINCODE'),
      );
    });

    test('uploadConsume 成功解析金额与 clData', () async {
      final adapter = _FakeAdapter((request) async {
        return _ok({
          'consumeMoney': '1234',
          'clData': '1a2b',
          'orderNo': 'ORDER1',
        });
      });
      final result = await _apiWith(adapter).uploadConsume(
        _session(),
        xfData: '#6000048580001234',
        randomNumber: 'aabbccdd',
        protocolType: '02',
      );
      expect(result.consumeMoney, '1234');
      expect(result.consumeYuan, closeTo(1.234, 0.0001));
      expect(result.clData, '1a2b');
    });
  });

  group('错误文案', () {
    test('业务码映射到可操作的中文提示', () {
      expect(qzxyBathErrorCopy(204, null), contains('余额不足'));
      expect(
        qzxyBathIsLowBalanceError(
          const QzxyBathApiException('x', errorCode: 204),
        ),
        isTrue,
      );
      expect(
        qzxyBathIsLowBalanceError(const QzxyBathApiException('账户余额不足')),
        isTrue,
      );
      expect(
        qzxyBathIsLowBalanceError(
          const QzxyBathApiException('签名错误', errorCode: 170),
        ),
        isFalse,
      );
      expect(qzxyBathErrorCopy(206, null), contains('设备记录已保留'));
      expect(qzxyBathErrorCopy(307, null), contains('进行中的订单'));
      expect(qzxyBathErrorCopy(519, null), contains('找不到'));
      expect(
        qzxyBathErrorCopy(QzxyBathApiException.localErrorCode, '本地错误'),
        '本地错误',
      );
    });

    test('签名错误不误判为登录失效', () {
      expect(isQzxyBathSessionExpired(170, '签名已过期'), isFalse);
      expect(isQzxyBathSessionExpired(8, '登录已失效'), isTrue);
      expect(isQzxyBathSessionExpired(401, null), isTrue);
    });

    test('余额解析容错与 10 元低余额判定', () {
      const low = QzxyBathBalance(money: '6.500');
      expect(low.text, '6.500');
      expect(low.yuan, 6.5);
      expect(low.isLowBalance, isTrue);
      expect(const QzxyBathBalance(money: '10.00').isLowBalance, isFalse);
      expect(const QzxyBathBalance(money: '¥12.50').isLowBalance, isFalse);
      expect(const QzxyBathBalance().isLowBalance, isFalse);
      expect(const QzxyBathBalance(money: '').text, '--');
      expect(
        const QzxyBathBalance(money: '', realMoney: '9.99').isLowBalance,
        isTrue,
      );
    });
  });
}
