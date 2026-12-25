/// 趣智校园账单（`order/query/account/bill/list` 与 `bill/detail`）的解析模型。
///
/// 服务端不同学校的返回形态略有差异：
/// - 列表 `data` 可能是数组，也可能包一层 `list/records/rows`；
/// - 消费项在 `consumeBillDTO` 里，充值项在 `rechargeBillDTO` 里，也有平铺字段；
/// - 金额字段在列表/详情里是字符串「元」，部分接口会用数字「厘」。
/// 这里统一归一成可直接展示的元字符串，页面不直接碰原始 JSON。
library;

enum QzxyBathBillKind { consume, recharge }

String _moneyYuan(dynamic value) {
  if (value == null) return '';
  if (value is num) {
    // 账单接口的数字金额按公开实测口径是厘（0.001 元）；整数和带小数的数字
    // 都按厘换算，字符串则已经是元。
    final yuan = value.toDouble() / 1000;
    return yuan.toStringAsFixed(2);
  }
  final text = value.toString().trim();
  if (text.isEmpty || text.toLowerCase() == 'null') return '';
  final parsed = double.tryParse(text.replaceAll(',', ''));
  if (parsed == null) return text;
  return parsed.toStringAsFixed(2);
}

String? _str(dynamic value) {
  if (value == null) return null;
  final text = value.toString().trim();
  if (text.isEmpty || text.toLowerCase() == 'null') return null;
  return text;
}

int? _int(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

Map<String, dynamic>? _map(dynamic value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) {
    return value.map((key, item) => MapEntry(key.toString(), item));
  }
  return null;
}

Map<String, dynamic>? _nonEmptyMap(dynamic value) {
  final map = _map(value);
  return map == null || map.isEmpty ? null : map;
}

String? _firstStr(Map<String, dynamic> map, List<String> keys) {
  for (final key in keys) {
    final value = _str(map[key]);
    if (value != null) return value;
  }
  return null;
}

String _sceneTypeText(int? scene) => switch (scene) {
  0 => '手机消费',
  2 => '卡片消费',
  3 => '密码消费',
  _ => '',
};

/// 一条账单列表项（消费或充值）。
class QzxyBathBill {
  const QzxyBathBill({
    required this.kind,
    this.orderId,
    this.consumeDate,
    this.dealDate,
    this.uploadDate,
    this.description,
    this.deviceDescription,
    this.consumeMoney,
    this.consumeMoneyReal,
    this.consumeMoneyGiven,
    this.preDeductMoney,
    this.dealMoney,
    this.upState,
    this.typeName,
    this.deviceId,
    this.thirdTradeMoney,
    this.consumeSceneType,
    this.tradeSettlement,
    this.runStatus,
    this.canComplain,
    this.raw = const {},
  });

  final QzxyBathBillKind kind;
  final String? orderId;
  final String? consumeDate;
  final String? dealDate;
  final String? uploadDate;
  final String? description;
  final String? deviceDescription;
  final String? consumeMoney;
  final String? consumeMoneyReal;
  final String? consumeMoneyGiven;
  final String? preDeductMoney;
  final String? dealMoney;
  final String? upState;
  final String? typeName;
  final String? deviceId;
  final String? thirdTradeMoney;
  final int? consumeSceneType;
  final int? tradeSettlement;
  final int? runStatus;
  final int? canComplain;
  final Map<String, dynamic> raw;

  bool get isConsume => kind == QzxyBathBillKind.consume;
  String get kindLabel => isConsume ? '消费' : '充值';

  /// 列表展示的金额（元），消费显示扣费，充值显示入账。
  String get amountText {
    if (isConsume) {
      final money = _str(consumeMoney) ?? _str(dealMoney) ?? '';
      if (money.isEmpty) return '--';
      final parsed = double.tryParse(money);
      return parsed == null ? money : parsed.toStringAsFixed(2);
    }
    final money = _str(dealMoney) ?? _str(consumeMoney) ?? '';
    if (money.isEmpty) return '--';
    final parsed = double.tryParse(money);
    return parsed == null ? money : parsed.toStringAsFixed(2);
  }

  String get timeText =>
      _str(consumeDate) ?? _str(dealDate) ?? _str(uploadDate) ?? '时间未知';

