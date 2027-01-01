import 'dart:async';

import 'package:flutter/foundation.dart';

import 'qzxy_bath_api.dart';
import 'qzxy_bath_bills.dart';
import 'qzxy_bath_ble.dart';
import 'qzxy_bath_flow.dart';
import 'qzxy_bath_protocol.dart';
import 'qzxy_bath_store.dart';

const Object _unset = Object();

class QzxyBathSnapshot {
  const QzxyBathSnapshot({
    this.initializing = true,
    this.refreshing = false,
    this.busy = false,
    this.progressTitle,
    this.progressHint,
    this.sessionExpired = false,
    this.session,
    this.device,
    this.balance,
    this.updatedAt,
    this.balanceError,
    this.bleState,
    this.bleError,
    this.hasPendingOpen = false,
    this.inUse = false,
    this.startedAt,
    this.lastConsumeYuan,
  });

  final bool initializing;
  final bool refreshing;
  final bool busy;
  final String? progressTitle;
  final String? progressHint;
  final bool sessionExpired;
  final QzxyBathSession? session;
  final QzxyBathBoundDevice? device;
  final QzxyBathBalance? balance;
  final DateTime? updatedAt;
  final String? balanceError;
  final QzxyBathDeviceState? bleState;
  final String? bleError;
  final bool hasPendingOpen;
  final bool inUse;
  final DateTime? startedAt;
  final double? lastConsumeYuan;

  bool get isLoggedIn => session != null;
  bool get needsMeter => device == null || device!.projectOnly;

  BathOwner? get owner {
    final project = int.tryParse(session?.projectId ?? '');
    final account = int.tryParse(session?.accountId ?? '');
    final meter = int.tryParse(device?.info?.deviceId ?? '');
    if (project == null ||
        project <= 0 ||
        account == null ||
        account <= 0 ||
        meter == null ||
        meter <= 0 ||
        needsMeter) {
      return null;
    }
    return (project: project, device: meter, account: account);
  }

  bool get matchesMeterAccount {
    final state = bleState;
    return state != null &&
        owner ==
            (
              project: state.projectId,
              device: state.deviceId,
              account: state.accountId,
            );
  }

  QzxyBathSnapshot copyWith({
    bool? initializing,
    bool? refreshing,
    bool? busy,
    Object? progressTitle = _unset,
    Object? progressHint = _unset,
    bool? sessionExpired,
    Object? session = _unset,
    Object? device = _unset,
    Object? balance = _unset,
    Object? updatedAt = _unset,
    Object? balanceError = _unset,
    Object? bleState = _unset,
    Object? bleError = _unset,
    bool? hasPendingOpen,
    bool? inUse,
    Object? startedAt = _unset,
    Object? lastConsumeYuan = _unset,
  }) {
    return QzxyBathSnapshot(
      initializing: initializing ?? this.initializing,
      refreshing: refreshing ?? this.refreshing,
      busy: busy ?? this.busy,
      progressTitle: identical(progressTitle, _unset)
          ? this.progressTitle
          : progressTitle as String?,
      progressHint: identical(progressHint, _unset)
          ? this.progressHint
          : progressHint as String?,
      sessionExpired: sessionExpired ?? this.sessionExpired,
      session: identical(session, _unset)
          ? this.session
          : session as QzxyBathSession?,
      device: identical(device, _unset)
          ? this.device
          : device as QzxyBathBoundDevice?,
      balance: identical(balance, _unset)
          ? this.balance
          : balance as QzxyBathBalance?,
      updatedAt: identical(updatedAt, _unset)
          ? this.updatedAt
          : updatedAt as DateTime?,
      balanceError: identical(balanceError, _unset)
          ? this.balanceError
          : balanceError as String?,
      bleState: identical(bleState, _unset)
          ? this.bleState
          : bleState as QzxyBathDeviceState?,
      bleError: identical(bleError, _unset)
          ? this.bleError
          : bleError as String?,
      hasPendingOpen: hasPendingOpen ?? this.hasPendingOpen,
      inUse: inUse ?? this.inUse,
      startedAt: identical(startedAt, _unset)
          ? this.startedAt
          : startedAt as DateTime?,
      lastConsumeYuan: identical(lastConsumeYuan, _unset)
          ? this.lastConsumeYuan
          : lastConsumeYuan as double?,
    );
  }
}

class QzxyBathSettleReport {
  const QzxyBathSettleReport({
    required this.uploaded,
    required this.cleared,
    required this.consumeYuan,
    required this.uploadError,
    required this.clearDetail,
    this.foreignRecord = false,
  });

  final bool uploaded;
  final bool cleared;
  final double? consumeYuan;
  final String? uploadError;
  final String clearDetail;

  /// 刚结算的是水表上上一位使用者的遗留记录，金额不计入当前账号的本次消费。
  final bool foreignRecord;
}

class _PendingOpen {
  const _PendingOpen({
    required this.address,
    required this.wire,
    this.orderNo,
    this.preDeductMoney,
  });

