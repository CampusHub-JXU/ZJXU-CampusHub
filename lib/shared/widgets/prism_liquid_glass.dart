import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/liquid_glass.dart' as prism;
import 'package:prism_ui/motion.dart' as motion;

import '../../core/theme/app_design_tokens.dart';

const prismSpringDuration = Duration(milliseconds: 480);
const prismGlassShadows = [
  BoxShadow(color: Color(0x1A101835), blurRadius: 10, offset: Offset(0, 3)),
];

Duration prismPressDuration({required bool reduced, required bool pressed}) {
  if (reduced) return Duration.zero;
  return pressed ? const Duration(milliseconds: 145) : prismSpringDuration;
}

final prismSpringCurve = motion.SpringCurve(
  motion.dropletSpring,
  seconds: prismSpringDuration.inMilliseconds / 1000,
);

Color prismDockLensTint(BuildContext context) {
  final cs = Theme.of(context).colorScheme;
  final dark = cs.brightness == Brightness.dark;
  return Color.lerp(
    dark ? const Color(0xff050916) : Colors.white,
    cs.primary,
    dark ? 0.52 : 0.42,
  )!.withValues(alpha: dark ? 0.42 : 0.32);
}

prism.LiquidGlassStyle prismDockGlassStyle(BuildContext context) =>
    _crystal(context);

prism.LiquidGlassStyle prismDockLensGlassStyle(BuildContext context) =>
    _crystal(context, lens: true);

prism.LiquidGlassStyle prismRegularGlassStyle(BuildContext context) =>
    _crystal(context, compact: true);

prism.LiquidGlassStyle _crystal(
  BuildContext context, {
  bool lens = false,
  bool compact = false,
}) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  final tint = lens
      ? prismDockLensTint(context)
      : dark
      ? const Color(0x52050912)
      : const Color(0x24FFFFFF);
  if (AppMotion.reduced(context)) {
    return prism.LiquidGlassStyle(
      tint: lens ? tint : tint.withValues(alpha: compact ? 0.68 : 0.91),
      refraction: 0,
      bevel: 4,
      blur: 0,
      saturation: 1,
      rim: 0.32,
      hairline: 0.24,
    );
  }
  return prism.LiquidGlassStyle(
    tint: tint,
    contrast: dark ? -0.38 : 0.34,
    blur: lens ? 1.5 : 2,
    haze: lens ? 0.06 : 0.10,
    hazeBlur: 8,
    // Prism 用负折射表示凸透镜，沿边缘向外采样。
    refraction: lens
        ? -80
        : compact
        ? 68
        : 76,
    bevel: lens
        ? 24
        : compact
        ? 18
        : 22,
    rim: dark ? (lens ? 0.85 : 0.78) : (lens ? 1 : 0.94),
    rimWidth: lens ? 1.6 : 1.45,
    rimFocus: 1,
    rimTail: 0.20,
    rimAdded: 0.38,
    endShade: 0.055,
    dispersion: lens ? 2 : 1,
    hairline: lens ? 0.58 : 0.46,
  );
}
