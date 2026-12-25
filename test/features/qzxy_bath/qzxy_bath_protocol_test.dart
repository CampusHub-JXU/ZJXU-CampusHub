import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_protocol.dart';
import 'package:pointycastle/export.dart'
    show AESEngine, ECBBlockCipher, KeyParameter;

void main() {
  group('凭证与签名', () {
    test('密码取 MD5 末 10 位并转大写', () {
      expect(qzxyBathPasswordValue('password'), 'DEB882CF99');
    });

    test('短信 secret 仅由手机号推导', () {
      expect(
        qzxyBathSmsSecret('13800138000'),
        'f000554d9cb90c44bd0ae2ded9a847aa',
      );
      expect(() => qzxyBathSmsSecret('1380013'), throwsArgumentError);
    });

    test('蓝牙接口签名按字段字典序和固定后缀计算', () {
      final signature = qzxyBathSign({
        'telephone': '13800138000',
        'deviceId': '123',
        'xfModel': '0',
        'randomNumber': 'aabbccdd',
      }, 'LOGINCODE');
      expect(signature, '3416928275dbeaec2711c9d7af422570');
    });
  });

  group('帧编解码', () {
    test('查询设备帧与公开样本逐字节一致', () {
      final frame = QzxyBathFrame.encode(QzxyBathCommand.queryDevice, [0x00]);
      expect(qzxyBathBytesToHex(frame), '60000480230000a316');
      expect(ascii.decode(QzxyBathFrame.wrap(frame)), '#60000480230000a316\n');
    });

    test('解析帧校验长度、包头、校验和与结束码', () {
      final frame = QzxyBathFrame.encode(0x21, [0x80, 0x01, 0x02]);
      final parsed = QzxyBathFrame.parseFrame(frame);
      expect(parsed, isNotNull);
      expect(parsed!.functionCode, 0x21);
      expect(parsed.payload, [0x80, 0x01, 0x02]);

      final badChecksum = Uint8List.fromList(frame)..[frame.length - 2] ^= 0xff;
      expect(QzxyBathFrame.parseFrame(badChecksum), isNull);
      final badFooter = Uint8List.fromList(frame)..[frame.length - 1] = 0x00;
      expect(QzxyBathFrame.parseFrame(badFooter), isNull);
    });

    test('回包 unwrap 还原帧，decodeResponse 区分成功与错误码', () {
      final responseFrame = Uint8List.fromList([
        0x60,
        0x00,
        0x05,
        0x81,
        0x23,
        0x00,
        0x81,
        0x01,
        0x00,
        0x16,
      ]);
      // 重新计算校验和，避免手写样本出错。
      var sum = responseFrame[3] + responseFrame[4] + responseFrame[5];
      for (final byte in responseFrame.sublist(6, 8)) {
        sum += byte;
      }
      responseFrame[8] = sum & 0xff;
      final raw = QzxyBathFrame.wrap(responseFrame);
      final unwrapped = QzxyBathFrame.unwrap(raw);
      expect(unwrapped, orderedEquals(responseFrame));
      final decoded = QzxyBathDeviceProtocol.decodeResponse(unwrapped!);
      expect(decoded, isNotNull);
      expect(decoded!.functionCode, 0x23);
      expect(decoded.success, isFalse);
      expect(decoded.errorCode, 0x01);
      expect(decoded.errorText, '包头错误');
    });

    test('decodeWireText 解析服务端包裹的完整线上帧并校验功能码', () {
      final frame = QzxyBathFrame.encode(QzxyBathCommand.downRate, [0x80, 1]);
      final wireText = ascii.decode(QzxyBathFrame.wrap(frame));
      final encodedHex = qzxyBathBytesToHex(ascii.encode(wireText));
      final wire = QzxyBathFrame.decodeWireText(
        encodedHex,
        expectedFunctionCode: QzxyBathCommand.downRate,
      );
      expect(wire, isNotNull);
      expect(ascii.decode(wire!), wireText);
      expect(
        QzxyBathFrame.decodeWireText(
          encodedHex,
          expectedFunctionCode: QzxyBathCommand.clearConsume,
        ),
        isNull,
      );
    });

    test('uploadXfData 转成大写整帧且不含换行', () {
      final frame = QzxyBathFrame.encode(QzxyBathCommand.collectConsume, [
        0x80,
        0xab,
      ]);
      final raw = QzxyBathFrame.wrap(frame);
      final xfData = QzxyBathFrame.uploadXfData(raw);
      expect(xfData, '#${qzxyBathBytesToHex(frame).toUpperCase()}');
      expect(xfData!.contains('\n'), isFalse);
    });
  });

  group('设备状态与消费记录', () {
    Uint8List statePayload({
      required int length,
      required int state,
      int protocol = 0x02,
    }) {
      final payload = Uint8List(length);
      payload[0] = 0x80;
      payload[1] = 0x00;
      payload[2] = 0x00;
      payload[3] = 0x00;
      payload[4] = 0x2a;
      payload[5] = 0x00;
      payload[6] = 0x00;
      payload[7] = 0x00;
      payload[8] = 0x07;
      payload[9] = 0x00;
      payload[10] = 0x00;
      payload[11] = 0x00;
      payload[12] = 0x09;
      for (var i = 0; i < 6; i++) {
        payload[13 + i] = 0x10 + i;
      }
      if (length >= 31) {
        payload[19] = protocol;
        payload[24] = 0xaa;
        payload[25] = 0xbb;
        payload[26] = 0xcc;
        payload[27] = 0xdd;
        payload[28] = state;
        payload[29] = 0x00;
        payload[30] = 0x01;
      } else {
        payload[19] = state;
        payload[21] = 0x12;
        payload[22] = 0x34;
        if (length >= 25) {
          payload[23] = 0x00;
          payload[24] = 0x00;
        }
      }
      return payload;
    }

    test('短包解析随机数、状态与子类型', () {
      final state = QzxyBathDeviceProtocol.parseDeviceState(
        statePayload(length: 25, state: 3),
      );
      expect(state, isNotNull);
      expect(state!.deviceState, 3);
      expect(state.randomNumber, '1234');
      expect(state.mainType, 0);
      expect(state.subType, 0);
      expect(state.protocolType, isNull);
      expect(state.isWaterMeter, isTrue);
      expect(state.snCode, '101112131415');
    });

    test('长包解析协议版本、四字节随机数与状态', () {
      final state = QzxyBathDeviceProtocol.parseDeviceState(
        statePayload(length: 31, state: 1),
      );
      expect(state, isNotNull);
      expect(state!.protocolType, '02');
      expect(state.randomNumber, 'aabbccdd');
      expect(state.deviceState, 1);
      expect(state.mainType, 0);
      expect(state.subType, 1);
    });

    test('30 字节歧义长度与错误标记返回 null', () {
      expect(
        QzxyBathDeviceProtocol.parseDeviceState(
          statePayload(length: 30, state: 3),
        ),
        isNull,
      );
      final bad = statePayload(length: 25, state: 3);
      bad[0] = 0x81;
      expect(QzxyBathDeviceProtocol.parseDeviceState(bad), isNull);
    });

    Uint8List consumptionPayload({int length = 42}) {
      final payload = Uint8List(length);
      payload[0] = 0x80;
      for (var i = 1; i < payload.length; i++) {
        payload[i] = i & 0xff;
      }
      return payload;
    }

    test('42 字节短记录字段与记录摘要', () {
      final payload = consumptionPayload();
      final record = QzxyBathDeviceProtocol.parseConsumption(payload);
      expect(record, isNotNull);
      expect(record!.timeId, qzxyBathBytesToHex(payload.sublist(1, 7)));
      expect(record.projectId, 0x0708090a);
      expect(record.deviceId, 0x0b0c0d0e);
      expect(record.accountId, 0x0f101112);
      expect(record.accountType, 0x13);
      expect(record.useCount, 0x14151617);
      expect(record.preDeductMoney, 0x18191a1b);
      expect(record.consumeMoney, 0x1c1d1e1f);
      expect(record.tac, isNull);
      final digest = QzxyBathDeviceProtocol.recordDigest(payload);
      expect(digest, isNotNull);
      expect(digest!.length, 22);
      expect(
        digest,
        orderedEquals([...payload.sublist(1, 19), ...payload.sublist(20, 24)]),
      );
      expect(QzxyBathDeviceProtocol.recordClearPayload(payload), isNull);
    });

    test('62 字节长记录的 tac 与 32 字节清除载荷', () {
      final payload = consumptionPayload(length: 62);
      final record = QzxyBathDeviceProtocol.parseConsumption(payload);
      expect(record!.tac, qzxyBathBytesToHex(payload.sublist(57, 62)));
      final clearPayload = QzxyBathDeviceProtocol.recordClearPayload(payload);
      expect(clearPayload, isNotNull);
      expect(clearPayload!.length, 32);
      expect(clearPayload.last, payload[61]);
    });

    test('清除候选优先服务端签发帧，短记录优先生成实测摘要', () {
      final payload = consumptionPayload();
      final wireFrame = Uint8List.fromList([
        0x60,
        0x00,
        0x04,
        0x81,
        0x86,
        0x00,
        0x80,
        0x87,
        0x16,
      ]);
      final withWire = QzxyBathDeviceProtocol.clearCandidates(
        record: payload,
        clDataWire: wireFrame,
      );
      expect(withWire.first.key, 'clData.wire');
      expect(withWire.first.wire, orderedEquals(wireFrame));

      final withoutWire = QzxyBathDeviceProtocol.clearCandidates(
        record: payload,
      );
      expect(withoutWire.first.key, 'record.digest');
      expect(withoutWire.first.payload.length, 22);
      expect(withoutWire.last.key, 'empty');
    });
  });

  group('服务端凭据解密与二维码/编号解析', () {
    test('AES-128 ECB 解出服务端凭据并剥离填充', () {
      final plain = Uint8List.fromList(
        ascii.encode('0102030405060708-0a0b0c0d0e0f1011'),
      );
      final paddedLength = ((plain.length + 15) ~/ 16) * 16;
      final padded = Uint8List(paddedLength)
        ..setRange(0, plain.length, plain)
        ..fillRange(plain.length, paddedLength, paddedLength - plain.length);
      final engine = ECBBlockCipher(AESEngine())
        ..init(
          true,
          KeyParameter(Uint8List.fromList(ascii.encode(QzxyBathClData.key))),
        );
      final cipher = Uint8List(paddedLength);
      for (var offset = 0; offset < paddedLength; offset += 16) {
        engine.processBlock(padded, offset, cipher, offset);
      }
      final decrypted = QzxyBathClData.decrypt(qzxyBathBytesToHex(cipher));
      expect(decrypted, orderedEquals(plain));
    });

    test('二维码编号解析与 MAC 规范化', () {
      expect(
        parseQzxyBathQrMac('KLCXKJ-Water,G,490067305242'),
        '49:00:67:30:52:42',
      );
      expect(
        parseQzxyBathQrMac(
          'https://example.cn/bath?macAddress=AA:BB:CC:DD:EE:FF',
        ),
        'AA:BB:CC:DD:EE:FF',
      );
      expect(parseQzxyBathQrMac('KLCXKJ-Water,G,123'), isNull);
      expect(parseQzxyBathQrMac(''), isNull);
    });

    test('C0 开头的广播地址同时尝试 00 前缀和原值', () {
      expect(qzxyBathMacLookupCandidates('C0:11:22:33:44:55'), [
        '001122334455',
        'C01122334455',
      ]);
      expect(qzxyBathMacLookupCandidates('AA:BB:CC:DD:EE:FF'), [
        'AABBCCDDEEFF',
      ]);
      expect(normalizeQzxyBathMac('c01122334455'), 'C0:11:22:33:44:55');
      expect(normalizeQzxyBathMac('1234'), isNull);
    });

    test('台账 MAC 与 BLE 广播连接地址换算', () {
      expect(
        qzxyBathBroadcastAddress('00:00:00:00:02:14'),
        'C0:00:00:00:02:14',
      );
      expect(
        qzxyBathBroadcastAddress('00:15:83:04:D3:00'),
        'C0:15:83:04:D3:00',
      );
      expect(
        qzxyBathBroadcastAddress('C0:15:83:04:D3:00'),
        'C0:15:83:04:D3:00',
      );
      expect(
        qzxyBathBleConnectionAddress(
          boundAddress: '00:00:00:00:02:14',
          serverMac: '00:00:00:00:02:14',
        ),
        'C0:00:00:00:02:14',
      );
      expect(
        qzxyBathBleConnectionAddress(
          boundAddress: 'C0:15:83:04:D3:00',
          serverMac: '00:15:83:04:D3:00',
        ),
        'C0:15:83:04:D3:00',
      );
      expect(
        qzxyBathBleConnectionAddress(
          boundAddress: '00:00:00:00:02:14',
          realMac: 'C0:AA:BB:CC:DD:EE',
          serverMac: '00:00:00:00:02:14',
        ),
        'C0:AA:BB:CC:DD:EE',
      );
    });

    test('广播名识别趣智校园水表', () {
      expect(isQzxyBathAdvertisedName('KLCXKJ-Water,G,490067305242'), isTrue);
      expect(isQzxyBathAdvertisedName('Mi Band 8'), isFalse);
    });
  });
}
