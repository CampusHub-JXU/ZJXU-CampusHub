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
      body: Align(
        alignment: Alignment.topCenter,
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
    final colors = Theme.of(context).colorScheme;
    const frameWidth = 3.0;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.sheet),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            colors.primaryContainer.withValues(alpha: .72),
            colors.surfaceContainerLow,
          ],
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              button: true,
              label: '放大首页预览',
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadius.card),
                  boxShadow: [
                    BoxShadow(
                      color: colors.shadow.withValues(alpha: .13),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                  border: Border.all(color: colors.surface, width: frameWidth),
                ),
                child: Material(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  borderRadius: BorderRadius.circular(
                    AppRadius.card - frameWidth,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: const Key('personalization_preview_expand'),
                    onTap: () => _expand(context),
                    child: AspectRatio(
                      aspectRatio: 390 / 560,
                      child: FittedBox(
                        child: SizedBox(
                          width: 390,
                          height: 560,
                          child: _scene(context),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '首页预览',
                  style: Theme.of(context).textTheme.titleLarge
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 18),
                CampusButton.icon(
                  onPressed: () => _expand(context),
                  icon: const Icon(Icons.fullscreen_rounded),
                  label: const Text('放大'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
