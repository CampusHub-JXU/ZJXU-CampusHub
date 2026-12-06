import 'dart:ui' show SemanticsRole;

import 'package:material_ui/material_ui.dart';

import 'app_menu_transition.dart';

/// A modal Material menu with a fixed-size surface throughout its transition.
class AppPopupMenuButton<T> extends StatefulWidget {
  const AppPopupMenuButton({
    super.key,
    this.tooltip,
    this.icon,
    this.child,
    this.initialValue,
    required this.itemBuilder,
    required this.onSelected,
  });

  final String? tooltip;
  final Widget? icon;
  final Widget? child;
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
                    color:
                        style.color ??
                        Theme.of(context).colorScheme.surfaceContainer,
                    elevation: style.elevation ?? 3,
                    shape:
                        style.shape ??
                        RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(4),
                        ),
                    shadowColor: style.shadowColor,
                    surfaceTintColor: style.surfaceTintColor,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minWidth: 112,
                        maxWidth: 280,
                      ),
                      child: IntrinsicWidth(
                        stepWidth: 56,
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
                                style.menuPadding ??
                                const EdgeInsets.symmetric(vertical: 8),
                            child: ListBody(
                              children: [
                                for (final item in items)
                                  if (initialValue != null &&
                                      item.represents(initialValue))
                                    ColoredBox(
                                      color: Theme.of(context).highlightColor,
                                      child: item,
                                    )
                                  else
                                    item,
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
          child: InkWell(onTap: _open, child: child),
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
