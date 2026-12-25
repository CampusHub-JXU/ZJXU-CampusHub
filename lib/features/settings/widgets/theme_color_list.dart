import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_design_tokens.dart';
import '../../../core/theme/app_preferences_controller.dart';
import '../../../core/theme/app_theme_palette.dart';
import '../../../core/theme/app_typography.dart';
import '../../../shared/widgets/plain_list.dart';

class ThemeColorList extends StatelessWidget {
  const ThemeColorList({
    super.key,
    required this.colorSource,
    required this.paletteIndex,
    required this.customSeedColor,
    required this.onSelectPreset,
    required this.onTapCustom,
  });

  final AppColorPreference colorSource;
  final int paletteIndex;
  final Color customSeedColor;
  final ValueChanged<int> onSelectPreset;
  final VoidCallback onTapCustom;

  @override
  Widget build(BuildContext context) {
    final custom = colorSource == AppColorPreference.custom;
    final index = paletteIndex.clamp(0, themePalettes.length - 1);
    return PlainListGroup(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.xs,
            AppSpacing.lg,
            AppSpacing.md,
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      custom
                          ? _formatHex(customSeedColor)
                          : themePalettes[index].label,
                      style: context.appText.group,
                    ),
                  ),
                  TextButton.icon(
                    key: const ValueKey('custom-theme-color-button'),
                    onPressed: onTapCustom,
                    icon: Icon(
                      Icons.colorize_rounded,
                      color: custom ? customSeedColor : null,
                    ),
                    label: const Text('自定义'),
                  ),
                ],
              ),
              for (var start = 0; start < themePalettes.length; start += 4)
                Row(
                  children: [
                    for (var i = start; i < start + 4; i++)
                      Expanded(
                        child: i < themePalettes.length
                            ? _swatch(i, !custom && index == i)
                            : const SizedBox.shrink(),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _swatch(int i, bool selected) {
    final palette = themePalettes[i];
    return Semantics(
      button: true,
      selected: selected,
      child: Tooltip(
        message: palette.label,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.control),
          onTap: () => onSelectPreset(i),
          child: Container(
            height: 40,
            margin: const EdgeInsets.all(AppSpacing.xs),
            decoration: BoxDecoration(
              color: palette.primary,
              borderRadius: BorderRadius.circular(AppRadius.control),
            ),
            child: selected
                ? Icon(
                    Icons.check_rounded,
                    color: palette.primary.computeLuminance() > .179
                        ? Colors.black
                        : Colors.white,
                  )
                : null,
          ),
        ),
      ),
    );
  }
}

String _formatHex(Color color) {
  final rgb = color.toARGB32() & 0x00FFFFFF;
  return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
}
