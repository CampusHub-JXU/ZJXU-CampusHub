import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_ble.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_flow.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_protocol.dart';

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

Uint8List _statePayload({required int state}) {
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

class _FakeLink implements QzxyBathDeviceLink {
  final List<(int, List<int>)> requests = [];
  final List<(int, List<int>)> wires = [];
  Future<Uint8List?> Function(int functionCode, List<int> payload)? onRequest;
  Future<Uint8List?> Function(int functionCode, List<int> wire)? onWire;
  int reconnectCalls = 0;
  bool reconnectResult = true;

  @override
  Future<Uint8List?> request(
    int functionCode,
    List<int> payload,
    int timeoutMillis,
  ) async {
    requests.add((functionCode, List<int>.from(payload)));
    return onRequest?.call(functionCode, payload);
  }

  @override
  Future<Uint8List?> sendWire(
    int functionCode,
    List<int> wire,
    int timeoutMillis,
  ) async {
    wires.add((functionCode, List<int>.from(wire)));
    return onWire?.call(functionCode, wire);
  }

  @override
  Future<bool> reconnect() async {
    reconnectCalls++;
    return reconnectResult;
  }
}

class _FakeGateway implements QzxyBathGateway {
  @override
  BathOwner? owner = (project: 42, device: 7, account: 9);

  final List<String> uploadedXfData = [];
  Future<QzxyBathUpload> Function(String xfData)? onUpload;

  @override
  Future<QzxyBathUpload> uploadConsume({
    required String xfData,
    required String randomNumber,
    required String protocolType,
  }) async {
    uploadedXfData.add(xfData);
    return onUpload?.call(xfData) ?? const QzxyBathUpload(consumeMoney: '1234');
  }
}

void main() {
  group('共享水表待结算旧记录', () {
    test('状态 3 旧记录账号不匹配时仍自动上传结算并清除', () async {
      var deviceState = 3;
      final link = _FakeLink()
        ..onRequest = (functionCode, payload) async {
          switch (functionCode) {
            case QzxyBathCommand.queryDevice:
              return _wrappedResponse(
                functionCode,
                _statePayload(state: deviceState),
              );
            case QzxyBathCommand.collectConsume:
              final record = _consumptionPayload();
              record[18] = 10; // 上一位使用者的账号，不是当前登录账号 9。
              return _wrappedResponse(functionCode, record);
            case QzxyBathCommand.clearConsume:
              deviceState = 0;
              return _wrappedResponse(functionCode, [0x80]);
          }
          return null;
        };
      final gateway = _FakeGateway();
      final flow = QzxyBathWaterFlow(link: link, gateway: gateway);
      final outcome = await flow.stop(delay: (_) async {});
      final settled = outcome as QzxyBathSettled;
      expect(settled.uploaded, isTrue);
      expect(settled.cleared, isTrue);
      expect(settled.foreignRecord, isTrue);
      expect(settled.consumeMoney, '1234');
      expect(gateway.uploadedXfData.length, 1);
      expect(link.wires.where((w) => w.$1 == QzxyBathCommand.endRate), isEmpty);
      expect(
        link.requests.where((r) => r.$1 == QzxyBathCommand.clearConsume).length,
        1,
      );
      expect(deviceState, 0);
    });

    test('归属无法确认的旧记录上传失败时保留设备记录且不清除', () async {
      final link = _FakeLink()
        ..onRequest = (functionCode, payload) async {
          switch (functionCode) {
            case QzxyBathCommand.queryDevice:
              return _wrappedResponse(functionCode, _statePayload(state: 3));
            case QzxyBathCommand.collectConsume:
              final record = _consumptionPayload();
              record[18] = 10;
              return _wrappedResponse(functionCode, record);
          }
          fail('上传失败不能清除或停阀');
        };
      final gateway = _FakeGateway()
        ..owner = null
        ..onUpload = (_) async => const QzxyBathUpload(error: '结算失败');
      final flow = QzxyBathWaterFlow(link: link, gateway: gateway);
      final outcome = await flow.stop(delay: (_) async {});
      final settled = outcome as QzxyBathSettled;
      expect(settled.uploaded, isFalse);
      expect(settled.cleared, isFalse);
      expect(settled.foreignRecord, isTrue);
      expect(settled.uploadError, '结算失败');
      expect(gateway.uploadedXfData.length, 1);
      expect(
        link.requests.where((r) => r.$1 == QzxyBathCommand.clearConsume),
        isEmpty,
      );
      expect(link.wires, isEmpty);
    });

    test('226 重试后换成另一条账单时拒绝上传并保留设备记录', () async {
      final link = _FakeLink();
      var reads = 0;
      link.onRequest = (code, _) async {
        if (code == QzxyBathCommand.queryDevice) {
          return _wrappedResponse(code, _statePayload(state: 3));
        }
        if (code == QzxyBathCommand.collectConsume) {
          final record = _consumptionPayload();
          if (++reads > 1) record[6]++;
          return _wrappedResponse(code, record);
        }
        fail('账单变化不能触发其他水表操作');
      };
      final gateway = _FakeGateway()
        ..onUpload = (_) async =>
            const QzxyBathUpload(error: 'retry', errorCode: 226);
      final flow = QzxyBathWaterFlow(link: link, gateway: gateway);
      final outcome = await flow.stop(delay: (_) async {});
      final blocked = outcome as QzxyBathBlocked;
      expect(blocked.reason, '无法核实消费归属');
      expect(gateway.uploadedXfData.length, 1);
      expect(
        link.requests.where((r) => r.$1 == QzxyBathCommand.clearConsume),
        isEmpty,
      );
      expect(link.wires, isEmpty);
    });
  });

  group('开阀', () {
    test('设备空闲时下单并写入完整开阀帧', () async {
      final link = _FakeLink()
        ..onRequest = (functionCode, payload) async {
          if (functionCode == QzxyBathCommand.queryDevice) {
            return _wrappedResponse(functionCode, _statePayload(state: 0));
          }
          return null;
        }
        ..onWire = (functionCode, wire) async {
          return _wrappedResponse(functionCode, [0x80]);
        };
      final flow = QzxyBathWaterFlow(link: link, gateway: _FakeGateway());
      final downWire = QzxyBathFrame.wrap(
        QzxyBathFrame.encode(QzxyBathCommand.downRate, [0x80, 0x01]),
      );
      var orderedState = -1;
      final outcome = await flow.open(
        order: (state) async {
          orderedState = state.deviceState;
          return downWire;
        },
      );
      expect(outcome, isA<QzxyBathOpened>());
      expect(orderedState, 0);
      expect(link.wires.single.$1, QzxyBathCommand.downRate);
      expect(link.wires.single.$2, orderedEquals(downWire));
    });

    test('设备有待结算旧记录时先补结算清除，再下单开阀', () async {
      var deviceState = 3;
      final link = _FakeLink()
        ..onRequest = (functionCode, payload) async {
          switch (functionCode) {
            case QzxyBathCommand.queryDevice:
              return _wrappedResponse(
                functionCode,
                _statePayload(state: deviceState),
              );
            case QzxyBathCommand.collectConsume:
              final record = _consumptionPayload();
              record[18] = 10;
              return _wrappedResponse(functionCode, record);
            case QzxyBathCommand.clearConsume:
              deviceState = 0;
              return _wrappedResponse(functionCode, [0x80]);
          }
          return null;
        }
        ..onWire = (functionCode, wire) async =>
            _wrappedResponse(functionCode, [0x80]);
      final gateway = _FakeGateway();
      final flow = QzxyBathWaterFlow(link: link, gateway: gateway);
      final downWire = Uint8List.fromList([0x60, 0x81, 0x82, 0x16]);
      var orderedState = -1;
      final outcome = await flow.open(
        order: (state) async {
          orderedState = state.deviceState;
          return downWire;
        },
        delay: (_) async {},
      );
      expect(outcome, isA<QzxyBathOpened>());
      expect(orderedState, 0);
      expect(gateway.uploadedXfData.length, 1);
      expect(
        link.requests.where((r) => r.$1 == QzxyBathCommand.clearConsume).length,
        1,
      );
      expect(link.wires.single.$1, QzxyBathCommand.downRate);
      expect(link.wires.single.$2, orderedEquals(downWire));
    });

    test('旧记录结算未通过时不下单也不开阀', () async {
      final link = _FakeLink()
        ..onRequest = (functionCode, payload) async {
          switch (functionCode) {
            case QzxyBathCommand.queryDevice:
              return _wrappedResponse(functionCode, _statePayload(state: 3));
            case QzxyBathCommand.collectConsume:
              final record = _consumptionPayload();
              record[18] = 10;
              return _wrappedResponse(functionCode, record);
          }
          fail('结算失败时不能清除设备记录');
        };
      final gateway = _FakeGateway()
        ..onUpload = (_) async => const QzxyBathUpload(error: '结算未通过');
      final flow = QzxyBathWaterFlow(link: link, gateway: gateway);
      var orderCalled = false;
      final outcome = await flow.open(
        order: (_) async {
          orderCalled = true;
          return Uint8List(0);
        },
        delay: (_) async {},
      );
      final blocked = outcome as QzxyBathBlocked;
      expect(blocked.reason, '上一条用水记录还没结算');
      expect(orderCalled, isFalse);
      expect(gateway.uploadedXfData.length, 1);
      expect(link.wires, isEmpty);
      expect(
        link.requests.where((r) => r.$1 == QzxyBathCommand.clearConsume),
        isEmpty,
      );
    });

    test('读不到设备状态时返回 noState', () async {
      final link = _FakeLink()..onRequest = (_, _) async => null;
      final flow = QzxyBathWaterFlow(link: link, gateway: _FakeGateway());
      final outcome = await flow.open(order: (_) async => Uint8List(0));
      expect(outcome, isA<QzxyBathBlocked>());
      expect((outcome as QzxyBathBlocked).kind, QzxyBathBlockedKind.noState);
    });
  });

  group('停阀结算', () {
    test('状态 3 跳过停阀，采集、上报、清除后回到空闲', () async {
      var state = 3;
      final link = _FakeLink()
        ..onRequest = (functionCode, payload) async {
          switch (functionCode) {
            case QzxyBathCommand.queryDevice:
              return _wrappedResponse(
                functionCode,
                _statePayload(state: state),
              );
            case QzxyBathCommand.collectConsume:
              return _wrappedResponse(functionCode, _consumptionPayload());
            case QzxyBathCommand.clearConsume:
              state = 0;
              return _wrappedResponse(functionCode, [0x80]);
          }
          return null;
        };
      final gateway = _FakeGateway();
      final flow = QzxyBathWaterFlow(link: link, gateway: gateway);
      final outcome = await flow.stop(delay: (_) async {});
      expect(outcome, isA<QzxyBathSettled>());
      final settled = outcome as QzxyBathSettled;
      expect(settled.uploaded, isTrue);
      expect(settled.cleared, isTrue);
      expect(settled.consumeMoney, '1234');
      expect(settled.foreignRecord, isFalse);
      expect(
        link.requests.where((r) => r.$1 == QzxyBathCommand.endRate),
        isEmpty,
      );
      expect(
        link.requests
            .where((r) => r.$1 == QzxyBathCommand.collectConsume)
            .length,
        1,
      );
      expect(
        link.requests.where((r) => r.$1 == QzxyBathCommand.clearConsume).length,
        1,
      );
      expect(gateway.uploadedXfData.single, startsWith('#'));
      expect(gateway.uploadedXfData.single.contains('\n'), isFalse);
      // 上报成功后才清除：清除帧之后只剩一次回读状态，确认回到空闲。
      expect(
        link.requests[link.requests.length - 2].$1,
        QzxyBathCommand.clearConsume,
      );
      expect(link.requests.last.$1, QzxyBathCommand.queryDevice);
      expect(state, 0);
    });

    test('状态 1 先停阀，轮询到状态 3 再结算', () async {
      final states = <int>[1, 6, 3, 0];
      var queryIndex = 0;
      final link = _FakeLink()
        ..onRequest = (functionCode, payload) async {
          switch (functionCode) {
            case QzxyBathCommand.queryDevice:
              final value = states[queryIndex.clamp(0, states.length - 1)];
              queryIndex++;
              return _wrappedResponse(
                functionCode,
                _statePayload(state: value),
              );
            case QzxyBathCommand.endRate:
              return _wrappedResponse(functionCode, [0x80]);
            case QzxyBathCommand.collectConsume:
              return _wrappedResponse(functionCode, _consumptionPayload());
            case QzxyBathCommand.clearConsume:
              return _wrappedResponse(functionCode, [0x80]);
          }
          return null;
        };
      final flow = QzxyBathWaterFlow(link: link, gateway: _FakeGateway());
      final outcome = await flow.stop(delay: (_) async {});
      expect(outcome, isA<QzxyBathSettled>());
      expect((outcome as QzxyBathSettled).cleared, isTrue);
      expect(
        link.requests.where((r) => r.$1 == QzxyBathCommand.endRate).length,
        1,
      );
      // 初始读 + 轮询两次到状态 3 + 清除后回读空闲。
      expect(queryIndex, 4);
    });

    test('上报失败绝不清设备记录，保留重试凭证', () async {
      final link = _FakeLink()
        ..onRequest = (functionCode, payload) async {
          switch (functionCode) {
            case QzxyBathCommand.queryDevice:
              return _wrappedResponse(functionCode, _statePayload(state: 3));
            case QzxyBathCommand.collectConsume:
              return _wrappedResponse(functionCode, _consumptionPayload());
          }
          return null;
        };
      final gateway = _FakeGateway()
        ..onUpload = (_) async =>
            const QzxyBathUpload(error: '结算未通过', errorCode: 226);
      final flow = QzxyBathWaterFlow(link: link, gateway: gateway);
      final outcome = await flow.stop(delay: (_) async {});
      final settled = outcome as QzxyBathSettled;
      expect(settled.uploaded, isFalse);
      expect(settled.cleared, isFalse);
      expect(settled.uploadError, '结算未通过');
      expect(
        link.requests.where((r) => r.$1 == QzxyBathCommand.clearConsume),
        isEmpty,
      );
    });

    test('226 时重连重读并重试上传一次', () async {
      var uploadCount = 0;
      var deviceState = 3;
      final link = _FakeLink()
        ..reconnectResult = true
        ..onRequest = (functionCode, payload) async {
          switch (functionCode) {
            case QzxyBathCommand.queryDevice:
              return _wrappedResponse(
                functionCode,
                _statePayload(state: deviceState),
              );
            case QzxyBathCommand.collectConsume:
              return _wrappedResponse(functionCode, _consumptionPayload());
            case QzxyBathCommand.clearConsume:
              deviceState = 0;
              return _wrappedResponse(functionCode, [0x80]);
          }
          return null;
        };
      final gateway = _FakeGateway()
        ..onUpload = (_) async {
          uploadCount++;
          if (uploadCount == 1) {
            return const QzxyBathUpload(error: '结算重试', errorCode: 226);
          }
          return const QzxyBathUpload(consumeMoney: '500');
        };
      final flow = QzxyBathWaterFlow(link: link, gateway: gateway);
      final outcome = await flow.stop(delay: (_) async {});
      final settled = outcome as QzxyBathSettled;
      expect(settled.uploaded, isTrue);
      expect(settled.cleared, isTrue);
      expect(link.reconnectCalls, 1);
      expect(gateway.uploadedXfData.length, 2);
    });

    test('设备空闲时返回 deviceIdle 且不上报', () async {
      final link = _FakeLink()
        ..onRequest = (functionCode, payload) async =>
            _wrappedResponse(functionCode, _statePayload(state: 0));
      final gateway = _FakeGateway();
      final flow = QzxyBathWaterFlow(link: link, gateway: gateway);
      final outcome = await flow.stop(delay: (_) async {});
      expect(outcome, isA<QzxyBathBlocked>());
      expect((outcome as QzxyBathBlocked).kind, QzxyBathBlockedKind.deviceIdle);
      expect(gateway.uploadedXfData, isEmpty);
    });

    test('轮询超时仍不是状态 3 时返回阻塞，不采集也不上报', () async {
      final link = _FakeLink()
        ..onRequest = (functionCode, payload) async =>
            _wrappedResponse(functionCode, _statePayload(state: 1));
      final gateway = _FakeGateway();
      final flow = QzxyBathWaterFlow(link: link, gateway: gateway);
      var nowMs = 0;
      final outcome = await flow.stop(
        stopPollTimeoutMillis: 1000,
        stopPollIntervalMillis: 400,
        now: () => DateTime.fromMillisecondsSinceEpoch(nowMs),
        delay: (duration) async => nowMs += duration.inMilliseconds,
      );
      expect(outcome, isA<QzxyBathBlocked>());
      expect((outcome as QzxyBathBlocked).reason, '水还没停下');
      expect(gateway.uploadedXfData, isEmpty);
      expect(
        link.requests.where((r) => r.$1 == QzxyBathCommand.collectConsume),
        isEmpty,
      );
    });

    test('别人正在用水时不替对方停阀或结算', () async {
      final link = _FakeLink()
        ..onRequest = (functionCode, payload) async =>
            _wrappedResponse(functionCode, _statePayload(state: 1));
      final gateway = _FakeGateway()
        ..owner = (project: 42, device: 7, account: 10);
      final flow = QzxyBathWaterFlow(link: link, gateway: gateway);
      final outcome = await flow.stop(delay: (_) async {});
      final blocked = outcome as QzxyBathBlocked;
      expect(blocked.reason, '无法核实消费归属');
      expect(
        link.requests.where((r) => r.$1 == QzxyBathCommand.endRate),
        isEmpty,
      );
      expect(
        link.requests.where((r) => r.$1 == QzxyBathCommand.collectConsume),
        isEmpty,
      );
      expect(gateway.uploadedXfData, isEmpty);
    });

    test('显式清除仍要求记录归属，未结算旧记录不能无账清除', () async {
      final link = _FakeLink();
      final gateway = _FakeGateway()..owner = null;
      final flow = QzxyBathWaterFlow(link: link, gateway: gateway);
      final record = _consumptionPayload()..[18] = 10;
      final denied = await flow.clearRecord(
        record: record,
        delay: (_) async {},
      );
      expect(denied.cleared, isFalse);
      expect(denied.detail, '归属未核实，记录已保留');
      expect(link.requests, isEmpty);
      expect(link.wires, isEmpty);
    });
  });
}
