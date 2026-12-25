import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/campus.dart';

import '../../core/theme/app_design_tokens.dart';

/// 定制下拉选择组件，替代原生 [DropdownButton]。
///
/// Prism 锚点菜单独立处理返回键，保留外层表单和对话框。
/// 展开前会先让当前输入框失焦；若软键盘正在显示，则等键盘收起（或超时）后再
/// 按稳定布局定位菜单，避免菜单被键盘遮挡或随布局抖动错位。
///
/// 全 App 下拉选择的**唯一实现**：筛选条直接使用；表单里传 [label] 得到
/// 「标题在上、撑满宽度」的表单字段形态。不要再使用 `DropdownButton` /
/// `DropdownButtonFormField` / `CupertinoPicker` 底部弹层自建下拉。
class AppDropdown<T> extends StatefulWidget {
  const AppDropdown({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
    this.expanded = false,
    this.prefixIcon,
    this.hint,
    this.label,
    this.inline = false,
  });

  /// 当前选中值。为 `null` 时显示 [hint]。
  final T? value;

  /// 所有可选项。
  final List<AppDropdownItem<T>> items;

  /// 选中项变化回调。
  final ValueChanged<T?>? onChanged;

  /// 是否撑满父容器宽度。
  final bool expanded;

  /// 按钮左侧图标。
  final IconData? prefixIcon;

  /// 未选中时的占位文本。
  final String? hint;

  /// 表单字段标题。非空时渲染在触发按钮上方并强制撑满宽度。
  final String? label;

  /// 列表行内形态：无底色无描边，只显示「当前值 + ⌃⌄」，放在
  /// `PlainListRow.trailing` 里使用（设置类表单：标题在左、值在右）。
  final bool inline;

  @override
  State<AppDropdown<T>> createState() => _AppDropdownState<T>();
}

/// 下拉菜单的一个选项。
class AppDropdownItem<T> {
  const AppDropdownItem({required this.value, required this.label, this.icon});
  final T value;
  final String label;
  final IconData? icon;
}

class _AppDropdownState<T> extends State<AppDropdown<T>>
    with WidgetsBindingObserver {
  /// 等待软键盘收起的最长时间，超时后按当前布局直接展开。
  static const _keyboardWaitTimeout = Duration(milliseconds: 450);

  bool _isOpen = false;

  bool _waitingForKeyboard = false;
  Timer? _keyboardTimer;

  final _buttonKey = GlobalKey();

  @override
  void dispose() {
    _cancelKeyboardWait();
    super.dispose();
  }

  AppDropdownItem<T>? get _selectedItem {
    if (widget.value == null) return null;
    return widget.items.where((item) => item.value == widget.value).firstOrNull;
  }

  double get _keyboardInset {
    final view = View.maybeOf(context);
    if (view == null) return 0;
    return view.viewInsets.bottom / view.devicePixelRatio;
  }

  void _openOverlay() {
    if (_waitingForKeyboard || _isOpen) return;
    // 先让输入框失焦（收起 IME），否则菜单可能被键盘遮挡。
    FocusManager.instance.primaryFocus?.unfocus();
    if (_keyboardInset > 0) {
      _waitingForKeyboard = true;
      WidgetsBinding.instance.addObserver(this);
      _keyboardTimer = Timer(_keyboardWaitTimeout, _finishKeyboardWait);
      return;
    }
    _showOverlay();
  }

  @override
  void didChangeMetrics() {
    if (_waitingForKeyboard && _keyboardInset <= 0) {
      // 等布局随键盘收起重排完成后再取按钮位置。
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _finishKeyboardWait(),
      );
    }
  }

  void _finishKeyboardWait() {
    if (!_waitingForKeyboard) return;
    _cancelKeyboardWait();
    if (mounted && !_isOpen) _showOverlay();
  }

  void _cancelKeyboardWait() {
    if (!_waitingForKeyboard) return;
    _waitingForKeyboard = false;
    _keyboardTimer?.cancel();
    _keyboardTimer = null;
    WidgetsBinding.instance.removeObserver(this);
  }

  Future<void> _showOverlay() async {
    final anchor = _buttonKey.currentContext;
    if (anchor == null || ModalRoute.isCurrentOf(context) == false) return;
    // 用选项对象区分取消与选中了值为 null 的选项。
    final items = widget.items;
    setState(() => _isOpen = true);
    final picked = await showCampusGlassMenu<AppDropdownItem<T>>(
      anchor,
      menuKey: const ValueKey('app-dropdown-menu'),
      anchorGap: 4,
      width: math.max(anchor.size!.width + 80, 168),
      maxHeight: 320,
      selected: _selectedItem,
      items: {for (final item in items) item: item.label},
      icons: {for (final item in items) item: ?item.icon},
    );
    if (!mounted) return;
    setState(() => _isOpen = false);
    if (picked != null) widget.onChanged?.call(picked.value);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final selectedItem = _selectedItem;
    final label = selectedItem?.label ?? widget.hint ?? '';
    final hasSelection = selectedItem != null;
    final enabled = widget.onChanged != null && widget.items.isNotEmpty;
    final fieldLabel = widget.label;

    if (widget.inline) {
      return _InlineDropdownButton(
        key: _buttonKey,
        label: label,
        hasSelection: hasSelection,
        colorScheme: cs,
        onTap: enabled ? _openOverlay : null,
      );
    }
    final button = _DropdownButton(
      key: _buttonKey,
      label: label,
      hasSelection: hasSelection,
      isOpen: _isOpen,
      prefixIcon: widget.prefixIcon,
      expanded: widget.expanded || fieldLabel != null,
      colorScheme: cs,
      onTap: enabled ? _openOverlay : null,
    );
    if (fieldLabel == null) return button;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(
            left: AppSpacing.xs,
            bottom: AppSpacing.compact,
          ),
          child: Text(
            fieldLabel,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: cs.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        button,
      ],
    );
  }
}

