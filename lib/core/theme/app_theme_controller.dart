import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/campus.dart' show CampusGlassLevel;

import 'app_theme_palette.dart';

enum HomeTextColorMode { system, dark, light }

class AppThemeController {
  AppThemeController._();

  static final instance = AppThemeController._();
  static const defaultGlassLevel = CampusGlassLevel.balanced;

  static const defaultCustomSeedColor = Color(0xFF8B1A2D);
  static final presetSeedColors = List<Color>.unmodifiable(
    themePalettes.map((palette) => palette.primary),
  );
  static final presetSeedLabels = List<String>.unmodifiable(
    themePalettes.map((palette) => palette.label),
  );

  final ValueNotifier<HomeTextColorMode> homeTextColorMode = ValueNotifier(
    HomeTextColorMode.system,
  );
  final ValueNotifier<Color> seedColor = ValueNotifier(defaultCustomSeedColor);

  void updateSeedColor(Color color) {
    seedColor.value = color;
  }

  void updateHomeTextColorMode(HomeTextColorMode mode) {
    homeTextColorMode.value = mode;
  }

  /// 普通装饰图标统一使用 [ColorScheme.primary]。
  ///
  /// 语义状态色由调用方显式传入 [semantic]，不要用颜色等值猜测。
  Color resolveIconColor(
    BuildContext context,
    Color fallback, {
    bool semantic = false,
  }) {
    if (semantic) return fallback;
    return Theme.of(context).colorScheme.primary;
  }

  Color resolveHomeTextColor(BuildContext context, Color fallback) {
    return switch (homeTextColorMode.value) {
      HomeTextColorMode.system => fallback,
      HomeTextColorMode.dark => const Color(0xFF1F1A1D),
      HomeTextColorMode.light => Colors.white,
    };
  }

  Color resolveHomeTextColorForBackground(
    BuildContext context,
    Color background,
  ) {
    return switch (homeTextColorMode.value) {
      HomeTextColorMode.system =>
        background.computeLuminance() < 0.42
            ? Colors.white
            : const Color(0xFF1F1A1D),
      HomeTextColorMode.dark => const Color(0xFF1F1A1D),
      HomeTextColorMode.light => Colors.white,
    };
  }

  Color resolveHomeSecondaryTextColorForBackground(
    BuildContext context,
    Color background,
  ) {
    return switch (homeTextColorMode.value) {
      HomeTextColorMode.system =>
        background.computeLuminance() < 0.42
            ? Colors.white.withValues(alpha: 0.82)
            : const Color(0xFF4C4247),
      HomeTextColorMode.dark => const Color(0xFF4C4247),
      HomeTextColorMode.light => Colors.white.withValues(alpha: 0.82),
    };
  }

  Color resolveHomeSecondaryTextColor(BuildContext context, Color fallback) {
    return switch (homeTextColorMode.value) {
      // 浅色液态 shader 上直接铺冷灰 onSurfaceVariant 太淡，改用与
      // ForBackground 一致的深暖灰；深色主题下保持主题次级文字色。
      HomeTextColorMode.system =>
        Theme.of(context).brightness == Brightness.light
            ? const Color(0xFF4C4247)
            : fallback,
      HomeTextColorMode.dark => const Color(0xFF4C4247),
      HomeTextColorMode.light => Colors.white.withValues(alpha: 0.82),
    };
  }

  @visibleForTesting
  void debugReset() {
    homeTextColorMode.value = HomeTextColorMode.system;
    seedColor.value = defaultCustomSeedColor;
  }
}
