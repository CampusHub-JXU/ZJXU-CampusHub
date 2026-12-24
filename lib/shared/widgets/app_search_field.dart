import 'package:material_ui/material_ui.dart';

import 'package:prism_ui/campus.dart';

class AppSearchField extends StatelessWidget {
  const AppSearchField({
    super.key,
    required this.controller,
    required this.hintText,
    required this.onChanged,
    required this.onClear,
    this.focusNode,

    this.compact = false,

    this.autofocus = false,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String hintText;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  final FocusNode? focusNode;
  final bool compact, autofocus;
  final ValueChanged<String>? onSubmitted;
  @override
  Widget build(BuildContext context) => CampusGlassSearchBar(
    controller: controller,
    hint: hintText,
    onChanged: onChanged,
    onClear: onClear,
    onSubmitted: onSubmitted,
    focusNode: focusNode,
    compact: compact,
    autofocus: autofocus,
  );
}
