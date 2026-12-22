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
    this.slotHeight = scheduleGridSlotHeight,
  });

  final ScheduleExamBlock block;

  /// 网格内高度（考试块按连续时间轴等比换算，不一定是整节课的倍数）。
  final double height;
  final double dayColumnWidth;

  /// 当前纵向时间轴缩放（每节课行高，dp）；用于按比例决定标题 / 考场行数。
  final double slotHeight;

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
    // 以标准 64dp/节 为基准按比例换算：1 小时考试约 1.375 节、1.5 小时
    // 2.25 节、2 小时 2.75 节。内容自顶向下连续排布（徽标 → 课名 →
    // 时间 → 考场），把整块高度都用起来。
    final hasRoom = !narrow && cellHeight >= slotHeight * 1.22;
    final titleLines = cellHeight >= slotHeight * 2.5
        ? 6
        : cellHeight >= slotHeight * 1.72
        ? 4
        : 3;
    final roomMaxLines = cellHeight >= slotHeight * 2.4
        ? 8
        : cellHeight >= slotHeight * 1.7
        ? 5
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
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1.5),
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
                  border: Border.all(color: surfaces.danger, width: 1),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(3, 1, 3, 1),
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
                            padding: const EdgeInsets.symmetric(
                              horizontal: 3,
                              vertical: 1,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 0.5),
                      Expanded(
                        child: SingleChildScrollView(
                          physics: const NeverScrollableScrollPhysics(),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                exam.courseName,
                                style: AppScheduleType.cellTitle.copyWith(
                                  color: surfaces.ink1,
                                  fontWeight: FontWeight.w700,
                                  height: 1.1,
                                ),
                                maxLines: titleLines,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (timeText.isNotEmpty) ...[
                                const SizedBox(height: 0.5),
                                // 时间拆成「开始- / 结束」两行完整显示：窄列里
                                // 11 个字符单行会被 FittedBox 缩到看不清，两行
                                // 各自仍按原字号等比兜底（仍超宽时才缩小）。
                                _ExamTimeBlock(
                                  timeText: timeText,
                                  color: metaColor,
                                ),
                              ],
                              if (hasRoom && location.isNotEmpty) ...[
                                const SizedBox(height: 0.5),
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

/// 考试时间块：把 `HH:mm-HH:mm` 在连字符处拆成两行（第一行带 `-`），
/// 保持 9.5sp 正常字号完整显示；只有单行仍超宽时才用 [FittedBox] 等比缩小。
class _ExamTimeBlock extends StatelessWidget {
  const _ExamTimeBlock({required this.timeText, required this.color});

  final String timeText;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final style = AppScheduleType.cellRoom.copyWith(
      color: color,
      fontWeight: FontWeight.w600,
    );
    final parts = timeText.split('-');
    final lines =
        parts.length == 2 &&
            parts[0].trim().isNotEmpty &&
            parts[1].trim().isNotEmpty
        ? ['${parts[0].trim()}-', parts[1].trim()]
        : [timeText];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final line in lines)
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(line, maxLines: 1, softWrap: false, style: style),
          ),
      ],
    );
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
