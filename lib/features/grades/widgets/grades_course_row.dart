import 'package:campus_ui/campus_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_typography.dart';
import '../grades_model.dart';
import '../grades_score_palette.dart';

/// 成绩列表单列行：左课程名 + 元信息，右成绩（可点击查看明细时附带右向微箭头）。
///
/// 元信息「4 学分 · 考试 · 绩点 4.5」；[termLabel] 非空时（「全部」视图）
/// 追加学期短标签。成绩色：优 `primary`、不及格 `error`、其余 `onSurface`。
class GradesCourseRow extends StatelessWidget {
  const GradesCourseRow({
    super.key,
    required this.grade,
    this.termLabel,
    this.onTap,
  });

  final GradeEntry grade;
  final String? termLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final method = grade.assessmentMethod.isNotEmpty
        ? grade.assessmentMethod
        : grade.examType;
    final meta = [
      if (grade.credits > 0) '${_formatNumber(grade.credits)} 学分',
      if (method.isNotEmpty) method,
      if (grade.gpaPoints > 0) '绩点 ${_formatNumber(grade.gpaPoints)}',
      if (termLabel != null && termLabel!.isNotEmpty) termLabel!,
    ].join(' · ');

    final scoreText = Text(
      grade.grade,
      style: context.appText.rowValue.copyWith(
        color: gradeScoreColor(cs, gradeBandForEntry(grade)),
      ),
    );

    return CampusCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      onTap: onTap,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  grade.courseName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.appText.rowTitle,
                ),
                if (meta.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.appText.meta,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          scoreText,
          if (onTap != null) ...[
            const SizedBox(width: 6),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: cs.onSurfaceVariant.withValues(alpha: 0.45),
            ),
          ],
        ],
      ),
    );
  }

  static String _formatNumber(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1);
}
