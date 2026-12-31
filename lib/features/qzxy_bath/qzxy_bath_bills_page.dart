import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/campus.dart';

import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/app_typography.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_empty_view.dart';
import '../../shared/widgets/app_tile_surface.dart';
import '../../shared/widgets/glass_top_bar.dart';
import '../../shared/widgets/plain_list.dart';
import '../../shared/widgets/refresh_status_line.dart';
import 'qzxy_bath_api.dart';
import 'qzxy_bath_bill_detail_page.dart';
import 'qzxy_bath_bills.dart';
import 'qzxy_bath_service.dart';

/// 趣智校园历史账单：按月查看 + 消费/充值筛选，点开看账单详情。
class QzxyBathBillsPage extends StatefulWidget {
  const QzxyBathBillsPage({
    super.key,
    required this.service,
    this.now,
    this.initialMonth,
  });

  final QzxyBathService service;
  final DateTime Function()? now;
  final DateTime? initialMonth;

  @override
  State<QzxyBathBillsPage> createState() => _QzxyBathBillsPageState();
}

class _QzxyBathBillsPageState extends State<QzxyBathBillsPage> {
  late DateTime _month;
  QzxyBathBillKind _kind = QzxyBathBillKind.consume;
  List<QzxyBathBill> _allBills = const [];
  bool _loading = false;
  bool _loadedOnce = false;
  String? _error;
  int _requestSeq = 0;

  DateTime get _thisMonth {
    final now = (widget.now ?? DateTime.now)();
    return DateTime(now.year, now.month);
  }

  @override
  void initState() {
    super.initState();
    final initial = widget.initialMonth ?? _thisMonth;
    _month = DateTime(initial.year, initial.month);
    unawaited(_load());
  }

  String get _monthKey =>
      '${_month.year}-${_month.month.toString().padLeft(2, '0')}';
  String get _monthLabel => '${_month.year}年${_month.month}月';

  List<QzxyBathBill> get _visibleBills => _allBills
      .where(
        (bill) => _kind == QzxyBathBillKind.consume
            ? bill.isConsume
            : !bill.isConsume,
      )
      .toList(growable: false);

