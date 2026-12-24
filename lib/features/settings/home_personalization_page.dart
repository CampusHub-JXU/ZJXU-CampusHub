import 'package:prism_ui/campus.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/widgets/app_wallpaper_backdrop.dart';
import '../../shared/widgets/glass_top_bar.dart';
import '../../shared/widgets/plain_list.dart';
import 'widgets/personalization_background_section.dart';
import 'widgets/personalization_home_section.dart';

class HomePersonalizationPage extends StatelessWidget {
  const HomePersonalizationPage({super.key, this.homeSceneBuilder});

  final WidgetBuilder? homeSceneBuilder;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const GlassTopBar(title: Text('首页个性化')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: AppLayout.contentMaxWidth,
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              key: const Key('personalization_scroll'),
              padding: AppLayout.contentPadding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (homeSceneBuilder case final builder?) ...[
                    _HomePreview(scene: builder),
                    const SizedBox(height: kPlainListGroupGap),
                  ],
                  const PersonalizationBackgroundSection(),
                  const SizedBox(height: kPlainListGroupGap),
                  const PersonalizationHomeSection(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HomePreview extends StatelessWidget {
  const _HomePreview({required this.scene});

  final WidgetBuilder scene;

  Widget _scene(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        const AppWallpaperBackdrop(),
        SingleChildScrollView(
          primary: false,
          child: ExcludeSemantics(child: IgnorePointer(child: scene(context))),
        ),
      ],
    );
  }

  void _expand(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (context) => Material(
          child: SafeArea(
            child: Column(
              children: [
                Expanded(child: _scene(context)),
                Padding(
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  child: CampusButton.icon(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.fullscreen_exit_rounded),
                    label: const Text('收起预览'),
                    variant: CampusButtonVariant.secondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: '放大首页预览',
      child: Material(
        color: Theme.of(context).scaffoldBackgroundColor,
        borderRadius: AppRadius.cardBorder,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const Key('personalization_preview_expand'),
          onTap: () => _expand(context),
          child: SizedBox(
            height: (size.width * 0.68).clamp(225.0, 340.0),
            child: Stack(
              fit: StackFit.expand,
              children: [
                _scene(context),
                Align(
                  alignment: Alignment.bottomRight,
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: Material(
                      color: colors.surfaceContainerHighest,
                      borderRadius: AppRadius.inputBorder,
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpacing.sm),
                        child: Icon(
                          Icons.fullscreen_rounded,
                          color: colors.onSurface,
                        ),
                      ),
                    ),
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
