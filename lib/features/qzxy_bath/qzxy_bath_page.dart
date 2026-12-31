import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/app_typography.dart';
import '../../shared/widgets/glass_top_bar.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_feedback.dart';

import 'package:prism_ui/campus.dart';

import '../../shared/widgets/app_tile_surface.dart';
import '../../shared/widgets/detail_readout.dart';
import '../../shared/widgets/plain_list.dart';
import '../../shared/widgets/qr_scanner_page.dart';
import '../../shared/widgets/refresh_status_line.dart';
import 'qzxy_bath_api.dart';
import 'qzxy_bath_bills_page.dart';
import 'qzxy_bath_ble.dart';
import 'qzxy_bath_feedback_page.dart';
import 'qzxy_bath_help_page.dart';
import 'qzxy_bath_nearby_sheet.dart';
import 'qzxy_bath_protocol.dart';
import 'qzxy_bath_service.dart';

enum _QzxyBathMenuAction { unbind, logout }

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

class _QzxyBathPageState extends State<QzxyBathPage>
    with WidgetsBindingObserver {
  late final QzxyBathService _service;
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _smsController = TextEditingController();
  bool _smsMode = false;
  bool _sendingSms = false;
  int _smsCountdown = 0;
  Timer? _countdownTimer;
  bool _appInBackground = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _service = widget.service ?? QzxyBathService.instance;
    _service.handlePageOpened();
    _service.addListener(_onServiceChanged);
    unawaited(_bootstrap());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        if (_appInBackground) return;
        _appInBackground = true;
        unawaited(_service.handlePageClosed());
        break;
      case AppLifecycleState.resumed:
        if (!_appInBackground) return;
        _appInBackground = false;
        _service.handlePageOpened();
        if (_service.snapshot.session != null) {
          unawaited(_service.refreshAfterResume());
        }
        break;
      case AppLifecycleState.inactive:
        break;
    }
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
    WidgetsBinding.instance.removeObserver(this);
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
      final info = await _service.bindByMac(
        rawMac,
        confirm: (info) async =>
            mounted && await confirmBathMeter(context, info),
      );
      if (!mounted || info == null) return;
      _toast('已绑定「${bathDeviceLabel(info.title)}」');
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
    _toast('已绑定「${bathDeviceLabel(info.title)}」');
    unawaited(_service.refresh());
  }

  Future<void> _showDeviceOptions() async {
    if (_service.snapshot.busy) return;
    if (_service.snapshot.inUse) {
      _toast('正在用水，请先结束用水再更换设备');
      return;
    }
    final device = _service.snapshot.device;
    final action = await AppFeedback.sheet<_DeviceOption>(
      context,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.roomy,
            0,
            AppSpacing.roomy,
            AppSpacing.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('更换热水器', style: sheetContext.appText.rowTitleStrong),
              if (device != null)
                _CollapsibleDeviceDetails(
                  title: '设备详情',
                  children: [
                    if (device.info?.deviceId case final String id)
                      SelectableText('设备 ID  $id'),
                    SelectableText(device.macAddress),
                  ],
                ),
              const SizedBox(height: AppSpacing.md),
              PlainListGroup(
                children: [
                  PlainListRow(
                    title: '扫描水表二维码',
                    onTap: () =>
                        Navigator.of(sheetContext).pop(_DeviceOption.qr),
                  ),
                  PlainListRow(
                    title: '搜索附近水表',
                    onTap: () =>
                        Navigator.of(sheetContext).pop(_DeviceOption.nearby),
                  ),
                  PlainListRow(
                    title: '解绑当前水表',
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

  Future<void> _openBills() async {
    if (_service.snapshot.busy) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => QzxyBathBillsPage(service: _service)),
    );
  }

  Future<void> _openFeedback() async {
    if (_service.snapshot.busy) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => QzxyBathFeedbackPage(service: _service),
      ),
    );
  }

  Future<void> _openHelp() async {
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => const QzxyBathHelpPage()));
  }

  Widget _buildMoreSection(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return PlainListGroup(
      children: [
        PlainListRow(
          leading: Icon(Icons.receipt_long_outlined, color: cs.primary),
          title: '历史账单',
          onTap: () => unawaited(_openBills()),
        ),
        PlainListRow(
          leading: Icon(Icons.build_circle_outlined, color: cs.secondary),
          title: '问题反馈与故障报修',
          onTap: () => unawaited(_openFeedback()),
        ),
        PlainListRow(
          leading: Icon(Icons.help_outline_rounded, color: cs.tertiary),
          title: '搜索不到设备怎么办？',
          onTap: () => unawaited(_openHelp()),
        ),
      ],
    );
  }

  Future<void> _showManualInput() async {
    if (_service.snapshot.busy) return;
    // 控制器归弹层 State 所有：SpringRoute 的 Future 在 pop 时即完成，而退场动画
    // 期间输入框仍在 Overlay 内挂载，不能在 await 后立即 dispose 外部控制器。
    final raw = await AppFeedback.sheet<String>(
      context,
      scrollControlled: true,
      builder: (_) => const _ManualMeterInputSheet(),
    );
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
    if (!_service.readyToStart) return;
    final device = _service.snapshot.device!;
    final confirmed = await AppFeedback.confirm(
      context,
      title: '开始用水？',
      message:
          '${bathDeviceLabel(device.name)}（${macSuffix(device.macAddress)}）\n先预扣，结束后按实际用量结算。',
      confirmLabel: '开始用水',
    );
    if (!confirmed || !mounted) return;
    if (!_service.readyToStart ||
        _service.snapshot.device?.macAddress != device.macAddress) {
      _toast('水表连接已变化，请重新确认');
      return;
    }
    await _attemptStartWater(allowBalanceRetry: true);
  }

  Future<void> _startWithPendingRecord() async {
    final before = _service.snapshot;
    if (before.busy || before.refreshing) return;
    // 空闲刷新后会主动释放 BLE 避免长期占用水表；确认仍处状态 3 后，
    // startWater -> flow.open 会在同一互斥队列内按需重连并结算旧记录。
    if (before.bleState?.deviceState !=
        QzxyBathDeviceProtocol.stateFinishedUncollected) {
      _toast('水表状态已变化，请先刷新状态后重试');
      return;
    }
    final confirmed = await AppFeedback.confirm(
      context,
      title: '处理旧记录并开始用水？',
      message: '水表上留着一条未结算记录。会先把它上传结算并清除——服务端按记录归属处理，不会把别人的消费记到你的账户——随后按正常流程预扣费用并开始新的用水。',
      confirmLabel: '处理并开始',
    );
    if (!mounted || !confirmed) return;
    final current = _service.snapshot;
    if (current.device?.macAddress != before.device?.macAddress ||
        current.bleState?.deviceState !=
            QzxyBathDeviceProtocol.stateFinishedUncollected ||
        current.inUse ||
        current.busy ||
        current.refreshing) {
      _toast('水表状态已变化，请刷新后重试');
      return;
    }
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

  Future<void> _reviewSettlement() async {
    final before = _service.snapshot;
    if (before.busy || before.refreshing) return;
    final confirmed = await AppFeedback.confirm(
      context,
      title: '确认是你的用水记录？',
      message: '水表有一笔待结算记录。请先在趣智校园核对订单。确认后会提交结算。',
      confirmLabel: '确认结算',
    );
    if (!mounted || !confirmed) return;
    final current = _service.snapshot;
    if (!identical(current.device, before.device) ||
        !identical(current.bleState, before.bleState) ||
        current.busy ||
        current.refreshing) {
      _toast('水表状态已变化，请刷新后核对');
      return;
    }
    await _stopWater();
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
      final money = report.foreignRecord
          ? ''
          : report.consumeYuan == null
          ? ''
          : '，本次消费 ${_formatYuan(report.consumeYuan!)}';
      final doneLabel = report.foreignRecord ? '已结算上一条未结算记录' : '已结束用水';
      if (!report.cleared) {
        AppFeedback.toast(
          context,
          '${report.foreignRecord ? '已提交上一条记录结算' : '已提交结算'}$money，但设备记录未清除：${report.clearDetail}',
        );
      } else {
        AppFeedback.toast(context, '$doneLabel$money');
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
      appBar: GlassTopBar(
        title: const Text('洗澡'),
        actions: [
          if (!snapshot.initializing && snapshot.isLoggedIn)
            Builder(
              builder: (anchor) => CampusGlassIconButton(
                label: '更多操作',
                icon: Icons.more_vert,
                onPressed: () async {
                  final action = await showCampusGlassMenu<_QzxyBathMenuAction>(
                    anchor,
                    expressive: true,
                    items: {
                      if (!snapshot.needsMeter)
                        _QzxyBathMenuAction.unbind: '解绑当前水表',
                      _QzxyBathMenuAction.logout: '退出登录',
                    },
                  );
                  if (!mounted || action == null) return;
                  switch (action) {
                    case _QzxyBathMenuAction.unbind:
                      unawaited(_unbind());
                    case _QzxyBathMenuAction.logout:
                      unawaited(_logout());
                  }
                },
              ),
            ),
        ],
      ),
      body: snapshot.initializing
          ? const Center(child: CampusSpinner())
          : !snapshot.isLoggedIn
          ? _buildLogin(context, snapshot)
          : RefreshIndicator(
              onRefresh: _refresh,
              child: snapshot.needsMeter
                  ? _buildNoDevice(context, snapshot)
                  : _buildBound(context, snapshot),
            ),
    );
  }

  Widget _buildLogin(BuildContext context, QzxyBathSnapshot snapshot) {
    final text = context.appText;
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
        const SizedBox(height: AppSpacing.lg),
        IgnorePointer(
          ignoring: snapshot.busy,
          child: CampusGlassSegmentedControl<bool>(
            items: const {false: '密码登录', true: '验证码登录'},
            value: _smsMode,
            onChanged: (sms) {
              if (!snapshot.busy) setState(() => _smsMode = sms);
            },
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        CampusTextField(
          controller: _phoneController,
          enabled: !snapshot.busy,
          keyboardType: TextInputType.phone,
          maxLength: 11,
          autofillHints: const [AutofillHints.telephoneNumber],
          hint: '趣智校园绑定的手机号',
          prefixIcon: const Icon(Icons.phone_android_outlined),
        ),
        const SizedBox(height: AppSpacing.md),
        if (!_smsMode)
          CampusPasswordField(
            controller: _passwordController,
            enabled: !snapshot.busy,
            autofillHints: const [AutofillHints.password],
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => unawaited(_login()),
            hint: '趣智校园登录密码',
          )
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: CampusTextField(
                  controller: _smsController,
                  enabled: !snapshot.busy,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => unawaited(_login()),
                  hint: '短信验证码',
                  prefixIcon: const Icon(Icons.sms_outlined),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              SizedBox(
                height: 48,
                child: CampusButton(
                  variant: CampusButtonVariant.secondary,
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
          width: double.infinity,
          height: 48,
          child: CampusButton(
            onPressed: snapshot.busy ? null : _login,
            child: snapshot.busy
                ? CampusSpinner(
                    size: 18,
                    color: Theme.of(context).colorScheme.onPrimary,
                  )
                : Text(_smsMode ? '验证码登录' : '登录'),
          ),
        ),
      ],
    );
  }

  Widget _buildNoDevice(BuildContext context, QzxyBathSnapshot snapshot) {
    final text = context.appText;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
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
        Row(
          children: [
            Icon(
              Icons.shower_outlined,
              size: 22,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                snapshot.device == null ? '还没有绑定宿舍热水器' : '已绑定项目，待选择水表',
                style: text.rowTitleStrong,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        DetailActionGrid(
          actions: [
            DetailAction(
              icon: Icons.bluetooth_searching_rounded,
              title: '搜索水表',
              primary: true,
              onTap: snapshot.busy ? () {} : _openNearbySheet,
            ),
            DetailAction(
              icon: Icons.qr_code_scanner_rounded,
              title: '扫码绑定',
              onTap: snapshot.busy ? () {} : _bindQr,
            ),
            DetailAction(
              icon: Icons.pin_outlined,
              title: '手动输入',
              onTap: snapshot.busy ? () {} : _showManualInput,
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xxl),
        _buildMoreSection(context),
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
    // 别人正在放水时只允许刷新；状态 3 的旧记录则按官方口径给「结算旧记录并用水」。
    final blockedInUse = snapshot.inUse && !snapshot.matchesMeterAccount;
    if (blockedInUse) {
      actions.add(
        DetailAction(
          icon: Icons.refresh_rounded,
          title: '刷新状态',
          onTap: snapshot.busy ? () {} : _refresh,
        ),
      );
    } else if (snapshot.hasPendingOpen) {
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
          onTap: snapshot.busy ? () {} : _refresh,
        ),
      );
    } else if (snapshot.inUse || state3) {
      final ownPending = state3 && snapshot.matchesMeterAccount;
      actions.add(
        DetailAction(
          icon: state3
              ? Icons.receipt_long_outlined
              : Icons.stop_circle_outlined,
          title: state3 ? (ownPending ? '核对结算' : '结算旧记录并用水') : '结束用水',
          primary: true,
          onTap: snapshot.busy
              ? () {}
              : state3
              ? (ownPending ? _reviewSettlement : _startWithPendingRecord)
              : _stopWater,
        ),
      );
      actions.add(
        DetailAction(
          icon: Icons.refresh_rounded,
          title: '刷新状态',
          onTap: snapshot.busy ? () {} : _refresh,
        ),
      );
    } else {
      final ready = _service.readyToStart;
      final checking = snapshot.refreshing || snapshot.busy;
      final hasFreshState =
          snapshot.bleState != null && snapshot.bleError == null;
      actions.add(
        DetailAction(
          icon: ready
              ? Icons.water_drop_outlined
              : Icons.bluetooth_searching_rounded,
          title: ready
              ? '开始用水'
              : checking
              ? '正在连接…'
              : hasFreshState
              ? '刷新状态'
              : '连接水表',
          primary: true,
          onTap: checking
              ? () {}
              : ready
              ? _startWater
              : _refresh,
        ),
      );
      actions.add(
        DetailAction(
          icon: Icons.swap_horiz_rounded,
          title: '更换设备',
          onTap: snapshot.busy ? () {} : _showDeviceOptions,
        ),
      );
    }

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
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
        _StatusTile(snapshot: snapshot),
        const SizedBox(height: AppSpacing.md),
        DetailActionGrid(actions: actions),
        if (state3 && snapshot.matchesMeterAccount && !snapshot.busy)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Align(
              alignment: Alignment.centerLeft,
              child: CampusButton.icon(
                variant: CampusButtonVariant.secondary,
                onPressed: _clearDeviceRecord,
                icon: const Icon(Icons.delete_sweep_outlined, size: 18),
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
        const SizedBox(height: AppSpacing.lg),
        _BathRow(
          icon: Icons.shower_outlined,
          color: Theme.of(context).colorScheme.primary,
          title: bathDeviceLabel(device.name),
          detail: switch (info?.locationText) {
            final String location when !device.name.contains(location) =>
              '已绑定：${bathDeviceLabel(location)}',
            _ => '已绑定：${macSuffix(device.macAddress)}',
          },
          action: CampusButton(
            variant: CampusButtonVariant.secondary,
            onPressed: snapshot.busy ? null : _showDeviceOptions,
            child: const Text('更换'),
          ),
        ),
        if (info != null) ...[
          const SizedBox(height: AppSpacing.md),
          _DeviceDetailCard(info: info),
        ],
        const SizedBox(height: AppSpacing.lg),
        _buildMoreSection(context),
      ],
    );
  }
}

/// 设备登记信息中的运营商、可用时段与计费方式；服务端缺失时用本校抄录值。
class _DeviceDetailCard extends StatelessWidget {
  const _DeviceDetailCard({required this.info});

  final QzxyBathDeviceInfo info;

  @override
  Widget build(BuildContext context) {
    final text = context.appText;
    final rows = <(String, String)>[
      ('运营商家', info.displayOperatorName),
      ('可使用时间段', info.displayAvailableTimeText),
      ('计费方式', info.displayBillingModeText),
    ];
    return AppTileSurface(
      blurred: false,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.xs,
      ),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(rows[i].$1, style: text.meta),
                  const SizedBox(height: 2),
                  Text(rows[i].$2, style: text.body),
                ],
              ),
            ),
          ],
        ],
      ),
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
    final busy = snapshot.busy;
    final failure = !busy && !snapshot.refreshing ? snapshot.bleError : null;
    final progressTitle = snapshot.progressTitle;
    final String label;
    String? hint;
    final IconData icon;
    Color color = cs.primary;

    if (busy && progressTitle != null) {
      label = progressTitle;
      hint = snapshot.progressHint ?? '请保持手机靠近水表';
      icon = Icons.bluetooth_connected_rounded;
    } else if (snapshot.inUse) {
      label = snapshot.matchesMeterAccount ? '用水中' : '设备正在使用中';
      hint = snapshot.matchesMeterAccount ? '保持蓝牙连接中，结束用水后释放' : '未核实用水账号';
      icon = Icons.water_drop_rounded;
      color = cs.primary;
    } else if (failure != null) {
      label = snapshot.bleState != null ? '未读到水表状态' : '未连接热水器';
      icon = Icons.bluetooth_disabled_rounded;
      color = cs.error;
    } else if (!snapshot.refreshing && snapshot.bleState != null) {
      final state = snapshot.bleState!.deviceState;
      switch (state) {
        case QzxyBathDeviceProtocol.stateIdle:
          label = '设备空闲';
          hint = '蓝牙已释放，用时再连';
          icon = Icons.check_circle_outline_rounded;
          color = cs.primary;
        case QzxyBathDeviceProtocol.stateFinishedUncollected:
          label = '有待结算的消费记录';
          hint = snapshot.matchesMeterAccount
              ? '水表账号匹配，账单待核对'
              : '上一位使用者的记录，结算后可继续用水';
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
          hint = '稍后重试';
          icon = Icons.help_outline_rounded;
          color = cs.onSurfaceVariant;
      }
    } else if (snapshot.refreshing) {
      label = '正在读取热水器状态…';
      hint = '请靠近水表';
      icon = Icons.bluetooth_searching_rounded;
      color = cs.onSurfaceVariant;
    } else {
      label = snapshot.bleState != null ? '未读到水表状态' : '未连接热水器';
      icon = Icons.help_outline_rounded;
      color = cs.onSurfaceVariant;
    }

    return _BathRow(
      icon: icon,
      color: color,
      title: label,
      detail: failure == null ? hint : bathConnectionMessage(failure),
      loading: busy && progressTitle != null,
    );
  }
}

