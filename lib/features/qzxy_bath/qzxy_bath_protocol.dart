import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/export.dart'
    show
        AESEngine,
        CBCBlockCipher,
        ECBBlockCipher,
        KeyParameter,
        ParametersWithIV;

/// 趣智校园蓝牙水控的协议常量、帧编解码、签名与设备响应解析。
///
/// 协议来自公开第三方客户端（Inonvation/JUWPHub、yehu-imei/linyu、
/// zlz9466/water-valve-ble 等）的交叉整理，不是官方文档；所有偏移和签名口径
/// 都可能随官方客户端升级变化。真机联调前请保留 [QzxyBathDeviceState.rawHex]
/// 方便对照原始回包。
const String qzxyBathBaseUrl = 'https://v3-api.china-qzxy.cn/';
const String qzxyBathClientVersion = '6.5.31';
const String qzxyBathPhoneSystem = 'android';

/// 6.5.31 已登录接口要求的项目配置头。
const String qzxyBathConfigKeys =
    'module_list,advertise_type,question_list,service_phone_list,'
    'banner_list_app,activity_list_app,aliCard_popup_config';

/// 趣智校园密码传输值：MD5 十六进制后取末 10 位并转大写。
String qzxyBathPasswordValue(String password) {
  final digest = crypto.md5.convert(utf8.encode(password)).toString();
  return digest.toUpperCase().substring(digest.length - 10);
}

/// 短信验证码接口的 secret，仅由 11 位手机号推导。
String qzxyBathSmsSecret(String phone) {
  if (phone.length != 11) {
    throw ArgumentError.value(phone, 'phone', '手机号必须为 11 位');
  }
  return crypto.md5
      .convert(
        utf8.encode('${phone.substring(0, 3)}${phone.substring(7, 11)}klcx'),
      )
      .toString();
}

String _md5Hex(String input) =>
    crypto.md5.convert(utf8.encode(input)).toString();

const String qzxyBathSignSuffix =
    '&key=sign-quzhi-d773120e929945b0d1c111e2d6bcf4c3';

/// 6.5.31 蓝牙接口签名：
/// `md5(md5(sortedKeyValues + '&key=' + loginCode) + qzxyBathSignSuffix)`。
String qzxyBathSign(Map<String, String> fields, String loginCode) {
  final keys = fields.keys.toList()..sort();
  final plain = keys.map((key) => '$key${fields[key]}').join();
  final inner = _md5Hex('$plain&key=$loginCode');
  return _md5Hex('$inner$qzxyBathSignSuffix');
}

/// 蓝牙水控帧编解码。
///
/// 帧结构：`60 LEN_HI LEN_LO 80 CMD 00 PAYLOAD... CS 16`，
/// `LEN = payload.length + 3`，`CS = (0x80 + CMD + 0 + payload 各字节) & 0xFF`。
/// 写入设备前包装为 `#<小写 hex>\n` 的 ASCII 字节。
abstract final class QzxyBathFrame {
  static const int header = 0x60;
  static const int fixedAt3 = 0x80;
  static const int fixedAt5 = 0x00;
  static const int footer = 0x16;
  static const int bodyOffset = 6;
  static const int tailSize = 2;
  static const int minFrameSize = bodyOffset + tailSize;

  static Uint8List encode(int functionCode, [List<int>? payload]) {
    final data = payload ?? const <int>[0x00];
    final length = data.length + 3;
    final out = Uint8List(bodyOffset + data.length + tailSize);
    out[0] = header;
    out[1] = (length >> 8) & 0xff;
    out[2] = length & 0xff;
    out[3] = fixedAt3;
    out[4] = functionCode & 0xff;
    out[5] = fixedAt5;
    for (var i = 0; i < data.length; i++) {
      out[bodyOffset + i] = data[i] & 0xff;
    }
    var sum = fixedAt3 + (functionCode & 0xff) + fixedAt5;
    for (final byte in data) {
      sum += byte & 0xff;
    }
    out[bodyOffset + data.length] = sum & 0xff;
    out[bodyOffset + data.length + 1] = footer;
    return out;
  }

