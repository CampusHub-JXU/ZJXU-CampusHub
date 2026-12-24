import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/campus.dart';

/// 双列布局中的单张竖卡，宽度由外层 Row 或 Grid 分配。
class AppBentoTile extends StatelessWidget {
  const AppBentoTile({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.color,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return CampusCard(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Icon(icon, color: color ?? colors.primary),
              ?trailing,
            ],
          ),
          const SizedBox(height: CampusSpace.lg),
          Text(
            title,
            style: CampusTokens.body.copyWith(fontWeight: FontWeight.w600),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: CampusSpace.xs),
            Text(
              subtitle!,
              style: CampusTokens.caption.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
