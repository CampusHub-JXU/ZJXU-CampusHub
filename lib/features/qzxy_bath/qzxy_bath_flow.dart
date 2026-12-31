import 'dart:typed_data';

import 'qzxy_bath_ble.dart';
import 'qzxy_bath_protocol.dart';

typedef BathOwner = ({int project, int device, int account});

/// 服务端上报接口的最小抽象，真机实现包住 [QzxyBathApi.uploadConsume]。
abstract interface class QzxyBathGateway {
  BathOwner? get owner;

  Future<QzxyBathUpload> uploadConsume({
    required String xfData,
    required String randomNumber,
    required String protocolType,
  });
}

class QzxyBathUpload {
  const QzxyBathUpload({
    this.clData,
    this.consumeMoney,
    this.error,
    this.errorCode,
  });

  final String? clData;
  final String? consumeMoney;
  final String? error;
  final int? errorCode;

  bool get succeed => error == null;
}

enum QzxyBathBlockedKind { other, noState, deviceIdle, deviceBusy, noRecord }

sealed class QzxyBathFlowOutcome {
  const QzxyBathFlowOutcome();
}

class QzxyBathOpened extends QzxyBathFlowOutcome {
  const QzxyBathOpened(this.downData);

  final Uint8List downData;
}

class QzxyBathSettled extends QzxyBathFlowOutcome {
  const QzxyBathSettled({
    required this.uploaded,
    required this.uploadError,
    required this.consumeMoney,
    required this.clDataRaw,
    required this.cleared,
    required this.clearLabel,
    required this.clearDetail,
    this.foreignRecord = false,
  });

  final bool uploaded;
  final String? uploadError;
  final String? consumeMoney;
  final String? clDataRaw;
  final bool cleared;
  final String? clearLabel;
  final String clearDetail;

  /// 这笔记录属于水表上的上一位使用者，不是当前登录账号的消费。
  /// 官方小程序会在下一位同学连接时顺便结算旧记录；金额不能算到当前账号。
  final bool foreignRecord;
}

class QzxyBathBlocked extends QzxyBathFlowOutcome {
  const QzxyBathBlocked(
    this.reason,
    this.detail, {
    this.kind = QzxyBathBlockedKind.other,
  });

  final String reason;
  final String detail;
  final QzxyBathBlockedKind kind;
}

class QzxyBathFlowStep {
  const QzxyBathFlowStep(this.title, [this.hint = '']);

  final String title;
  final String hint;
}

class QzxyBathClearResult {
  const QzxyBathClearResult({
    required this.cleared,
    required this.label,
    required this.detail,
  });

  final bool cleared;
  final String? label;
  final String detail;
}

/// 用水协议状态机：开阀前置校验、停阀→轮询→采集→上报→清除。
///
/// 与界面、网络和蓝牙插件无关；注入 [QzxyBathDeviceLink] / [QzxyBathGateway] 即可
/// 用单测钉住关键约定：上报失败绝不清除设备记录、状态 3 跳过停阀、清除命中即停。
class QzxyBathWaterFlow {
  QzxyBathWaterFlow({required this.link, required this.gateway});

  final QzxyBathDeviceLink link;
  final QzxyBathGateway gateway;

  void Function(QzxyBathFlowStep step)? onStep;
  void Function(String label, String detail, bool ok)? onClearTrial;

  static const int responseTimeoutMillis = 5000;
  static const int queryTimeoutMillis = 3000;

  static const String preDeductDetail =
      '服务端已下单并预扣。先点「重发开阀数据」，别重复点「开始用水」；'
      '仍失败就先用官方趣智校园核对这一单';

  void _step(String title, [String hint = '']) {
    onStep?.call(QzxyBathFlowStep(title, hint));
  }

  QzxyBathDeviceResponse? _decode(Uint8List raw) {
    final frame = QzxyBathFrame.unwrap(raw) ?? raw;
    return QzxyBathDeviceProtocol.decodeResponse(frame);
  }

  /// 读一次设备状态；无回包、被拒、解不出都返回 null。
  Future<QzxyBathDeviceState?> readState() async {
    final raw = await link.request(QzxyBathCommand.queryDevice, const [
      0x00,
    ], queryTimeoutMillis);
    if (raw == null) return null;
    final response = _decode(raw);
    if (response == null || !response.success) return null;
    return QzxyBathDeviceProtocol.parseDeviceState(response.payload);
  }