  final String address;
  final Uint8List wire;
  final String? orderNo;
  final String? preDeductMoney;
}

/// 洗澡（趣智校园）功能的状态与动作入口。
///
/// 会话与绑定设备经 [QzxyBathPersistentStore] 加密落盘；HTTP 走 [QzxyBathApi]；
/// 蓝牙链路走 [QzxyBathBleTransport]；开阀/停阀状态机在 [QzxyBathWaterFlow]。
/// 页面只监听本服务的 [QzxyBathSnapshot]，不直接接触协议细节。
class QzxyBathService extends ChangeNotifier {
  QzxyBathService({
    QzxyBathApi? api,
    QzxyBathPersistentStore? store,
    QzxyBathBleTransport? transport,
    Future<bool> Function()? permissionRequester,
  }) : _api = api ?? QzxyBathApi(),
       _store = store ?? const SecureQzxyBathStore(),
       _transport = transport ?? FlutterBluePlusTransport(),
       _permissionRequester =
           permissionRequester ?? ensureQzxyBathBlePermissions {
    _transport.onDisconnected = () {
      if (_disposed || _snapshot.device == null) return;
      _update(_snapshot.copyWith(bleState: null, bleError: '蓝牙已断开'));
    };
  }

  static final QzxyBathService instance = QzxyBathService();

  final QzxyBathApi _api;
  final QzxyBathPersistentStore _store;
  final QzxyBathBleTransport _transport;
  final Future<bool> Function() _permissionRequester;

  QzxyBathSnapshot _snapshot = const QzxyBathSnapshot();
  QzxyBathSnapshot get snapshot => _snapshot;

  bool get meterConnected {
    final device = _snapshot.device;
    return device != null &&
        _transport.isConnected &&
        _transport.connectedAddress == _connectionAddress(device);
  }

  bool get readyToStart =>
      _snapshot.device != null &&
      !_snapshot.device!.projectOnly &&
      !_snapshot.busy &&
      !_snapshot.refreshing &&
      !_snapshot.inUse &&
      !_snapshot.hasPendingOpen &&
      _snapshot.bleError == null &&
      _snapshot.bleState?.deviceState == QzxyBathDeviceProtocol.stateIdle;

  _PendingOpen? _pendingOpen;
  String? _deviceInfoRefreshedKey;
  Future<void>? _refreshFuture;
  Future<void> _bleTail = Future<void>.value();
  bool _restoredOnce = false;
  bool _disposed = false;
  bool _pageActive = true;

  /// 串行化所有会建立 GATT 连接的操作，避免一个流程结束时断开另一个流程刚建立的连接。
  Future<T> _runBleExclusive<T>(Future<T> Function() action) {
    final previous = _bleTail;
    final release = Completer<void>();
    _bleTail = release.future;
    return () async {
      try {
        await previous;
        return await action();
      } finally {
        if (!release.isCompleted) release.complete();
      }
    }();
  }

  Future<void> _disconnectBle() async {
    try {
      await _transport.disconnect();
    } catch (_) {}
  }

  void _requirePageActive() {
    if (!_pageActive) {
      throw const QzxyBathApiException('页面已退到后台，请返回页面后重试');
    }
  }

  void _update(QzxyBathSnapshot next) {
    _snapshot = next;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _pageActive = false;
    _transport.onDisconnected = null;
    unawaited(_disconnectBle());
    super.dispose();
  }

  /// 从加密存储恢复上次会话与绑定设备。
  ///
  /// 只在本次进程首次使用时读盘；页面重复进入不能覆盖内存里的用水中/待重发状态。
  Future<void> restore() async {
    if (_restoredOnce) return;
    _restoredOnce = true;
    _update(_snapshot.copyWith(initializing: true));
    QzxyBathStoredState? stored;
    try {
      stored = await _store.read();
    } catch (_) {
      stored = null;
    }
    _update(
      QzxyBathSnapshot(
        initializing: false,
        session: stored?.session,
        device: stored?.device,
      ),
    );
  }

  Future<void> _persist() async {
    try {
      await _store.write(
        QzxyBathStoredState(
          session: _snapshot.session,
          device: _snapshot.device,
        ),
      );
    } catch (_) {
      // 安全存储暂不可用时仍允许本次使用，下次进入再要求重新登录。
    }
  }

