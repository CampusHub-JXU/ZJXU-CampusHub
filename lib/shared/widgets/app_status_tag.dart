import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_typography.dart';

/// 不可交互的状态只用文字和主题前景色。
enum AppStatusTone { neutral, positive, attention, danger }

class AppStatusTag extends StatelessWidget {
  const AppStatusTag(
    this.label, {
    super.key,
    this.tone = AppStatusTone.neutral,
  });

  final String label;
  final AppStatusTone tone;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final foreground = switch (tone) {
      AppStatusTone.neutral => cs.onSurfaceVariant,
      AppStatusTone.positive => cs.secondary,
      AppStatusTone.attention => cs.tertiary,
      AppStatusTone.danger => cs.error,
    };
    return Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: context.appText.tag.copyWith(color: foreground),
    );
  }
}