  String get titleText {
    final descriptionText = _str(description);
    if (descriptionText != null) return descriptionText;
    final deviceText = _str(deviceDescription);
    if (deviceText != null) return deviceText;
    final type = _str(typeName);
    if (type != null) return type;
    return isConsume ? '热水消费' : '账户充值';
  }

  String get statusText {
    if (!isConsume) return '已入账';
    final settlement = tradeSettlement;
    final run = runStatus;
    if (settlement != null || run != null) {
      final pay = switch (settlement) {
        0 => '未支付',
        1 => '已支付',
        _ => '',
      };
      final done = switch (run) {
        0 => '未完成',
        1 => '已完成',
        _ => '',
      };
      final joined = [pay, done].where((e) => e.isNotEmpty).join(',');
      if (joined.isNotEmpty) return joined;
    }
    final state = _str(upState);
    if (state == '1') return '已支付,已完成';
    if (state == '0') return '未完成';
    return state ?? '';
  }

  String get consumeTypeText {
    final scene = _sceneTypeText(consumeSceneType);
    if (scene.isNotEmpty) return scene;
    return _str(typeName) ?? '手机消费';
  }

  bool get canAppeal {
    if (!isConsume) return false;
    final value = canComplain;
    // canComplain == 1 才可申诉；缺失时仍允许点进去由申诉接口判断。
    return value == null || value == 1;
  }

  static QzxyBathBill? fromEntry(dynamic entry) {
    final map = _map(entry);
    if (map == null) return null;
    final consume = _nonEmptyMap(map['consumeBillDTO']);
    final recharge = _nonEmptyMap(map['rechargeBillDTO']);
    final source = consume ?? recharge ?? map;
    if (source.isEmpty) return null;
    final kind = consume != null
        ? QzxyBathBillKind.consume
        : recharge != null
        ? QzxyBathBillKind.recharge
        : (source.containsKey('rechargeBillDTO') ||
              (source['consumeMoney'] == null &&
                  (source['dealMoney'] != null ||
                      source['rechargeMoney'] != null)))
        ? QzxyBathBillKind.recharge
        : QzxyBathBillKind.consume;
    final orderId = _firstStr(source, ['orderId', 'orderNo', 'orderNumber']);
    final consumeDate = _firstStr(source, ['consumeDate']);
    final dealDate = _firstStr(source, ['dealDate', 'createTime']);
    final description = _firstStr(source, ['description']);
    final deviceDescription = _firstStr(source, [
      'deviceDescription',
      'deviceName',
    ]);
    final money = _moneyYuan(
      source['consumeMoney'] ?? source['dealMoney'] ?? source['rechargeMoney'],
    );
    final real = _moneyYuan(source['consumeMoneyReal'] ?? source['realMoney']);
    final given = _moneyYuan(
      source['consumeMoneyGiven'] ?? source['givenMoney'],
    );
    final preDeduct = _moneyYuan(
      source['preDeductMoney'] ?? source['withholdMoney'],
    );
    final dealMoney = _moneyYuan(source['dealMoney']);
    final typeName = _firstStr(source, ['typeName', 'consumeTypeName']);
    if (orderId == null &&
        consumeDate == null &&
        dealDate == null &&
        description == null &&
        deviceDescription == null &&
        money.isEmpty &&
        preDeduct.isEmpty &&
        typeName == null) {
      return null;
    }
    return QzxyBathBill(
      kind: kind,
      orderId: orderId,
      consumeDate: consumeDate,
      dealDate: dealDate,
      uploadDate: _firstStr(source, ['uploadDate', 'finishDate']),
      description: description,
      deviceDescription: deviceDescription,
      consumeMoney: money.isEmpty ? null : money,
      consumeMoneyReal: real.isEmpty ? null : real,
      consumeMoneyGiven: given.isEmpty ? null : given,
      preDeductMoney: preDeduct.isEmpty ? null : preDeduct,
      dealMoney: dealMoney.isEmpty ? null : dealMoney,
      upState: _firstStr(source, ['upState']),
      typeName: typeName,
      deviceId: _firstStr(source, ['deviceId']),
      thirdTradeMoney: _str(source['thirdTradeMoney']),
      consumeSceneType: _int(source['consumeSceneType']),
      tradeSettlement: _int(source['tradeSettlement']),
      runStatus: _int(source['runStatus']),
      canComplain: _int(source['canComplain']),
      raw: map,
    );
  }

