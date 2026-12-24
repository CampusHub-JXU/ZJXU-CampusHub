import 'package:material_ui/material_ui.dart' as material;
import 'package:prism_ui/liquid_glass.dart' as prism;
import 'package:prism_ui/theme_data.dart' as prism_theme;

/// 把主线 Material ColorScheme 映射为 prism_ui 的 ColorScheme，
/// 让 prism_ui 的 iOS 27 Liquid Glass 配方跟随现有深浅色与主题种子色。
prism_theme.ColorScheme prismColorSchemeOf(material.ColorScheme cs) {
  return prism_theme.ColorScheme(
    brightness: cs.brightness,
    primary: cs.primary,
    onPrimary: cs.onPrimary,
    primaryContainer: cs.primaryContainer,
    onPrimaryContainer: cs.onPrimaryContainer,
    primaryFixed: cs.primaryFixed,
    primaryFixedDim: cs.primaryFixedDim,
    onPrimaryFixed: cs.onPrimaryFixed,
    onPrimaryFixedVariant: cs.onPrimaryFixedVariant,
    secondary: cs.secondary,
    onSecondary: cs.onSecondary,
    secondaryContainer: cs.secondaryContainer,
    onSecondaryContainer: cs.onSecondaryContainer,
    secondaryFixed: cs.secondaryFixed,
    secondaryFixedDim: cs.secondaryFixedDim,
    onSecondaryFixed: cs.onSecondaryFixed,
    onSecondaryFixedVariant: cs.onSecondaryFixedVariant,
    tertiary: cs.tertiary,
    onTertiary: cs.onTertiary,
    tertiaryContainer: cs.tertiaryContainer,
    onTertiaryContainer: cs.onTertiaryContainer,
    tertiaryFixed: cs.tertiaryFixed,
    tertiaryFixedDim: cs.tertiaryFixedDim,
    onTertiaryFixed: cs.onTertiaryFixed,
    onTertiaryFixedVariant: cs.onTertiaryFixedVariant,
    error: cs.error,
    onError: cs.onError,
    errorContainer: cs.errorContainer,
    onErrorContainer: cs.onErrorContainer,
    surface: cs.surface,
    onSurface: cs.onSurface,
    surfaceDim: cs.surfaceDim,
    surfaceBright: cs.surfaceBright,
    surfaceContainerLowest: cs.surfaceContainerLowest,
    surfaceContainerLow: cs.surfaceContainerLow,
    surfaceContainer: cs.surfaceContainer,
    surfaceContainerHigh: cs.surfaceContainerHigh,
    surfaceContainerHighest: cs.surfaceContainerHighest,
    onSurfaceVariant: cs.onSurfaceVariant,
    outline: cs.outline,
    outlineVariant: cs.outlineVariant,
    shadow: cs.shadow,
    scrim: cs.scrim,
    inverseSurface: cs.inverseSurface,
    onInverseSurface: cs.onInverseSurface,
    inversePrimary: cs.inversePrimary,
    surfaceTint: cs.surfaceTint,
  );
}

prism.LiquidGlassStyle prismRegularGlassStyle(material.BuildContext context) =>
    prism.LiquidGlassStyle.regular(
      prismColorSchemeOf(material.Theme.of(context).colorScheme),
    );

prism.LiquidGlassStyle prismPillGlassStyle(material.BuildContext context) =>
    prism.LiquidGlassStyle.pill(
      prismColorSchemeOf(material.Theme.of(context).colorScheme),
    ).copyWith(blur: 6);

prism.LiquidGlassStyle prismLensGlassStyle(material.BuildContext context) =>
    prism.LiquidGlassStyle.lens(
      prismColorSchemeOf(material.Theme.of(context).colorScheme),
    );

prism.LiquidGlassStyle prismDockGlassStyle(material.BuildContext context) {
  final dark =
      material.Theme.of(context).brightness == material.Brightness.dark;
  return prism.LiquidGlassStyle(
    tint: dark
        ? const material.Color(0xAD19191E)
        : const material.Color(0x85E3E5EB),
    contrast: dark ? -0.55 : 0.5,
    blur: 6,
    haze: 0.45,
    hazeBlur: 14,
    refraction: 48,
    bevel: 16,
    rim: dark ? 0.38 : 0.65,
    rimWidth: 1.1,
    hairline: 0.32,
  );
}

material.Color prismDockLensTint(material.BuildContext context) {
  final cs = material.Theme.of(context).colorScheme;
  final dark = cs.brightness == material.Brightness.dark;
  return material.Color.lerp(
    dark ? material.Colors.black : material.Colors.white,
    cs.primary,
    dark ? 0.18 : 0.12,
  )!.withValues(alpha: dark ? 0.85 : 0.8);
}

prism.LiquidGlassStyle prismDockLensGlassStyle(material.BuildContext context) =>
    prismLensGlassStyle(context);
