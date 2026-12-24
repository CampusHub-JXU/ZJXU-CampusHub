import 'package:material_ui/material_ui.dart';

import '../../../core/academic/schedule_constants.dart';
import '../../../core/academic/schedule_model.dart';
import '../../../core/theme/app_surface_tokens.dart';
import '../../../core/theme/app_typography.dart';

/// 3A 的连续坐标已折叠课间。午休、晚餐各留 8dp 供视觉分组。
class ScheduleAxis {
  const ScheduleAxis(this.row);
  final double row;
  double project(double y, {bool end = false}) {
    var result = y;
    for (final boundary in [5 * row, 10 * row]) {
      if (y > boundary || (!end && y == boundary)) result += 8;
    }
    return result;
  }

  double top(int lesson) => project((lesson - 1) * row);
  double height(int start, int span) =>
      project((start + span - 1) * row, end: true) - top(start);
  int nearest(double y, int max) {
    var best = 1;
    for (var i = 2; i <= max; i++) {
      if ((top(i) - y).abs() < (top(best) - y).abs()) best = i;
    }
    return best;
  }
}

/// 课表左侧节次列：`1`…`13` + 开始时刻。
///
/// 设计系统 v2 · `O1`：节次序号 `12/700`、时刻 `9.5/400`（等宽数字）。
/// 列宽只有 `30dp`，所以时刻整体走 [FittedBox] 等比缩小，
/// 既不换行也不撑破节次列。
class ScheduleSlotColumn extends StatelessWidget {
  const ScheduleSlotColumn({
    super.key,
    required this.slotColumnWidth,
    required this.axis,
  });
  final ScheduleAxis axis;

  final double slotColumnWidth;

  @override
  Widget build(BuildContext context) {
    final surfaces = context.appSurfaces;
    return Column(
      children: [
        for (int i = 0; i < scheduleSlotCount; i++)
          Container(
            width: slotColumnWidth,
            margin: EdgeInsets.only(
              top: i == 0 ? 0 : axis.top(i + 1) - axis.top(i) - axis.row,
            ),
            height: axis.row,
            alignment: Alignment.center,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '${i + 1}',
                  style: AppScheduleType.slotIndex.copyWith(
                    color: surfaces.ink1,
                  ),
                ),
                const SizedBox(height: 2),
                SizedBox(
                  width: slotColumnWidth - 4,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      ScheduleSlotTimes.startTime(i + 1),
                      textAlign: TextAlign.center,
                      style: AppScheduleType.slotTime.copyWith(
                        color: surfaces.ink3,
                        height: 1.35,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
