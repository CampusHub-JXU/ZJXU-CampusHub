import 'package:material_ui/material_ui.dart';

import '../../../core/academic/exam_schedule_block.dart';
import '../../../core/academic/schedule_constants.dart';
import '../../../core/theme/app_design_tokens.dart';
import '../../../core/theme/app_surface_tokens.dart';
import '../../../core/theme/app_typography.dart';
import '../../../shared/widgets/app_feedback.dart';
import '../../../shared/widgets/preferred_campus_scope.dart';

/// 课表网格里的考试块（与普通课程块明确区分）。
///
/// 视觉上使用 `danger` 语义色的实色「考试」徽标 + 描边 + 底色，和课程块的
/// 「中性卡面 + 左侧 3dp 色条」完全不同；不提供长按、拖拽或编辑回调，避免
/// 被当成可调整的普通课程。
class ScheduleExamCell extends StatelessWidget {
  const ScheduleExamCell({
    super.key,
    required this.block,
    required this.height,
    required this.dayColumnWidth,
  });

  final ScheduleExamBlock block;

  /// 网格内高度（考试块按连续时间轴等比换算，不一定是整节课的倍数）。
  final double height;
  final double dayColumnWidth;

  static const _cellBorderRadius = BorderRadius.all(
    Radius.circular(AppRadius.cell),
  );

  String _dateLabel(DateTime date) {
    const labels = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    return '${date.month}月${date.day}日 ${labels[date.weekday - 1]}';
  }

  void _showExamDetail(BuildContext context) {
    final exam = block.exam;
    final preferred = PreferredCampusScope.of(context);
    final location = formatExamLocation(exam, preferred);
    final date = exam.examDate;
    AppFeedback.sheet<void>(
      context,
      builder: (sheetContext) {
        final textTheme = Theme.of(sheetContext).textTheme;
        final surfaces = sheetContext.appSurfaces;
        final onBadge = Theme.of(sheetContext).colorScheme.onError;
        final timeText = exam.timeRange.isEmpty ? '时间待定' : exam.timeRange;
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.72,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _ExamBadge(
                        background: surfaces.danger,
                        foreground: onBadge,
                        fontSize: 12,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          exam.courseName,
                          style: textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (exam.examName.isNotEmpty) ...[
                    _DetailRow(
                      icon: Icons.assignment_outlined,
                      text: exam.examName,
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (date != null) ...[
                    _DetailRow(
                      icon: Icons.event_outlined,
                      text: '日期：${_dateLabel(date)}',
                    ),
                    const SizedBox(height: 12),
                  ],
                  _DetailRow(icon: Icons.schedule, text: '考试时间：$timeText'),
                  const SizedBox(height: 12),
                  _DetailRow(
                    icon: Icons.meeting_room_outlined,
                    text:
                        '考场：${location.isEmpty ? scheduleUnknownText : location}',
                  ),
                  if (exam.seatNumber.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    _DetailRow(
                      icon: Icons.event_seat_outlined,
                      text: '座号：${exam.seatNumber}',
                    ),
                  ],
                  if (exam.isRetake) ...[
                    const SizedBox(height: 12),
                    const _DetailRow(icon: Icons.replay_rounded, text: '重修考试'),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final surfaces = context.appSurfaces;
    final onBadge = Theme.of(context).colorScheme.onError;
    final exam = block.exam;
    final preferred = PreferredCampusScope.of(context);
    final location = formatExamLocation(exam, preferred);
    final timeText = exam.timeRange;
    final cellHeight = height;
    final narrow = dayColumnWidth < 24;
    // 48dp/节刻度下：1 小时考试约 66dp、1.5 小时 108dp、2 小时 132dp。
    // 最短的整点考试也要同时看到课名、时间和考场，因此门槛压到 64dp。
    final hasRoom = !narrow && cellHeight >= 64;
    final titleLines = cellHeight >= 150
        ? 4
        : cellHeight >= 120
        ? 3
        : cellHeight >= 96
        ? 2
        : 1;
    final roomMaxLines = cellHeight >= 120
        ? 3
        : cellHeight >= 96
        ? 2
        : 1;
    final metaColor = surfaces.ink2;

    final cell = Semantics(
      button: true,
      excludeSemantics: true,
      label:
          '考试，${exam.courseName}，'
          '${timeText.isEmpty ? scheduleUnknownText : timeText}，'
          '${location.isEmpty ? scheduleUnknownText : location}',
      onTap: () => _showExamDetail(context),
      child: SizedBox(
        width: dayColumnWidth,
        height: cellHeight,
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: Material(
            color: surfaces.dangerTint,
            borderRadius: _cellBorderRadius,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => _showExamDetail(context),
              excludeFromSemantics: true,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: _cellBorderRadius,
                  border: Border.all(color: surfaces.danger, width: 1.2),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(3, 3, 3, 3),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Align(
                        alignment: Alignment.topLeft,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: _ExamBadge(
                            key: const ValueKey('schedule-exam-badge'),
                            background: surfaces.danger,
                            foreground: onBadge,
                          ),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Expanded(
                        child: Align(
                          alignment: Alignment.topLeft,
                          child: Text(
                            exam.courseName,
                            style: AppScheduleType.cellTitle.copyWith(
                              color: surfaces.ink1,
                              fontWeight: FontWeight.w700,
                            ),
                            maxLines: titleLines,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      if (hasRoom || timeText.isNotEmpty)
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: cellHeight - 34,
                          ),
                          child: SingleChildScrollView(
                            physics: const NeverScrollableScrollPhysics(),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (timeText.isNotEmpty)
                                  // 完整时间不折行：窄列时等比缩小，避免
                                  // 「14:00-1 / 6:00」这种从数字中间断开。
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      timeText,
                                      maxLines: 1,
                                      softWrap: false,
                                      style: AppScheduleType.cellRoom.copyWith(
                                        color: metaColor,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                if (hasRoom && location.isNotEmpty) ...[
                                  const SizedBox(height: 1),
                                  Text(
                                    location,
                                    style: AppScheduleType.cellRoom.copyWith(
                                      color: metaColor,
                                    ),
                                    maxLines: roomMaxLines,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return cell;
  }
}

class _ExamBadge extends StatelessWidget {
  const _ExamBadge({
    super.key,
    required this.background,
    required this.foreground,
    this.fontSize = 9,
    this.padding = const EdgeInsets.symmetric(horizontal: 3, vertical: 1.5),
  });

  final Color background;
  final Color foreground;
  final double fontSize;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Padding(
        padding: padding,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.assignment_rounded,
              size: fontSize + 0.5,
              color: foreground,
            ),
            const SizedBox(width: 1),
            Text(
              '考试',
              style: TextStyle(
                color: foreground,
                fontSize: fontSize,
                fontWeight: FontWeight.w700,
                height: 1.0,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 8),
        Expanded(child: Text(text)),
      ],
    );
  }
}
