import 'dart:convert';

import 'package:dio/dio.dart';

import 'qzxy_bath_bills.dart';
import 'qzxy_bath_protocol.dart';

/// 趣智校园接口异常；[errorCode] 为服务端业务码，本地解析/网络错误用 [localErrorCode]。
class QzxyBathApiException implements Exception {
  const QzxyBathApiException(this.message, {this.errorCode = localErrorCode});

  static const int localErrorCode = -2147483648;

  final String message;
  final int errorCode;

  @override
  String toString() => message;
}

class QzxyBathSessionExpiredException extends QzxyBathApiException {
  const QzxyBathSessionExpiredException([super.message = '登录已失效，请重新登录'])
    : super(errorCode: 8);
}

bool isQzxyBathSessionExpired(int? code, String? message) {
  if (code == 401 || code == 403) return true;
  final text = message ?? '';
  if (text.contains('签名')) return false;
  if (code == 8) return true;
  if (text.contains('未登录') || text.contains('未登陆')) return true;
  if (text.contains('请先登录') || text.contains('请先登陆')) return true;
  if (text.contains('登录') && (text.contains('过期') || text.contains('失效'))) {
    return true;
  }
  if (text.contains('loginCode') && text.contains('失效')) return true;
  return false;
}

/// 把服务端错误码翻译成用户能照着做的提示。
String qzxyBathErrorCopy(int? code, String? raw) {
  if (code == null || code == QzxyBathApiException.localErrorCode) {
    final message = raw?.trim();
    return message == null || message.isEmpty ? '操作失败，请重试' : message;
  }
  return switch (code) {
    -1 => '趣智校园要求更新客户端版本，请更新本 App 后再试',
    8 => '登录已失效，请重新登录',
    170 => '签名校验未通过（官方接口可能已更新），请重新登录后再试',
    204 => '余额不足，或上一笔预扣还没结算。请先充值或稍后再试',
    206 => '没找到对应订单，设备记录已保留。请确认账号和设备后再试',
    226 => '这次结算没有通过，设备记录已保留。靠近热水器再重试一次',
    307 => '设备上有进行中的订单。先结束上一笔用水，再重新开始',
    311 => '设备正在刷卡，暂时不能用。请换一台或稍后再试',
    519 => '服务端找不到这台热水器，请重新选择设备',
    531 => '操作太频繁，请停几秒再试',
    _ => raw?.trim().isNotEmpty == true ? raw!.trim() : '服务端返回错误 $code',
  };
}

bool qzxyBathIsLowBalanceError(Object error) {
  if (error is! QzxyBathApiException) return false;
  if (error.errorCode == 204) return true;
  final text = error.message;
  return (text.contains('余额') || text.contains('金额')) &&
      (text.contains('不足') || text.contains('不够'));
}

String qzxyBathThrowableMessage(Object error) {
  if (error is QzxyBathApiException) {
    if (error is QzxyBathSessionExpiredException) return error.message;
    return qzxyBathErrorCopy(error.errorCode, error.message);
  }
  if (error is DioException) {
    return switch (error.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout => '网络超时，请检查网络后重试',
      DioExceptionType.connectionError => '连不上趣智校园服务，请检查网络后重试',
      DioExceptionType.badResponse => '趣智校园服务暂时不可用，请稍后重试',
      _ => '网络请求失败，请检查网络后重试',
    };
  }
  final message = error.toString().trim();
  return message.isEmpty ? '操作失败，请重试' : message;
}

/// 趣智校园登录会话。后续每个接口都要带上四个 id 与两个手机号键名。
class QzxyBathSession {
  const QzxyBathSession({
    required this.loginCode,
    required this.userId,
    required this.accountId,
    required this.projectId,
    required this.telephone,
    this.name = '',
  });

  final String loginCode;
  final String userId;
  final String accountId;
  final String projectId;
  final String telephone;
  final String name;

  bool get isComplete =>
      loginCode.isNotEmpty && userId.isNotEmpty && projectId.isNotEmpty;

