import 'package:prism_ui/campus.dart';
import 'package:prism_ui/navigation_bar.dart' as prism;
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_typography.dart';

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

  @override
  Widget build(BuildContext context) => AppTextScaleGuard.chrome(
    child: CampusGlassDock(
      key: const Key('glass_nav_bar_surface'),
      index: currentIndex,
      onChanged: onDestinationSelected,
      destinations: [
        for (final d in destinations)
          prism.NavigationDestination(
            label: d.label,
            icon: Icon(d.icon),
            selectedIcon: Icon(d.selectedIcon),
          ),
      ],
    ),
  );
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
