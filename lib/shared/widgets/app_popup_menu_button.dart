import 'dart:ui' show SemanticsRole;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_design_tokens.dart';
import 'app_menu_transition.dart';

/// A modal Material menu with a fixed-size surface throughout its transition.
class AppPopupMenuButton<T> extends StatefulWidget {
  const AppPopupMenuButton({
    super.key,
    this.tooltip,
    this.icon,
    this.child,
    this.borderRadius,
    this.initialValue,
    required this.itemBuilder,
    required this.onSelected,
  });

  final String? tooltip;
  final Widget? icon;
  final Widget? child;
  final BorderRadius? borderRadius;
  final T? initialValue;
  final PopupMenuItemBuilder<T> itemBuilder;
  final ValueChanged<T> onSelected;

  @override
  State<AppPopupMenuButton<T>> createState() => _AppPopupMenuButtonState<T>();
}

class _AppPopupMenuButtonState<T> extends State<AppPopupMenuButton<T>> {
  bool _expanded = false;

  Future<void> _open() async {
    final items = widget.itemBuilder(context);
    if (items.isEmpty || _expanded) return;
    final navigator = Navigator.of(context);
    final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
    final themes = InheritedTheme.capture(from: context, to: navigator.context);
    final labels = MaterialLocalizations.of(context);
    final initialValue = widget.initialValue;
    Rect anchor = Rect.zero;
    final route = _MenuRoute<T>(
      barrierLabel: labels.menuDismissLabel,
      builder: (routeContext, animation) {
        final button = mounted
            ? context.findRenderObject() as RenderBox?
            : null;
        if (button != null && button.attached && overlay.attached) {
          anchor =
              button.localToGlobal(Offset.zero, ancestor: overlay) &
              button.size;
        }
        return themes.wrap(
          Builder(
            builder: (context) {
              final style = PopupMenuTheme.of(context);
              final cs = Theme.of(context).colorScheme;
              final padding =
                  MediaQuery.paddingOf(context) + const EdgeInsets.all(8);
              final subScreen =
                  DisplayFeatureSubScreen.subScreensInBounds(
                    Offset.zero & overlay.size,
                    DisplayFeatureSubScreen.avoidBounds(MediaQuery.of(context)),
                  ).reduce(
                    (a, b) =>
                        (a.center - anchor.center).distanceSquared <=
                            (b.center - anchor.center).distanceSquared
                        ? a
                        : b,
                  );
              final right =
                  anchor.center.dx > overlay.size.width / 2 ||
                  (anchor.center.dx == overlay.size.width / 2 &&
                      Directionality.of(context) == TextDirection.rtl);
              return CustomSingleChildLayout(
                delegate: _MenuPosition(
                  anchor,
                  padding.deflateRect(subScreen),
                  right,
                ),
                child: AppMenuTransition(
                  animation: animation,
                  alignment: right ? Alignment.topRight : Alignment.topLeft,
                  child: Material(
                    type: MaterialType.card,
                    color: style.color ?? cs.surfaceContainerHigh,
                    elevation: style.elevation ?? 6,
                    clipBehavior: Clip.antiAlias,
                    shape:
                        style.shape ??
                        RoundedRectangleBorder(
                          borderRadius: AppRadius.cardBorder,
                          side: BorderSide(
                            color: cs.outlineVariant.withValues(alpha: 0.3),
                          ),
                        ),
                    shadowColor: style.shadowColor ?? cs.shadow,
                    surfaceTintColor: style.surfaceTintColor,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minWidth: 120,
                        maxWidth: 280,
                      ),
                      child: IntrinsicWidth(
                        stepWidth: 48,
                        child: Semantics(
                          role: SemanticsRole.menu,
                          scopesRoute: true,
                          namesRoute: true,
                          explicitChildNodes: true,
                          label: switch (Theme.of(context).platform) {
                            TargetPlatform.iOS || TargetPlatform.macOS => null,
                            _ => labels.popupMenuLabel,
                          },
                          child: SingleChildScrollView(
                            padding:
                                style.menuPadding ?? const EdgeInsets.all(4),
                            child: ListBody(
                              children: [
                                for (final item in items)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 1,
                                    ),
                                    child: ClipRRect(
                                      borderRadius: AppRadius.chipBorder,
                                      child:
                                          initialValue != null &&
                                              item.represents(initialValue)
                                          ? DecoratedBox(
                                              decoration: BoxDecoration(
                                                color: cs.primaryContainer
                                                    .withValues(alpha: 0.55),
                                                borderRadius:
                                                    AppRadius.chipBorder,
                                              ),
                                              child: _compactItem(item),
                                            )
                                          : _compactItem(item),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
    setState(() => _expanded = true);
    final value = await navigator.push(route);
    if (!mounted) return;
    setState(() => _expanded = false);
    if (value != null) widget.onSelected(value);
  }

  PopupMenuEntry<T> _compactItem(PopupMenuEntry<T> entry) {
    if (entry.runtimeType != PopupMenuItem<T>) return entry;
    final item = entry as PopupMenuItem<T>;
    if (item.height != kMinInteractiveDimension) return entry;
    return PopupMenuItem<T>(
      key: item.key,
      value: item.value,
      onTap: item.onTap,
      enabled: item.enabled,
      height: 38,
      padding: item.padding ?? const EdgeInsets.symmetric(horizontal: 14),
      textStyle: item.textStyle,
      labelTextStyle: item.labelTextStyle,
      mouseCursor: item.mouseCursor,
      child: item.child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tooltip =
        widget.tooltip ?? MaterialLocalizations.of(context).showMenuTooltip;
    final child = widget.child;
    if (child != null) {
      return Semantics(
        button: true,
        enabled: true,
        expanded: _expanded,
        child: Tooltip(
          message: tooltip,
          child: InkWell(
            borderRadius: widget.borderRadius ?? AppRadius.chipBorder,
            onTap: _open,
            child: child,
          ),
        ),
      );
    }
    return IconButton(
      key: StandardComponentType.moreButton.key,
      tooltip: tooltip,
      padding: const EdgeInsets.all(8),
      icon: Semantics(
        expanded: _expanded,
        child: widget.icon ?? Icon(Icons.adaptive.more),
      ),
      onPressed: _open,
    );
  }
}

class _MenuRoute<T> extends PopupRoute<T> {
  _MenuRoute({required this.barrierLabel, required this.builder});
  final Widget Function(BuildContext, Animation<double>) builder;
  @override
  final String barrierLabel;
  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => true;
  @override
  Duration get transitionDuration => AppMenuTransition.duration;
  @override
  Duration get reverseTransitionDuration => AppMenuTransition.reverseDuration;
  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => builder(context, animation);
}

class _MenuPosition extends SingleChildLayoutDelegate {
  _MenuPosition(this.anchor, this.bounds, this.right);
  final Rect anchor;
  final Rect bounds;
  final bool right;
  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.loose(bounds.size);
  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    (right ? anchor.right - childSize.width : anchor.left)
        .clamp(bounds.left, bounds.right - childSize.width)
        .toDouble(),
    anchor.top.clamp(bounds.top, bounds.bottom - childSize.height).toDouble(),
  );
  @override
  bool shouldRelayout(_MenuPosition oldDelegate) =>
      oldDelegate.anchor != anchor ||
      oldDelegate.bounds != bounds ||
      oldDelegate.right != right;
}