  Map<String, String> authFields() => {
    'loginCode': loginCode,
    if (userId.isNotEmpty) 'userId': userId,
    if (accountId.isNotEmpty) 'accountId': accountId,
    if (projectId.isNotEmpty) 'projectId': projectId,
    if (telephone.isNotEmpty) ...{
      'telephone': telephone,
      'telPhone': telephone,
    },
    'phoneSystem': qzxyBathPhoneSystem,
    'version': qzxyBathClientVersion,
  };

  Map<String, dynamic> toJson() => {
    'loginCode': loginCode,
    'userId': userId,
    'accountId': accountId,
    'projectId': projectId,
    'telephone': telephone,
    'name': name,
  };

  static QzxyBathSession? fromJson(dynamic value) {
    final map = _asMap(value);
    if (map == null) return null;
    final session = QzxyBathSession(
      loginCode: _str(map['loginCode']) ?? '',
      userId: _str(map['userId']) ?? '',
      accountId: _str(map['accountId']) ?? '',
      projectId: _str(map['projectId']) ?? '',
      telephone: _str(map['telephone']) ?? '',
      name: _str(map['name']) ?? '',
    );
    return session.isComplete ? session : null;
  }

  /// 登录响应有两种形态：顶层直接给 projectId/accountId，或包一层 userAccount。
  static QzxyBathSession fromLoginData(dynamic data, String fallbackPhone) {
    final top = _asMap(data);
    if (top == null) {
      throw const QzxyBathApiException('登录响应缺少用户信息');
    }
    final nested = _asMap(top['userAccount']);
    final account = nested ?? top;
    final session = QzxyBathSession(
      loginCode:
          _str(top['loginCode']) ??
          _str(top['v3LoginCode']) ??
          _str(account['loginCode']) ??
          '',
      userId:
          _str(top['userId']) ??
          _str(top['v3UserId']) ??
          _str(account['userId']) ??
          _str(account['v3UserId']) ??
          '',
      accountId: _str(account['accountId']) ?? _str(top['accountId']) ?? '',
      projectId: _str(account['projectId']) ?? _str(top['projectId']) ?? '',
      telephone:
          _str(top['telephone']) ??
          _str(top['telPhone']) ??
          _str(account['telephone']) ??
          _str(account['telPhone']) ??
          fallbackPhone,
      name: _str(account['name']) ?? _str(top['name']) ?? '',
    );
    if (!session.isComplete) {
      throw const QzxyBathApiException('登录响应缺少项目或账号标识，可能是新学校未接入');
    }
    return session;
  }
}

class QzxyBathEnvelope {
  const QzxyBathEnvelope({
    required this.success,
    required this.errorCode,
    this.message,
    this.data,
  });

  final bool success;
  final int errorCode;
  final String? message;
  final dynamic data;

  String? get text => message;

  bool get isUploadSuccess => success && errorCode == 0;

  void requireSuccess() {
    if (success && errorCode == 0) return;
    final raw = text ?? '请求失败（$errorCode）';
    if (isQzxyBathSessionExpired(errorCode, raw)) {
      throw QzxyBathSessionExpiredException(raw);
    }
    throw QzxyBathApiException(raw, errorCode: errorCode);
  }

  static QzxyBathEnvelope fromJson(Map<String, dynamic> json) {
    final rawSuccess = json['success'];
    final success =
        rawSuccess == true || rawSuccess == 1 || rawSuccess == 'true';
    final code = _int(json['errorCode']) ?? -1;
    return QzxyBathEnvelope(
      success: success,
      errorCode: code,
      message:
          _str(json['message']) ??
          _str(json['errorMessage']) ??
          _str(json['msg']),
      data: json['data'],
    );
  }
}

class QzxyBathBalance {
  const QzxyBathBalance({this.money, this.realMoney, this.givenMoney});

  final String? money;
  final String? realMoney;
  final String? givenMoney;