  static List<QzxyBathBill> listFromData(dynamic data) {
    final entries = <dynamic>[];
    void collect(dynamic value, {int depth = 0}) {
      if (depth > 3) return;
      if (value is List) {
        for (final item in value) {
          entries.add(item);
        }
        return;
      }
      final map = _map(value);
      if (map == null) return;
      for (final key in const [
        'list',
        'records',
        'rows',
        'billList',
        'items',
        'data',
      ]) {
        final nested = map[key];
        if (nested is List) {
          for (final item in nested) {
            entries.add(item);
          }
          return;
        }
        if (nested is Map) {
          collect(nested, depth: depth + 1);
          return;
        }
      }
      entries.add(map);
    }

    collect(data);
    final bills = <QzxyBathBill>[];
    for (final entry in entries) {
      final bill = QzxyBathBill.fromEntry(entry);
      if (bill != null) bills.add(bill);
    }
    bills.sort((a, b) => _compareTimeDesc(b, a));
    return bills;
  }

  static int _compareTimeDesc(QzxyBathBill a, QzxyBathBill b) {
    final left = a.timeText;
    final right = b.timeText;
    return left.compareTo(right);
  }
}

/// 账单详情；列表项字段作底，详情接口返回的字段覆盖补充。
class QzxyBathBillDetail {
  const QzxyBathBillDetail({
    required this.bill,
    this.orderNo,
    this.description,
    this.deviceDescription,
    this.consumeMoney,
    this.originalConsumeMoney,
    this.consumeMoneyReal,
    this.consumeMoneyGiven,
    this.walletConsumeMoney,
    this.preDeductMoney,
    this.consumeDate,
    this.uploadDate,
    this.deductType,
    this.consumeSceneType,
    this.tradeSettlement,
    this.runStatus,
    this.canComplain,
    this.bigTypeId,
    this.smallTypeId,
    this.deviceSnCode,
    this.macAddress,
    this.deviceName,
    this.uploadState,
  });

  final QzxyBathBill bill;
  final String? orderNo;
  final String? description;
  final String? deviceDescription;
  final String? consumeMoney;
  final String? originalConsumeMoney;
  final String? consumeMoneyReal;
  final String? consumeMoneyGiven;
  final String? walletConsumeMoney;
  final String? preDeductMoney;
  final String? consumeDate;
  final String? uploadDate;
  final int? deductType;
  final int? consumeSceneType;
  final int? tradeSettlement;
  final int? runStatus;
  final int? canComplain;
  final int? bigTypeId;
  final int? smallTypeId;
  final String? deviceSnCode;
  final String? macAddress;
  final String? deviceName;
  final String? uploadState;

  String get orderNoText => orderNo ?? bill.orderId ?? '--';
  String get deviceText =>
      _str(deviceDescription) ??
      _str(bill.deviceDescription) ??
      _str(description) ??
      bill.titleText;
  String get deviceNameText => _str(deviceName) ?? deviceText;

  String get statusText {
    final settlement = tradeSettlement;
    final run = runStatus;
    if (settlement != null || run != null) {
      final pay = switch (settlement) {
        0 => '未支付',
        1 => '已支付',
        _ => '',
      };
      final done = switch (run) {
        0 => '未完成',
        1 => '已完成',
        _ => '',
      };
      final joined = [pay, done].where((e) => e.isNotEmpty).join(',');
      if (joined.isNotEmpty) return joined;
    }
    final fromBill = bill.statusText;
    return fromBill.isEmpty ? '已完成' : fromBill;
  }

  String get amountText {
    final money = _str(consumeMoney) ?? bill.amountText;
    return money.isEmpty ? '--' : money;
  }

  String get orderAmountText {
    final original = _str(originalConsumeMoney);
    if (original != null) return original;
    final money = _str(consumeMoney) ?? _str(bill.consumeMoney);
    return money ?? '--';
  }

  String get payAmountText {
    final money = _str(consumeMoney) ?? _str(bill.consumeMoney);
    return money ?? '--';
  }

