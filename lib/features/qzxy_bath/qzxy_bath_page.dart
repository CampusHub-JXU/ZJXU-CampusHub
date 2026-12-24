import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/app_typography.dart';
import '../../shared/widgets/app_app_bar.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_empty_view.dart';
import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/app_popup_menu_button.dart';
import '../../shared/widgets/app_tile_surface.dart';
import '../../shared/widgets/detail_readout.dart';
import '../../shared/widgets/plain_list.dart';
import '../../shared/widgets/qr_scanner_page.dart';
import '../../shared/widgets/refresh_status_line.dart';
import 'qzxy_bath_api.dart';
import 'qzxy_bath_nearby_sheet.dart';
import 'qzxy_bath_protocol.dart';
import 'qzxy_bath_service.dart';

enum _QzxyBathMenuAction { refresh, unbind, logout }

/// 洗澡（趣智校园）页面：账号登录、绑定宿舍水表、余额与开关水。
///
/// 非官方协议实现；登录态与官方趣智校园/微信小程序互斥（同时只保留一端在线）。
class QzxyBathPage extends StatefulWidget {
  const QzxyBathPage({super.key, this.service});

  /// 测试可注入替代服务；正常进入页面使用全局单例。
  final QzxyBathService? service;

  @override
  State<QzxyBathPage> createState() => _QzxyBathPageState();
}