  /// 开阀的蓝牙侧：读状态 → 校验空闲 → 把调用方下单拿到的 downData 写进设备。
  ///
  /// 共享水表上若压着上一位同学的未结算记录（官方口径：下一位同学连接时
  /// 上传该记录并清除），会先按记录归属补结算并清掉旧记录，再读取新的空闲
  /// 状态下单；旧记录不会记为当前账号的消费，也不会阻断开始用水。
  Future<QzxyBathFlowOutcome> open({
    required Future<Uint8List> Function(QzxyBathDeviceState state) order,
    int verifyDelayMillis = 700,
    int clearTimeoutMillis = 4000,
    int maxClearAttempts = 12,
    Future<void> Function(Duration)? delay,
  }) async {
    _step('正在确认热水器状态', '确认设备空闲，准备开阀');
    var state = await readState();
    if (state == null) {
      final detail = link is QzxyBathBleDeviceLink
          ? ((link as QzxyBathBleDeviceLink).lastConnectError ??
                '请靠近热水器、确认它没被别的手机占用后再试')
          : '请靠近热水器、确认它没被别的手机占用后再试';
      return QzxyBathBlocked(
        '没连上热水器',
        detail,
        kind: QzxyBathBlockedKind.noState,
      );
    }
    if (state.deviceState == QzxyBathDeviceProtocol.stateFinishedUncollected) {
      final pending = await stop(
        verifyDelayMillis: verifyDelayMillis,
        clearTimeoutMillis: clearTimeoutMillis,
        maxClearAttempts: maxClearAttempts,
        delay: delay,
        initialState: state,
      );
      if (pending is QzxyBathBlocked) return pending;
      if (pending is QzxyBathSettled) {
        if (!pending.uploaded) {
          return QzxyBathBlocked(
            '上一条用水记录还没结算',
            '${pending.uploadError ?? '结算失败'}；设备记录已保留，可稍后重试',
            kind: QzxyBathBlockedKind.other,
          );
        }
        if (!pending.cleared) {
          return QzxyBathBlocked(
            '旧消费记录还没清除',
            '${pending.clearDetail}；请靠近水表再试，或稍后用官方小程序处理',
            kind: QzxyBathBlockedKind.other,
          );
        }
        _step('正在确认热水器状态', '旧记录已处理，准备开阀');
        state = await readState();
        if (state == null) {
          return const QzxyBathBlocked(
            '没连上热水器',
            '旧记录已处理，但没读回水表状态，请靠近水表后再试',
            kind: QzxyBathBlockedKind.noState,
          );
        }
      }
    }
    if (state.deviceState != QzxyBathDeviceProtocol.stateIdle) {
      return QzxyBathBlocked(
        '热水器现在不能开',
        _blockedHint(state.deviceState),
        kind: QzxyBathBlockedKind.deviceBusy,
      );
    }

    _step('正在申请开阀', '服务端校验订单并预扣费用');
    final downData = await order(state);

    _step('正在发送开阀指令', '马上出水，请留意水流');
    final reply = await link.sendWire(
      QzxyBathCommand.downRate,
      downData,
      responseTimeoutMillis,
    );
    if (reply == null) {
      return const QzxyBathBlocked(
        '开阀指令没送到热水器',
        '$preDeductDetail（本次现象：等待回包超时）',
        kind: QzxyBathBlockedKind.noState,
      );
    }
    final response = _decode(reply);
    if (response == null || !response.success) {
      return QzxyBathBlocked(
        '热水器拒绝了开阀指令',
        '$preDeductDetail（${response?.summary ?? '回包解不出帧结构'}）',
        kind: QzxyBathBlockedKind.noState,
      );
    }
    return QzxyBathOpened(downData);
  }

  static const _unverified = QzxyBathBlocked('无法核实消费归属', '未提交结算，记录已保留');

  bool _ownsState(QzxyBathDeviceState state) =>
      gateway.owner ==
      (
        project: state.projectId,
        device: state.deviceId,
        account: state.accountId,
      );

  bool _ownsRecord(List<int> bytes) {
    final record = QzxyBathDeviceProtocol.parseConsumption(bytes);
    return record != null &&
        gateway.owner ==
            (
              project: record.projectId,
              device: record.deviceId,
              account: record.accountId,
            );
  }