  String get text {
    for (final value in [money, realMoney, givenMoney]) {
      final trimmed = value?.trim() ?? '';
      if (trimmed.isNotEmpty && trimmed.toLowerCase() != 'null') {
        return trimmed;
      }
    }
    return '--';
  }

  double? get yuan {
    final normalized = text
        .replaceAll(',', '')
        .replaceAll('¥', '')
        .replaceAll('元', '')
        .trim();
    return double.tryParse(normalized);
  }

  static QzxyBathBalance fromData(dynamic data) {
    final map = _asMap(data);
    if (map == null) return const QzxyBathBalance();
    return QzxyBathBalance(
      money: _str(map['money']),
      realMoney: _str(map['accountRealMoney']),
      givenMoney: _str(map['accountGivenMoney']),
    );
  }
}

class QzxyBathProjectInfo {
  const QzxyBathProjectInfo({
    this.projectId,
    this.projectName,
    this.projectDescription,
  });

  final String? projectId;
  final String? projectName;
  final String? projectDescription;

  static QzxyBathProjectInfo fromData(dynamic data) {
    final map = _asMap(data);
    if (map == null) return const QzxyBathProjectInfo();
    return QzxyBathProjectInfo(
      projectId: _str(map['projectId']),
      projectName: _str(map['projectName']),
      projectDescription: _str(map['projectDescription']),
    );
  }
}

class QzxyBathDeviceInfo {
  const QzxyBathDeviceInfo({
    this.deviceId,
    this.deviceName,
    this.deviceDesc,
    this.snCode,
    this.macAddress,
    this.realMac,
    this.bigTypeId,
    this.smallTypeId,
    this.bigTypeName,
    this.onlineStatusId,
    this.communicationTypeId,
    this.isMigrated,
    this.buildingName,
    this.floorName,
    this.roomName,
    this.projectName,
    this.withholdMoney,
    this.operatorName,
    this.availableTimeText,
    this.billingModeText,
  });

  final String? deviceId;
  final String? deviceName;
  final String? deviceDesc;
  final String? snCode;
  final String? macAddress;

  /// 服务端登记的真实蓝牙地址；部分学校/设备的 [macAddress] 是虚拟或占位地址。
  final String? realMac;
  final String? bigTypeId;
  final String? smallTypeId;
  final String? bigTypeName;
  final String? onlineStatusId;
  final String? communicationTypeId;
  final String? isMigrated;
  final String? buildingName;
  final String? floorName;
  final String? roomName;
  final String? projectName;
  final String? withholdMoney;

  /// 运营商家（如「浙江正蓝节能科技股份有限公司」）；服务端未返回时为 null。
  final String? operatorName;

  /// 可使用时间段（如「06:30-08:30，11:30-13:30」）；服务端未返回时为 null。
  final String? availableTimeText;

  /// 计费方式（如「按使用量计费」）；服务端未返回时为 null。
  final String? billingModeText;

  /// 嘉兴大学官方小程序设备页的固定展示信息（2026-12-25 抄录，变化时再更新）。
  static const campusOperatorName = '浙江正蓝节能科技股份有限公司';
  static const campusAvailableTimeText = '06:30-08:30 11:30-13:30 16:30-23:30';
  static const campusBillingModeText = '按使用量计费';

  String get displayOperatorName => operatorName ?? campusOperatorName;
  String get displayAvailableTimeText =>
      availableTimeText ?? campusAvailableTimeText;
  String get displayBillingModeText => billingModeText ?? campusBillingModeText;

  String get title =>
      deviceName?.trim().isNotEmpty == true ? deviceName!.trim() : '宿舍热水器';

  bool get projectOnly =>
      isQzxyProjectName(title) || isQzxyProjectCode(macAddress ?? '');

  bool matchesMeter(String address) {
    if (projectOnly) return false;
    final expected = qzxyBathBroadcastAddress(address);
    return expected != null &&
        [macAddress, realMac].whereType<String>().any(
          (value) => qzxyBathBroadcastAddress(value) == expected,
        );
  }

