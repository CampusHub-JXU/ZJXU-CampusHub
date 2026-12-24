import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/liquid_glass.dart' as prism;

import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/app_typography.dart';
import '../../core/theme/page_transition_activity.dart';
import 'prism_liquid_glass.dart';

/// 悬浮 Dock。透镜和高亮均跟随外部传入的分区索引。
class GlassNavBar extends StatelessWidget {
  const GlassNavBar({
    super.key,
    required this.destinations,
    required this.currentIndex,
    required this.onDestinationSelected,
  });

  final List<GlassNavBarDestination> destinations;
  final int currentIndex;
  final ValueChanged<int> onDestinationSelected;

  static const double _barHeight = 66;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    final reduced = AppMotion.reduced(context);
    final dark = cs.brightness == Brightness.dark;
    final accent = dark && cs.primary.computeLuminance() < 0.3
        ? Color.lerp(cs.primary, cs.onSurface, 0.55)!
        : cs.primary;
    final count = destinations.length;
    final margin = count == 4 ? 14.0 : 34.0;
    return Center(
      heightFactor: 1,
      child: Container(
        margin: EdgeInsets.fromLTRB(margin, 0, margin, bottomInset + 8),
        width: count == 4 ? double.infinity : 300,
        height: _barHeight,
        child: Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              child: ValueListenableBuilder<bool>(
                valueListenable: PageTransitionActivity.instance.surfaceActive,
                builder: (context, transitioning, _) => Stack(
                  fit: StackFit.expand,
                  children: [
                    if (transitioning)
                      DecoratedBox(
                        key: const Key('glass_nav_bar_solid'),
                        decoration: ShapeDecoration(
                          color: cs.surfaceContainerLow,
                          shape: StadiumBorder(
                            side: BorderSide(
                              color: cs.outlineVariant,
                              width: 0.75,
                            ),
                          ),
                        ),
                      )
                    else
                      prism.LiquidGlass(
                        key: const Key('glass_nav_bar_surface'),
                        style: prismDockGlassStyle(context),
                        shadows: reduced ? const [] : prismGlassShadows,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    if (count > 0)
                      TweenAnimationBuilder<double>(
                        key: ValueKey(reduced),
                        tween: Tween<double>(
                          begin: currentIndex.toDouble(),
                          end: currentIndex.toDouble(),
                        ),
                        duration: reduced ? Duration.zero : prismSpringDuration,
                        curve: reduced ? Curves.linear : prismSpringCurve,
                        builder: (context, index, lens) {
                          final stretch = reduced
                              ? 0.0
                              : math.sin(index * math.pi).abs();
                          return FractionallySizedBox(
                            widthFactor: 1 / count,
                            alignment: AlignmentDirectional(
                              count == 1
                                  ? 0
                                  : (2 * index / (count - 1) - 1).clamp(
                                      -1.0,
                                      1.0,
                                    ),
                              0,
                            ),
                            child: Transform.scale(
                              scaleX: 1 + 0.11 * stretch,
                              scaleY: 1 - 0.07 * stretch,
                              child: lens,
                            ),
                          );
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(3),
                          child: DecoratedBox(
                            key: const Key('glass_nav_lens'),
                            decoration: ShapeDecoration(
                              color: transitioning || reduced
                                  ? prismDockLensTint(context)
                                  : null,
                              shape: const StadiumBorder(),
                            ),
                            child: transitioning || reduced
                                ? null
                                : prism.LiquidGlass(
                                    style: prismDockLensGlassStyle(context),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            AppTextScaleGuard.chrome(
              child: Row(
                children: [
                  for (var i = 0; i < destinations.length; i++)
                    Expanded(
                      child: _NavDestination(
                        destination: destinations[i],
                        selected: i == currentIndex,
                        accent: accent,
                        onTap: () => onDestinationSelected(i),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class GlassNavBarDestination {
  const GlassNavBarDestination({
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
}

class _NavDestination extends StatefulWidget {
  const _NavDestination({
    required this.destination,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  final GlassNavBarDestination destination;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  @override
  State<_NavDestination> createState() => _NavDestinationState();
}

class _NavDestinationState extends State<_NavDestination> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final selected = widget.selected;
    final accent = widget.accent;
    final color = selected ? accent : cs.onSurfaceVariant;
    final reduceMotion = AppMotion.reduced(context);

    return Listener(
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Center(
          child: AnimatedScale(
            scale: (!reduceMotion && _pressed) ? 0.87 : 1.0,
            duration: prismPressDuration(
              reduced: reduceMotion,
              pressed: _pressed,
            ),
            curve: reduceMotion ? Curves.linear : prismSpringCurve,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  selected
                      ? widget.destination.selectedIcon
                      : widget.destination.icon,
                  size: 27,
                  color: color,
                ),
                const SizedBox(height: 3),
                Text(
                  widget.destination.label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.1,
                    letterSpacing: 0.1,
                    fontWeight: FontWeight.w600,
                    color: color,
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