  Future<void> _load() async {
    final seq = ++_requestSeq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final loaded = await widget.service.loadBills(month: _monthKey);
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _allBills = loaded;
        _loadedOnce = true;
      });
    } catch (error) {
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _allBills = const [];
        _loadedOnce = true;
        _error = qzxyBathThrowableMessage(error);
      });
    } finally {
      if (mounted && seq == _requestSeq) {
        setState(() => _loading = false);
      }
    }
  }

  void _setMonth(DateTime next) {
    final target = DateTime(next.year, next.month);
    final capped = target.isAfter(_thisMonth) ? _thisMonth : target;
    if (capped.year == _month.year && capped.month == _month.month) return;
    setState(() => _month = capped);
    unawaited(_load());
  }

  void _shiftMonth(int delta) {
    _setMonth(DateTime(_month.year, _month.month + delta));
  }

  Future<void> _pickMonth() async {
    final thisMonth = _thisMonth;
    final months = List<DateTime>.generate(
      12,
      (index) => DateTime(thisMonth.year, thisMonth.month - index),
    );
    final picked = await showModalBottomSheet<DateTime>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.roomy,
                  0,
                  AppSpacing.roomy,
                  AppSpacing.sm,
                ),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '选择月份',
                    style: sheetContext.appText.rowTitleStrong,
                  ),
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final month in months)
                      PlainListRow(
                        title: '${month.year}年${month.month}月',
                        onTap: () => Navigator.of(sheetContext).pop(month),
                        trailing:
                            month.year == _month.year &&
                                month.month == _month.month
                            ? Icon(
                                Icons.check_rounded,
                                color: Theme.of(sheetContext)
                                    .colorScheme
                                    .primary,
                              )
                            : null,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked != null && mounted) _setMonth(picked);
  }

  Future<void> _openDetail(QzxyBathBill bill) async {
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            QzxyBathBillDetailPage(service: widget.service, bill: bill),
      ),
    );
    if (result == true && mounted) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = context.appText;
    final visible = _visibleBills;
    return Scaffold(
      appBar: const GlassTopBar(title: Text('历史账单')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.listGutter,
            AppSpacing.md,
            AppSpacing.listGutter,
            AppSpacing.xxl,
          ),
          children: [
            _MonthBar(
              label: _monthLabel,
              canGoNext: _month.isBefore(_thisMonth),
              onPrev: () => _shiftMonth(-1),
              onNext: () => _shiftMonth(1),
              onPick: _pickMonth,
            ),
            const SizedBox(height: AppSpacing.sm),
            CampusGlassSegmentedControl<QzxyBathBillKind>(
              items: const {
                QzxyBathBillKind.consume: '消费',
                QzxyBathBillKind.recharge: '充值',
              },
              value: _kind,
              onChanged: (kind) => setState(() => _kind = kind),
            ),
            const SizedBox(height: AppSpacing.md),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.md),
                child: AppBanner(
                  message: '账单加载失败：$_error',
                  icon: Icons.error_outline_rounded,
                  tone: AppBannerTone.error,
                  actionLabel: '重试',
                  onAction: _loading ? null : _load,
                ),
              ),
            if (_loading && !_loadedOnce)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: AppSpacing.xl),
                child: Center(child: CampusSpinner()),
              )
            else if (_loading)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: RefreshStatusLine(
                  refreshing: true,
                  loadingLabel: '正在查询 $_monthLabel 账单…',
                ),
              )
            else if (visible.isEmpty && _error == null)
              AppEmptyView(
                title:
                    '$_monthLabel暂无${_kind == QzxyBathBillKind.consume ? '消费' : '充值'}记录',
                icon: Icons.receipt_long_outlined,
              )
            else
              for (final bill in visible) ...[
                _BillCard(bill: bill, onTap: () => _openDetail(bill)),
                const SizedBox(height: AppSpacing.sm),
              ],
            if (_loadedOnce && _allBills.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: Text(
                  '账单由趣智校园服务端提供，按实际结算金额展示。',
                  style: text.meta.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MonthBar extends StatelessWidget {
  const _MonthBar({
    required this.label,
    required this.canGoNext,
    required this.onPrev,
    required this.onNext,
    required this.onPick,
  });

  final String label;
  final bool canGoNext;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton(
          tooltip: '上一个月',
          onPressed: onPrev,
          icon: const Icon(Icons.chevron_left_rounded),
        ),
        Expanded(
          child: Center(
            child: TextButton.icon(
              onPressed: onPick,
              icon: const Icon(Icons.calendar_month_outlined, size: 18),
              label: Text(label),
            ),
          ),
        ),
        IconButton(
          tooltip: '下一个月',
          onPressed: canGoNext ? onNext : null,
          icon: const Icon(Icons.chevron_right_rounded),
        ),
      ],
    );
  }
}

class _BillCard extends StatelessWidget {
  const _BillCard({required this.bill, required this.onTap});

  final QzxyBathBill bill;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = context.appText;
    final isConsume = bill.isConsume;
    final amountColor = isConsume ? cs.onSurface : cs.primary;
    return AppTileSurface(
      blurred: false,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.sm,
        AppSpacing.sm,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.cell),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            vertical: AppSpacing.sm,
            horizontal: AppSpacing.xs,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '订单号：${bill.orderId ?? '--'}',
                      style: text.meta,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Text(
                    isConsume ? bill.consumeTypeText : '账户充值',
                    style: text.meta,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      bill.titleText,
                      style: text.rowTitleStrong,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (bill.statusText.isNotEmpty)
                        Text(
                          bill.statusText,
                          style: text.meta.copyWith(color: cs.primary),
                        ),
                      const SizedBox(height: AppSpacing.xxs),
                      Text(
                        '${isConsume ? '-' : '+'}${bill.amountText}元',
                        style: text.rowTitleStrong.copyWith(color: amountColor),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${isConsume ? '使用时间' : '入账时间'}：${bill.timeText}',
                      style: text.meta,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('详情', style: text.meta.copyWith(color: cs.primary)),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: cs.primary,
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