  String? get locationText {
    final name = deviceName?.trim() ?? '';
    final parts = [buildingName, floorName, roomName]
        .whereType<String>()
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (parts.isEmpty) return null;
    final joined = parts.join(' ');
    if (name.isNotEmpty && name.contains(parts.last)) {
      // 服务端设备名常已包含完整位置，避免重复。
      final extra = parts.where((p) => !name.contains(p)).toList();
      return extra.isEmpty ? null : extra.join('  ');
    }
    return joined;
  }

  Map<String, dynamic> toJson() => {
    'deviceId': deviceId,
    'deviceName': deviceName,
    'deviceDesc': deviceDesc,
    'snCode': snCode,
    'macAddress': macAddress,
    'realMac': realMac,
    'bigTypeId': bigTypeId,
    'smallTypeId': smallTypeId,
    'bigTypeName': bigTypeName,
    'onlineStatusId': onlineStatusId,
    'communicationTypeId': communicationTypeId,
    'isMigrated': isMigrated,
    'buildingName': buildingName,
    'floorName': floorName,
    'roomName': roomName,
    'projectName': projectName,
    'withholdMoney': withholdMoney,
    'operatorName': operatorName,
    'availableTimeText': availableTimeText,
    'billingModeText': billingModeText,
  };

  static QzxyBathDeviceInfo? fromJson(dynamic value) {
    final map = _asMap(value);
    if (map == null) return null;
    return QzxyBathDeviceInfo(
      deviceId: _str(map['deviceId']),
      deviceName: _str(map['deviceName']),
      deviceDesc: _str(map['deviceDesc']),
      snCode: _str(map['snCode']),
      macAddress: _str(map['macAddress']),
      realMac: _str(map['realMac']),
      bigTypeId: _str(map['bigTypeId']),
      smallTypeId: _str(map['smallTypeId']),
      bigTypeName: _str(map['bigTypeName']),
      onlineStatusId: _str(map['onlineStatusId']),
      communicationTypeId: _str(map['communicationTypeId']),
      isMigrated: _str(map['isMigrated']),
      buildingName: _str(map['buildingName']),
      floorName: _str(map['floorName']),
      roomName: _str(map['roomName']),
      projectName: _str(map['projectName']),
      withholdMoney: _str(map['withholdMoney']),
      operatorName: _pickDeviceText(map, const [
        'operatorName',
        'operateName',
        'operateCompany',
        'companyName',
        'merchantName',
        'supplierName',
        'serviceProvider',
      ]),
      availableTimeText: _pickDeviceTimeText(map),
      billingModeText: _pickDeviceBillingMode(map),
    );
  }
}

class QzxyBathRateOrderRequest {
  const QzxyBathRateOrderRequest({
    required this.macAddress,
    required this.macTypeHex,
    required this.protocolType,
    required this.deviceId,
    required this.bigTypeId,
    required this.smallTypeId,
    required this.randomNumber,
  });

  final String macAddress;
  final String macTypeHex;
  final String protocolType;
  final String deviceId;
  final String bigTypeId;
  final String smallTypeId;
  final String randomNumber;
}

class QzxyBathRateOrderData {
  const QzxyBathRateOrderData({
    this.downData,
    this.randomNumber,
    this.autoDisConTime,
    this.preDeductMoney,
    this.orderNo,
    this.rate,
    this.consumeDate,
    this.useCount,
    this.usedLegacyFields = true,
  });

  final String? downData;
  final String? randomNumber;
  final String? autoDisConTime;
  final String? preDeductMoney;
  final String? orderNo;
  final String? rate;
  final String? consumeDate;
  final String? useCount;
  final bool usedLegacyFields;

