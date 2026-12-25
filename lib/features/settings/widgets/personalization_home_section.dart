import 'package:prism_ui/campus.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_design_tokens.dart';
import '../../../core/theme/personalization_controller.dart';
import '../../../shared/widgets/plain_list.dart';

/// 个性化 — 「首页内容」分组：首页正文内容的显隐开关。
///
/// 状态由 [PersonalizationController] 持久化并被首页实时消费。
class PersonalizationHomeSection extends StatelessWidget {
  const PersonalizationHomeSection({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = PersonalizationController.instance;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PlainSectionHeader('首页内容'),
        PlainListGroup(
          children: [
            _switch(
              key: const Key('personalization_emblem'),
              icon: Icons.school_outlined,
              listenable: controller.emblemWatermarkEnabled,
              title: '校徽水印',
              onChanged: controller.setEmblemWatermarkEnabled,
            ),
            _switch(
              key: const Key('personalization_full_day'),
              icon: Icons.calendar_today_outlined,
              listenable: controller.fullDayCoursesEnabled,
              title: '今日全部课程',
              onChanged: controller.setFullDayCoursesEnabled,
            ),
            _switch(
              key: const Key('personalization_campus_notice'),
              icon: Icons.campaign_outlined,
              listenable: controller.homeCampusNoticeEnabled,
              title: '教务处公告',
              onChanged: controller.setHomeCampusNoticeEnabled,
            ),
          ],
        ),
      ],
    );
  }

  Widget _switch({
    required Key key,
    required IconData icon,
    required ValueNotifier<bool> listenable,
    required String title,
    required ValueChanged<bool> onChanged,
  }) {
    return ValueListenableBuilder<bool>(
      valueListenable: listenable,
      builder: (context, enabled, _) {
        final colors = Theme.of(context).colorScheme;
        return MergeSemantics(
          child: CampusListTile(
            leading: Container(
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadius.control),
                color: enabled
                    ? colors.primaryContainer
                    : colors.surfaceContainerHighest,
              ),
              child: Icon(
                icon,
                size: 20,
                color: enabled
                    ? colors.onPrimaryContainer
                    : colors.onSurfaceVariant,
              ),
            ),
            title: title,
            onTap: () => onChanged(!enabled),
            trailing: CampusSwitch(
              key: key,
              value: enabled,
              onChanged: onChanged,
            ),
            showChevron: false,
          ),
        );
      },
    );
  }
}