  /// 结束用水：停阀 → 轮询状态 3 → 读记录 0x85 → 上报 → 上报成功才清记录。
  Future<QzxyBathFlowOutcome> stop({
    int stopPollTimeoutMillis = 25000,
    int stopPollIntervalMillis = 1200,
    int stopPollMaxFailures = 3,
    int verifyDelayMillis = 700,
    int clearTimeoutMillis = 4000,
    int maxClearAttempts = 12,
    DateTime Function()? now,
    Future<void> Function(Duration)? delay,
    QzxyBathDeviceState? initialState,
  }) async {
    final currentTime = now ?? DateTime.now;
    final wait = delay ?? (Duration duration) => Future<void>.delayed(duration);

    _step('正在结束用水', '先确认热水器状态，马上停水');
    final initialReady = initialState ?? await readState();
    if (initialReady == null) {
      return QzxyBathBlocked(
        '没连上热水器',
        (link is QzxyBathBleDeviceLink
                ? (link as QzxyBathBleDeviceLink).lastConnectError
                : null) ??
            '请靠近热水器、确认它没被别的手机占用后再试',
        kind: QzxyBathBlockedKind.noState,
      );
    }
    var ready = initialReady;
    var pollFailures = 0;
    if (ready.deviceState == QzxyBathDeviceProtocol.stateIdle) {
      return const QzxyBathBlocked(
        '热水器现在空闲',
        '没有在放水，也没有待结算的记录。要开热水点「开始用水」就行',
        kind: QzxyBathBlockedKind.deviceIdle,
      );
    }

    if (ready.deviceState != QzxyBathDeviceProtocol.stateFinishedUncollected) {
      final beingUsed =
          ready.deviceState == QzxyBathDeviceProtocol.stateInOrder ||
          ready.deviceState == QzxyBathDeviceProtocol.stateCardConsuming;
      // 别人正在放水/刷卡时不能替对方停阀；上一位使用者留下的状态 6 只等待结算，
      // 状态 3 的旧记录由后续官方口径的「上传结算再清除」处理。
      if (beingUsed && !_ownsState(ready)) return _unverified;
      if (_ownsState(ready)) {
        _step('正在关闭阀门', '正在停水，请稍等');
        // 停止指令被拒也不当场退出：设备可能已经结算完，继续读状态判断真实结果。
        await link.request(QzxyBathCommand.endRate, const [
          0x00,
        ], responseTimeoutMillis);
      }

      _step('正在等待账单生成', '水已停，正在生成消费记录');
      var lastState = ready.deviceState;
      final deadline =
          currentTime().millisecondsSinceEpoch + stopPollTimeoutMillis;
      while (currentTime().millisecondsSinceEpoch < deadline) {
        // 先问再等：设备往往在停阀回包到达时就已经结算完。
        final polled = await readState();
        if (polled == null) {
          pollFailures++;
          if (pollFailures >= stopPollMaxFailures) break;
        } else {
          pollFailures = 0;
          ready = polled;
          if (polled.deviceState ==
              QzxyBathDeviceProtocol.stateFinishedUncollected) {
            break;
          }
          if (polled.deviceState != lastState) {
            lastState = polled.deviceState;
            _step('正在等待账单生成', _stopWaitHint(polled.deviceState));
          }
        }
        await wait(Duration(milliseconds: stopPollIntervalMillis));
      }
    }

    if (ready.deviceState != QzxyBathDeviceProtocol.stateFinishedUncollected) {
      if (pollFailures >= stopPollMaxFailures) {
        return QzxyBathBlocked(
          '读不到热水器状态',
          '热水器连续 $pollFailures 次没有回应，可能被别的手机占用。等几秒再试一次',
          kind: QzxyBathBlockedKind.noState,
        );
      }
      final stillRunning =
          ready.deviceState == QzxyBathDeviceProtocol.stateInOrder ||
          ready.deviceState == QzxyBathDeviceProtocol.stateCardConsuming;
      return QzxyBathBlocked(
        stillRunning ? '水还没停下' : '账单还没生成',
        stillRunning ? '水可能还在流。请再点一次「结束用水」' : '水已停，消费记录还没生成。等几秒再点一次「结束用水」',
      );
    }

    _step('正在读取消费记录', '正在读取本次用量和金额');
    var collectRaw = await link.request(QzxyBathCommand.collectConsume, const [
      0x00,
    ], responseTimeoutMillis);
    var collectReply = collectRaw == null ? null : _decode(collectRaw);
    if (collectRaw == null ||
        collectReply == null ||
        !collectReply.success ||
        QzxyBathDeviceProtocol.parseConsumption(collectReply.payload) == null) {
      return const QzxyBathBlocked(
        '没读到本次用水记录',
        '请重试一次「结束用水」；仍失败请使用官方趣智校园处理',
        kind: QzxyBathBlockedKind.noRecord,
      );
    }
    // 官方小程序允许下一位同学连接时顺便上传并清除上一位留下的记录。
    // 这里不再用当前登录账号阻断上传，只标记记录归属，避免把旧记录的金额
    // 显示成当前用户本次消费；真正上传时服务端按记录内嵌归属结算。
    var foreignRecord = !_ownsRecord(collectReply.payload);
    var record = collectReply.payload;
    var xfData = QzxyBathFrame.uploadXfData(collectRaw);
    if (xfData == null) {
      return const QzxyBathBlocked(
        '没读懂本次用水记录',
        '请重试一次「结束用水」',
        kind: QzxyBathBlockedKind.noRecord,
      );
    }

    _step('正在提交结算', '服务端按实际用量扣费，马上完成');
    var upload = await _safeUpload(
      xfData: xfData,
      randomNumber: ready.randomNumber,
      protocolType: ready.protocolType ?? '',
    );

    // 个别固件关阀后同一连接立刻采集会被服务端判 226：只重连重读一次，
    // 不重复下单、不跳过结算。
    if (!upload.succeed && upload.errorCode == 226) {
      _step('正在重新读取消费记录', '连接需要刷新，正在自动重试');
      if (await link.reconnect()) {
        final fresh = await readState();
        if (fresh != null &&
            fresh.deviceState ==
                QzxyBathDeviceProtocol.stateFinishedUncollected) {
          final retryRaw = await link.request(
            QzxyBathCommand.collectConsume,
            const [0x00],
            responseTimeoutMillis,
          );
          final retryReply = retryRaw == null ? null : _decode(retryRaw);
          final retryXfData = retryRaw == null
              ? null
              : QzxyBathFrame.uploadXfData(retryRaw);
          if (retryReply != null && retryReply.success && retryXfData != null) {
            final prior = QzxyBathDeviceProtocol.parseConsumption(record);
            final next = QzxyBathDeviceProtocol.parseConsumption(
              retryReply.payload,
            );
            if (prior == null || next == null) return _unverified;
            // 重连后必须仍是同一条记录（同一时间序号、账号归属与次数），
            // 不能把期间换上的另一条账单当原记录上传。
            if (prior.timeId != next.timeId ||
                prior.useCount != next.useCount ||
                prior.projectId != next.projectId ||
                prior.deviceId != next.deviceId ||
                prior.accountId != next.accountId) {
              return _unverified;
            }
            ready = fresh;
            record = retryReply.payload;
            foreignRecord = !_ownsRecord(retryReply.payload);
            xfData = retryXfData;
            _step('正在重新提交结算', '已重新读取记录，马上完成');
            upload = await _safeUpload(
              xfData: xfData,
              randomNumber: ready.randomNumber,
              protocolType: ready.protocolType ?? '',
            );
          }
        }
      }
    }

    if (!upload.succeed) {
      // 上报失败绝不清设备记录：记录是重试结算的唯一凭证。
      return QzxyBathSettled(
        uploaded: false,
        uploadError: upload.error ?? '结算失败',
        consumeMoney: null,
        clDataRaw: null,
        cleared: false,
        clearLabel: null,
        clearDetail: '设备记录已保留，可重试结算',
        foreignRecord: foreignRecord,
      );
    }

    _step('正在清理设备记录', '马上完成，请稍等');
    final clDataWire = upload.clData == null
        ? null
        : QzxyBathFrame.decodeWireText(
            upload.clData!,
            expectedFunctionCode: QzxyBathCommand.clearConsume,
          );
    final clDataPlain = clDataWire == null && upload.clData != null
        ? QzxyBathClData.decrypt(upload.clData)
        : null;
    final cleared = await clearRecord(
      record: record,
      clDataPlain: clDataPlain,
      clDataWire: clDataWire,
      allowForeign: foreignRecord,
      verifyDelayMillis: verifyDelayMillis,
      clearTimeoutMillis: clearTimeoutMillis,
      maxAttempts: maxClearAttempts,
      delay: wait,
    );
    return QzxyBathSettled(
      uploaded: true,
      uploadError: null,
      consumeMoney: upload.consumeMoney,
      clDataRaw: upload.clData,
      cleared: cleared.cleared,
      clearLabel: cleared.label,
      clearDetail: cleared.detail,
      foreignRecord: foreignRecord,
    );
  }