  static QzxyBathRateOrderData? fromData(
    dynamic data, {
    required bool usedLegacyFields,
  }) {
    final map = _asMap(data);
    if (map == null) return null;
    return QzxyBathRateOrderData(
      downData: _str(map['downData']),
      randomNumber: _str(map['randomNumber']),
      autoDisConTime: _str(map['autoDisConTime']),
      preDeductMoney: _str(map['preDeductMoney']),
      orderNo: _str(map['orderNo']),
      rate: _str(map['rate']),
      consumeDate: _str(map['consumeDate']),
      useCount: _str(map['useCount']),
      usedLegacyFields: usedLegacyFields,
    );
  }
}

class QzxyBathConsumeResult {
  const QzxyBathConsumeResult({
    this.consumeMoney,
    this.preDeductMoney,
    this.preDeductMoneyAfter,
    this.orderNo,
    this.deviceSnCode,
    this.consumeTime,
    this.clData,
  });

  /// 单位厘，展示前除 1000。
  final String? consumeMoney;
  final String? preDeductMoney;
  final String? preDeductMoneyAfter;
  final String? orderNo;
  final String? deviceSnCode;
  final String? consumeTime;
  final String? clData;

  double? get consumeYuan {
    final milli = double.tryParse(consumeMoney ?? '');
    return milli == null ? null : milli / 1000;
  }

  static QzxyBathConsumeResult fromData(dynamic data) {
    final map = _asMap(data);
    if (map == null) return const QzxyBathConsumeResult();
    return QzxyBathConsumeResult(
      consumeMoney: _str(map['consumeMoney']),
      preDeductMoney: _str(map['preDeductMoney']),
      preDeductMoneyAfter: _str(map['preDeductMoneyAfter']),
      orderNo: _str(map['orderNo']),
      deviceSnCode: _str(map['deviceSnCode']),
      consumeTime: _str(map['consumeTime']),
      clData: _str(map['clData']),
    );
  }
}

