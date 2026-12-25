import 'package:prism_ui/campus.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_design_tokens.dart';
import '../../../core/theme/app_preferences_controller.dart';
import '../../../core/theme/text_scale_controller.dart';
import '../../../shared/widgets/app_feedback.dart';
import '../../../shared/widgets/plain_list.dart';
import 'hsv_color_picker_sheet.dart';
import 'personalization_icon_section.dart';
import 'theme_color_list.dart';
import 'theme_mode_thumbnails.dart';

/// 「外观」页的主题区（PRD 0.7.0 §16）。
///
/// 从原 `ThemeSettingsPage` 抽出的无 Scaffold 内容块，供外观页与其他容器复用。
class ThemeSettingsSections extends StatefulWidget {
  const ThemeSettingsSections({super.key});

  @override
  State<ThemeSettingsSections> createState() => _ThemeSettingsSectionsState();
}

class _ThemeSettingsSectionsState extends State<ThemeSettingsSections> {
  bool _textScaleEnabled = false;

  AppPreferencesController get _ctrl => AppPreferencesController.instance;

  @override
  void initState() {
    super.initState();
    final current = _ctrl.state.textScale;
    _textScaleEnabled =
        (current - TextScaleController.defaultScaleFactor).abs() > 0.001;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final prefs = _ctrl.state;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const PlainSectionHeader('主题模式'),
            ThemeModeThumbnails(
              selected: prefs.themeMode,
              onChanged: _ctrl.setThemeMode,
            ),
            const SizedBox(height: kPlainListGroupGap),
            const PlainSectionHeader('液态玻璃'),
            CampusGlassSegmentedControl<LiquidGlassMode>(
              items: const {
                LiquidGlassMode.off: '无',
                LiquidGlassMode.standard: '标准',
                LiquidGlassMode.ultra: '极致',
              },
              value: prefs.liquidGlassMode,
              onChanged: _ctrl.setLiquidGlassMode,
            ),
            if (prefs.reduceMotion || MediaQuery.disableAnimationsOf(context))
              const Text('已减弱动态效果，暂用实底'),
            if (prefs.liquidGlassMode != LiquidGlassMode.off &&
                !prefs.reduceMotion &&
                !MediaQuery.disableAnimationsOf(context)) ...[
              const SizedBox(height: kPlainListGroupGap),
              const PlainSectionHeader('玻璃通透度'),
              CampusGlassSegmentedControl<CampusGlassLevel>(
                items: const {
                  CampusGlassLevel.clear: '清透',
                  CampusGlassLevel.balanced: '均衡',
                  CampusGlassLevel.frosted: '磨砂',
                },
                value: prefs.glassLevel,
                onChanged: _ctrl.setGlassLevel,
              ),
            ],
            const SizedBox(height: kPlainListGroupGap),
            const _GlassPreview(),
            const SizedBox(height: kPlainListGroupGap),
            const PlainSectionHeader('主题色彩'),
            ThemeColorList(
              colorSource: prefs.colorSource,
              paletteIndex: prefs.paletteIndex,
              customSeedColor: prefs.customSeedColor,
              onSelectPreset: _ctrl.setPaletteIndex,
              onTapCustom: () => _openCustomColorPicker(prefs),
            ),
            const SizedBox(height: kPlainListGroupGap),
            const PersonalizationIconSection(),
            const SizedBox(height: kPlainListGroupGap),
            const PlainSectionHeader('显示与排版'),
            CampusListGroup(
              children: [
                CampusSwitchTile(
                  title: '深色主题纯黑背景',
                  value: prefs.pureBlack,
                  onChanged: _ctrl.setPureBlack,
                ),
                CampusSwitchTile(
                  title: '减弱动态效果',
                  value: prefs.reduceMotion,
                  onChanged: _ctrl.setReduceMotion,
                ),
                ..._buildTextScale(prefs),
                if (kDebugMode)
                  CampusListTile(
                    title: '组件库样板页（CampusUI）',
                    onTap: () => context.pushNamed('ui-gallery'),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }

  Future<void> _openCustomColorPicker(AppPreferences prefs) async {
    final initialColor = prefs.colorSource == AppColorPreference.custom
        ? prefs.customSeedColor
        : prefs.seedColor;
    final selected = await showHsvColorPickerSheet(
      context,
      initialColor: initialColor,
    );
    if (selected == null) return;

    await _ctrl.setCustomSeedColor(selected);
    if (!mounted) return;
    AppFeedback.toast(context, '自定义主题色已保存');
  }

  List<Widget> _buildTextScale(AppPreferences prefs) {
    final scaleFactor = prefs.textScale;
    final defaultLabel = _formatScale(TextScaleController.defaultScaleFactor);
    return [
      CampusSwitchTile(
        title: '文本缩放',
        subtitle: _textScaleEnabled ? '默认 $defaultLabel' : null,
        value: _textScaleEnabled,
        onChanged: (value) {
          setState(() => _textScaleEnabled = value);
          if (!value) {
            _ctrl.setTextScale(TextScaleController.defaultScaleFactor);
          }
        },
      ),
      if (_textScaleEnabled) ...[
        Column(
          children: [
            CampusListTile(
              title: '缩放比例',
              trailing: Text(_formatScale(scaleFactor)),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              child: CampusSlider(
                value: scaleFactor,
                min: TextScaleController.minScaleFactor,
                max: TextScaleController.maxScaleFactor,
                onChanged: _ctrl.setTextScale,
              ),
            ),
          ],
        ),
        CampusListTile(
          title: '恢复默认缩放',
          trailing: Text(defaultLabel),
          onTap: () =>
              _ctrl.setTextScale(TextScaleController.defaultScaleFactor),
        ),
      ],
    ];
  }

  String _formatScale(double value) => '${(value * 100).round()}%';
}

/// The same surface as the app's floating controls, over high-contrast detail.
class _GlassPreview extends StatefulWidget {
  const _GlassPreview();
  @override
  State<_GlassPreview> createState() => _GlassPreviewState();
}

class _GlassPreviewState extends State<_GlassPreview> {
  double position = 0;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      label: '玻璃实时预览，左右拖动查看效果',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: Container(
          height: 112,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomLeft,
              end: Alignment.topRight,
              colors: [colors.primary, colors.tertiary, colors.inversePrimary],
            ),
          ),
          child: LayoutBuilder(
            builder: (context, box) {
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragUpdate: (event) => setState(() {
                  position = (position + event.delta.dx / (box.maxWidth * .25))
                      .clamp(-1.0, 1.0);
                }),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Positioned(
                      left: box.maxWidth * .32,
                      top: -28,
                      child: Transform.rotate(
                        angle: .48,
                        child: SizedBox(
                          width: 72,
                          height: 180,
                          child: ColoredBox(color: colors.tertiaryContainer),
                        ),
                      ),
                    ),
                    ExcludeSemantics(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.lg,
                        ),
                        child: FittedBox(
                          child: Text(
                            'CampusHub',
                            style: TextStyle(
                              color: colors.onPrimary,
                              fontSize: 58,
                              fontWeight: FontWeight.w900,
                              letterSpacing: -3,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Align(
                      alignment: Alignment(position, 0),
                      child: FractionallySizedBox(
                        widthFactor: .5,
                        child: const CampusGlassCard(
                          key: Key('glass_preview'),
                          radius: AppRadius.pill,
                          child: SizedBox(height: 80),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