  static QzxyBathParsedFrame? parseFrame(List<int> frame) {
    if (frame.length < minFrameSize) return null;
    if (frame[0] & 0xff != header) return null;
    if (frame[frame.length - 1] & 0xff != footer) return null;
    final length = ((frame[1] & 0xff) << 8) | (frame[2] & 0xff);
    final payloadLength = length - 3;
    if (payloadLength < 0) return null;
    if (bodyOffset + payloadLength + tailSize != frame.length) return null;
    final payload = Uint8List.fromList(
      frame.sublist(bodyOffset, bodyOffset + payloadLength),
    );
    var sum = (frame[3] & 0xff) + (frame[4] & 0xff) + (frame[5] & 0xff);
    for (final byte in payload) {
      sum += byte & 0xff;
    }
    if (sum & 0xff != frame[bodyOffset + payloadLength] & 0xff) {
      return null;
    }
    return QzxyBathParsedFrame(functionCode: frame[4] & 0xff, payload: payload);
  }

  /// 帧 → 可写入设备的 ASCII 字节流 `#<小写 hex>\n`。
  static Uint8List wrap(List<int> frame) {
    final sb = StringBuffer('#');
    for (final byte in frame) {
      sb.write(qzxyBathBytesToHex([byte]));
    }
    sb.write('\n');
    return Uint8List.fromList(ascii.encode(sb.toString()));
  }

  /// 从设备回包里还原帧字节；找不到 `#...\n` 返回 null。
  static Uint8List? unwrap(List<int> raw) {
    if (raw.length < 3) return null;
    String text;
    try {
      text = ascii.decode(raw, allowInvalid: true);
    } catch (_) {
      return null;
    }
    final start = text.indexOf('#');
    if (start < 0) return null;
    final lineBreak = text.indexOf('\n', start + 1);
    final end = lineBreak < 0 ? text.length : lineBreak;
    return qzxyBathHexToBytes(text.substring(start + 1, end));
  }

  /// 解析服务端 6.5.31 签发的完整线上帧文本（downData / clData）。
  ///
  /// 服务端把 `#<帧hex>\n` 再包一层 hex（或直接给 `#...`）；返回可直接写入
  /// BLE 的 ASCII 字节，并校验内层功能码符合预期。
  static Uint8List? decodeWireText(
    String encoded, {
    int? expectedFunctionCode,
  }) {
    final trimmed = encoded.trim();
    if (trimmed.isEmpty) return null;
    final List<int> wireBytes;
    if (trimmed.startsWith('#')) {
      wireBytes = ascii.encode(trimmed);
    } else {
      final decoded = qzxyBathHexToBytes(trimmed);
      if (decoded == null) return null;
      wireBytes = decoded;
    }
    final wireText = ascii.decode(wireBytes, allowInvalid: true).trim();
    if (!wireText.startsWith('#')) return null;
    final frame = unwrap(ascii.encode(wireText));
    if (frame == null) return null;
    final parsed = parseFrame(frame);
    if (parsed == null) return null;
    if (expectedFunctionCode != null &&
        parsed.functionCode != expectedFunctionCode) {
      return null;
    }
    return Uint8List.fromList(ascii.encode('$wireText\n'));
  }

  /// 把设备 0x85 的完整回包转成上传接口要求的 `xfData`：
  /// `#` + 整帧大写十六进制，不含换行。
  static String? uploadXfData(List<int> rawReply) {
    final frame = unwrap(rawReply);
    if (frame == null) return null;
    if (parseFrame(frame) == null) return null;
    return '#${qzxyBathBytesToHex(frame).toUpperCase()}';
  }
}

class QzxyBathParsedFrame {
  const QzxyBathParsedFrame({
    required this.functionCode,
    required this.payload,
  });

  final int functionCode;
  final Uint8List payload;
}

Uint8List? qzxyBathHexToBytes(String hex) {
  final trimmed = hex.trim();
  if (trimmed.isEmpty || trimmed.length.isOdd) return null;
  final out = Uint8List(trimmed.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    final hi = _hexDigit(trimmed.codeUnitAt(i * 2));
    final lo = _hexDigit(trimmed.codeUnitAt(i * 2 + 1));
    if (hi < 0 || lo < 0) return null;
    out[i] = (hi << 4) | lo;
  }
  return out;
}

