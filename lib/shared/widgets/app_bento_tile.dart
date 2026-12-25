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
    this.leading,
    this.titleBadge,
    this.onLongPress,
    this.onTap,
    this.color,
  });

  final IconData icon;
  final String title;
  final Widget? subtitle;
  final Widget? trailing;
  final Widget? leading;
  final Widget? titleBadge;
  final VoidCallback? onLongPress;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final card = CampusCard(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              leading ?? Icon(icon, color: color ?? colors.primary),
              if (trailing != null) Flexible(child: trailing!),
            ],
          ),
          const SizedBox(height: CampusSpace.lg),
          Wrap(
            spacing: 6,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                title,
                style: CampusTokens.body.copyWith(fontWeight: FontWeight.w600),
              ),
              ?titleBadge,
            ],
          ),
          if (subtitle != null) ...[
            const SizedBox(height: CampusSpace.xs),
            DefaultTextStyle(
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: CampusTokens.caption.copyWith(
                color: colors.onSurfaceVariant,
              ),
              child: subtitle!,
            ),
          ],
        ],
      ),
    );
    if (onLongPress == null) return card;
    return GestureDetector(onLongPress: onLongPress, child: card);
  }
}