  String get consumeTypeText {
    final scene = _sceneTypeText(consumeSceneType);
    if (scene.isNotEmpty) return scene;
    return bill.consumeTypeText;
  }

  String get consumeDateText =>
      _str(consumeDate) ?? _str(bill.consumeDate) ?? bill.timeText;
  String get uploadDateText =>
      _str(uploadDate) ?? _str(bill.uploadDate) ?? '--';

  bool get hasPreDeduct {
    final value = _str(preDeductMoney) ?? _str(bill.preDeductMoney);
    return value != null;
  }

  String get preDeductText {
    final value = _str(preDeductMoney) ?? _str(bill.preDeductMoney) ?? '--';
    final settled = runStatus == null ? null : runStatus == 1;
    if (settled == null) return '$value元';
    return '$value元（${settled ? '已结算' : '未结算'}）';
  }

  String get walletPayText {
    final wallet = _str(walletConsumeMoney) ?? _str(consumeMoney);
    if (wallet == null) return '';
    final real = _str(consumeMoneyReal) ?? _str(bill.consumeMoneyReal);
    final given = _str(consumeMoneyGiven) ?? _str(bill.consumeMoneyGiven);
    if (real == null && given == null) return wallet;
    final parts = <String>[
      if (real != null) '现金余额支付:$real元',
      if (given != null) '赠送余额支付:$given元',
    ];
    return '$wallet元（${parts.join('，')}）';
  }

  bool get canAppeal {
    if (canComplain != null) return canComplain == 1;
    return bill.canAppeal;
  }

  static QzxyBathBillDetail fromData(dynamic data, {QzxyBathBill? base}) {
    final map = _map(data) ?? const <String, dynamic>{};
    final nestedConsume = _nonEmptyMap(map['consumeBillDTO']);
    final source = nestedConsume ?? map;
    final mergedBill = _mergeBill(base, source);
    final money = _moneyYuan(
      source['consumeMoney'] ??
          source['payMoney'] ??
          base?.consumeMoney ??
          base?.dealMoney,
    );
    final original = _moneyYuan(
      source['originalConsumeMoney'] ??
          source['orderMoney'] ??
          source['orderAmount'] ??
          money,
    );
    final real = _moneyYuan(
      source['consumeMoneyReal'] ?? base?.consumeMoneyReal,
    );
    final given = _moneyYuan(
      source['consumeMoneyGiven'] ?? base?.consumeMoneyGiven,
    );
    final preDeduct = _moneyYuan(
      source['preDeductMoney'] ??
          source['withholdMoney'] ??
          base?.preDeductMoney,
    );
    final wallet = _moneyYuan(
      source['walletConsumeMoney'] ??
          source['consumeMoney'] ??
          base?.consumeMoney,
    );
    final orderNo = _firstStr(source, ['orderNo', 'orderNumber', 'orderId']);
    final canComplain = _int(source['canComplain']) ?? base?.canComplain;
    return QzxyBathBillDetail(
      bill: mergedBill,
      orderNo: orderNo,
      description: _firstStr(source, ['description']) ?? base?.description,
      deviceDescription:
          _firstStr(source, [
            'deviceDescription',
            'deviceName',
            'description',
          ]) ??
          base?.deviceDescription,
      consumeMoney: money.isEmpty ? null : money,
      originalConsumeMoney: original.isEmpty ? null : original,
      consumeMoneyReal: real.isEmpty ? null : real,
      consumeMoneyGiven: given.isEmpty ? null : given,
      walletConsumeMoney: wallet.isEmpty ? null : wallet,
      preDeductMoney: preDeduct.isEmpty ? null : preDeduct,
      consumeDate:
          _firstStr(source, ['consumeDate', 'dealDate']) ?? base?.consumeDate,
      uploadDate:
          _firstStr(source, ['uploadDate', 'finishDate', 'settlementTime']) ??
          base?.uploadDate,
      deductType: _int(source['deductType']),
      consumeSceneType:
          _int(source['consumeSceneType']) ?? base?.consumeSceneType,
      tradeSettlement: _int(source['tradeSettlement']) ?? base?.tradeSettlement,
      runStatus: _int(source['runStatus']) ?? base?.runStatus,
      canComplain: canComplain,
      bigTypeId: _int(source['bigTypeId']),
      smallTypeId: _int(source['smallTypeId']),
      deviceSnCode: _firstStr(source, [
        'deviceSnCode',
        'deviceSncode',
        'snCode',
      ]),
      macAddress: _firstStr(source, ['macAddress', 'deviceMac']),
      deviceName: _firstStr(source, ['deviceName']),
      uploadState: _firstStr(source, ['upState', 'uploadState']),
    );
  }