class _QzxyBathPageState extends State<QzxyBathPage> {
  late final QzxyBathService _service;
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _smsController = TextEditingController();
  bool _smsMode = false;
  bool _sendingSms = false;
  int _smsCountdown = 0;
  Timer? _countdownTimer;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? QzxyBathService.instance;
    _service.addListener(_onServiceChanged);
    unawaited(_bootstrap());
  }

  Future<void> _bootstrap() async {
    await _service.restore();
    if (!mounted) return;
    if (_service.snapshot.session != null) {
      unawaited(_service.refresh());
    }
  }

  void _onServiceChanged() {
    if (!mounted) return;
    setState(() {});
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _service.removeListener(_onServiceChanged);
    unawaited(_service.handlePageClosed());
    _phoneController.dispose();
    _passwordController.dispose();
    _smsController.dispose();
    super.dispose();
  }

  void _toast(String message) {
    if (!mounted) return;
    AppFeedback.toast(context, message);
  }

  Future<void> _runAction(
    Future<void> Function() action, {
    String? successMessage,
  }) async {
    try {
      await action();
      if (mounted && successMessage != null) {
        AppFeedback.toast(context, successMessage);
      }
    } catch (error) {
      if (!mounted) return;
      _toast(qzxyBathThrowableMessage(error));
    }
  }

  // ── 登录 ──

  void _startCountdown() {
    _countdownTimer?.cancel();
    setState(() => _smsCountdown = 60);
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_smsCountdown <= 1) {
        timer.cancel();
        setState(() => _smsCountdown = 0);
      } else {
        setState(() => _smsCountdown--);
      }
    });
  }

  Future<void> _sendSmsCode() async {
    if (_sendingSms || _smsCountdown > 0) return;
    final phone = _phoneController.text.trim();
    if (!RegExp(r'^\d{11}$').hasMatch(phone)) {
      _toast('请输入 11 位手机号');
      return;
    }
    setState(() => _sendingSms = true);
    try {
      await _service.sendSmsCode(phone);
      if (!mounted) return;
      _toast('验证码已发送，请查看手机短信');
      _startCountdown();
    } catch (error) {
      if (!mounted) return;
      _toast(qzxyBathThrowableMessage(error));
    } finally {
      if (mounted) setState(() => _sendingSms = false);
    }
  }

  Future<void> _login() async {
    FocusScope.of(context).unfocus();
    await _runAction(() async {
      if (_smsMode) {
        await _service.loginWithSms(
          _phoneController.text.trim(),
          _smsController.text.trim(),
        );
        _smsController.clear();
      } else {
        await _service.loginWithPassword(
          _phoneController.text.trim(),
          _passwordController.text,
        );
        _passwordController.clear();
      }
      _toast('已登录趣智校园');
    });
  }

  // ── 刷新与设备管理 ──

  Future<void> _refresh() async {
    if (_service.snapshot.busy) return;
    await _service.refresh();
  }

  Future<void> _bindQr() async {
    if (_service.snapshot.busy) return;
    if (_service.snapshot.inUse) {
      _toast('正在用水，请先结束用水再更换设备');
      return;
    }
    final result = await Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute(
        builder: (_) =>
            const QrScannerPage(title: '扫描水表二维码', hint: '对准水表上的二维码或条形码'),
      ),
    );
    if (!mounted || result == null) return;
    final code = result['code']?.toString() ?? '';
    final mac = parseQzxyBathQrMac(code);
    if (mac == null) {
      _toast('没有在水表二维码中识别到编号，请试试「搜索附近水表」或手动输入编号');
      return;
    }
    await _bindMac(mac);
  }

  Future<void> _bindMac(String rawMac) async {
    try {
      final info = await _service.bindByMac(rawMac);
      if (!mounted) return;
      _toast('已绑定「${info.title}」');
      unawaited(_service.refresh());
    } catch (error) {
      if (!mounted) return;
      _toast(qzxyBathThrowableMessage(error));
    }
  }

  Future<void> _openNearbySheet() async {
    if (_service.snapshot.busy) return;
    if (_service.snapshot.inUse) {
      _toast('正在用水，请先结束用水再更换设备');
      return;
    }
    final info = await AppFeedback.sheet<QzxyBathDeviceInfo>(
      context,
      scrollControlled: true,
      builder: (_) => QzxyBathNearbySheet(service: _service),
    );
    if (!mounted || info == null) return;
    _toast('已绑定「${info.title}」');
    unawaited(_service.refresh());
  }

  Future<void> _showDeviceOptions() async {
    if (_service.snapshot.busy) return;
    if (_service.snapshot.inUse) {
      _toast('正在用水，请先结束用水再更换设备');
      return;
    }
    final action = await AppFeedback.sheet<_DeviceOption>(
      context,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('更换热水器', style: sheetContext.appText.rowTitleStrong),
              const SizedBox(height: AppSpacing.md),
              PlainListGroup(
                children: [
                  PlainListRow(
                    title: '扫描水表二维码',
                    subtitle: '对准水表上的二维码或条形码',
                    onTap: () =>
                        Navigator.of(sheetContext).pop(_DeviceOption.qr),
                  ),
                  PlainListRow(
                    title: '搜索附近水表',
                    subtitle: '靠近水表，通过蓝牙查找',
                    onTap: () =>
                        Navigator.of(sheetContext).pop(_DeviceOption.nearby),
                  ),
                  PlainListRow(
                    title: '解绑当前水表',
                    subtitle: '不会退出趣智校园账号',
                    onTap: () =>
                        Navigator.of(sheetContext).pop(_DeviceOption.unbind),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case _DeviceOption.qr:
        await _bindQr();
      case _DeviceOption.nearby:
        await _openNearbySheet();
      case _DeviceOption.unbind:
        await _unbind();
      case null:
        break;
    }
  }

  Future<void> _showManualInput() async {
    if (_service.snapshot.busy) return;
    final controller = TextEditingController();
    final raw = await AppFeedback.sheet<String>(
      context,
      scrollControlled: true,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          16 + MediaQuery.viewInsetsOf(sheetContext).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('手动输入水表编号', style: sheetContext.appText.rowTitleStrong),
            const SizedBox(height: 6),
            Text(
              '输入水表上标注的 12 位编号（字母或数字），系统会向趣智校园查询对应的房间和设备。',
              style: sheetContext.appText.secondary,
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: controller,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                hintText: '例如 490067305242',
                prefixIcon: Icon(Icons.tag_rounded),
              ),
              onSubmitted: (value) =>
                  Navigator.of(sheetContext).pop(value.trim()),
            ),
            const SizedBox(height: AppSpacing.md),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () =>
                    Navigator.of(sheetContext).pop(controller.text.trim()),
                child: const Text('查询并绑定'),
              ),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (!mounted || raw == null || raw.isEmpty) return;
    await _bindMac(raw);
  }

  Future<void> _unbind() async {
    final confirmed = await AppFeedback.confirm(
      context,
      title: '解绑当前水表？',
      message: '解绑后需要重新扫码或搜索附近水表绑定，不会退出当前趣智校园账号。',
      confirmLabel: '解绑',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await _runAction(_service.unbindDevice, successMessage: '已解绑当前水表');
  }

  Future<void> _logout() async {
    final confirmed = await AppFeedback.confirm(
      context,
      title: '退出趣智校园账号？',
      message: '退出后会清除本机保存的登录态和已绑定水表；重新登录需要再次输入账号信息。',
      confirmLabel: '退出登录',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await _runAction(_service.logout, successMessage: '已退出趣智校园账号');
  }

  // ── 开关水 ──

  Future<void> _startWater() async {
    if (_service.snapshot.busy) return;
    final balance = _service.snapshot.balance;
    final lowBalance = balance?.isLowBalance ?? false;
    final threshold = QzxyBathBalance.lowBalanceThresholdYuan.toStringAsFixed(
      0,
    );
    final confirmed = await AppFeedback.confirm(
      context,
      title: lowBalance ? '余额不足 $threshold 元' : '开始用水？',
      message: lowBalance
          ? '当前热水余额 ${balance?.text ?? '--'} 元，低于 $threshold 元。\n\n可以前往官方趣智校园 App 或微信小程序充值；也可以选择「继续使用」，若余额不足以支付预扣费用，服务端会拒绝开阀。'
          : '开始后服务端会先预扣费用，结束用水时按实际用量结算。请确认手机靠近这台热水器。',
      confirmLabel: lowBalance ? '继续使用' : '开始用水',
    );
    if (!confirmed || !mounted) return;
    await _attemptStartWater(allowBalanceRetry: true);
  }

  Future<void> _attemptStartWater({required bool allowBalanceRetry}) async {
    try {
      await _service.startWater();
      if (!mounted) return;
      if (_service.snapshot.session == null) return;
      if (_service.snapshot.hasPendingOpen) {
        AppFeedback.toast(context, '开阀指令没送到热水器，服务端已预扣。请点「重发开阀数据」');
      } else {
        AppFeedback.toast(context, '已开阀，正在出水');
      }
    } catch (error) {
      if (!mounted) return;
      if (_service.snapshot.hasPendingOpen) {
        AppFeedback.toast(context, '开阀指令没送到热水器，服务端已预扣。请点「重发开阀数据」');
        return;
      }
      if (allowBalanceRetry && qzxyBathIsLowBalanceError(error)) {
        final apiError = error is QzxyBathApiException
            ? error
            : const QzxyBathApiException('余额不足');
        final retry = await AppFeedback.confirm(
          context,
          title: '服务端提示余额不足',
          message:
              '${qzxyBathErrorCopy(apiError.errorCode, apiError.message)}\n\n可以前往官方趣智校园 App 或微信小程序充值，返回本页刷新余额后再试；也可以现在再试一次（若上一笔预扣尚未结算，通常需要稍等再试）。',
          confirmLabel: '继续使用',
          cancelLabel: '取消',
        );
        if (retry && mounted) {
          await _attemptStartWater(allowBalanceRetry: false);
        }
        return;
      }
      _toast(qzxyBathThrowableMessage(error));
    }
  }

  Future<void> _resendOpen() async {
    await _runAction(_service.resendOpen, successMessage: '开阀指令已送达，正在出水');
  }

  Future<void> _stopWater() async {
    if (_service.snapshot.busy) return;
    try {
      final report = await _service.stopWater();
      if (!mounted || _service.snapshot.session == null) return;
      if (!report.uploaded) {
        AppFeedback.toast(
          context,
          '结算未完成：${report.uploadError ?? '请重试'}。设备记录已保留，可再点「结束用水」重试',
        );
        return;
      }
      final money = report.consumeYuan == null
          ? ''
          : '，本次消费 ${_formatYuan(report.consumeYuan!)}';
      if (!report.cleared) {
        AppFeedback.toast(
          context,
          '已提交结算$money，但设备记录未清除：${report.clearDetail}',
        );
      } else {
        AppFeedback.toast(context, '已结束用水$money');
      }
    } catch (error) {
      if (!mounted) return;
      _toast(qzxyBathThrowableMessage(error));
    }
  }

  Future<void> _clearDeviceRecord() async {
    if (_service.snapshot.busy) return;
    final confirmed = await AppFeedback.confirm(
      context,
      title: '清除设备记录？',
      message: '只会清掉水表上遗留的未结算记录，不会退回已经扣除的费用。仅当确认这条记录无法结算（例如上一位用户遗留）时再操作。',
      confirmLabel: '清除记录',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await _runAction(
      _service.clearDeviceRecord,
      successMessage: '设备记录已清除，可以重新开始用水',
    );
  }

  String _formatYuan(double value) => '¥${value.toStringAsFixed(2)}';

  // ── 界面构建 ──

  @override
  Widget build(BuildContext context) {
    final snapshot = _service.snapshot;
    return Scaffold(
      appBar: AppAppBar(
        title: const Text('洗澡'),
        actions: [
          if (!snapshot.initializing && snapshot.isLoggedIn)
            AppPopupMenuButton<_QzxyBathMenuAction>(
              tooltip: '更多操作',
              icon: const Icon(Icons.more_vert),
              onSelected: (action) {
                switch (action) {
                  case _QzxyBathMenuAction.refresh:
                    unawaited(_refresh());
                  case _QzxyBathMenuAction.unbind:
                    unawaited(_unbind());
                  case _QzxyBathMenuAction.logout:
                    unawaited(_logout());
                }
              },
              itemBuilder: (context) => [
                const PopupMenuItem(
                  value: _QzxyBathMenuAction.refresh,
                  child: Text('刷新'),
                ),
                if (snapshot.device != null)
                  const PopupMenuItem(
                    value: _QzxyBathMenuAction.unbind,
                    child: Text('解绑当前水表'),
                  ),
                const PopupMenuItem(
                  value: _QzxyBathMenuAction.logout,
                  child: Text('退出登录'),
                ),
              ],
            ),
        ],
      ),
      body: snapshot.initializing
          ? const Center(child: CircularProgressIndicator())
          : !snapshot.isLoggedIn
          ? _buildLogin(context, snapshot)
          : snapshot.device == null
          ? _buildNoDevice(context, snapshot)
          : _buildBound(context, snapshot),
    );
  }

  Widget _buildLogin(BuildContext context, QzxyBathSnapshot snapshot) {
    final text = context.appText;
    final cs = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.listGutter,
        AppSpacing.lg,
        AppSpacing.listGutter,
        AppSpacing.xxl,
      ),
      children: [
        if (snapshot.sessionExpired)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            child: AppBanner(
              message: '登录已过期，请重新登录趣智校园账号',
              icon: Icons.lock_clock_outlined,
              tone: AppBannerTone.error,
            ),
          ),
        Text('登录趣智校园', style: text.rowTitleStrong),
        const SizedBox(height: 6),
        Text(
          '使用学校趣智校园账号登录，查询宿舍热水余额，并在手机靠近水表时开关水。本页仅支持趣智校园蓝牙热水器；饮水机或其他宿舍洗澡程序不在这里操作。',
          style: text.secondary,
        ),
        const SizedBox(height: AppSpacing.lg),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(
              value: false,
              label: Text('密码登录'),
              icon: Icon(Icons.password_outlined),
            ),
            ButtonSegment(
              value: true,
              label: Text('验证码登录'),
              icon: Icon(Icons.sms_outlined),
            ),
          ],
          selected: {_smsMode},
          onSelectionChanged: snapshot.busy
              ? null
              : (selection) => setState(() => _smsMode = selection.first),
        ),
        const SizedBox(height: AppSpacing.lg),
        TextField(
          controller: _phoneController,
          enabled: !snapshot.busy,
          keyboardType: TextInputType.phone,
          maxLength: 11,
          autofillHints: const [AutofillHints.telephoneNumber],
          decoration: const InputDecoration(
            labelText: '手机号',
            hintText: '趣智校园绑定的手机号',
            prefixIcon: Icon(Icons.phone_android_outlined),
            counterText: '',
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        if (!_smsMode)
          TextField(
            controller: _passwordController,
            enabled: !snapshot.busy,
            obscureText: true,
            autofillHints: const [AutofillHints.password],
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => unawaited(_login()),
            decoration: const InputDecoration(
              labelText: '密码',
              hintText: '趣智校园登录密码',
              prefixIcon: Icon(Icons.lock_outline_rounded),
            ),
          )
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: _smsController,
                  enabled: !snapshot.busy,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => unawaited(_login()),
                  decoration: const InputDecoration(
                    labelText: '验证码',
                    hintText: '短信验证码',
                    prefixIcon: Icon(Icons.sms_outlined),
                    counterText: '',
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              SizedBox(
                height: 56,
                child: FilledButton.tonal(
                  onPressed: snapshot.busy || _sendingSms || _smsCountdown > 0
                      ? null
                      : _sendSmsCode,
                  child: Text(
                    _smsCountdown > 0
                        ? '${_smsCountdown}s'
                        : (_sendingSms ? '发送中' : '获取验证码'),
                  ),
                ),
              ),
            ],
          ),
        const SizedBox(height: AppSpacing.xl),
        SizedBox(
          height: 48,
          child: FilledButton(
            onPressed: snapshot.busy ? null : _login,
            child: snapshot.busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(_smsMode ? '验证码登录' : '登录'),
          ),
        ),
        const SizedBox(height: AppSpacing.xl),
        _InfoNote(
          items: [
            (
              Icons.warning_amber_rounded,
              '登录态与官方互斥：在这里登录后，官方趣智校园 App 或微信小程序可能被挤下线；重新登录官方后，这里也需要重新登录。',
            ),
            (Icons.lock_outline_rounded, '本机只保存登录态，不保存密码；退出登录会一并清除登录态和绑定水表。'),
            (Icons.info_outline_rounded, '本页使用非官方协议实现；若学校或趣智校园升级接口，可能暂时不可用。'),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          '如需充值，请前往官方趣智校园 App 或微信小程序。',
          style: text.meta.copyWith(color: cs.onSurfaceVariant),
        ),
      ],
    );
  }

  Widget _buildNoDevice(BuildContext context, QzxyBathSnapshot snapshot) {
    final text = context.appText;
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.listGutter,
        AppSpacing.lg,
        AppSpacing.listGutter,
        AppSpacing.xxl,
      ),
      children: [
        DetailReadout(
          label: '热水余额',
          valueText: snapshot.balance?.text ?? '--',
          unit: '元',
          muted: snapshot.balance == null,
        ),
        RefreshStatusLine(
          updatedAt: snapshot.updatedAt,
          refreshing: snapshot.refreshing,
          failed: snapshot.balanceError != null,
          failureMessage: snapshot.balanceError,
          onRefresh: snapshot.busy ? null : _refresh,
        ),
        if (snapshot.balanceError != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: AppBanner(
              message: '余额刷新失败：${snapshot.balanceError}',
              icon: Icons.error_outline_rounded,
              tone: AppBannerTone.error,
              actionLabel: '重试',
              onAction: snapshot.busy ? null : _refresh,
            ),
          ),
        const SizedBox(height: AppSpacing.lg),
        AppEmptyView(
          title: '还没有绑定宿舍热水器',
          message: '扫描水表上的二维码绑定，或走到水表旁搜索附近设备；首次绑定后会记住这台水表。',
          icon: Icons.shower_outlined,
          actionLabel: '扫码绑定',
          onAction: snapshot.busy ? null : _bindQr,
        ),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            FilledButton.tonalIcon(
              onPressed: snapshot.busy ? null : _openNearbySheet,
              icon: const Icon(Icons.bluetooth_searching_rounded),
              label: const Text('搜索附近水表'),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xl),
        _InfoNote(
          items: const [
            (
              Icons.wifi_tethering_rounded,
              '水表通过低功耗蓝牙连接，开始或结束用水时请保持手机靠近水表并打开蓝牙。',
            ),
            (
              Icons.info_outline_rounded,
              '仅支持趣智校园覆盖的宿舍热水器；找不到设备时，可先打开官方趣智校园小程序确认水表编号，再用「搜索附近水表」绑定。饮水机或其他洗澡程序请使用各自官方入口。',
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Center(
          child: TextButton(
            onPressed: snapshot.busy ? null : _showManualInput,
            child: Text('手动输入水表编号', style: text.meta),
          ),
        ),
      ],
    );
  }

  Widget _buildBound(BuildContext context, QzxyBathSnapshot snapshot) {
    final text = context.appText;
    final device = snapshot.device!;
    final info = device.info;
    final bleState = snapshot.bleState;
    final state3 =
        !snapshot.inUse &&
        bleState?.deviceState ==
            QzxyBathDeviceProtocol.stateFinishedUncollected;
    final actions = <DetailAction>[];
    if (snapshot.hasPendingOpen) {
      actions.add(
        DetailAction(
          icon: Icons.send_rounded,
          title: '重发开阀数据',
          subtitle: '服务端已预扣',
          primary: true,
          onTap: snapshot.busy ? () {} : _resendOpen,
        ),
      );
      actions.add(
        DetailAction(
          icon: Icons.refresh_rounded,
          title: '刷新余额',
          subtitle: '查看最新余额',
          onTap: snapshot.busy ? () {} : _refresh,
        ),
      );
    } else if (snapshot.inUse) {
      actions.add(
        DetailAction(
          icon: Icons.stop_circle_outlined,
          title: '结束用水',
          subtitle: '停水并结算',
          primary: true,
          onTap: snapshot.busy ? () {} : _stopWater,
        ),
      );
      actions.add(
        DetailAction(
          icon: Icons.refresh_rounded,
          title: '刷新状态',
          subtitle: '核对用水状态',
          onTap: snapshot.busy ? () {} : _refresh,
        ),
      );
    } else {
      actions.add(
        DetailAction(
          icon: Icons.water_drop_outlined,
          title: '开始用水',
          subtitle: '先预扣，按量结算',
          primary: true,
          onTap: snapshot.busy ? () {} : _startWater,
        ),
      );
      actions.add(
        DetailAction(
          icon: Icons.swap_horiz_rounded,
          title: '更换设备',
          subtitle: '扫码 / 附近搜索',
          onTap: snapshot.busy ? () {} : _showDeviceOptions,
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.listGutter,
        AppSpacing.md,
        AppSpacing.listGutter,
        AppSpacing.xxl,
      ),
      children: [
        DetailReadout(
          label: '热水余额',
          valueText: snapshot.balance?.text ?? '--',
          unit: '元',
          muted: snapshot.balance == null,
        ),
        RefreshStatusLine(
          updatedAt: snapshot.updatedAt,
          refreshing: snapshot.refreshing,
          failed: snapshot.balanceError != null,
          failureMessage: snapshot.balanceError,
          onRefresh: snapshot.busy ? null : _refresh,
        ),
        if (snapshot.balanceError != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: AppBanner(
              message: '余额刷新失败：${snapshot.balanceError}',
              icon: Icons.error_outline_rounded,
              tone: AppBannerTone.error,
              actionLabel: '重试',
              onAction: snapshot.busy ? null : _refresh,
            ),
          ),
        const SizedBox(height: AppSpacing.lg),
        AppTileSurface(
          blurred: false,
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.secondaryContainer,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.shower_outlined,
                  size: 22,
                  color: Theme.of(context).colorScheme.onSecondaryContainer,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(device.name, style: text.rowTitleStrong),
                    if (info?.locationText != null) ...[
                      const SizedBox(height: 2),
                      Text(info!.locationText!, style: text.secondary),
                    ] else ...[
                      const SizedBox(height: 2),
                      Text(device.macAddress, style: text.secondary),
                    ],
                    if (info?.deviceDesc?.isNotEmpty == true) ...[
                      const SizedBox(height: 4),
                      Text(
                        info!.deviceDesc!,
                        style: text.meta,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              TextButton(
                onPressed: snapshot.busy ? null : _showDeviceOptions,
                child: const Text('更换'),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        _StatusTile(snapshot: snapshot),
        if (snapshot.bleError != null && !snapshot.busy && !snapshot.refreshing)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: AppBanner(
              message: '热水器连接提示：${snapshot.bleError}',
              icon: Icons.bluetooth_disabled_rounded,
              actionLabel: '重连',
              onAction: _refresh,
            ),
          ),
        if (state3)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: AppBanner(
              message:
                  '这台热水器上有未结算的消费记录（可能是上一位同学遗留的）。'
                  '可以点「结束用水」尝试结算并清除；若确认无法结算，再使用下方「清除设备记录」。',
              icon: Icons.info_outline_rounded,
            ),
          ),
        const SizedBox(height: AppSpacing.lg),
        DetailActionGrid(actions: actions),
        if (state3 && !snapshot.busy)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _clearDeviceRecord,
                icon: const Icon(Icons.delete_sweep_outlined),
                label: const Text('清除设备记录'),
              ),
            ),
          ),
        if (snapshot.lastConsumeYuan != null && !snapshot.inUse)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Text(
              '上次用水结算：${_formatYuan(snapshot.lastConsumeYuan!)}',
              style: text.meta,
            ),
          ),
        const SizedBox(height: AppSpacing.xl),
        _InfoNote(
          items: const [
            (
              Icons.timer_outlined,
              '按实际用水量计费：开始用水时先预扣费用，结束用水后按实际用量结算，多余预扣一般原路退回。',
            ),
            (
              Icons.bluetooth_rounded,
              '开关水需要低功耗蓝牙直连水表；结束用水时请保持手机靠近水表，等结算完成后再离开。',
            ),
            (
              Icons.warning_amber_rounded,
              '本页仅适用于趣智校园蓝牙热水器，登录态与微信小程序/官方 App 互斥；其他宿舍若使用不同的洗澡或饮水程序，请使用对应官方入口。接口升级时本页可能暂时不可用，充值请前往官方渠道。',
            ),
          ],
        ),
      ],
    );
  }
}

enum _DeviceOption { qr, nearby, unbind }

class _StatusTile extends StatelessWidget {
  const _StatusTile({required this.snapshot});

  final QzxyBathSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = context.appText;
    final busy = snapshot.busy;
    final progressTitle = snapshot.progressTitle;
    final String label;
    final String hint;
    final IconData icon;
    Color color = cs.primary;

    if (busy && progressTitle != null) {
      label = progressTitle;
      hint = snapshot.progressHint ?? '请保持手机靠近水表';
      icon = Icons.bluetooth_connected_rounded;
    } else if (snapshot.inUse) {
      label = '用水中';
      hint = '结束用水时点下方「结束用水」，停水并结算';
      icon = Icons.water_drop_rounded;
      color = cs.primary;
    } else if (snapshot.bleState != null) {
      final state = snapshot.bleState!.deviceState;
      switch (state) {
        case QzxyBathDeviceProtocol.stateIdle:
          label = '设备空闲';
          hint = '可以开始用水；开始前会再确认一次设备状态';
          icon = Icons.check_circle_outline_rounded;
          color = cs.primary;
        case QzxyBathDeviceProtocol.stateFinishedUncollected:
          label = '有待结算的消费记录';
          hint = '可点「结束用水」结算并清除，或使用「清除设备记录」';
          icon = Icons.receipt_long_outlined;
          color = cs.error;
        case QzxyBathDeviceProtocol.stateInOrder:
        case QzxyBathDeviceProtocol.stateCardConsuming:
          label = '设备正在使用中';
          hint = '有人正在用水或刷卡，请稍后再试';
          icon = Icons.hourglass_bottom_rounded;
          color = cs.tertiary;
        case QzxyBathDeviceProtocol.stateSettling:
          label = '设备结算中';
          hint = '正在写入消费记录，通常几秒后再试';
          icon = Icons.hourglass_top_rounded;
          color = cs.tertiary;
        default:
          label = QzxyBathDeviceProtocol.stateText(state);
          hint = '设备返回了未预期的状态，可稍后刷新重试';
          icon = Icons.help_outline_rounded;
          color = cs.onSurfaceVariant;
      }
    } else if (snapshot.refreshing) {
      label = '正在读取热水器状态…';
      hint = '首次连接需要几秒，请保持手机靠近水表';
      icon = Icons.bluetooth_searching_rounded;
      color = cs.onSurfaceVariant;
    } else if (snapshot.bleError != null) {
      label = '未连接热水器';
      hint = snapshot.bleError!;
      icon = Icons.bluetooth_disabled_rounded;
      color = cs.error;
    } else {
      label = '状态未知';
      hint = '点上方刷新图标读取设备状态';
      icon = Icons.help_outline_rounded;
      color = cs.onSurfaceVariant;
    }

    return AppTileSurface(
      blurred: false,
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          if (busy && progressTitle != null)
            SizedBox(
              width: 32,
              height: 32,
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: CircularProgressIndicator(strokeWidth: 2, color: color),
              ),
            )
          else
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 18, color: color),
            ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: text.rowTitleStrong),
                const SizedBox(height: 2),
                Text(hint, style: text.secondary),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoNote extends StatelessWidget {
  const _InfoNote({required this.items});

  final List<(IconData, String)> items;

  @override
  Widget build(BuildContext context) {
    final text = context.appText;
    final cs = Theme.of(context).colorScheme;
    return AppTileSurface(
      blurred: false,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    items[i].$1,
                    size: 16,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(items[i].$2, style: text.secondary)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