int _hexDigit(int code) {
  if (code >= 0x30 && code <= 0x39) return code - 0x30;
  if (code >= 0x61 && code <= 0x66) return code - 0x61 + 10;
  if (code >= 0x41 && code <= 0x46) return code - 0x41 + 10;
  return -1;
}

String qzxyBathBytesToHex(Iterable<int> bytes) {
  final sb = StringBuffer();
  for (final byte in bytes) {
    final v = byte & 0xff;
    sb.write(v.toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}

/// 设备命令码（帧下标 4）。
abstract final class QzxyBathCommand {
  static const int queryDevice = 0x23;
  static const int collectConsume = 0x85;
  static const int downRate = 0x21;
  static const int endRate = 0x22;
  static const int clearConsume = 0x86;
}

abstract final class QzxyBathDeviceProtocol {
  static const int stateIdle = 0;
  static const int stateInOrder = 1;
  static const int stateCardConsuming = 2;
  static const int stateFinishedUncollected = 3;
  static const int stateRemoteControl = 5;
  static const int stateSettling = 6;
  static const int responseOkMark = 0x80;
  static const int errorUnknown = 0xff;

  static String stateText(int state) => switch (state) {
    stateIdle => '空闲',
    stateInOrder => '有进行中的订单',
    stateCardConsuming => '刷卡消费中',
    stateFinishedUncollected => '消费完成，数据待采集',
    stateRemoteControl => '远程控制模式',
    stateSettling => '结算中（记录写入中）',
    _ => '未知状态（$state）',
  };

  static String errorCodeText(int code) => switch (code) {
    0x01 => '包头错误',
    0x02 => '包长度错误',
    0x03 => '未采集消费数据',
    0x04 => '功能码错误（设备不认这条命令）',
    0x05 => '数据格式错误（参数不对）',
    0x06 => '校验和错误',
    0x07 => '结束码错误',
    0x08 => '来源错误',
    0x09 => '密钥错误（开阀数据失效或记录校验未通过）',
    0x0a => '记录分隔字段校验未通过',
    0x0b => '设备拒绝这份开阀数据',
    errorUnknown => '未知错误',
    _ => '未登记错误码',
  };

  static QzxyBathDeviceResponse? decodeResponse(List<int> frame) {
    final parsed = QzxyBathFrame.parseFrame(frame);
    if (parsed == null) return null;
    final payload = parsed.payload;
    final success = payload.isNotEmpty && (payload[0] & 0xff) == responseOkMark;
    final errorCode = success
        ? null
        : payload.length >= 2
        ? payload[1] & 0xff
        : errorUnknown;
    return QzxyBathDeviceResponse(
      functionCode: parsed.functionCode,
      payload: payload,
      success: success,
      errorCode: errorCode,
    );
  }

  static QzxyBathDeviceState? parseDeviceState(List<int> payload) {
    if (payload.length < 20) return null;
    if ((payload[0] & 0xff) != responseOkMark) return null;
    final projectId = _readInt(payload, 1);
    final deviceId = _readInt(payload, 5);
    final accountId = _readInt(payload, 9);
    final snCode = qzxyBathBytesToHex(payload.sublist(13, 19));
    final initialByte = payload[19] & 0xff;
    final rawHex = qzxyBathBytesToHex(payload);

    if (payload.length >= 31) {
      return QzxyBathDeviceState(
        projectId: projectId,
        deviceId: deviceId,
        accountId: accountId,
        snCode: snCode,
        deviceState: payload[28] & 0xff,
        randomNumber: qzxyBathBytesToHex(payload.sublist(24, 28)),
        mainType: payload[29] & 0xff,
        subType: payload[30] & 0xff,
        protocolType: qzxyBathBytesToHex([payload[19] & 0xff]),
        rawHex: rawHex,
      );
    }
    if (payload.length == 30) return null;
    if (payload.length >= 25) {
      return QzxyBathDeviceState(
        projectId: projectId,
        deviceId: deviceId,
        accountId: accountId,
        snCode: snCode,
        deviceState: initialByte,
        randomNumber: qzxyBathBytesToHex(payload.sublist(21, 23)),
        mainType: payload[23] & 0xff,
        subType: payload[24] & 0xff,
        rawHex: rawHex,
      );
    }
    if (payload.length >= 23) {
      return QzxyBathDeviceState(
        projectId: projectId,
        deviceId: deviceId,
        accountId: accountId,
        snCode: snCode,
        deviceState: initialByte,
        randomNumber: qzxyBathBytesToHex(payload.sublist(21, 23)),
        mainType: null,
        subType: null,
        rawHex: rawHex,
      );
    }
    return null;
  }

  static QzxyBathConsumptionRecord? parseConsumption(List<int> payload) {
    if (payload.length < 42) return null;
    if ((payload[0] & 0xff) != responseOkMark) return null;
    final tacRange = _tacRange(payload.length);
    return QzxyBathConsumptionRecord(
      timeId: qzxyBathBytesToHex(payload.sublist(1, 7)),
      projectId: _readInt(payload, 7),
      deviceId: _readInt(payload, 11),
      accountId: _readInt(payload, 15),
      accountType: payload[19] & 0xff,
      useCount: _readInt(payload, 20),
      preDeductMoney: _readInt(payload, 24),
      consumeMoney: _readInt(payload, 28),
      rate: _readInt(payload, 32),
      macAddress: qzxyBathBytesToHex(payload.sublist(36, 42)),
      tac: tacRange == null
          ? null
          : qzxyBathBytesToHex(payload.sublist(tacRange.$1, tacRange.$2 + 1)),
      rawHex: qzxyBathBytesToHex(payload),
    );
  }

  /// 22 字节记录摘要：时间序号 + 项目号 + 设备号 + 账号号 + 使用次数。
  static Uint8List? recordDigest(List<int> record) {
    if (record.length < 42) return null;
    return Uint8List.fromList([
      ...record.sublist(1, 19),
      ...record.sublist(20, 24),
    ]);
  }

  /// 22 字节记录摘要的另一种读法：末四字节是账户类别。
  static Uint8List? recordDigestWithAccountType(List<int> record) {
    if (record.length < 42) return null;
    return Uint8List.fromList([
      ...record.sublist(1, 19),
      0,
      0,
      0,
      record[19] & 0xff,
    ]);
  }

  /// 62/63 字节长记录的 32 字节清除载荷（带 tac）。
  static Uint8List? recordClearPayload(List<int> record) {
    final range = _tacRange(record.length);
    if (range == null) return null;
    return Uint8List.fromList([
      ...record.sublist(1, 19),
      ...record.sublist(20, 24),
      ...record.sublist(28, 32),
      0,
      ...record.sublist(range.$1, range.$2 + 1),
    ]);
  }

  static (int, int)? _tacRange(int payloadLength) {
    if (payloadLength >= 63) return (58, 62);
    if (payloadLength == 62) return (57, 61);
    return null;
  }

  static List<QzxyBathClearCandidate> clearCandidates({
    required List<int> record,
    Uint8List? clDataPlain,
    Uint8List? clDataWire,
  }) {
    final out = <QzxyBathClearCandidate>[];
    if (clDataWire != null && clDataWire.isNotEmpty) {
      out.add(
        QzxyBathClearCandidate(
          key: 'clData.wire',
          label: '服务端签发的清除帧',
          payload: clDataWire,
          wire: clDataWire,
        ),
      );
    }
    final clear32 = recordClearPayload(record);
    if (clear32 != null) {
      out.add(
        QzxyBathClearCandidate(
          key: 'record.clear32',
          label: '设备消费凭证（32 字节）',
          payload: clear32,
        ),
      );
    }
    if (record.length >= 42) {
      final digest = recordDigest(record);
      if (digest != null) {
        out.add(
          QzxyBathClearCandidate(
            key: 'record.digest',
            label: '记录摘要（时间序号+项目+设备+账号+次数）',
            payload: digest,
          ),
        );
      }
      final digestType = recordDigestWithAccountType(record);
      if (digestType != null) {
        out.add(
          QzxyBathClearCandidate(
            key: 'record.digestType',
            label: '记录摘要（末四字节按账户类别）',
            payload: digestType,
          ),
        );
      }
    }
    if (clDataPlain != null && clDataPlain.isNotEmpty) {
      final text = ascii.decode(clDataPlain, allowInvalid: true);
      out.add(
        QzxyBathClearCandidate(
          key: 'clData.raw',
          label: '服务端凭据原文',
          payload: clDataPlain,
        ),
      );
      final decoded = qzxyBathHexToBytes(text);
      if (decoded != null) {
        out.add(
          QzxyBathClearCandidate(
            key: 'clData.hex',
            label: '服务端凭据按十六进制解',
            payload: decoded,
          ),
        );
      }
      final parts = text.split('-').where((part) => part.isNotEmpty).toList();
      for (var i = 0; i < parts.length; i++) {
        final part = qzxyBathHexToBytes(parts[i]);
        if (part != null) {
          out.add(
            QzxyBathClearCandidate(
              key: 'clData.part$i',
              label: '服务端凭据第 ${i + 1} 段',
              payload: part,
            ),
          );
        }
      }
      if (parts.length > 1) {
        final joined = qzxyBathHexToBytes(parts.join());
        if (joined != null) {
          out.add(
            QzxyBathClearCandidate(
              key: 'clData.joined',
              label: '服务端凭据两段拼起来',
              payload: joined,
            ),
          );
        }
      }
    }
    if (record.length >= 42) {
      out.add(
        QzxyBathClearCandidate(
          key: 'record.full',
          label: '整条消费记录',
          payload: record,
        ),
      );
      out.add(
        QzxyBathClearCandidate(
          key: 'record.noMarker',
          label: '记录去掉标记字节',
          payload: record.sublist(1),
        ),
      );
      final timeId = record.sublist(1, 7);
      final mac = record.sublist(36, 42);
      out.add(
        QzxyBathClearCandidate(
          key: 'record.timeId',
          label: '记录的时间序号（6 字节）',
          payload: timeId,
        ),
      );
      out.add(
        QzxyBathClearCandidate(
          key: 'record.timeIdMac',
          label: '时间序号 + 设备 MAC',
          payload: [...timeId, ...mac],
        ),
      );
      out.add(
        QzxyBathClearCandidate(
          key: 'record.mac',
          label: '设备 MAC（6 字节）',
          payload: mac,
        ),
      );
    }
    out.add(
      const QzxyBathClearCandidate(key: 'empty', label: '空参数', payload: [0x00]),
    );

    final seen = <String>{};
    return [
      for (final candidate in out)
        if (seen.add(
          candidate.wire?.isNotEmpty == true
              ? candidate.key
              : qzxyBathBytesToHex(candidate.payload),
        ))
          candidate,
    ];
  }

  static int _readInt(List<int> bytes, int offset) {
    var value = 0;
    for (var i = 0; i < 4; i++) {
      value = (value << 8) | (bytes[offset + i] & 0xff);
    }
    return value;
  }
}

class QzxyBathDeviceState {
  const QzxyBathDeviceState({
    required this.projectId,
    required this.deviceId,
    required this.accountId,
    required this.snCode,
    required this.deviceState,
    required this.randomNumber,
    required this.mainType,
    required this.subType,
    this.protocolType,
    this.rawHex = '',
  });

  final int projectId;
  final int deviceId;
  final int accountId;
  final String snCode;
  final int deviceState;
  final String randomNumber;
  final int? mainType;
  final int? subType;
  final String? protocolType;
  final String rawHex;

  bool get isWaterMeter => mainType == null || mainType == 0;
}

class QzxyBathDeviceResponse {
  const QzxyBathDeviceResponse({
    required this.functionCode,
    required this.payload,
    required this.success,
    required this.errorCode,
  });

  final int functionCode;
  final Uint8List payload;
  final bool success;
  final int? errorCode;

  String get functionCodeHex => functionCode.toRadixString(16).padLeft(2, '0');

  String get errorText => errorCode == null
      ? '-'
      : QzxyBathDeviceProtocol.errorCodeText(errorCode!);

  String get payloadHex => qzxyBathBytesToHex(payload);

  String get summary {
    if (success) return '功能码 $functionCodeHex 成功，数据体 $payloadHex';
    return '功能码 $functionCodeHex 被拒：$errorCode $errorText，数据体 $payloadHex';
  }
}

class QzxyBathConsumptionRecord {
  const QzxyBathConsumptionRecord({
    required this.timeId,
    required this.projectId,
    required this.deviceId,
    required this.accountId,
    required this.accountType,
    required this.useCount,
    required this.preDeductMoney,
    required this.consumeMoney,
    required this.rate,
    required this.macAddress,
    this.tac,
    required this.rawHex,
  });

  final String timeId;
  final int projectId;
  final int deviceId;
  final int accountId;
  final int accountType;
  final int useCount;
  final int preDeductMoney;
  final int consumeMoney;
  final int rate;
  final String macAddress;
  final String? tac;
  final String rawHex;
}

class QzxyBathClearCandidate {
  const QzxyBathClearCandidate({
    required this.key,
    required this.label,
    required this.payload,
    this.wire,
  });

  final String key;
  final String label;
  final List<int> payload;
  final Uint8List? wire;
}

/// 上传后服务端返回的 `clData` 解密（AES-128 ECB NoPadding，回退 CBC）。
abstract final class QzxyBathClData {
  static const String key = '20210118klcx@002';
  static const String iv = '1234567876543210';

  static Uint8List? decrypt(String? encoded) {
    final text = encoded?.trim();
    if (text == null || text.isEmpty) return null;
    final cipherText = _decodeCipherText(text);
    if (cipherText == null) return null;
    final keyBytes = Uint8List.fromList(ascii.encode(key));
    final ecb = _stripPadding(_transform(cipherText, keyBytes));
    if (_isPrintable(ecb)) return ecb;
    final cbc = _stripPadding(
      _transform(cipherText, keyBytes, iv: ascii.encode(iv)),
    );
    if (_isPrintable(cbc)) return cbc;
    return ecb;
  }

  static Uint8List? _decodeCipherText(String text) {
    final hex = qzxyBathHexToBytes(text);
    if (hex != null && hex.length % 16 == 0) return hex;
    try {
      final decoded = base64.decode(text);
      if (decoded.length % 16 == 0) return Uint8List.fromList(decoded);
    } catch (_) {}
    return null;
  }

  static Uint8List _transform(
    Uint8List input,
    Uint8List keyBytes, {
    List<int>? iv,
  }) {
    final engine = AESEngine();
    final cipher = iv == null
        ? (ECBBlockCipher(engine)..init(false, KeyParameter(keyBytes)))
        : (CBCBlockCipher(engine)..init(
            false,
            ParametersWithIV(KeyParameter(keyBytes), Uint8List.fromList(iv)),
          ));
    final out = Uint8List(input.length);
    for (var offset = 0; offset < input.length; offset += 16) {
      cipher.processBlock(input, offset, out, offset);
    }
    return out;
  }

  static Uint8List _stripPadding(Uint8List plain) {
    if (plain.isEmpty) return plain;
    final pad = plain.last & 0xff;
    if (pad < 1 || pad > 16 || pad > plain.length) return plain;
    for (var i = plain.length - pad; i < plain.length; i++) {
      if ((plain[i] & 0xff) != pad) return plain;
    }
    return Uint8List.fromList(plain.sublist(0, plain.length - pad));
  }

  static bool _isPrintable(List<int> bytes) =>
      bytes.isNotEmpty &&
      bytes.every((b) => (b & 0xff) >= 0x20 && (b & 0xff) <= 0x7e);
}

/// 把水表 MAC 规范成 `AA:BB:CC:DD:EE:FF`；无法识别返回 null。
String? normalizeQzxyBathMac(String raw) {
  final hex = raw.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '').toUpperCase();
  if (hex.length != 12) return null;
  return [
    hex.substring(0, 2),
    hex.substring(2, 4),
    hex.substring(4, 6),
    hex.substring(6, 8),
    hex.substring(8, 10),
    hex.substring(10, 12),
  ].join(':');
}

/// 服务端台账 MAC 与手机 BLE 空口广播地址的换算。
///
/// 部分设备台账登记为 `00:...`，但蓝牙广播/连接地址首字节最高两位置 1
/// （如 `00:00:00:00:02:14` → `C0:00:00:00:02:14`）。已经是广播地址时原样返回。
String? qzxyBathBroadcastAddress(String raw) {
  final mac = normalizeQzxyBathMac(raw);
  if (mac == null) return null;
  final first = int.parse(mac.substring(0, 2), radix: 16);
  if ((first & 0xC0) != 0) return mac;
  final broadcast = ((first | 0xC0) & 0xFF).toRadixString(16).padLeft(2, '0');
  return '${broadcast.toUpperCase()}${mac.substring(2)}';
}

/// 计算真正传给手机蓝牙栈的连接地址：
/// 1. 服务端返回 `realMac` 时优先用它（部分设备的 `macAddress` 是虚拟台账地址）；
/// 2. 从附近搜索绑定得到的广播地址（`C0...`）直接保留；
/// 3. 扫码得到台账地址时，把首字节最高两位置 1，换算出空口广播地址。
String qzxyBathBleConnectionAddress({
  required String boundAddress,
  String? realMac,
  String? serverMac,
}) {
  final real = normalizeQzxyBathMac(realMac ?? '');
  if (real != null) return real;
  final bound = normalizeQzxyBathMac(boundAddress);
  final ledger = normalizeQzxyBathMac(serverMac ?? '') ?? bound;
  if (bound != null && ledger != null) {
    final boundFirst = int.parse(bound.substring(0, 2), radix: 16);
    final ledgerFirst = int.parse(ledger.substring(0, 2), radix: 16);
    // 附近搜索拿到的通常是广播地址；它和台账地址只差首字节最高两位。
    if ((boundFirst & 0xC0) != 0 &&
        (boundFirst & 0x3F) == (ledgerFirst & 0x3F)) {
      return bound;
    }
  }
  if (ledger != null) {
    return qzxyBathBroadcastAddress(ledger) ?? ledger;
  }
  return bound ?? boundAddress;
}

/// 服务端查设备时的 MAC 候选：`C0` 开头的 Android 广播地址先换成 `00` 开头再试。
List<String> qzxyBathMacLookupCandidates(String raw) {
  final hex = raw.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '').toUpperCase();
  if (hex.length != 12) return [hex];
  if (hex.startsWith('C0')) {
    return ['00${hex.substring(2)}', hex];
  }
  return [hex];
}

