import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app_theme_controller.dart';
import '../personalization_controller.dart';
import 'home_ambient_background.dart';
import 'home_fluid_background.dart';

class HomeBackgroundLayer extends StatelessWidget {
  const HomeBackgroundLayer({
    super.key,
    required this.path,
    this.style = HomeBackgroundStyle.custom,
    this.errorBuilder,
    this.scrollController,
  });

  /// 壁纸路径；为 null 时仅渲染流体 Shader（不可用时回退 [HomeAmbientBackground]）。
  final String? path;
  final HomeBackgroundStyle style;
  final WidgetBuilder? errorBuilder;

  /// 宿主页面滚动控制器：透传给流体 Shader，滚动 / 出视口时让背景暂停出帧。
  final ScrollController? scrollController;

  @override
  Widget build(BuildContext context) {
    final prefs = PersonalizationController.instance;
    if (!style.animated) {
      return ListenableBuilder(
        listenable: Listenable.merge([
          prefs.backgroundOpacity,
          prefs.backgroundAlignment,
          prefs.backgroundFit,
          prefs.backgroundScale,
        ]),
        builder: (context, _) => Opacity(
          opacity: prefs.backgroundOpacity.value,
          child: _buildImage(
            context,
            prefs.backgroundAlignment.value,
            prefs.backgroundFit.value,
            prefs.backgroundScale.value,
          ),
        ),
      );
    }
    final seed = AppThemeController.instance.seedColor;
    return ListenableBuilder(
      listenable: Listenable.merge([
        seed,
        prefs.shaderStrength,
        prefs.shaderOpacity,
        prefs.shaderAnimationSpeed,
        prefs.shaderFps,
      ]),
      builder: (context, _) => HomeFluidBackground(
        style: style,
        intensity: prefs.shaderStrength.value,
        themeColor: seed.value,
        monetColors: null,
        isDarkMode: Theme.of(context).brightness == Brightness.dark,
        opacity: prefs.shaderOpacity.value,
        animationSpeed: prefs.shaderAnimationSpeed.value,
        targetFps: style == HomeBackgroundStyle.fluid
            ? prefs.shaderFps.value
            : 30,
        idleFps: style == HomeBackgroundStyle.soft ? 10 : 15,
        scrollController: scrollController,
        fallback: const HomeAmbientBackground(),
      ),
    );
  }

  Widget _buildImage(
    BuildContext context,
    Alignment alignment,
    HomeBackgroundFit fit,
    double scale,
  ) {
    final path = this.path;
    if (path == null) return const HomeAmbientBackground();
    final image = LayoutBuilder(
      builder: (context, constraints) {
        final offset = Offset(
          alignment.x * constraints.maxWidth * 0.5,
          alignment.y * constraints.maxHeight * 0.5,
        );
        // 原图保真存储，decode 尺寸在渲染层收敛（PRD §19），
        // 上限 2160px 避免大屏/高 DPR 一次性解出超大位图。
        final decodeWidth =
            (constraints.maxWidth * MediaQuery.devicePixelRatioOf(context))
                .round()
                .clamp(1, 2160);
        return Transform.translate(
          offset: offset,
          child: Transform.scale(
            scale: scale,
            child: Image.file(
              File(path),
              fit: fit.boxFit,
              alignment: Alignment.center,
              cacheWidth: decodeWidth,
              errorBuilder: (_, _, _) {
                return errorBuilder?.call(context) ?? const SizedBox.expand();
              },
            ),
          ),
        );
      },
    );
    if (!_usesWhiteEdgeFill(fit)) return image;
    return ColoredBox(color: Colors.white, child: image);
  }

  bool _usesWhiteEdgeFill(HomeBackgroundFit fit) {
    return fit == HomeBackgroundFit.contain ||
        fit == HomeBackgroundFit.none ||
        fit == HomeBackgroundFit.fitWidth;
  }
}
