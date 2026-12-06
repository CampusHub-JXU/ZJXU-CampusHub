import 'package:material_ui/material_ui.dart';

import '../../core/preferences/preferred_campus.dart';
import '../../core/theme/app_preferences_controller.dart';
import 'app_dropdown.dart';
import 'plain_list.dart';

class PreferredCampusRow extends StatelessWidget {
  const PreferredCampusRow({super.key});

  @override
  Widget build(BuildContext context) {
    final prefs = AppPreferencesController.instance;
    return ListenableBuilder(
      listenable: prefs,
      builder: (context, _) => PlainListRow(
        title: '所在校区',
        trailing: AppDropdown<PreferredCampus>(
          inline: true,
          value: prefs.state.preferredCampus,
          items: [
            for (final campus in PreferredCampus.values)
              AppDropdownItem(value: campus, label: campus.label),
          ],
          onChanged: (campus) {
            if (campus != null) prefs.setPreferredCampus(campus);
          },
        ),
      ),
    );
  }
}