/// 下拉按钮部分。单独抽出以便测试。
class _DropdownButton extends StatelessWidget {
  const _DropdownButton({
    super.key,
    required this.label,
    required this.hasSelection,
    required this.isOpen,
    required this.prefixIcon,
    required this.expanded,
    required this.colorScheme,
    required this.onTap,
  });

  final String label;
  final bool hasSelection;
  final bool isOpen;
  final IconData? prefixIcon;
  final bool expanded;
  final ColorScheme colorScheme;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = colorScheme;
    return Opacity(
      opacity: onTap == null ? 0.5 : 1,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          splashFactory: InkRipple.splashFactory,
          borderRadius: BorderRadius.circular(AppRadius.input),
          child: Container(
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(AppRadius.input),
              border: Border.all(
                color: isOpen
                    ? cs.primary.withValues(alpha: 0.6)
                    : cs.outlineVariant.withValues(alpha: 0.4),
                width: isOpen ? 1.4 : 0.8,
              ),
            ),
            child: Row(
              mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
              children: [
                if (prefixIcon != null) ...[
                  Icon(prefixIcon, size: 18, color: cs.onSurfaceVariant),
                  const SizedBox(width: 8),
                ],
                if (expanded)
                  Expanded(child: _buildLabel(cs, label, hasSelection))
                else
                  _buildLabel(cs, label, hasSelection),
                const SizedBox(width: 8),
                AnimatedRotation(
                  turns: isOpen ? 0.5 : 0,
                  duration: isOpen
                      ? const Duration(milliseconds: 170)
                      : const Duration(milliseconds: 110),
                  curve: Curves.easeOutCubic,
                  child: _SelectorArrow(color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLabel(ColorScheme cs, String label, bool hasSelection) {
    return Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
        color: hasSelection ? cs.onSurface : cs.onSurfaceVariant,
      ),
    );
  }
}

/// 列表行内的下拉触发器：值 + 上下箭头，无底色无描边。
class _InlineDropdownButton extends StatelessWidget {
  const _InlineDropdownButton({
    super.key,
    required this.label,
    required this.hasSelection,
    required this.colorScheme,
    required this.onTap,
  });

  final String label;
  final bool hasSelection;
  final ColorScheme colorScheme;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = colorScheme;
    final color = hasSelection ? cs.onSurfaceVariant : cs.outline;
    return Opacity(
      opacity: onTap == null ? 0.5 : 1,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.input),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.compact),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(color: color),
                  ),
                ),
                const SizedBox(width: 4),
                _SelectorArrow(color: color, paired: true),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SelectorArrow extends StatelessWidget {
  const _SelectorArrow({required this.color, this.paired = false});
  final Color color;
  final bool paired;
  @override
  Widget build(BuildContext context) => SizedBox.square(
    key: ValueKey(paired ? 'selector.arrows' : 'selector.arrow'),
    dimension: paired ? 18 : 20,
    child: CustomPaint(painter: _ChevronPainter(color, paired)),
  );
}

class _ChevronPainter extends CustomPainter {
  const _ChevronPainter(this.color, this.paired);
  final Color color;
  final bool paired;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final center = size.center(Offset.zero);
    void draw(double y, double dy) {
      final tip = center + Offset(0, y);
      canvas.drawPath(
        Path()
          ..moveTo(tip.dx - dy.abs(), tip.dy + dy)
          ..lineTo(tip.dx, tip.dy)
          ..lineTo(tip.dx + dy.abs(), tip.dy + dy),
        paint,
      );
    }

    if (paired) draw(-5.5, 3.5);
    draw(paired ? 5.5 : 2.5, paired ? -3.5 : -5);
  }

  @override
  bool shouldRepaint(_ChevronPainter oldDelegate) =>
      color != oldDelegate.color || paired != oldDelegate.paired;
}
