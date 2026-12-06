import 'package:material_ui/material_ui.dart';

import '../../core/preferences/preferred_campus.dart';

class PreferredCampusScope extends InheritedWidget {
  const PreferredCampusScope({
    super.key,
    required this.campus,
    required super.child,
  });
  final PreferredCampus campus;
  static PreferredCampus of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<PreferredCampusScope>()
          ?.campus ??
      PreferredCampus.none;
  static String location(BuildContext context, String raw) =>
      stripPreferredCampusPrefix(raw, of(context));

  @override
  bool updateShouldNotify(PreferredCampusScope oldWidget) =>
      campus != oldWidget.campus;
}
