import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/app/theme.dart';
import 'package:jxu_campus_hub/core/theme/app_colors.dart';
import 'package:jxu_campus_hub/shared/widgets/app_date_time_picker_sheet.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'showAppDatePicker and showAppTimePicker return selected values',
    (tester) async {
      DateTime? pickedDate;
      TimeOfDay? pickedTime;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkThemeFor(AppColors.primary),
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  TextButton(
                    onPressed: () async {
                      pickedDate = await showAppDatePicker(
                        context,
                        initialDate: DateTime(2026, 5, 10),
                        firstDate: DateTime(2025, 1, 1),
                        lastDate: DateTime(2027, 12, 31),
                      );
                    },
                    child: const Text('选日期'),
                  ),
                  TextButton(
                    onPressed: () async {
                      pickedTime = await showAppTimePicker(
                        context,
                        initialTime: const TimeOfDay(hour: 9, minute: 30),
                      );
                    },
                    child: const Text('选时间'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('选日期'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('app-date-year-wheel')), findsOneWidget);
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(pickedDate, DateTime(2026, 5, 10));

      await tester.tap(find.text('选时间'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('app-time-hour-wheel')), findsOneWidget);
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(pickedTime, const TimeOfDay(hour: 9, minute: 30));
    },
  );
}
