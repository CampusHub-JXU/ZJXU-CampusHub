import 'package:campus_ui/campus_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_typography.dart';
import '../../core/theme/page_transition_activity.dart';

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

    final count = destinations.length;
    final margin = count == 4 ? 14.0 : 34.0;
    return Center(
      heightFactor: 1,
      child: Container(
        margin: EdgeInsets.fromLTRB(margin, 0, margin, bottomInset + 8),
        width: count == 4 ? double.infinity : 300,
        height: _barHeight,
        child: ValueListenableBuilder<bool>(
          valueListenable: PageTransitionActivity.instance.surfaceActive,
          builder: (context, transitioning, child) => Stack(
            fit: StackFit.expand,
            children: [
              if (transitioning)
                DecoratedBox(
                  key: const Key('glass_nav_bar_solid'),
                  decoration: ShapeDecoration(
                    color: cs.surfaceContainerLow,
                    shape: StadiumBorder(
                      side: BorderSide(color: cs.outlineVariant, width: .75),
                    ),
                  ),
                ),
              CampusMotionScope(
                reduceMotion: transitioning || CampusMotion.reduced(context),
                child: child!,
              ),
            ],
          ),
          child: AppTextScaleGuard.chrome(
            child: CampusGlassDock(
              lowHaze: true,
              key: const Key('glass_nav_bar_surface'),
              index: currentIndex,
              onChanged: onDestinationSelected,
              destinations: [
                for (final d in destinations)
                  NavigationDestination(
                    label: d.label,
                    icon: Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Icon(d.icon, size: 27),
                    ),
                    selectedIcon: Padding(
                      key: const Key('glass_nav_lens'),
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Icon(d.selectedIcon, size: 27),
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
