import 'package:prism_ui/campus.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/app_typography.dart';

/// 分组列表页的左右留白，即 [AppSpacing.listGutter]（保留旧名兼容调用方）。
const double kPlainListGutter = AppSpacing.listGutter;

/// 分组之间的留白，即 [AppSpacing.listGroupGap]。
const double kPlainListGroupGap = AppSpacing.listGroupGap;

/// 行内左右内边距：图标与文字都从这条竖线起排。
const double kPlainListRowInset = 16;

class PlainListGroup extends StatelessWidget {
  const PlainListGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => CampusListGroup(children: children);
}

/// 分组标题保留读屏标题语义。
class PlainSectionHeader extends StatelessWidget {
  const PlainSectionHeader(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      header: true,
      child: CampusSectionHeader(
        title,
        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      ),
    );
  }
}

/// 列表行：标题在左；右侧依次是灰色值 [value]、自定义控件 [trailing]、箭头。
///
/// 值放右侧、不写成句子（「开学日  9月1日」）。[subtitle] 只留给确实需要
/// 解释的例外情况，默认不用。箭头默认在可点且没有 [trailing] 时出现。
class PlainListRow extends StatelessWidget {
  const PlainListRow({
    super.key,
    required this.title,
    this.subtitle,
    this.value,
    this.valueKey,
    this.emphasizeValue = false,
    this.trailing,
    this.onTap,
    this.titleColor,
    this.showChevron,
    this.leading,
    this.titleBadge,
  });

  /// 行首图标（通常是 `AppIconBadge` 小号），tab 页用它对齐功能区的磁贴。
  final Widget? leading;

  final String title;
  final String? subtitle;
  final String? value;
  final Key? valueKey;

  /// 值需要引起注意时（如「发现新版本」）改用主题色。
  final bool emphasizeValue;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Color? titleColor;
  final bool? showChevron;

  /// 标题后的小标签（如「耗电」），用 tertiaryContainer 色块提示代价。
  final String? titleBadge;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MergeSemantics(
      child: CampusListTile(
        title: title,
        subtitle: subtitle,
        leading: leading,
        trailing: trailing,
        onTap: onTap,
        titleColor: titleColor,
        showChevron: showChevron,
        badge: titleBadge == null ? null : PlainTag(titleBadge!),
        value: value == null
            ? null
            : Text(
                value!,
                key: valueKey,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  fontWeight: emphasizeValue
                      ? FontWeight.w600
                      : FontWeight.w400,
                  color: emphasizeValue ? cs.primary : cs.onSurfaceVariant,
                ),
              ),
      ),
    );
  }
}

/// 行内小标签：tertiaryContainer 底 + 11 w600（`AppTypography.tag`）。
class PlainTag extends StatelessWidget {
  const PlainTag(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.tertiaryContainer,
        borderRadius: BorderRadius.circular(AppRadius.control),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xs,
          vertical: AppSpacing.xxs / 2,
        ),
        child: Text(
          label,
          style: context.appText.tag.copyWith(color: cs.onTertiaryContainer),
        ),
      ),
    );
  }
}

/// 开关行：点整行即切换，开关本身挂 [switchKey] 便于测试定位。
///
/// [enabled] 为 false 时整行与开关一起置灰不可用（前置条件未满足、原生调用
/// 在途等）。
class PlainSwitchRow extends StatelessWidget {
  const PlainSwitchRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.titleBadge,
    this.switchKey,
    this.enabled = true,
  });

  final String title;
  final String? subtitle;
  final String? titleBadge;
  final bool value;
  final ValueChanged<bool> onChanged;
  final Key? switchKey;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return CampusSwitchTile(
      title: title,
      subtitle: subtitle,
      badge: titleBadge == null ? null : PlainTag(titleBadge!),
      switchKey: switchKey,
      value: value,
      onChanged: enabled ? onChanged : null,
    );
  }
}

/// 滑条行：标题在左、当前值在右（等宽数字），滑条下挂整行宽。
class PlainSliderRow extends StatelessWidget {
  const PlainSliderRow({
    super.key,
    required this.title,
    required this.value,
    required this.valueLabel,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
    this.divisions,
    this.sliderKey,
  });

  final String title;
  final double value;
  final String valueLabel;
  final ValueChanged<double> onChanged;
  final double min;
  final double max;
  final int? divisions;
  final Key? sliderKey;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: kPlainListRowInset),
            child: Row(
              children: [
                Expanded(child: Text(title, style: context.appText.listTitle)),
                const SizedBox(width: 12),
                Text(
                  valueLabel,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: kPlainListRowInset),
            child: CampusSlider(
              key: sliderKey,
              value: value.clamp(min, max),
              min: min,
              max: max,
              onChanged: (next) {
                final steps = divisions;
                if (steps == null) {
                  onChanged(next);
                  return;
                }
                final step = (max - min) / steps;
                onChanged(
                  (min + ((next - min) / step).round() * step).clamp(min, max),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
