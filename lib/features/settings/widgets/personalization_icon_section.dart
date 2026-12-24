import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_design_tokens.dart';
import '../../../core/theme/app_icon_style.dart';
import '../../../core/theme/app_preferences_controller.dart';
import '../../../core/theme/app_typography.dart';
import '../../../shared/widgets/app_brand_icon.dart';
import '../../../shared/widgets/plain_list.dart';

class PersonalizationIconSection extends StatelessWidget {
  const PersonalizationIconSection({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = AppPreferencesController.instance;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final prefs = controller.state;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const PlainSectionHeader('应用图标'),
            PlainListGroup(
              children: [
                Padding(
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  child: Row(
                    spacing: AppSpacing.sm,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final style in AppIconStyle.values)
                        Expanded(
                          child: _IconChoice(
                            key: Key('personalization_icon_${style.name}'),
                            style: style,
                            selected: prefs.appIconStyle == style,
                            onTap: () => controller.setAppIconStyle(style),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _IconChoice extends StatelessWidget {
  const _IconChoice({
    super.key,
    required this.style,
    required this.selected,
    required this.onTap,
  });

  final AppIconStyle style;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      excludeSemantics: true,
      button: true,
      selected: selected,
      label: style.label,
      onTap: onTap,
      child: Material(
        color: selected ? colorScheme.secondaryContainer : Colors.transparent,
        shape: RoundedSuperellipseBorder(borderRadius: AppRadius.inputBorder),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.xs,
              vertical: AppSpacing.sm,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  alignment: Alignment.topRight,
                  children: [
                    ExcludeSemantics(
                      child: AppBrandIcon(size: 52, style: style),
                    ),
                    if (selected)
                      CircleAvatar(
                        radius: AppRadius.control,
                        backgroundColor: colorScheme.primary,
                        child: Icon(
                          Icons.check,
                          size: 15,
                          color: colorScheme.onPrimary,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  style.label,
                  textAlign: TextAlign.center,
                  style: context.appText.label.copyWith(
                    color: selected
                        ? colorScheme.onSecondaryContainer
                        : colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