  Future<void> _expireSession() async {
    // 用水中接口登录态失效也不能断开蓝牙或清空状态，否则会中断正在流的
    // 热水并让页面无法操作停阀。先保持连接完成停阀，结束后下次刷新再要求重新登录。
    if (_snapshot.inUse) return;
    _pendingOpen = null;
    _deviceInfoRefreshedKey = null;
    try {
      await _transport.disconnect();
    } catch (_) {}
    try {
      await _store.clear();
    } catch (_) {}
    _update(const QzxyBathSnapshot(initializing: false, sessionExpired: true));
  }

  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on QzxyBathSessionExpiredException catch (error) {
      await _expireSession();
      throw QzxyBathApiException(error.message, errorCode: 8);
    }
  }

  QzxyBathSession _requireSession() {
    final session = _snapshot.session;
    if (session == null || !session.isComplete) {
      throw const QzxyBathApiException('请先登录趣智校园账号');
    }
    return session;
  }

  QzxyBathBoundDevice _requireDevice() {
    final device = _snapshot.device;
    if (device == null || device.projectOnly) {
      throw const QzxyBathApiException('请先绑定宿舍热水器');
    }
    return device;
  }

  void _validatePhone(String phone) {
    if (!RegExp(r'^\d{11}$').hasMatch(phone.trim())) {
      throw const QzxyBathApiException('请输入 11 位手机号');
    }
  }

  // ── 登录 ──

  Future<void> sendSmsCode(String phone) async {
    _validatePhone(phone);
    await _guard(() => _api.sendSmsCode(phone.trim()));
  }

  Future<void> loginWithPassword(String phone, String password) async {
    _validatePhone(phone);
    if (password.isEmpty) {
      throw const QzxyBathApiException('请输入密码');
    }
    await _runBusy(() async {
      final session = await _guard(
        () => _api.loginWithPassword(phone.trim(), password),
      );
      await _transport.disconnect();
      _pendingOpen = null;
      await _store.write(QzxyBathStoredState(session: session));
      _update(
        QzxyBathSnapshot(
          initializing: false,
          session: session,
          sessionExpired: false,
        ),
      );
    });
    await refresh();
  }

  Future<void> loginWithSms(String phone, String smsCode) async {
    _validatePhone(phone);
    if (smsCode.trim().isEmpty) {
      throw const QzxyBathApiException('请输入短信验证码');
    }
    await _runBusy(() async {
      final session = await _guard(
        () => _api.loginWithSms(phone.trim(), smsCode.trim()),
      );
      await _transport.disconnect();
      _pendingOpen = null;
      await _store.write(QzxyBathStoredState(session: session));
      _update(
        QzxyBathSnapshot(
          initializing: false,
          session: session,
          sessionExpired: false,
        ),
      );
    });
    await refresh();
  }

  Future<void> logout() async {
    if (_snapshot.inUse) {
      throw const QzxyBathApiException('正在用水中，请先结束用水再退出登录');
    }
    if (_snapshot.busy) {
      throw const QzxyBathApiException('正在操作中，请稍后');
    }
    _pendingOpen = null;
    try {
      await _transport.disconnect();
    } catch (_) {}
    try {
      await _store.clear();
    } catch (_) {}
    _update(const QzxyBathSnapshot(initializing: false));
  }

  // ── 刷新余额与设备状态 ──

  Future<void> refresh() {
    final existing = _refreshFuture;
    if (existing != null) return existing;
    final future = _refreshInner();
    _refreshFuture = future;
    return future.whenComplete(() {
      if (identical(_refreshFuture, future)) _refreshFuture = null;
    });
  }

  /// 页面从后台恢复后调用：若上一次刷新是在后台期间启动的，结束后再补一次。
  Future<void> refreshAfterResume() async {
    final existing = _refreshFuture;
    if (existing != null) {
      try {
        await existing;
      } catch (_) {}
    }
    if (_disposed || !_pageActive || _snapshot.session == null) return;
    await refresh();
  }

  Future<void> _refreshInner() async {
    final session = _snapshot.session;
    if (session == null) return;
    if (_disposed || !_pageActive) return;
    _update(
      _snapshot.copyWith(refreshing: true, balanceError: null, bleError: null),
    );
    try {
      try {
        final balance = await _api.wallet(session);
        if (_disposed || !_pageActive) return;
        _update(
          _snapshot.copyWith(
            balance: balance,
            updatedAt: DateTime.now(),
            balanceError: null,
          ),
        );
      } on QzxyBathSessionExpiredException {
        await _expireSession();
        return;
      } catch (error) {
        if (_disposed) return;
        _update(
          _snapshot.copyWith(balanceError: qzxyBathThrowableMessage(error)),
        );
      }

      final device = _snapshot.device;
      if (device == null || device.projectOnly || _disposed || !_pageActive) {
        return;
      }
      QzxyBathBoundDevice activeDevice;
      try {
        activeDevice = await _refreshDeviceInfoIfNeeded(session, device);
      } on QzxyBathSessionExpiredException {
        return;
      }
      if (_disposed || !_pageActive) return;
      try {
        final reading =
            await _runBleExclusive<({QzxyBathDeviceState? state, bool inUse})?>(
              () async {
                if (_disposed || !_pageActive) return null;
                QzxyBathDeviceState? state;
                try {
                  state = await _readState(activeDevice);
                } catch (_) {
                  if (!_snapshot.inUse) await _disconnectBle();
                  rethrow;
                }
                final pendingDelivered =
                    _pendingOpen != null &&
                    state?.deviceState == QzxyBathDeviceProtocol.stateInOrder;
                if (pendingDelivered) _pendingOpen = null;
                final nextInUse = state == null
                    ? _snapshot.inUse
                    : (state.deviceState ==
                              QzxyBathDeviceProtocol.stateInOrder ||
                          state.deviceState ==
                              QzxyBathDeviceProtocol.stateCardConsuming ||
                          (state.deviceState ==
                                  QzxyBathDeviceProtocol.stateSettling &&
                              _snapshot.inUse));
                // 用水中必须保持连接直到停阀结算完成；只在水表已确认空闲、
                // 或读取失败但当前并不在用水时释放，避免占住共享水表。
                final keepConnection =
                    nextInUse ||
                    (state == null &&
                        (_snapshot.inUse ||
                            (_pageActive && _pendingOpen != null)));
                if (!keepConnection) await _disconnectBle();
                return (state: state, inUse: nextInUse);
              },
            );
        if (_disposed || !_pageActive || reading == null) return;
        _update(
          _snapshot.copyWith(
            bleState: reading.state,
            bleError: reading.state == null
                ? (_transportError ?? '没读到热水器状态，请靠近水表后重试')
                : null,
            hasPendingOpen: _pendingOpen != null,
            inUse: reading.inUse,
          ),
        );
      } on QzxyBathApiException catch (error) {
        if (_disposed || !_pageActive) return;
        _update(_snapshot.copyWith(bleError: error.message));
      } catch (error) {
        if (_disposed || !_pageActive) return;
        _update(_snapshot.copyWith(bleError: qzxyBathThrowableMessage(error)));
      }
    } finally {
      if (!_disposed) _update(_snapshot.copyWith(refreshing: false));
    }
  }

  String? get _transportError => _lastLink is QzxyBathBleDeviceLink
      ? (_lastLink as QzxyBathBleDeviceLink).lastConnectError
      : null;
  QzxyBathDeviceLink? _lastLink;

  Future<bool> _ensureBlePermissions() async {
    final granted = await _permissionRequester();
    if (!granted) {
      throw const QzxyBathApiException('需要蓝牙权限才能连接热水器，请在系统设置中允许');
    }
    return true;
  }

  /// 旧版本绑定记录没有保存服务端 `realMac`；刷新时补查一次设备信息并落盘。
  Future<QzxyBathBoundDevice> _refreshDeviceInfoIfNeeded(
    QzxyBathSession session,
    QzxyBathBoundDevice device,
  ) async {
    final info = device.info;
    final missingMac = normalizeQzxyBathMac(info?.realMac ?? '') == null;
    final missingDisplay =
        info == null ||
        info.operatorName == null ||
        info.availableTimeText == null ||
        info.billingModeText == null;
    if (!missingMac && !missingDisplay) {
      return device;
    }
    final key =
        '${session.userId}|${session.accountId}|${device.macAddress}|${device.boundAtMillis}';
    if (_deviceInfoRefreshedKey == key) return device;
    _deviceInfoRefreshedKey = key;
    try {
      final info = await _api.deviceInfo(session, device.macAddress);
      if (info == null) return device;
      final updated = device.copyWith(name: info.title, info: info);
      if (_disposed) return updated;
      _update(_snapshot.copyWith(device: updated));
      await _persist();
      return updated;
    } on QzxyBathSessionExpiredException {
      await _expireSession();
      rethrow;
    }
  }

  String _connectionAddress(QzxyBathBoundDevice device) {
    return qzxyBathBleConnectionAddress(
      boundAddress: device.macAddress,
      realMac: device.info?.realMac,
      serverMac: device.info?.macAddress,
    );
  }

  QzxyBathWaterFlow _createFlow(QzxyBathBoundDevice device) {
    final link = QzxyBathBleDeviceLink(
      transport: _transport,
      address: _connectionAddress(device),
      canConnect: () => _pageActive,
    );
    _lastLink = link;
    return QzxyBathWaterFlow(link: link, gateway: _ServiceGateway(this));
  }

  Future<QzxyBathDeviceState?> _readState(QzxyBathBoundDevice device) async {
    if (!_pageActive) return null;
    await _ensureBlePermissions();
    if (!_pageActive) return null;
    final flow = _createFlow(device);
    return flow.readState();
  }

  // ── 设备绑定 ──

  Future<QzxyBathDeviceInfo?> bindByMac(
    String rawMac, {
    required Future<bool> Function(QzxyBathDeviceInfo info) confirm,
  }) async {
    final session = _requireSession();
    final mac = normalizeQzxyBathMac(rawMac);
    if (mac == null) {
      throw const QzxyBathApiException('没有识别到有效的水表编号，请扫水表上的二维码或搜索附近水表');
    }
    if (isQzxyProjectCode(mac)) {
      throw const QzxyBathApiException('这是项目绑定码，请搜索附近水表');
    }
    if (_snapshot.inUse || _pendingOpen != null || _snapshot.refreshing) {
      throw const QzxyBathApiException('请先完成当前操作');
    }
    return _runBusy<QzxyBathDeviceInfo?>(() async {
      final info = await _guard(() => _api.deviceInfo(session, mac));
      if (info == null || !info.matchesMeter(mac)) {
        throw const QzxyBathApiException('未找到匹配的宿舍水表，请核对编号');
      }
      if (!await confirm(info) ||
          _disposed ||
          !identical(session, _snapshot.session)) {
        return null;
      }
      await _transport.disconnect();
      _pendingOpen = null;
      _deviceInfoRefreshedKey = null;
      final device = QzxyBathBoundDevice(
        macAddress: mac,
        name: info.title,
        info: info,
        boundAtMillis: DateTime.now().millisecondsSinceEpoch,
      );
      _update(
        _snapshot.copyWith(
          device: device,
          bleState: null,
          bleError: null,
          inUse: false,
          startedAt: null,
        ),
      );
      await _persist();
      return info;
    });
  }

  Future<void> unbindDevice() async {
    if (_snapshot.inUse) {
      throw const QzxyBathApiException('正在用水中，请先结束用水再更换设备');
    }
    if (_snapshot.busy) {
      throw const QzxyBathApiException('正在操作中，请稍后');
    }
    try {
      await _transport.disconnect();
    } catch (_) {}
    _pendingOpen = null;
    _update(
      _snapshot.copyWith(
        device: null,
        bleState: null,
        bleError: null,
        inUse: false,
        startedAt: null,
        hasPendingOpen: false,
      ),
    );
    await _persist();
  }

  Future<List<QzxyBathNearbyDevice>> scanNearby() async {
    _requireSession();
    _requirePageActive();
    await _ensureBlePermissions();
    _requirePageActive();
    return _transport.discover();
  }

  Future<QzxyBathDeviceInfo?> lookupNearbyDeviceInfo(String rawAddress) async {
    final session = _requireSession();
    _requirePageActive();
    final mac = normalizeQzxyBathMac(rawAddress);
    if (mac == null || isQzxyProjectCode(mac)) return null;
    final info = await _guard(() => _api.deviceInfo(session, mac));
    if (_disposed || !identical(session, _snapshot.session)) return null;
    return info != null && info.matchesMeter(mac) ? info : null;
  }

  /// 附近搜索弹层关闭时停掉扫描，不主动断开已建立的连接。
  Future<void> disconnectScanOnly() async {
    try {
      await _transport.stopScan();
    } catch (_) {}
  }

  // ── 开关水 ──

  Future<void> startWater() async {
    final session = _requireSession();
    final device = _requireDevice();
    _requirePageActive();
    if (_snapshot.busy) {
      throw const QzxyBathApiException('正在操作中，请稍候');
    }
    if (_pendingOpen != null) {
      throw const QzxyBathApiException('上一笔开阀数据还没送到设备，请先点「重发开阀数据」');
    }
    var opened = false;
    QzxyBathDeviceState? readyState;
    await _ensureBlePermissions();
    _requirePageActive();
    await _runBusy(() async {
      await _runBleExclusive(() async {
        final flow = _createFlow(device);
        flow.onStep = (step) => _setProgress(step.title, step.hint);
        try {
          final info = device.info;
          if (info == null) {
            throw const QzxyBathApiException('缺少设备登记信息，请重新绑定热水器');
          }
          final outcome = await _guard(
            () => flow.open(
              order: (state) async {
                readyState = state;
                _setProgress('正在申请开阀', '服务端校验订单并预扣费用');
                final order = await _orderOpen(
                  session: session,
                  device: device,
                  info: info,
                  state: state,
                );
                final wire = QzxyBathFrame.decodeWireText(
                  order.downData!,
                  expectedFunctionCode: QzxyBathCommand.downRate,
                );
                if (wire == null) {
                  throw const QzxyBathApiException('服务端返回的开阀数据无法解析');
                }
                _pendingOpen = _PendingOpen(
                  address: _connectionAddress(device),
                  wire: wire,
                  orderNo: order.orderNo,
                  preDeductMoney: order.preDeductMoney,
                );
                _update(_snapshot.copyWith(hasPendingOpen: true));
                return wire;
              },
            ),
          );
          if (outcome is QzxyBathOpened) {
            _pendingOpen = null;
            final ready = readyState;
            _update(
              _snapshot.copyWith(
                inUse: true,
                startedAt: DateTime.now(),
                hasPendingOpen: false,
                bleError: null,
                bleState: ready == null
                    ? QzxyBathDeviceState(
                        projectId: 0,
                        deviceId: 0,
                        accountId: 0,
                        snCode: '',
                        deviceState: QzxyBathDeviceProtocol.stateInOrder,
                        randomNumber: '',
                        mainType: 0,
                        subType: 0,
                      )
                    : QzxyBathDeviceState(
                        projectId: ready.projectId,
                        deviceId: ready.deviceId,
                        accountId: ready.accountId,
                        snCode: ready.snCode,
                        deviceState: QzxyBathDeviceProtocol.stateInOrder,
                        randomNumber: ready.randomNumber,
                        mainType: ready.mainType,
                        subType: ready.subType,
                        protocolType: ready.protocolType,
                        rawHex: ready.rawHex,
                      ),
              ),
            );
            opened = true;
            return;
          }
          if (outcome is QzxyBathBlocked) {
            throw QzxyBathApiException('${outcome.reason}：${outcome.detail}');
          }
        } finally {
          // 用水期间连接必须保持到停阀结算完成；开阀回包不确定且页面仍在时也先保留连接，
          // 避免水表其实已开阀却被断连停水。空闲/失败离开页面则立即释放。
          final keepConnection =
              opened ||
              (_pageActive && _pendingOpen != null && !_snapshot.inUse);
          if (!keepConnection && !_snapshot.inUse) {
            await _disconnectBle();
          }
        }
      });
    });
  }

  Future<QzxyBathRateOrderData> _orderOpen({
    required QzxyBathSession session,
    required QzxyBathBoundDevice device,
    required QzxyBathDeviceInfo info,
    required QzxyBathDeviceState state,
  }) async {
    final mainType = state.mainType ?? int.tryParse(info.bigTypeId ?? '') ?? 0;
    final subType = state.subType ?? int.tryParse(info.smallTypeId ?? '') ?? 0;
    final serverMac =
        normalizeQzxyBathMac(info.realMac ?? '')?.replaceAll(':', '') ??
        normalizeQzxyBathMac(info.macAddress ?? '')?.replaceAll(':', '') ??
        normalizeQzxyBathMac(device.macAddress)?.replaceAll(':', '');
    final macAddress =
        (serverMac != null && serverMac.length == 12
                ? serverMac
                : device.macAddress.replaceAll(RegExp(r'[^0-9A-Fa-f]'), ''))
            .toUpperCase();
    final deviceId = (info.deviceId?.trim().isNotEmpty ?? false)
        ? info.deviceId!.trim()
        : state.deviceId.toString();
    final request = QzxyBathRateOrderRequest(
      macAddress: macAddress,
      macTypeHex:
          '${mainType.toRadixString(16).padLeft(2, '0')}'
          '${subType.toRadixString(16).padLeft(2, '0')}',
      protocolType: state.protocolType ?? '',
      deviceId: deviceId,
      bigTypeId: info.bigTypeId ?? mainType.toString(),
      smallTypeId: info.smallTypeId ?? subType.toString(),
      randomNumber: state.randomNumber,
    );
    try {
      return await _api.rateOrder(session, request, useLegacyFieldNames: true);
    } on QzxyBathApiException catch (error) {
      if (error.errorCode != 170) rethrow;
      // 官方 App 内部按 MyApp.notBLE 走两套字段名；旧口径被拒时用 modern 口径再签一次。
      // 签名不对时服务端不创建订单，重试不会产生第二笔预扣。
      return _api.rateOrder(session, request, useLegacyFieldNames: false);
    }
  }

  Future<void> resendOpen() async {
    final pending = _pendingOpen;
    _requireSession();
    _requireDevice();
    if (pending == null) {
      throw const QzxyBathApiException('没有待重发的开阀数据');
    }
    if (_snapshot.busy) {
      throw const QzxyBathApiException('正在操作中，请稍候');
    }
    _requirePageActive();
    await _ensureBlePermissions();
    _requirePageActive();
    await _runBusy(() async {
      await _runBleExclusive(() async {
        final link = QzxyBathBleDeviceLink(
          transport: _transport,
          address: pending.address,
          canConnect: () => _pageActive,
        );
        _lastLink = link;
        var opened = false;
        try {
          _setProgress('正在重发开阀指令', '请保持手机靠近热水器');
          // 复用当前连接，避免开阀其实已经成功时把正在用水的连接掐断再重连。
          if (!await link.ensureConnected()) {
            throw QzxyBathApiException(link.lastConnectError ?? '没连上热水器');
          }
          final flow = QzxyBathWaterFlow(
            link: link,
            gateway: _ServiceGateway(this),
          );
          final state = await flow.readState();
          if (state == null) {
            throw const QzxyBathApiException('没读到热水器状态，请保持手机靠近水表后再试');
          }
          if (state.deviceState == QzxyBathDeviceProtocol.stateInOrder) {
            // 设备其实已经收到开阀指令（回包超时），直接按已开阀处理。
            _pendingOpen = null;
            _update(
              _snapshot.copyWith(
                inUse: true,
                startedAt: DateTime.now(),
                hasPendingOpen: false,
                bleState: state,
                bleError: null,
              ),
            );
            opened = true;
            return;
          }
          if (state.deviceState != QzxyBathDeviceProtocol.stateIdle) {
            throw QzxyBathApiException(
              '热水器当前不能重发开阀数据：${QzxyBathDeviceProtocol.stateText(state.deviceState)}',
            );
          }
          final reply = await link.sendWire(
            QzxyBathCommand.downRate,
            pending.wire,
            QzxyBathWaterFlow.responseTimeoutMillis,
          );
          if (reply == null) {
            throw const QzxyBathApiException(
              '开阀指令仍没送到热水器。服务端已下单并预扣，请靠近水表再试，或用官方趣智校园处理这一单',
            );
          }
          final response = QzxyBathDeviceProtocol.decodeResponse(
            QzxyBathFrame.unwrap(reply) ?? reply,
          );
          if (response == null || !response.success) {
            throw QzxyBathApiException(
              '热水器拒绝了重发的开阀指令（${response?.summary ?? '回包无法解析'}）',
            );
          }
          _pendingOpen = null;
          _update(
            _snapshot.copyWith(
              inUse: true,
              startedAt: DateTime.now(),
              hasPendingOpen: false,
              bleState: state,
              bleError: null,
            ),
          );
          opened = true;
        } finally {
          final keepConnection =
              opened ||
              (_pageActive && _pendingOpen != null && !_snapshot.inUse);
          if (!keepConnection && !_snapshot.inUse) {
            await _disconnectBle();
          }
        }
      });
    });
  }

  Future<QzxyBathSettleReport> stopWater() async {
    _requireSession();
    final device = _requireDevice();
    _requirePageActive();
    if (_snapshot.busy) {
      throw const QzxyBathApiException('正在操作中，请稍候');
    }
    await _ensureBlePermissions();
    _requirePageActive();
    QzxyBathSettleReport? report;
    await _runBusy(() async {
      await _runBleExclusive(() async {
        final flow = _createFlow(device);
        flow.onStep = (step) => _setProgress(step.title, step.hint);
        try {
          final outcome = await _guard(
            () =>
                flow.stop(delay: (duration) => Future<void>.delayed(duration)),
          );
          if (outcome is QzxyBathBlocked) {
            if (outcome.kind == QzxyBathBlockedKind.deviceIdle) {
              _pendingOpen = null;
              _update(
                _snapshot.copyWith(
                  inUse: false,
                  startedAt: null,
                  hasPendingOpen: false,
                ),
              );
            }
            throw QzxyBathApiException('${outcome.reason}：${outcome.detail}');
          }
          if (outcome is QzxyBathSettled) {
            final consumeYuan = _milliToYuan(outcome.consumeMoney);
            _pendingOpen = null;
            QzxyBathDeviceState? latest;
            try {
              latest = await flow.readState();
            } catch (_) {}
            _update(
              _snapshot.copyWith(
                inUse: false,
                startedAt: null,
                hasPendingOpen: false,
                lastConsumeYuan: outcome.uploaded && !outcome.foreignRecord
                    ? consumeYuan
                    : null,
                bleState: latest,
                bleError: latest == null ? '已停止用水，但没读回设备最新状态，可手动刷新' : null,
              ),
            );
            report = QzxyBathSettleReport(
              uploaded: outcome.uploaded,
              cleared: outcome.cleared,
              consumeYuan: consumeYuan,
              uploadError: outcome.uploadError,
              clearDetail: outcome.clearDetail,
              foreignRecord: outcome.foreignRecord,
            );
          }
        } finally {
          // 停阀失败但水可能仍在流时仍处于用水态，不能断连；确认已结算/空闲后才释放。
          if (!_snapshot.inUse) await _disconnectBle();
        }
      });
    });
    if (report == null) {
      throw const QzxyBathApiException('结束用水没有返回结果，请重试');
    }
    if (report!.uploaded && _pageActive) {
      unawaited(refresh());
    }
    return report!;
  }

  /// 显式清除设备上的未结算记录（设备状态 3 时可用）。
  Future<void> clearDeviceRecord() async {
    _requireSession();
    final device = _requireDevice();
    _requirePageActive();
    if (_snapshot.busy) {
      throw const QzxyBathApiException('正在操作中，请稍候');
    }
    if (_snapshot.inUse) {
      throw const QzxyBathApiException('正在用水中，请先结束用水再清除设备记录');
    }
    await _ensureBlePermissions();
    _requirePageActive();
    await _runBusy(() async {
      await _runBleExclusive(() async {
        final flow = _createFlow(device);
        flow.onStep = (step) => _setProgress(step.title, step.hint);
        try {
          final state = await flow.readState();
          if (state == null) {
            throw QzxyBathApiException(
              (flow.link is QzxyBathBleDeviceLink
                      ? (flow.link as QzxyBathBleDeviceLink).lastConnectError
                      : null) ??
                  '没连上热水器，请靠近水表后重试',
            );
          }
          if (state.deviceState !=
              QzxyBathDeviceProtocol.stateFinishedUncollected) {
            throw QzxyBathApiException(
              '设备当前没有待清除的消费记录（${QzxyBathDeviceProtocol.stateText(state.deviceState)}）',
            );
          }
          if (_snapshot.owner !=
              (
                project: state.projectId,
                device: state.deviceId,
                account: state.accountId,
              )) {
            throw const QzxyBathApiException('归属未核实，记录已保留');
          }
          final raw = await flow.link.request(
            QzxyBathCommand.collectConsume,
            const [0x00],
            QzxyBathWaterFlow.responseTimeoutMillis,
          );
          final response = raw == null
              ? null
              : QzxyBathDeviceProtocol.decodeResponse(
                  QzxyBathFrame.unwrap(raw) ?? raw,
                );
          final record = response == null || !response.success
              ? null
              : QzxyBathDeviceProtocol.parseConsumption(response.payload);
          if (record == null || response == null) {
            throw const QzxyBathApiException('没读到设备上的消费记录，请重试');
          }
          if (_snapshot.owner !=
              (
                project: record.projectId,
                device: record.deviceId,
                account: record.accountId,
              )) {
            throw const QzxyBathApiException('归属未核实，记录已保留');
          }
          final result = await flow.clearRecord(record: response.payload);
          final latest = await flow.readState();
          _update(
            _snapshot.copyWith(
              bleState: latest,
              inUse: false,
              startedAt: null,
              bleError: result.cleared ? null : result.detail,
            ),
          );
          if (!result.cleared) {
            throw QzxyBathApiException('没能清除设备记录：${result.detail}');
          }
        } finally {
          if (!_snapshot.inUse) await _disconnectBle();
        }
      });
    });
  }

  Future<T> _runBusy<T>(Future<T> Function() action) async {
    if (_snapshot.busy) {
      throw const QzxyBathApiException('正在操作中，请稍候');
    }
    _update(_snapshot.copyWith(busy: true));
    try {
      return await action();
    } finally {
      _update(
        _snapshot.copyWith(
          busy: false,
          progressTitle: null,
          progressHint: null,
        ),
      );
    }
  }

  void _setProgress(String title, String hint) {
    _update(_snapshot.copyWith(progressTitle: title, progressHint: hint));
  }

  double? _milliToYuan(String? milli) {
    final value = double.tryParse(milli ?? '');
    return value == null ? null : value / 1000;
  }

  /// 页面恢复前台时调用，允许再次建立蓝牙连接。
  void handlePageOpened() {
    _pageActive = true;
  }

  /// 页面退出或 App 切到后台时调用：停止扫描；空闲时释放水表连接。
  ///
  /// 用水中（包括开阀/停阀流程尚未收尾）必须保持连接，不能断水；
  /// 如果此时正有蓝牙流程在途，会等该流程收尾后再按是否在用水决定是否断开，
  /// 避免中途掐断开阀/结算，也避免页面离开后空闲连接继续占用共享水表。
  Future<void> handlePageClosed() async {
    _pageActive = false;
    try {
      await _transport.stopScan();
    } catch (_) {}
    await _runBleExclusive(() async {
      if (_snapshot.inUse) return;
      await _disconnectBle();
    });
  }

  /// 查询某个月的消费/充值账单（页面用，不改变余额快照）。
  Future<List<QzxyBathBill>> loadBills({
    required String month,
    int billRequestType = 2,
  }) async {
    final session = _requireSession();
    return _guard(
      () => _api.billList(
        session,
        month: month,
        billRequestType: billRequestType,
      ),
    );
  }

  Future<QzxyBathBillDetail> loadBillDetail(QzxyBathBill bill) async {
    final session = _requireSession();
    return _guard(() => _api.billDetail(session, bill: bill));
  }

  Future<QzxyBathAppealCheck> checkBillAppeal(QzxyBathBillDetail detail) async {
    final session = _requireSession();
    return _guard(() => _api.checkBillAppeal(session, detail: detail));
  }

  QzxyBathApi get api => _api;
}

