import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_design_tokens.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/theme/personalization_controller.dart';

/// 缩略图用静态渐变，只有上方的首页预览运行选中的着色器。
class BackgroundPicker extends StatelessWidget {
  const BackgroundPicker({
    super.key,
    required this.selected,
    required this.photo,
    required this.onSelect,
  });

  final HomeBackgroundStyle selected;
  final String? photo;
  final ValueChanged<HomeBackgroundStyle> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(13);
    return LayoutBuilder(
      builder: (context, box) {
        final width = (box.maxWidth / 5).clamp(28 + 3 * scale, 96 + 3 * scale);
        return SingleChildScrollView(
          primary: false,
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final style in HomeBackgroundStyle.values)
                SizedBox(
                  width: width,
                  child: Semantics(
                    button: true,
                    selected: style == selected,
                    child: InkWell(
                      key: Key('background_${style.name}'),
                      borderRadius: AppRadius.inputBorder,
                      onTap: () => onSelect(style),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.xs,
                          vertical: AppSpacing.xs,
                        ),
                        child: Column(
                          children: [
                            SizedBox(
                              height: 70,
                              width: double.infinity,
                              child: ClipRRect(
                                borderRadius: AppRadius.inputBorder,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    _sample(context, style),
                                    if (style == selected)
                                      Positioned(
                                        right: AppSpacing.xs,
                                        bottom: AppSpacing.xs,
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: colors.primary,
                                          ),
                                          child: Padding(
                                            padding: const EdgeInsets.all(
                                              AppSpacing.xxs,
                                            ),
                                            child: Icon(
                                              Icons.check_rounded,
                                              size: 15,
                                              color: colors.onPrimary,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: AppSpacing.sm),
                            Text(
                              style.label,
                              style: context.appText.meta.copyWith(
                                color: style == selected
                                    ? colors.primary
                                    : colors.onSurfaceVariant,
                                fontWeight: style == selected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _sample(BuildContext context, HomeBackgroundStyle style) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final paper = theme.scaffoldBackgroundColor;
    final light = Color.lerp(paper, c.primary, .24)!;
    final tint = Color.lerp(paper, c.primary, .58)!;
    if (style == HomeBackgroundStyle.custom) {
      final add = ColoredBox(
        color: c.surfaceContainerHighest,
        child: Icon(Icons.add_photo_alternate_outlined, color: c.primary),
      );
      return photo == null
          ? add
          : Image.file(
              File(photo!),
              fit: BoxFit.cover,
              cacheWidth: 180,
              errorBuilder: (_, _, _) => add,
            );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: style == HomeBackgroundStyle.solid
            ? c.surfaceContainerHighest
            : paper,
        gradient: switch (style) {
          HomeBackgroundStyle.soft => RadialGradient(
            center: Alignment.topLeft,
            radius: 1.25,
            colors: [tint, paper, light],
          ),
          HomeBackgroundStyle.fluid => LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [light, tint, paper, c.tertiaryContainer, tint],
          ),
          HomeBackgroundStyle.ripple => RadialGradient(
            center: Alignment.topRight,
            radius: 1.5,
            colors: [
              tint,
              light,
              paper,
              tint,
              light,
              paper,
              tint,
              light,
              paper,
            ],
          ),
          _ => null,
        },
      ),
    );
  }
}
