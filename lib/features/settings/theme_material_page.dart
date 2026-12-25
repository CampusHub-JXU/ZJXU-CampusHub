import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/campus.dart';

import '../../core/theme/app_design_tokens.dart';
import '../../shared/widgets/glass_top_bar.dart';
import 'home_personalization_page.dart';
import 'widgets/theme_settings_sections.dart';

class ThemeMaterialPage extends StatefulWidget {
  const ThemeMaterialPage({
    super.key,
    this.initialHome = false,
    this.homeSceneBuilder,
  });

  final bool initialHome;
  final WidgetBuilder? homeSceneBuilder;

  @override
  State<ThemeMaterialPage> createState() => _ThemeMaterialPageState();
}

class _ThemeMaterialPageState extends State<ThemeMaterialPage> {
  late bool _home = widget.initialHome;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const GlassTopBar(title: Text('外观')),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: AppLayout.contentMaxWidth,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.pageMargin,
                    vertical: AppSpacing.sm,
                  ),
                  child: CampusGlassSegmentedControl<bool>(
                    items: const {false: '主题', true: '首页'},
                    value: _home,
                    onChanged: (value) => setState(() => _home = value),
                  ),
                ),
                Expanded(
                  child: CustomScrollView(
                    key: _home
                        ? const Key('personalization_scroll')
                        : const Key('theme_material_scroll'),
                    slivers: [
                      SliverPadding(
                        padding: AppLayout.contentPadding,
                        sliver: SliverToBoxAdapter(
                          child: _home
                              ? HomePersonalizationSection(
                                  homeSceneBuilder: widget.homeSceneBuilder,
                                )
                              : const ThemeSettingsSections(),
                        ),
                      ),
                    ],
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
