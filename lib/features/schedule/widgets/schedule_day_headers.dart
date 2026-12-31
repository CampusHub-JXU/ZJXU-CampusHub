import 'package:material_ui/material_ui.dart';

import '../../../core/academic/schedule_constants.dart';
import '../../../core/semester/semester_calendar.dart';
import '../../../core/theme/app_surface_tokens.dart';

class ScheduleDayHeaders extends StatelessWidget {
  const ScheduleDayHeaders({
    super.key,
    required this.slotColumnWidth,
    required this.dayColumnWidth,
    required this.currentWeek,
    required this.isCurrentWeek,
    this.selectedDay,
    this.onSelectDay,
  });
  final double slotColumnWidth, dayColumnWidth;
  final int currentWeek;
  final bool isCurrentWeek;
  final int? selectedDay;
  final ValueChanged<int>? onSelectDay;

  @override
  Widget build(BuildContext context) {
    final start = SemesterCalendar.instance.weekStartFor(currentWeek);
    final s = context.appSurfaces;
    final today = DateTime.now().weekday;
    return Material(
      type: MaterialType.transparency,
      child: Row(
        children: [
          SizedBox(width: slotColumnWidth),
          for (var day = 1; day <= 7; day++)
            Builder(
              builder: (context) {
                final date = start.add(Duration(days: day - 1));
                final now = isCurrentWeek && day == today;
                final selected = day == selectedDay;
                return Semantics(
                  selected: selected,
                  button: onSelectDay != null,
                  label:
                      '${date.month}月${date.day}日 周${scheduleWeekdayLabels[day - 1]}${now ? ' 今天' : ''}',
                  excludeSemantics: true,
                  onTap: onSelectDay == null ? null : () => onSelectDay!(day),
                  child: InkWell(
                    key: ValueKey('schedule-day-$day'),
                    onTap: onSelectDay == null ? null : () => onSelectDay!(day),
                    child: SizedBox(
                      width: dayColumnWidth,
                      height: 60,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            scheduleWeekdayLabels[day - 1],
                            style: TextStyle(
                              fontSize: 12,
                              color: now || selected ? s.brand : s.ink2,
                            ),
                          ),
                          Container(
                            width: 30,
                            height: 30,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              // 真实“今天”用实心品牌圆；选中日使用浅底，且周视图
                              // 非当前周不传入 selectedDay，避免同星期日期被当成今天。
                              color: now
                                  ? s.brand
                                  : selected
                                  ? s.brandTint
                                  : null,
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                '${date.day}',
                                style: TextStyle(
                                  color: now
                                      ? Theme.of(context).colorScheme.onPrimary
                                      : selected
                                      ? s.brand
                                      : s.ink1,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}