class _BathRow extends StatelessWidget {
  const _BathRow({
    required this.icon,
    required this.color,
    required this.title,
    this.detail,
    this.action,
    this.loading = false,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String? detail;
  final Widget? action;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final text = context.appText;
    return AppTileSurface(
      blurred: false,
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: color.withValues(alpha: .12),
              shape: BoxShape.circle,
            ),
            child: loading
                ? CampusSpinner(size: 20, color: color)
                : Icon(icon, size: 22, color: color),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: text.rowTitleStrong),
                if (detail case final String value) ...[
                  const SizedBox(height: AppSpacing.xxs),
                  Text(value, style: text.secondary),
                ],
              ],
            ),
          ),
          if (action != null) ...[
            const SizedBox(width: AppSpacing.xs),
            action!,
          ],
        ],
      ),
    );
  }
}

class _CollapsibleDeviceDetails extends StatefulWidget {
  const _CollapsibleDeviceDetails({
    required this.title,
    required this.children,
  });

  final String title;
  final List<Widget> children;

  @override
  State<_CollapsibleDeviceDetails> createState() =>
      _CollapsibleDeviceDetailsState();
}

class _CollapsibleDeviceDetailsState extends State<_CollapsibleDeviceDetails> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = context.appText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          onTap: () => setState(() => _expanded = !_expanded),
          borderRadius: BorderRadius.circular(AppRadius.control),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
            child: Row(
              children: [
                Expanded(child: Text(widget.title, style: text.rowTitle)),
                AnimatedRotation(
                  turns: _expanded ? 0.5 : 0,
                  duration: const Duration(milliseconds: 180),
                  child: Icon(
                    Icons.expand_more_rounded,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_expanded)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: widget.children,
            ),
          ),
      ],
    );
  }
}

/// 手动输入水表编号弹层：控制器生命周期跟随弹层 State，退场动画结束卸载后再销毁。
class _ManualMeterInputSheet extends StatefulWidget {
  const _ManualMeterInputSheet();

  @override
  State<_ManualMeterInputSheet> createState() => _ManualMeterInputSheetState();
}

class _ManualMeterInputSheetState extends State<_ManualMeterInputSheet> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.roomy,
        0,
        AppSpacing.roomy,
        AppSpacing.lg + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('手动输入水表编号', style: context.appText.rowTitleStrong),
          const SizedBox(height: AppSpacing.md),
          CampusTextField(
            controller: _controller,
            autofocus: true,
            textCapitalization: TextCapitalization.characters,
            hint: '12 位水表编号',
            prefixIcon: const Icon(Icons.tag_rounded),
            onSubmitted: (value) => Navigator.of(context).pop(value.trim()),
          ),
          const SizedBox(height: AppSpacing.md),
          SizedBox(
            width: double.infinity,
            child: CampusButton(
              onPressed: () =>
                  Navigator.of(context).pop(_controller.text.trim()),
              child: const Text('查询并绑定'),
            ),
          ),
        ],
      ),
    );
  }
}
