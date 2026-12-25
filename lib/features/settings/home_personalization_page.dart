import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/campus.dart';

import '../../core/theme/app_design_tokens.dart';
import '../../shared/widgets/plain_list.dart';
import 'widgets/personalization_background_section.dart';
import 'widgets/personalization_home_section.dart';

class HomePersonalizationSection extends StatelessWidget {
  const HomePersonalizationSection({super.key, this.homeSceneBuilder});
  final WidgetBuilder? homeSceneBuilder;

  @override
  Widget build(BuildContext context) {
    const controls = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PersonalizationBackgroundSection(),
        SizedBox(height: kPlainListGroupGap),
        PersonalizationHomeSection(),
      ],
    );
    final scene = homeSceneBuilder;
    if (scene == null) return controls;
    return LayoutBuilder(
      builder: (context, box) {
        final preview = _HomePreview(scene: scene);
        if (box.maxWidth >= 560 &&
            MediaQuery.textScalerOf(context).scale(16) <= 20) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 2, child: preview),
              const SizedBox(width: AppSpacing.roomy),
              const Expanded(flex: 3, child: controls),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            preview,
            const SizedBox(height: AppSpacing.md),
            controls,
          ],
        );
      },
    );
  }
}

class _HomePreview extends StatelessWidget {
  const _HomePreview({required this.scene});
  final WidgetBuilder scene;

  Widget _scene(BuildContext context) => Material(
    color: Theme.of(context).scaffoldBackgroundColor,
    child: MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(padding: MediaQueryData.fromView(View.of(context)).padding),
      child: SafeArea(
        top: false,
        bottom: false,
        child: BackdropGroup(
          child: SingleChildScrollView(
            primary: false,
            child: ExcludeSemantics(
              child: IgnorePointer(child: Builder(builder: scene)),
            ),
          ),
        ),
      ),
    ),
  );

  void _expand(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (context) => Stack(
          fit: StackFit.expand,
          children: [
            _scene(context),
            SafeArea(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: CampusButton.icon(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.fullscreen_exit_rounded),
                    label: const Text('收起预览'),
                    variant: CampusButtonVariant.secondary,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final viewport = MediaQuery.sizeOf(context);
    if (viewport.isEmpty) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(AppRadius.card);
    return LayoutBuilder(
      builder: (context, box) {
        final maxHeight = (viewport.height * .35).clamp(180.0, 380.0);
        final width = math.min(box.maxWidth, maxHeight * viewport.aspectRatio);
        return Center(
          child: Semantics(
            button: true,
            label: '放大首页预览',
            child: GestureDetector(
              key: const Key('personalization_preview_expand'),
              onTap: () => _expand(context),
              child: Container(
                width: width,
                height: width / viewport.aspectRatio,
                decoration: BoxDecoration(
                  borderRadius: radius,
                  boxShadow: [
                    BoxShadow(
                      color: colors.shadow.withValues(alpha: .12),
                      blurRadius: 20,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                foregroundDecoration: BoxDecoration(
                  borderRadius: radius,
                  border: Border.all(color: colors.outlineVariant),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    FittedBox(
                      child: SizedBox.fromSize(
                        size: viewport,
                        child: _scene(context),
                      ),
                    ),
                    Positioned(
                      right: AppSpacing.sm,
                      bottom: AppSpacing.sm,
                      child: IgnorePointer(
                        child: CircleAvatar(
                          radius: 14,
                          backgroundColor: colors.surface,
                          child: Icon(
                            Icons.open_in_full_rounded,
                            size: 15,
                            color: colors.onSurface,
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
      },
    );
  }
}
