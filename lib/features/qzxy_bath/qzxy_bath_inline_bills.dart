import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/app_typography.dart';
import '../../shared/widgets/plain_list.dart';
import 'qzxy_bath_bill_detail_page.dart';
import 'qzxy_bath_bills.dart';
import 'qzxy_bath_service.dart';

/// 洗澡页内嵌「历史账单」区块：复用校园卡同款 PlainListGroup + PlainListRow，
/// 直接平铺在主页，不跳转账单二级页；点单行才进入订单详情。
class QzxyBathInlineBills extends StatefulWidget {
  const QzxyBathInlineBills({
    super.key,
    required this.service,
    this.now,
    this.initialMonth,
  });

  final QzxyBathService service;
  final DateTime Function()? now;
  final DateTime? initialMonth;

  @override
  State<QzxyBathInlineBills> createState() => _QzxyBathInlineBillsState();
}

class _QzxyBathInlineBillsState extends State<QzxyBathInlineBills> {
  late DateTime _month;
  List<QzxyBathBill> _bills = const [];
  bool _loading = false;
  bool _loadedOnce = false;
  bool _failed = false;
  int _requestSeq = 0;

  DateTime get _thisMonth {
    final now = (widget.now ?? DateTime.now)();
    return DateTime(now.year, now.month);
  }

  String get _monthLabel => '${_month.year}年${_month.month}月';

  String get _monthKey =>
      '${_month.year}-${_month.month.toString().padLeft(2, '0')}';

  @override
  void initState() {
    super.initState();
    final initial = widget.initialMonth ?? _thisMonth;
    _month = DateTime(initial.year, initial.month);
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant QzxyBathInlineBills oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.service != oldWidget.service) {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final seq = ++_requestSeq;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final loaded = await widget.service.loadBills(month: _monthKey);
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _bills = loaded;
        _loadedOnce = true;
      });
    } catch (error) {
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _bills = const [];
        _loadedOnce = true;
        _failed = true;
      });
    } finally {
      if (mounted && seq == _requestSeq) {
        setState(() => _loading = false);
      }
    }
  }

  void _shiftMonth(int delta) {
    final target = DateTime(_month.year, _month.month + delta);
    final capped = target.isAfter(_thisMonth) ? _thisMonth : target;
    if (capped.year == _month.year && capped.month == _month.month) return;
    setState(() => _month = capped);
    unawaited(_load());
  }

  Future<void> _openDetail(QzxyBathBill bill) async {
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            QzxyBathBillDetailPage(service: widget.service, bill: bill),
      ),
    );
    if (result == true && mounted) {
      unawaited(_load());
    }
  }

  List<Widget> _rows() {
    if (!_loadedOnce && _loading) {
      return const [PlainListRow(title: '正在加载账单…', showChevron: false)];
    }
    if (_failed) {
      return [
        PlainListRow(
          title: '账单加载失败',
          value: '重试',
          showChevron: false,
          onTap: _loading ? null : _load,
        ),
      ];
    }
    if (_bills.isEmpty) {
      return const [PlainListRow(title: '本月暂无账单', showChevron: false)];
    }
    return [
      for (final bill in _bills)
        PlainListRow(
          key: ValueKey('bath-bill-${bill.orderId ?? bill.timeText}'),
          title: bill.titleText,
          subtitle: bill.timeText.isEmpty ? null : bill.timeText,
          value: '${bill.isConsume ? '-' : '+'}${bill.amountText}元',
          showChevron: true,
          onTap: () => unawaited(_openDetail(bill)),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = context.appText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(
            left: AppSpacing.sm,
            bottom: AppSpacing.xs,
          ),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text('历史账单', style: text.group),
                ),
              ),
              IconButton(
                tooltip: '上一个月',
                visualDensity: VisualDensity.compact,
                onPressed: () => _shiftMonth(-1),
                icon: const Icon(Icons.chevron_left_rounded, size: 20),
              ),
              Text(_monthLabel, style: text.meta.copyWith(color: cs.onSurface)),
              IconButton(
                tooltip: '下一个月',
                visualDensity: VisualDensity.compact,
                onPressed: _month.isBefore(_thisMonth)
                    ? () => _shiftMonth(1)
                    : null,
                icon: const Icon(Icons.chevron_right_rounded, size: 20),
              ),
            ],
          ),
        ),
        PlainListGroup(children: _rows()),
      ],
    );
  }
}
