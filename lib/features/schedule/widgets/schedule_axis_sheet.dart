import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/campus.dart';

import '../../../core/academic/schedule_constants.dart';
import '../../../core/theme/app_design_tokens.dart';
import '../../../core/theme/app_surface_tokens.dart';
import '../../../core/theme/app_typography.dart';

/// 右上角「时间轴缩放」弹层：用滑杆或档位快捷按钮调节课表纵向行高。
///
/// 变更立即回调 [onChanged]，课表网格在弹层后方实时等比缩放并自动持久化。
class ScheduleAxisSheet extends StatefulWidget {
  const ScheduleAxisSheet({
    super.key,
    required this.initialHeight,
    required this.onChanged,
  });

  final double initialHeight;
  final ValueChanged<double> onChanged;

  @override
  State<ScheduleAxisSheet> createState() => _ScheduleAxisSheetState();
}

class _ScheduleAxisSheetState extends State<ScheduleAxisSheet> {
  late double _value = clampScheduleAxisHeight(widget.initialHeight);

  static const _presets = <({double height, String label})>[
    (height: 56, label: '紧凑'),
    (height: 64, label: '标准'),
    (height: 76, label: '宽松'),
    (height: 88, label: '特大'),
  ];

  void _update(double value) {
    final next = clampScheduleAxisHeight(value);
    if (next == _value) return;
    setState(() => _value = next);
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final surfaces = context.appSurfaces;
    final text = context.appText;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.roomy,
          AppSpacing.md,
          AppSpacing.roomy,
          AppSpacing.roomy,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.height_rounded, size: 20, color: surfaces.brand),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '时间轴缩放',
                    style: text.rowTitle.copyWith(
                      color: surfaces.ink1,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  '${_value.round()} dp',
                  key: const ValueKey('schedule-axis-value'),
                  style: text.secondary.copyWith(
                    color: surfaces.ink2,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            CampusSlider(
              key: const ValueKey('schedule-axis-slider'),
              value: _value,
              min: scheduleAxisHeightMin,
              max: scheduleAxisHeightMax,
              onChanged: (value) => _update(
                (value / scheduleAxisHeightStep).round() *
                    scheduleAxisHeightStep,
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                for (final preset in _presets)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.xxs,
                      ),
                      child: _AxisPresetButton(
                        key: ValueKey(
                          'schedule-axis-preset-${preset.height.round()}',
                        ),
                        label: preset.label,
                        height: preset.height,
                        selected: _value == preset.height,
                        onTap: () => _update(preset.height),
                      ),
                    ),
                  ),
              ],
            ),
            Center(
              child: TextButton(
                onPressed: () => _update(scheduleAxisHeightDefault),
                child: const Text('恢复默认'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AxisPresetButton extends StatelessWidget {
  const _AxisPresetButton({
    super.key,
    required this.label,
    required this.height,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final double height;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final surfaces = context.appSurfaces;
    final text = context.appText;
    final radius = BorderRadius.circular(AppRadius.tag);
    return Material(
      color: selected ? surfaces.brandTint : surfaces.card,
      borderRadius: radius,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.compact),
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(
              color: selected ? surfaces.brand : surfaces.matrixLine,
              width: selected ? 1.2 : 0.8,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: text.tag.copyWith(
                  color: selected ? surfaces.brand : surfaces.ink2,
                ),
              ),
              const SizedBox(height: 1),
              Text(
                '${height.round()} dp',
                style: text.tag.copyWith(
                  color: selected ? surfaces.brand : surfaces.ink3,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
