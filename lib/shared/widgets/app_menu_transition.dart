import 'package:material_ui/material_ui.dart';

/// Both overlay dropdowns and popup routes lay out the full menu before painting.
class AppMenuTransition extends StatefulWidget {
  const AppMenuTransition({
    super.key,
    required this.animation,
    required this.alignment,
    required this.child,
  });

  static const duration = Duration(milliseconds: 140);
  static const reverseDuration = Duration(milliseconds: 95);
  final Animation<double> animation;
  final Alignment alignment;
  final Widget child;

  @override
  State<AppMenuTransition> createState() => _AppMenuTransitionState();
}

class _AppMenuTransitionState extends State<AppMenuTransition> {
  late CurvedAnimation progress = _curve();
  static final scale = Tween<double>(begin: .96, end: 1);

  CurvedAnimation _curve() => CurvedAnimation(
    parent: widget.animation,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeIn,
  );

  @override
  void didUpdateWidget(AppMenuTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animation != oldWidget.animation) {
      progress.dispose();
      progress = _curve();
    }
  }

  @override
  void dispose() {
    progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: progress,
    child: ScaleTransition(
      scale: progress.drive(scale),
      alignment: widget.alignment,
      child: widget.child,
    ),
  );
}
