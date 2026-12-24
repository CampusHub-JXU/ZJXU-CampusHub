import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_design_tokens.dart';
import '../../shared/widgets/glass_top_bar.dart';
import 'widgets/theme_settings_sections.dart';

/// 「主题与材质」设置页：普通滚动列表承载主题模式、色彩、图标、纯黑模式
/// 与文本缩放（顶部实时样张已下线）。
class ThemeMaterialPage extends StatelessWidget {
  const ThemeMaterialPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const GlassTopBar(title: Text('主题与材质')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: AppLayout.contentMaxWidth,
          ),
          child: CustomScrollView(
            key: const Key('theme_material_scroll'),
            slivers: const [
              SliverPadding(
                padding: AppLayout.contentPadding,
                sliver: SliverList(
                  delegate: SliverChildListDelegate.fixed([
                    ThemeSettingsSections(),
                  ]),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