  Future<QzxyBathUpload> _safeUpload({
    required String xfData,
    required String randomNumber,
    required String protocolType,
  }) async {
    try {
      return await gateway.uploadConsume(
        xfData: xfData,
        randomNumber: randomNumber,
        protocolType: protocolType,
      );
    } catch (error) {
      return QzxyBathUpload(error: error.toString());
    }
  }

  /// 显式清除设备记录（如设备上压着别人的未结算记录）。
  Future<QzxyBathClearResult> clearRecord({
    required List<int> record,
    Uint8List? clDataPlain,
    Uint8List? clDataWire,
    bool allowForeign = false,
    int verifyDelayMillis = 700,
    int clearTimeoutMillis = 4000,
    int maxAttempts = 12,
    Future<void> Function(Duration)? delay,
  }) async {
    final wait = delay ?? (Duration duration) => Future<void>.delayed(duration);
    // 显式放弃记录仍要求归属当前账号；只有「已上传结算成功」的旧记录由
    // stop() 传入 allowForeign: true 放行清除，确保不会无账可查地抹掉别人的账单。
    if (!allowForeign && !_ownsRecord(record)) {
      return const QzxyBathClearResult(
        cleared: false,
        label: null,
        detail: '归属未核实，记录已保留',
      );
    }
    final candidates = QzxyBathDeviceProtocol.clearCandidates(
      record: record,
      clDataPlain: clDataPlain,
      clDataWire: clDataWire,
    ).take(maxAttempts);
    var last = '设备记录还没清掉';
    for (final candidate in candidates) {
      if (!allowForeign && !_ownsRecord(record)) break;
      _step('正在清理设备记录', '马上完成，请稍等');
      final raw = candidate.wire != null
          ? await link.sendWire(
              QzxyBathCommand.clearConsume,
              candidate.wire!,
              clearTimeoutMillis,
            )
          : await link.request(
              QzxyBathCommand.clearConsume,
              candidate.payload,
              clearTimeoutMillis,
            );
      final reply = raw == null ? null : _decode(raw);
      if (reply == null) {
        last = '设备没有回应';
        onClearTrial?.call(candidate.label, '无回包', false);
      } else if (!reply.success) {
        last = '设备拒绝了清除指令';
        onClearTrial?.call(
          candidate.label,
          '拒收：${reply.errorCode} ${reply.errorText}',
          false,
        );
      } else {
        var after = await readState();
        var clearedNow = after?.deviceState == QzxyBathDeviceProtocol.stateIdle;
        if (!clearedNow) {
          await wait(Duration(milliseconds: verifyDelayMillis));
          after = await readState();
          clearedNow = after?.deviceState == QzxyBathDeviceProtocol.stateIdle;
        }
        if (clearedNow) {
          onClearTrial?.call(candidate.label, '成功：设备已回到空闲', true);
          return QzxyBathClearResult(
            cleared: true,
            label: candidate.label,
            detail: '设备记录已清除',
          );
        }
        last = '设备说已清除，但记录还在';
        onClearTrial?.call(
          candidate.label,
          '设备回了成功，但记录还在：${after == null ? '状态读不到' : QzxyBathDeviceProtocol.stateText(after.deviceState)}',
          false,
        );
      }
    }
    return QzxyBathClearResult(cleared: false, label: null, detail: last);
  }

  String _blockedHint(int deviceState) => switch (deviceState) {
    QzxyBathDeviceProtocol.stateFinishedUncollected =>
      '水表上有一条未结算的消费记录，处理旧记录后即可开始用水',
    QzxyBathDeviceProtocol.stateSettling => '上一条用水记录还在写入（结算中），等几秒再试',
    QzxyBathDeviceProtocol.stateInOrder ||
    QzxyBathDeviceProtocol.stateCardConsuming => '有人正在使用这台热水器，请稍后再试',
    _ => QzxyBathDeviceProtocol.stateText(deviceState),
  };

  String _stopWaitHint(int deviceState) => switch (deviceState) {
    QzxyBathDeviceProtocol.stateSettling => '正在写入消费记录，通常几秒',
    QzxyBathDeviceProtocol.stateInOrder ||
    QzxyBathDeviceProtocol.stateCardConsuming => '正在停水，请稍等',
    _ => '正在确认用水结果，请稍等',
  };
}
