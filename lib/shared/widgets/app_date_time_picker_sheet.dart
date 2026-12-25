import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/campus.dart';

import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/app_typography.dart';

/// Shared glass bottom-sheet date wheel picker (replaces MD3 `showDatePicker`).
Future<DateTime?> showAppDatePicker(
  BuildContext context, {
  required DateTime initialDate,
  DateTime? firstDate,
  DateTime? lastDate,
  String title = '选择日期',
}) {
  final first = DateUtils.dateOnly(firstDate ?? DateTime(2020, 1, 1));
  final last = DateUtils.dateOnly(lastDate ?? DateTime(2100, 12, 31));
  final clamped = _clampDate(DateUtils.dateOnly(initialDate), first, last);
  return showCampusBottomSheet<DateTime>(
    context,
    scrollable: false,
    useRootNavigator: true,
    constraints: const BoxConstraints(maxWidth: AppLayout.contentMaxWidth),
    builder: (_) => _AppDatePickerSheet(
      title: title,
      initialDate: clamped,
      firstDate: first,
      lastDate: last,
    ),
  );
}

/// Shared glass bottom-sheet 24-hour time wheel picker (replaces MD3 `showTimePicker`).
Future<TimeOfDay?> showAppTimePicker(
  BuildContext context, {
  required TimeOfDay initialTime,
  String title = '选择时间',
}) {
  return showCampusBottomSheet<TimeOfDay>(
    context,
    scrollable: false,
    useRootNavigator: true,
    constraints: const BoxConstraints(maxWidth: AppLayout.contentMaxWidth),
    builder: (_) => _AppTimePickerSheet(title: title, initialTime: initialTime),
  );
}

DateTime _clampDate(DateTime date, DateTime first, DateTime last) {
  if (date.isBefore(first)) return first;
  if (date.isAfter(last)) return last;
  return date;
}

int _daysInMonth(int year, int month) => DateTime(year, month + 1, 0).day;

class _AppDatePickerSheet extends StatefulWidget {
  const _AppDatePickerSheet({
    required this.title,
    required this.initialDate,
    required this.firstDate,
    required this.lastDate,
  });

  final String title;
  final DateTime initialDate;
  final DateTime firstDate;
  final DateTime lastDate;

  @override
  State<_AppDatePickerSheet> createState() => _AppDatePickerSheetState();
}

class _AppDatePickerSheetState extends State<_AppDatePickerSheet> {
  static const double _itemExtent = 44;
  static const int _visibleRows = 5;
  static const List<String> _weekdayLabels = [
    '周一',
    '周二',
    '周三',
    '周四',
    '周五',
    '周六',
    '周日',
  ];

  late final List<int> _years;
  late int _year;
  late int _month;
  late int _day;

  late final FixedExtentScrollController _yearController;
  late final FixedExtentScrollController _monthController;
  late final FixedExtentScrollController _dayController;

  bool _programmatic = false;

  @override
  void initState() {
    super.initState();
    _years = [
      for (var y = widget.firstDate.year; y <= widget.lastDate.year; y++) y,
    ];
    _year = widget.initialDate.year;
    _month = widget.initialDate.month;
    _day = widget.initialDate.day;
    _yearController = FixedExtentScrollController(
      initialItem: _years.indexOf(_year),
    );
    _monthController = FixedExtentScrollController(initialItem: _month - 1);
    _dayController = FixedExtentScrollController(initialItem: _day - 1);
  }

  @override
  void dispose() {
    _yearController.dispose();
    _monthController.dispose();
    _dayController.dispose();
    super.dispose();
  }

  DateTime get _selected => _clampDate(
    DateTime(_year, _month, _day),
    widget.firstDate,
    widget.lastDate,
  );