/// 趣智校园 HTTP 接口（6.5.31 蓝牙型水控口径）。
class QzxyBathApi {
  QzxyBathApi({Dio? dio, this.baseUrl = qzxyBathBaseUrl})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              sendTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 15),
            ),
          );

  final Dio _dio;
  final String baseUrl;

  static const Map<String, String> _commonHeaders = {
    'Accept': 'application/json, text/plain, */*',
    'User-Agent': 'Mozilla/5.0 (Linux; Android 14; AppleWebKit/537.36 Mobile Safari/537.36)',
  };

  Map<String, String> _headers({String? projectId}) => {
    ..._commonHeaders,
    if (projectId != null && projectId.isNotEmpty) 'Config-Project': projectId,
    if (projectId != null && projectId.isNotEmpty)
      'Config-Keys': qzxyBathConfigKeys,
  };

  Future<QzxyBathEnvelope> _get(
    String path,
    Map<String, dynamic> query, {
    String? projectId,
  }) async {
    try {
      final response = await _dio.get<dynamic>(
        '$baseUrl$path',
        queryParameters: query,
        options: Options(headers: _headers(projectId: projectId)),
      );
      return _parseResponse(response);
    } on DioException catch (error) {
      throw QzxyBathApiException(qzxyBathThrowableMessage(error));
    }
  }

  Future<QzxyBathEnvelope> _postForm(
    String path,
    Map<String, dynamic> form, {
    String? projectId,
  }) async {
    try {
      final response = await _dio.post<dynamic>(
        '$baseUrl$path',
        data: form,
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          headers: _headers(projectId: projectId),
        ),
      );
      return _parseResponse(response);
    } on DioException catch (error) {
      throw QzxyBathApiException(qzxyBathThrowableMessage(error));
    }
  }

  QzxyBathEnvelope _parseResponse(Response<dynamic> response) {
    if (response.statusCode != null &&
        (response.statusCode! < 200 || response.statusCode! >= 300)) {
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw const QzxyBathSessionExpiredException();
      }
      throw QzxyBathApiException('趣智校园服务返回 HTTP ${response.statusCode}');
    }
    dynamic body = response.data;
    if (body is String) {
      try {
        body = jsonDecode(body);
      } catch (_) {
        throw const QzxyBathApiException('趣智校园返回了无法解析的数据');
      }
    }
    final map = _asMap(body);
    if (map == null) {
      throw const QzxyBathApiException('趣智校园返回了无法解析的数据');
    }
    return QzxyBathEnvelope.fromJson(map);
  }

  Future<void> sendSmsCode(String phone) async {
    final envelope = await _get('user/verification/code/get', {
      'telephone': phone,
      'secret': qzxyBathSmsSecret(phone),
      'typeId': '3',
      'platform': '1',
      'phoneSystem': qzxyBathPhoneSystem,
      'version': qzxyBathClientVersion,
    });
    envelope.requireSuccess();
  }

  Future<QzxyBathSession> loginWithPassword(
    String phone,
    String password,
  ) async {
    final envelope = await _postForm('user/login', {
      'telephone': phone,
      'password': qzxyBathPasswordValue(password),
      'type': '0',
      'identifier': '',
      'phoneSystem': qzxyBathPhoneSystem,
      'version': qzxyBathClientVersion,
    });
    envelope.requireSuccess();
    return QzxyBathSession.fromLoginData(envelope.data, phone);
  }

  Future<QzxyBathSession> loginWithSms(String phone, String smsCode) async {
    final envelope = await _postForm('user/registerAndLogin', {
      'telephone': phone,
      'smsCode': smsCode,
      'type': '5',
      'phoneSystem': qzxyBathPhoneSystem,
      'version': qzxyBathClientVersion,
    });
    envelope.requireSuccess();
    return QzxyBathSession.fromLoginData(envelope.data, phone);
  }

  Future<QzxyBathProjectInfo> projectInfo(QzxyBathSession session) async {
    final envelope = await _get(
      'project/info/triple',
      session.authFields(),
      projectId: session.projectId,
    );
    envelope.requireSuccess();
    return QzxyBathProjectInfo.fromData(envelope.data);
  }

  Future<QzxyBathBalance> wallet(QzxyBathSession session) async {
    final envelope = await _get(
      'account/wallet',
      session.authFields(),
      projectId: session.projectId,
    );
    envelope.requireSuccess();
    return QzxyBathBalance.fromData(envelope.data);
  }

  Future<QzxyBathDeviceInfo?> deviceInfo(
    QzxyBathSession session,
    String macAddress,
  ) async {
    for (final candidate in qzxyBathMacLookupCandidates(macAddress)) {
      final envelope = await _get('device/info/mac', {
        ...session.authFields(),
        'macAddress': candidate,
        'isNew': '1',
      }, projectId: session.projectId);
      if (isQzxyBathSessionExpired(envelope.errorCode, envelope.text)) {
        throw QzxyBathSessionExpiredException(envelope.text ?? '登录已失效，请重新登录');
      }
      if (!envelope.success) continue;
      final info = QzxyBathDeviceInfo.fromJson(envelope.data);
      if (info != null && info.matchesMeter(macAddress)) return info;
    }
    return null;
  }

  Future<QzxyBathRateOrderData> rateOrder(
    QzxyBathSession session,
    QzxyBathRateOrderRequest request, {
    bool useLegacyFieldNames = true,
  }) async {
    final signature = qzxyBathSign({
      if (useLegacyFieldNames)
        'telephone': session.telephone
      else
        'telPhone': session.telephone,
      'deviceId': request.deviceId,
      'xfModel': '0',
      'randomNumber': request.randomNumber,
    }, session.loginCode);
    final form = <String, dynamic>{
      ...session.authFields(),
      'xfModel': '0',
      'deviceId': request.deviceId,
      'macType': request.macTypeHex,
      'protocolType': request.protocolType,
      'randomNumber': request.randomNumber,
      'signature': signature,
      'smallTypeId': request.smallTypeId,
      if (useLegacyFieldNames) ...{
        'macAddress': request.macAddress,
        'bigTypeId': request.bigTypeId,
      } else ...{
        'deviceMac': request.macAddress,
        'mainTypeId': request.bigTypeId,
      },
    };
    final envelope = await _postForm(
      'order/bluetooth/app/downRate/rateOrder',
      form,
      projectId: session.projectId,
    );
    envelope.requireSuccess();
    final data = QzxyBathRateOrderData.fromData(
      envelope.data,
      usedLegacyFields: useLegacyFieldNames,
    );
    if (data == null || (data.downData?.isEmpty ?? true)) {
      throw const QzxyBathApiException('下单成功但没有返回开阀数据，无法下发到设备');
    }
    return data;
  }

  Future<QzxyBathConsumeResult> uploadConsume(
    QzxyBathSession session, {
    required String xfData,
    required String randomNumber,
    required String protocolType,
  }) async {
    final signature = qzxyBathSign({
      'loginCode': session.loginCode,
      'telephone': session.telephone,
      'xfData': xfData,
    }, session.loginCode);
    final envelope = await _postForm('order/bluetooth/app/upload/data', {
      ...session.authFields(),
      'xfData': xfData,
      'randomNumber': randomNumber,
      'protocolType': protocolType,
      'signature': signature,
    }, projectId: session.projectId);
    // 结算只认强成功 success && errorCode == 0；206/209 在 6.5.31 是「未找到订单」。
    if (!envelope.isUploadSuccess) envelope.requireSuccess();
    return QzxyBathConsumeResult.fromData(envelope.data);
  }

  /// 月度账单列表。
  ///
  /// `billRequestType` 对默认项目按公开实测口径传 2（部分学校 0 表示消费、
  /// 1 表示充值）；返回项可能是 `consumeBillDTO` / `rechargeBillDTO` 嵌套，
  /// 解析统一收口在 [QzxyBathBill.listFromData]。
  Future<List<QzxyBathBill>> billList(
    QzxyBathSession session, {
    required String month,
    int billRequestType = 2,
  }) async {
    final envelope = await _get('order/query/account/bill/list', {
      ...session.authFields(),
      'month': month,
      'billRequestType': billRequestType.toString(),
    }, projectId: session.projectId);
    envelope.requireSuccess();
    return QzxyBathBill.listFromData(envelope.data);
  }

  /// 单笔账单详情；返回结果会与列表项合并，缺字段时仍可展示列表已有信息。
  Future<QzxyBathBillDetail> billDetail(
    QzxyBathSession session, {
    required QzxyBathBill bill,
  }) async {
    final orderId = bill.orderId?.trim() ?? '';
    final consumeDate = bill.consumeDate?.trim() ?? bill.dealDate?.trim() ?? '';
    if (orderId.isEmpty || consumeDate.isEmpty) {
      throw const QzxyBathApiException('这条账单缺少订单号或时间，无法查看详情');
    }
    final envelope = await _get('order/query/account/bill/detail', {
      ...session.authFields(),
      'orderId': orderId,
      'consumeDate': consumeDate,
    }, projectId: session.projectId);
    envelope.requireSuccess();
    return QzxyBathBillDetail.fromData(envelope.data, base: bill);
  }

  /// 官方订单申诉资格查询（与 H5 账单详情页「对此订单发起申诉」同一个接口）。
  ///
  /// 返回 `errorCode == 48` 表示不可申诉（超过 7 天或已申诉），其余错误按普通
  /// 失败返回；这里不抛异常，让页面把具体原因提示给用户。
  Future<QzxyBathAppealCheck> checkBillAppeal(
    QzxyBathSession session, {
    required QzxyBathBillDetail detail,
  }) async {
    final envelope = await _get('workorder/v3/complain/bill/list', {
      'loginCode': session.loginCode,
      if (session.userId.isNotEmpty) 'userId': session.userId,
      if (session.accountId.isNotEmpty) 'accountId': session.accountId,
      'projectId': session.projectId,
      'telPhone': session.telephone,
      'phoneSystem': qzxyBathPhoneSystem,
      'dealDate': detail.consumeDateText,
    }, projectId: session.projectId);
    if (isQzxyBathSessionExpired(envelope.errorCode, envelope.text)) {
      throw QzxyBathSessionExpiredException(envelope.text ?? '登录已失效，请重新登录');
    }
    return qzxyBathParseAppealCheck(
      envelope.data,
      errorCode: envelope.errorCode,
      message: envelope.text,
    );
  }
}

