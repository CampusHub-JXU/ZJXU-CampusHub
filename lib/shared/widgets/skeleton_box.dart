import 'package:jxu_campus_hub/core/theme/app_design_tokens.dart';
import 'package:material_ui/material_ui.dart';

import 'app_tile_surface.dart';

/// 无缓存首次加载时的占位骨架块（见 design-guidelines 4.5）。
///
/// 使用 squircle 连续曲率细圆角（默认 6dp，避免细条被拉成 MD3 胶囊），
/// 并保持静态不无限脉冲：`pumpAndSettle` 可正常结束，也省掉多余重绘。
class SkeletonBox extends StatelessWidget {
  const SkeletonBox({
    super.key,
    this.width,
    required this.height,
    this.radius = 6,
  });

  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final base = cs.onSurface.withValues(alpha: isDark ? .10 : .06);
    final highlight = cs.onSurface.withValues(alpha: isDark ? .06 : .032);
    return ExcludeSemantics(
      child: SizedBox(
        width: width,
        height: height,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [base, highlight, base],
              stops: const [0, .62, 1],
            ),
            shape: RoundedSuperellipseBorder(
              borderRadius: BorderRadius.circular(radius),
            ),
          ),
        ),
      ),
    );
  }
}

/// 文字长度随可用宽度调整，尾部可预留数字或状态位。
class SkeletonCard extends StatelessWidget {
  const SkeletonCard({
    super.key,
    this.radius = AppRadius.control,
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
    return ExcludeSemantics(
      child: AppTileSurface(
        borderRadius: BorderRadius.circular(radius),
        padding: padding,
        blurred: false,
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
              const SkeletonBox(width: 48, height: 24),
            ],
          ],
        ),
      ),
    );
  }
}
