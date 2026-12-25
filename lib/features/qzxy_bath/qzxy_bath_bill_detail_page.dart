import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/campus.dart';

import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/app_typography.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/app_tile_surface.dart';
import '../../shared/widgets/glass_top_bar.dart';
import '../../shared/widgets/refresh_status_line.dart';
import 'qzxy_bath_api.dart';
import 'qzxy_bath_bills.dart';
import 'qzxy_bath_service.dart';

/// 单笔账单详情：金额、订单号、使用/完成时间、预扣与钱包支付明细，以及申诉入口。
class QzxyBathBillDetailPage extends StatefulWidget {
  const QzxyBathBillDetailPage({
    super.key,
    required this.service,
    required this.bill,
  });

  final QzxyBathService service;
  final QzxyBathBill bill;

  @override
  State<QzxyBathBillDetailPage> createState() => _QzxyBathBillDetailPageState();
}

class _QzxyBathBillDetailPageState extends State<QzxyBathBillDetailPage> {
  late QzxyBathBillDetail _detail;
  bool _loading = false;
  bool _loadedOnce = false;
  bool _checkingAppeal = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _detail = QzxyBathBillDetail.fromData(widget.bill.raw, base: widget.bill);
    unawaited(_loadDetail());
  }

  Future<void> _loadDetail() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final loaded = await widget.service.loadBillDetail(widget.bill);
      if (!mounted) return;
      setState(() {
        _detail = loaded;
        _loadedOnce = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadedOnce = true;
        _error = qzxyBathThrowableMessage(error);
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _useDevice() async {
    // 回到洗澡页，由上层账单页一起收起。
    Navigator.of(context).pop(true);
  }

  String _appealText() {
    final buffer = StringBuffer()
      ..writeln('趣智校园订单申诉信息')
      ..writeln('订单号：${_detail.orderNoText}')
      ..writeln('设备：${_detail.deviceText}')
      ..writeln('使用时间：${_detail.consumeDateText}')
      ..writeln('支付金额：${_detail.payAmountText}元')
      ..writeln('消费类型：${_detail.consumeTypeText}');
    final phone = widget.service.snapshot.session?.telephone ?? '';
    if (phone.isNotEmpty) buffer.writeln('联系手机：$phone');
    return buffer.toString().trimRight();
  }

  Future<void> _copyAppealInfo() async {
    try {
      await Clipboard.setData(ClipboardData(text: _appealText()));
      if (mounted) AppFeedback.toast(context, '已复制订单信息');
    } on PlatformException {
      if (mounted) AppFeedback.toast(context, '复制失败，请重试');
    }
  }

  Future<void> _appeal() async {
    if (_checkingAppeal) return;
    setState(() => _checkingAppeal = true);
    QzxyBathAppealCheck? check;
    String? failure;
    try {
      check = await widget.service.checkBillAppeal(_detail);
    } catch (error) {
      failure = qzxyBathThrowableMessage(error);
    } finally {
      if (mounted) setState(() => _checkingAppeal = false);
    }
    if (!mounted) return;
    if (failure != null) {
      AppFeedback.toast(context, failure);
      return;
    }
    if (check == null || !check.canAppeal) {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('暂不可申诉'),
          content: Text(check?.reason ?? '该订单当前无法申诉'),
          actions: [
            CampusButton(
              variant: CampusButtonVariant.ghost,
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('对此订单发起申诉'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '该订单在趣智校园服务端当前可申诉。官方申诉提交需在趣智校园小程序或 App 内完成；已为你整理好订单信息，复制后前往官方渠道提交即可。',
              ),
              const SizedBox(height: AppSpacing.md),
              SelectableText(_appealText(), style: dialogContext.appText.meta),
            ],
          ),
        ),
        actions: [
          CampusButton(
            variant: CampusButtonVariant.ghost,
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('关闭'),
          ),
          CampusButton(
            onPressed: () async {
              await _copyAppealInfo();
              if (dialogContext.mounted) Navigator.of(dialogContext).pop();
            },
            child: const Text('复制申诉信息'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = context.appText;
    final detail = _detail;
    final statusIsUnpaid = detail.statusText.contains('未支付');
    final title = detail.deviceText;
    return Scaffold(
      appBar: const GlassTopBar(title: Text('账单详情')),
      body: RefreshIndicator(
        onRefresh: _loadDetail,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.listGutter,
            AppSpacing.md,
            AppSpacing.listGutter,
            AppSpacing.xxl,
          ),
          children: [
            AppTileSurface(
              blurred: false,
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.xl,
              ),
              child: Column(
                children: [
                  Text(
                    detail.statusText,
                    textAlign: TextAlign.center,
                    style: text.rowTitleStrong.copyWith(
                      color: statusIsUnpaid ? cs.error : cs.primary,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: text.rowTitle,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    '${detail.amountText}元',
                    textAlign: TextAlign.center,
                    style: text.numValue.copyWith(color: cs.primary),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            if (_loading)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: RefreshStatusLine(
                  refreshing: true,
                  loadingLabel: '正在读取账单详情…',
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.md),
                child: AppBanner(
                  message: '详情加载失败：$_error，已显示账单列表信息',
                  icon: Icons.info_outline_rounded,
                  tone: AppBannerTone.neutral,
                  actionLabel: '重试',
                  onAction: _loading ? null : _loadDetail,
                ),
              ),
            AppTileSurface(
              blurred: false,
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.sm,
              ),
              child: Column(
                children: [
                  _BillInfoRow(
                    label: '订单金额',
                    value: '${detail.orderAmountText}元',
                  ),
                  _BillInfoRow(
                    label: '支付金额',
                    value: '${detail.payAmountText}元',
                  ),
                  const Divider(height: AppSpacing.lg),
                  _BillInfoRow(label: '订单号', value: detail.orderNoText),
                  _BillInfoRow(label: '消费类型', value: detail.consumeTypeText),
                  _BillInfoRow(label: '使用时间', value: detail.consumeDateText),
                  if (detail.uploadDateText != '--')
                    _BillInfoRow(label: '完成时间', value: detail.uploadDateText),
                  if (detail.hasPreDeduct)
                    _BillInfoRow(label: '钱包预扣费', value: detail.preDeductText),
                  if (detail.walletPayText.isNotEmpty)
                    _BillInfoRow(label: '钱包支付', value: detail.walletPayText),
                  if (_loadedOnce && !_loading)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.sm),
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: CampusButton.icon(
                          variant: CampusButtonVariant.secondary,
                          onPressed: _useDevice,
                          icon: const Icon(Icons.shower_outlined, size: 18),
                          label: const Text('使用设备'),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Center(
              child: CampusButton(
                variant: CampusButtonVariant.ghost,
                onPressed: _checkingAppeal ? null : _appeal,
                child: Text(_checkingAppeal ? '正在核对申诉条件…' : '对此订单发起申诉'),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              '账单数据来自趣智校园服务端；如金额或时间有疑问，可先核对订单号再发起申诉。',
              textAlign: TextAlign.center,
              style: text.meta,
            ),
          ],
        ),
      ),
    );
  }
}

class _BillInfoRow extends StatelessWidget {
  const _BillInfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final text = context.appText;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 84, child: Text(label, style: text.meta)),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: Text(value, style: text.body)),
        ],
      ),
    );
  }
}
