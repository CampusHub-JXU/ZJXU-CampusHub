import 'package:material_ui/material_ui.dart';

import '../../../core/theme/personalization_controller.dart';
import '../../../shared/widgets/plain_list.dart';
import 'shader_tuning_controls.dart';

class PersonalizationEffectsSection extends StatelessWidget {
  const PersonalizationEffectsSection({super.key, this.showSliders = false});

  /// 是否展示 Shader 参数滑条；默认隐藏，仅保留总开关。
  final bool showSliders;

  @override
  Widget build(BuildContext context) {
    final controller = PersonalizationController.instance;
    return ValueListenableBuilder<bool>(
      valueListenable: controller.shaderEnabled,
      builder: (context, shaderEnabled, _) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          PlainSwitchRow(
            switchKey: const Key('personalization_shader'),
            title: '流体背景',
            titleBadge: '耗电',
            value: shaderEnabled,
            onChanged: controller.setShaderEnabled,
          ),
          if (showSliders && shaderEnabled) ...const [
            ShaderFpsSlider(),
            ShaderAnimationSpeedSlider(),
            ShaderStrengthSlider(),
            ShaderOpacitySlider(),
          ],
        ],
      ),
    );
  }
}
