import 'package:jxu_campus_hub/core/theme/app_design_tokens.dart';
import 'package:material_ui/material_ui.dart';

/// 无缓存首次加载时的占位骨架块（见 design-guidelines 4.5）。
///
/// 刻意做成静态色块而不是无限脉冲：无限动画会让 widget 测试里的
/// `pumpAndSettle` 永不结束，也省掉首屏多余的重绘。
class SkeletonBox extends StatelessWidget {
  const SkeletonBox({
    super.key,
    this.width,
    required this.height,
    this.radius = AppRadius.control,
  });

  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final base = cs.onSurface.withValues(alpha: isDark ? .105 : .065);
    final highlight = cs.onSurface.withValues(alpha: isDark ? .055 : .028);
    return ExcludeSemantics(
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [base, highlight, base],
            stops: const [0, .62, 1],
          ),
          borderRadius: BorderRadius.circular(radius),
        ),
      ),
    );
  }
}

/// 文字长度随可用宽度调整，尾部可预留数字或状态位。
class SkeletonCard extends StatelessWidget {
  const SkeletonCard({
    super.key,
    this.radius = AppRadius.card,
    this.padding = const EdgeInsets.all(AppSpacing.lg),
    this.lines = 2,
    this.showTrailing = false,
  });

  final double radius;
  final EdgeInsetsGeometry padding;
  final int lines;
  final bool showTrailing;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          color: cs.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(radius),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < lines; i++) ...[
                    if (i > 0) const SizedBox(height: 9),
                    FractionallySizedBox(
                      widthFactor: i == 0
                          ? .76
                          : i == 1
                          ? .52
                          : .35,
                      child: SkeletonBox(height: i == 0 ? 15 : 11),
                    ),
                  ],
                ],
              ),
            ),
            if (showTrailing) ...[
              const SizedBox(width: 12),
              const SkeletonBox(
                width: 48,
                height: 24,
                radius: AppRadius.control,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
