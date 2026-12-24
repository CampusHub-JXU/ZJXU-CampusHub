import 'dart:ui' as ui;

import 'package:prism_ui/campus.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/surface_material.dart';

/// 卡面平色填充：玻璃开启时为半透明 tint，透明度由调用方按档位换算。
Color appSurfaceColor({
  required ColorScheme cs,
  required bool isDark,
  required bool glassEnabled,
  required double tintAlpha,
}) {
  final base = isDark ? cs.surfaceContainerLow : cs.surfaceContainerLowest;
  return glassEnabled ? base.withValues(alpha: tintAlpha) : base;
}

/// 平色卡面装饰：无描边的 flat 填充，玻璃开启时为半透明 tint。
ShapeDecoration appSurfaceDecoration({
  required ColorScheme cs,
  required bool isDark,
  required bool glassEnabled,
  required BorderRadius borderRadius,
  required double tintAlpha,
}) {
  return ShapeDecoration(
    color: appSurfaceColor(
      cs: cs,
      isDark: isDark,
      glassEnabled: glassEnabled,
      tintAlpha: tintAlpha,
    ),
    shape: RoundedSuperellipseBorder(borderRadius: borderRadius),
  );
}

List<BoxShadow> appSurfaceShadows({required bool isDark}) =>
    isDark ? CampusTokens.darkCardShadow : CampusTokens.cardShadow;

/// 硬质磁贴浅色模式描边色：取 6% `onSurface`（轻柔极细的中性边界线，
/// 密集成群时不产生灰框感）。
Color appHardTileBorderColor(ColorScheme cs) =>
    cs.onSurface.withValues(alpha: 0.06);

/// 沿用调用方指定的圆角，统一使用 Campus 卡面。
class AppHardTileShell extends StatelessWidget {
  const AppHardTileShell({
    super.key,
    this.radius = AppRadius.card,
    required this.child,
  });

  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      CampusCard(radius: radius, padding: EdgeInsets.zero, child: child);
}

/// 磨砂填充：在表面底色上叠一层乳白「雾」再按 [alpha] 半透明，
/// 模拟磨砂玻璃的漫反射泛白（浅色更明显，深色只带一点灰雾）。
Color frostedFillColor({
  required Color base,
  required bool isDark,
  required double alpha,
}) {
  final veil = Colors.white.withValues(alpha: isDark ? 0.06 : 0.18);
  return Color.alphaBlend(veil, base).withValues(alpha: alpha);
}

/// 磨砂描边：浅色用白色亮边（玻璃切边受光），深色沿用淡白发丝线。
Color frostedBorderColor({
  required MaterialRecipe recipe,
  required bool isDark,
  double scale = 1.0,
}) {
  final alpha = isDark ? recipe.borderOpacity * 0.2 * scale : 0.60 * scale;
  return Colors.white.withValues(alpha: alpha.clamp(0.0, 1.0));
}

/// 亚克力背景滤镜：配方饱和度为 1 时只做模糊，省掉一层颜色矩阵合成；
/// 亚克力磁贴共用，组件不要各自拼 [ImageFilterConfig]。
///
/// 提饱和只在非 bounded 时叠加：Impeller（Android OpenGLES）下 bounded 模糊
/// 与颜色矩阵合成会在底边上方画出紫/青色横条（见 `AppTileSurface` 注释），
/// bounded 的表面因此只做模糊。
ImageFilterConfig acrylicBackdropFilter(
  MaterialRecipe recipe, {
  required double sigma,
  required bool bounded,
  ui.TileMode? tileMode,
}) {
  final blur = tileMode != null
      ? ImageFilterConfig(
          ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: tileMode),
        )
      : ImageFilterConfig.blur(sigmaX: sigma, sigmaY: sigma, bounded: bounded);
  if (bounded || !recipe.adjustsSaturation) return blur;
  return ImageFilterConfig.compose(
    outer: blur,
    inner: ImageFilterConfig(
      ColorFilter.matrix(saturationColorMatrix(recipe.saturation)),
    ),
  );
}