class _ServiceGateway implements QzxyBathGateway {
  _ServiceGateway(this._service)
    : _session = _service.snapshot.session,
      _device = _service.snapshot.device;

  final QzxyBathSession? _session;
  final QzxyBathBoundDevice? _device;

  @override
  BathOwner? get owner {
    final current = _service.snapshot;
    if (_service._disposed ||
        !identical(current.session, _session) ||
        !identical(current.device, _device)) {
      return null;
    }
    return current.owner;
  }

  final QzxyBathService _service;

  @override
  Future<QzxyBathUpload> uploadConsume({
    required String xfData,
    required String randomNumber,
    required String protocolType,
  }) async {
    final session = _session;
    if (session == null || owner == null) {
      return const QzxyBathUpload(error: '登录已失效，请重新登录', errorCode: 8);
    }
    try {
      final result = await _service.api.uploadConsume(
        session,
        xfData: xfData,
        randomNumber: randomNumber,
        protocolType: protocolType,
      );
      return QzxyBathUpload(
        clData: result.clData,
        consumeMoney: result.consumeMoney,
      );
    } on QzxyBathSessionExpiredException catch (error) {
      await _service._expireSession();
      return QzxyBathUpload(error: error.message, errorCode: 8);
    } on QzxyBathApiException catch (error) {
      return QzxyBathUpload(
        error: qzxyBathErrorCopy(error.errorCode, error.message),
        errorCode: error.errorCode,
      );
    } catch (error) {
      return QzxyBathUpload(error: qzxyBathThrowableMessage(error));
    }
  }
}