  static QzxyBathBill _mergeBill(
    QzxyBathBill? base,
    Map<String, dynamic> source,
  ) {
    if (base == null) {
      return QzxyBathBill.fromEntry(source) ??
          const QzxyBathBill(kind: QzxyBathBillKind.consume);
    }
    String? pick(String key, String? fallback) => _str(source[key]) ?? fallback;
    final money = _moneyYuan(source['consumeMoney']);
    final preDeduct = _moneyYuan(source['preDeductMoney']);
    return QzxyBathBill(
      kind: base.kind,
      orderId: pick('orderId', pick('orderNo', base.orderId)),
      consumeDate: pick('consumeDate', base.consumeDate),
      dealDate: pick('dealDate', base.dealDate),
      uploadDate: pick('uploadDate', base.uploadDate),
      description: pick('description', base.description),
      deviceDescription: pick(
        'deviceDescription',
        pick('deviceName', base.deviceDescription),
      ),
      consumeMoney: money.isEmpty ? base.consumeMoney : money,
      consumeMoneyReal: _moneyYuan(source['consumeMoneyReal']).isEmpty
          ? base.consumeMoneyReal
          : _moneyYuan(source['consumeMoneyReal']),
      consumeMoneyGiven: _moneyYuan(source['consumeMoneyGiven']).isEmpty
          ? base.consumeMoneyGiven
          : _moneyYuan(source['consumeMoneyGiven']),
      preDeductMoney: preDeduct.isEmpty ? base.preDeductMoney : preDeduct,
      dealMoney: _moneyYuan(source['dealMoney']).isEmpty
          ? base.dealMoney
          : _moneyYuan(source['dealMoney']),
      upState: pick('upState', base.upState),
      typeName: pick('typeName', base.typeName),
      deviceId: pick('deviceId', base.deviceId),
      thirdTradeMoney: pick('thirdTradeMoney', base.thirdTradeMoney),
      consumeSceneType:
          _int(source['consumeSceneType']) ?? base.consumeSceneType,
      tradeSettlement: _int(source['tradeSettlement']) ?? base.tradeSettlement,
      runStatus: _int(source['runStatus']) ?? base.runStatus,
      canComplain: _int(source['canComplain']) ?? base.canComplain,
      raw: source,
    );
  }
}

/// 消费订单申诉资格检查结果（官方 H5 口径：`workorder/v3/complain/bill/list`）。
class QzxyBathAppealCheck {
  const QzxyBathAppealCheck({
    required this.canAppeal,
    this.reason,
    this.records = const [],
  });

  final bool canAppeal;
  final String? reason;
  final List<Map<String, dynamic>> records;
}

/// 解析官方申诉接口：`errorCode == 48` 表示该单已不可申诉；有数据表示可申诉。
QzxyBathAppealCheck qzxyBathParseAppealCheck(
  dynamic data, {
  required int errorCode,
  String? message,
}) {
  if (errorCode == 48) {
    return const QzxyBathAppealCheck(
      canAppeal: false,
      reason: '该订单已超过 7 天，或已经提交过申诉，无法再次申诉',
    );
  }
  if (errorCode != 0) {
    return QzxyBathAppealCheck(
      canAppeal: false,
      reason: message?.trim().isNotEmpty == true ? message!.trim() : '获取申诉信息失败',
    );
  }
  final records = <Map<String, dynamic>>[];
  if (data is List) {
    for (final item in data) {
      final map = _map(item);
      if (map != null) records.add(map);
    }
  } else if (_map(data) case final map?) {
    records.add(map);
  }
  if (records.isEmpty) {
    return const QzxyBathAppealCheck(canAppeal: false, reason: '没有找到可申诉的账单信息');
  }
  return QzxyBathAppealCheck(canAppeal: true, records: records);
}