Map<String, dynamic>? _asMap(dynamic value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) {
    return value.map((key, item) => MapEntry(key.toString(), item));
  }
  return null;
}

String? _str(dynamic value) {
  if (value == null) return null;
  final text = value.toString().trim();
  return text.isEmpty ? null : text;
}

String? _pickDeviceText(
  Map<String, dynamic> map,
  List<String> keys, {
  bool rejectPureNumber = false,
}) {
  for (final key in keys) {
    final value = map[key];
    if (value == null) continue;
    if (value is Map) {
      for (final nestedKey in const [
        'name',
        'text',
        'desc',
        'description',
        'title',
        'value',
      ]) {
        final nested = _str(value[nestedKey]);
        if (nested != null) return nested;
      }
      continue;
    }
    if (value is List) {
      final parts = value
          .map(_str)
          .whereType<String>()
          .where((item) => item.isNotEmpty)
          .toList();
      if (parts.isNotEmpty) return parts.join('，');
      continue;
    }
    final text = _str(value);
    if (text == null) continue;
    if (rejectPureNumber && RegExp(r'^\d+$').hasMatch(text)) continue;
    return text;
  }
  return null;
}

String? _pickDeviceBillingMode(Map<String, dynamic> map) {
  final text = _pickDeviceText(map, const [
    'feeDescription',
    'billingModeText',
    'billingModeName',
    'billingMode',
    'chargeModeName',
    'chargeTypeName',
    'chargeType',
    'billingTypeName',
    'billingType',
    'chargeWayName',
    'chargeWay',
    'deductionMethodName',
    'chargeDesc',
    'billingDesc',
    'priceModeName',
    'priceMode',
  ], rejectPureNumber: true);
  if (text != null) return text;
  final chargeMode = _int(map['chargeMode']);
  return switch (chargeMode) {
    0 => '按使用时长计费',
    17 => '按使用量计费',
    _ => null,
  };
}

