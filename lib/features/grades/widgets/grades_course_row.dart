import 'package:prism_ui/campus.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_design_tokens.dart';
import '../../../core/theme/app_typography.dart';
import '../grades_model.dart';
import '../grades_score_palette.dart';

/// 成绩列表单列行：左课程名 + 元信息，右成绩（可点击查看明细时附带右向微箭头）。
///
/// 元信息「4 学分 · 班排名 3 · 考试 · 绩点 4.5」；[termLabel] 非空时（「全部」视图）
/// 追加学期短标签。班排名来自易班「我的成绩」。成绩色：优 `primary`、不及格
/// `error`、其余 `onSurface`。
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
      '${grade.credits == null ? '--' : _formatNumber(grade.credits!)} 学分',
      if (grade.yibanRank.isNotEmpty) '班排名 ${grade.yibanRank}',
      if (method.isNotEmpty) method,
      if (grade.gpaPoints > 0) '绩点 ${_formatNumber(grade.gpaPoints)}',
      if (termLabel != null && termLabel!.isNotEmpty) termLabel!,
    ].join('  ');

    final scoreColor = gradeScoreColor(cs, gradeBandForEntry(grade));
    final scoreText = Text(
      grade.grade,
      style: context.appText.rowValue.copyWith(
        color: scoreColor,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );

    return CampusCard(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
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
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.appText.rowTitle,
                ),
                const SizedBox(height: 5),
                Text(
                  meta,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.appText.meta,
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Container(
            constraints: const BoxConstraints(minWidth: 52, maxWidth: 84),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.xs,
            ),
            decoration: BoxDecoration(
              color: scoreColor.withValues(alpha: .07),
              borderRadius: BorderRadius.circular(AppRadius.badge),
            ),
            child: FittedBox(fit: BoxFit.scaleDown, child: scoreText),
          ),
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