  void _syncDate({required int year, required int month, required int day}) {
    final maxDay = _daysInMonth(year, month);
    final next = _clampDate(
      DateTime(year, month, day.clamp(1, maxDay)),
      widget.firstDate,
      widget.lastDate,
    );
    final changed =
        next.year != _year || next.month != _month || next.day != _day;
    if (!changed) return;
    final dayChanged = next.day != day;
    final monthChanged = next.month != month;
    setState(() {
      _year = next.year;
      _month = next.month;
      _day = next.day;
    });
    HapticFeedback.selectionClick();
    if (monthChanged || dayChanged) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (monthChanged && _monthController.hasClients) {
          unawaited(_animateTo(_monthController, _month - 1));
        }
        if (dayChanged && _dayController.hasClients) {
          unawaited(_animateTo(_dayController, _day - 1));
        }
      });
    }
  }

  Future<void> _animateTo(
    FixedExtentScrollController controller,
    int index,
  ) async {
    _programmatic = true;
    try {
      await controller.animateToItem(
        index,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
      );
    } finally {
      _programmatic = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final appText = context.appText;
    final selected = _selected;
    final dayCount = _daysInMonth(_year, _month);
    final weekday = _weekdayLabels[selected.weekday - 1];

    return _PickerSheetFrame(
      icon: Icons.calendar_today_outlined,
      title: widget.title,
      summary: '$_year 年 $_month 月 $_day 日 · $weekday',
      itemExtent: _itemExtent,
      visibleRows: _visibleRows,
      onCancel: () => Navigator.of(context).pop(),
      onConfirm: () => Navigator.of(context).pop(selected),
      wheels: [
        Expanded(
          flex: 13,
          child: _PickerWheelColumn(
            key: const ValueKey('app-date-year-wheel'),
            controller: _yearController,
            itemCount: _years.length,
            selectedIndex: _years.indexOf(_year),
            itemExtent: _itemExtent,
            labelBuilder: (i) => '${_years[i]} 年',
            onSelectedItemChanged: (i) {
              if (_programmatic || i < 0 || i >= _years.length) return;
              _syncDate(year: _years[i], month: _month, day: _day);
            },
          ),
        ),
        Expanded(
          flex: 10,
          child: _PickerWheelColumn(
            key: const ValueKey('app-date-month-wheel'),
            controller: _monthController,
            itemCount: 12,
            selectedIndex: _month - 1,
            itemExtent: _itemExtent,
            labelBuilder: (i) => '${(i + 1).toString().padLeft(2, '0')} 月',
            onSelectedItemChanged: (i) {
              if (_programmatic) return;
              _syncDate(year: _year, month: i + 1, day: _day);
            },
          ),
        ),
        Expanded(
          flex: 10,
          child: _PickerWheelColumn(
            key: const ValueKey('app-date-day-wheel'),
            controller: _dayController,
            itemCount: dayCount,
            selectedIndex: _day - 1,
            itemExtent: _itemExtent,
            labelBuilder: (i) => '${(i + 1).toString().padLeft(2, '0')} 日',
            onSelectedItemChanged: (i) {
              if (_programmatic) return;
              _syncDate(year: _year, month: _month, day: i + 1);
            },
          ),
        ),
      ],
      summaryStyle: appText.body.copyWith(
        color: colors.onSurfaceVariant,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

class _AppTimePickerSheet extends StatefulWidget {
  const _AppTimePickerSheet({required this.title, required this.initialTime});

  final String title;
  final TimeOfDay initialTime;

  @override
  State<_AppTimePickerSheet> createState() => _AppTimePickerSheetState();
}

class _AppTimePickerSheetState extends State<_AppTimePickerSheet> {
  static const double _itemExtent = 44;
  static const int _visibleRows = 5;

  late int _hour;
  late int _minute;
  late final FixedExtentScrollController _hourController;
  late final FixedExtentScrollController _minuteController;

  @override
  void initState() {
    super.initState();
    _hour = widget.initialTime.hour;
    _minute = widget.initialTime.minute;
    _hourController = FixedExtentScrollController(initialItem: _hour);
    _minuteController = FixedExtentScrollController(initialItem: _minute);
  }

  @override
  void dispose() {
    _hourController.dispose();
    _minuteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final appText = context.appText;
    final hh = _hour.toString().padLeft(2, '0');
    final mm = _minute.toString().padLeft(2, '0');

    return _PickerSheetFrame(
      icon: Icons.schedule_outlined,
      title: widget.title,
      summary: '$hh:$mm',
      itemExtent: _itemExtent,
      visibleRows: _visibleRows,
      onCancel: () => Navigator.of(context).pop(),
      onConfirm: () =>
          Navigator.of(context).pop(TimeOfDay(hour: _hour, minute: _minute)),
      wheels: [
        Expanded(
          child: _PickerWheelColumn(
            key: const ValueKey('app-time-hour-wheel'),
            controller: _hourController,
            itemCount: 24,
            selectedIndex: _hour,
            itemExtent: _itemExtent,
            labelBuilder: (i) => '${i.toString().padLeft(2, '0')} 时',
            onSelectedItemChanged: (i) {
              if (i == _hour) return;
              setState(() => _hour = i);
              HapticFeedback.selectionClick();
            },
          ),
        ),
        Expanded(
          child: _PickerWheelColumn(
            key: const ValueKey('app-time-minute-wheel'),
            controller: _minuteController,
            itemCount: 60,
            selectedIndex: _minute,
            itemExtent: _itemExtent,
            labelBuilder: (i) => '${i.toString().padLeft(2, '0')} 分',
            onSelectedItemChanged: (i) {
              if (i == _minute) return;
              setState(() => _minute = i);
              HapticFeedback.selectionClick();
            },
          ),
        ),
      ],
      summaryStyle: appText.body.copyWith(
        color: colors.onSurfaceVariant,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

class _PickerSheetFrame extends StatelessWidget {
  const _PickerSheetFrame({
    required this.icon,
    required this.title,
    required this.summary,
    required this.summaryStyle,
    required this.itemExtent,
    required this.visibleRows,
    required this.wheels,
    required this.onCancel,
    required this.onConfirm,
  });

  final IconData icon;
  final String title;
  final String summary;
  final TextStyle summaryStyle;
  final double itemExtent;
  final int visibleRows;
  final List<Widget> wheels;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.roomy,
          0,
          AppSpacing.roomy,
          bottomInset + AppSpacing.roomy,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(icon, color: colors.primary),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    title,
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Text(summary, style: summaryStyle),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            SizedBox(
              height: itemExtent * visibleRows,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  IgnorePointer(
                    child: Container(
                      height: itemExtent,
                      decoration: BoxDecoration(
                        color: colors.primary.withValues(
                          alpha: isDark ? 0.16 : 0.08,
                        ),
                        borderRadius: BorderRadius.circular(AppRadius.card),
                      ),
                    ),
                  ),
                  Row(children: wheels),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                CampusButton(
                  onPressed: onCancel,
                  variant: CampusButtonVariant.ghost,
                  child: const Text('取消'),
                ),
                const SizedBox(width: AppSpacing.sm),
                CampusButton(onPressed: onConfirm, child: const Text('确定')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PickerWheelColumn extends StatelessWidget {
  const _PickerWheelColumn({
    super.key,
    required this.controller,
    required this.itemCount,
    required this.selectedIndex,
    required this.itemExtent,
    required this.labelBuilder,
    required this.onSelectedItemChanged,
  });

  final FixedExtentScrollController controller;
  final int itemCount;
  final int selectedIndex;
  final double itemExtent;
  final String Function(int index) labelBuilder;
  final ValueChanged<int> onSelectedItemChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final appText = context.appText;

    return ListWheelScrollView.useDelegate(
      controller: controller,
      itemExtent: itemExtent,
      physics: const FixedExtentScrollPhysics(),
      diameterRatio: 1.35,
      perspective: 0.003,
      squeeze: 1.04,
      overAndUnderCenterOpacity: 0.38,
      onSelectedItemChanged: onSelectedItemChanged,
      childDelegate: ListWheelChildBuilderDelegate(
        childCount: itemCount,
        builder: (context, index) {
          final isSelected = index == selectedIndex;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (!controller.hasClients || index == selectedIndex) return;
              unawaited(
                controller.animateToItem(
                  index,
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                ),
              );
            },
            child: Center(
              child: Text(
                labelBuilder(index),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: (isSelected ? appText.rowTitleStrong : appText.rowTitle)
                    .copyWith(
                      color: isSelected
                          ? colors.onSurface
                          : colors.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
              ),
            ),
          );
        },
      ),
    );
  }
}