String? _pickDeviceTimeText(Map<String, dynamic> map) {
  const keys = [
    'availableTime',
    'availableTimes',
    'availableTimeText',
    'useTime',
    'useTimes',
    'useTimeSlot',
    'useTimeDesc',
    'timeSlot',
    'timeSlots',
    'serviceTime',
    'serviceTimeDesc',
    'usableTime',
    'usePeriod',
    'usePeriods',
    'timePeriod',
    'timePeriods',
    'openTime',
  ];
  for (final key in keys) {
    final value = map[key];
    if (value == null) continue;
    final text = _formatTimeValue(value);
    if (text != null) return text;
  }
  return null;
}

String? _formatTimeValue(dynamic value) {
  if (value == null) return null;
  if (value is String) return _str(value);
  if (value is List) {
    final parts = value
        .map(_formatTimeValue)
        .whereType<String>()
        .where((item) => item.isNotEmpty)
        .toList();
    return parts.isEmpty ? null : parts.join('，');
  }
  final map = _asMap(value);
  if (map != null) {
    final start = _str(
      map['startTime'] ?? map['start'] ?? map['beginTime'] ?? map['begin'],
    );
    final end = _str(map['endTime'] ?? map['end'] ?? map['finishTime']);
    if (start != null && end != null) return '$start-$end';
    for (final key in const [
      'time',
      'text',
      'desc',
      'description',
      'value',
      'name',
      'timeSlot',
      'period',
    ]) {
      final nested = _formatTimeValue(map[key]);
      if (nested != null) return nested;
    }
  }
  return null;
}

int? _int(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}
