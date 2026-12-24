import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/liquid_glass.dart' as prism;

import '../../../shared/widgets/prism_liquid_glass.dart';

class ScheduleGlass extends StatelessWidget {
  const ScheduleGlass({super.key, required this.child, this.pill = false});
  final Widget child;
  final bool pill;
  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(pill ? 40 : 24);
    return Material(
      type: MaterialType.card,
      elevation: 8,
      shadowColor: Colors.black26,
      color: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: prism.LiquidGlass(
        style: pill
            ? prismPillGlassStyle(context)
            : prismRegularGlassStyle(context),
        borderRadius: radius,
        child: Material(
          color: Theme.of(context).colorScheme.surface.withValues(alpha: .72),
          child: child,
        ),
      ),
    );
  }
}

Future<T?> showScheduleMenu<T>(
  BuildContext anchor, {
  required Widget child,
  required double width,
  bool right = false,
}) {
  final box = anchor.findRenderObject()! as RenderBox;
  final origin = box.localToGlobal(
    Offset.zero,
    ancestor: Navigator.of(
      anchor,
      rootNavigator: true,
    ).overlay!.context.findRenderObject(),
  );
  return showGeneralDialog<T>(
    context: anchor,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(anchor).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 90),
    pageBuilder: (context, _, _) {
      final padding = MediaQuery.paddingOf(context);
      return LayoutBuilder(
        builder: (context, bounds) {
          final w = math.min(width, bounds.maxWidth - padding.horizontal - 16);
          final top = math.max(
            padding.top + 4,
            origin.dy + box.size.height + 2,
          );
          final x = right ? origin.dx + box.size.width - w : origin.dx;
          return Stack(
            children: [
              Positioned(
                left: x.clamp(
                  padding.left + 8,
                  bounds.maxWidth - padding.right - w - 8,
                ),
                top: top,
                width: w,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: math.max(
                      0,
                      bounds.maxHeight - padding.bottom - top - 8,
                    ),
                  ),
                  child: ScheduleGlass(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(8),
                      child: child,
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      );
    },
  );
}