/// 校方公寓操作指引的项目二维码。它不会对应某间宿舍的蓝牙水表。
bool isQzxyProjectCode(String raw) =>
    normalizeQzxyBathMac(raw) == '00:00:00:00:02:14';

bool isQzxyProjectName(String name) =>
    name.contains('绑定项目专用') || name.contains('请勿登记');

/// 只读明确的 MAC 参数或唯一编号，不猜测多个候选中哪一个属于水表。
String? parseQzxyBathQrMac(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final uri = Uri.tryParse(text);
  final params = uri != null && uri.hasQuery
      ? uri.queryParametersAll.entries
            .where(
              (e) => const {
                'mac',
                'macaddress',
                'devicemac',
              }.contains(e.key.toLowerCase()),
            )
            .expand((e) => e.value)
            .toList()
      : const <String>[];
  final pattern = RegExp(
    r'(?<![0-9a-f])(?:[0-9a-f]{2}[:-]){5}[0-9a-f]{2}(?![0-9a-f])|(?<![0-9a-f])[0-9a-f]{12}(?![0-9a-f])',
    caseSensitive: false,
  );
  final ids = {
    for (final value in params.isEmpty ? [text] : params)
      for (final match in pattern.allMatches(value))
        normalizeQzxyBathMac(match[0]!),
  };
  return ids.length == 1 ? ids.single : null;
}

/// 水表广播名是否是趣智校园/正蓝节能水控（KLCXKJ 前缀）。
bool isQzxyBathAdvertisedName(String name) {
  final normalized = name.trim().toUpperCase();
  return normalized.contains('KLCXKJ') || normalized.contains('QZXY');
}

/// 按服务端登记名规范化：把广播名里的 deviceKey 留给显示，不用于设备查询。
String qzxyBathDisplayName({
  String? serverName,
  String? advertisedName,
  String? mac,
}) {
  final name = serverName?.trim();
  if (name != null && name.isNotEmpty) return name;
  final adv = advertisedName?.trim();
  if (adv != null && adv.isNotEmpty) return adv;
  return mac ?? '热水器';
}
