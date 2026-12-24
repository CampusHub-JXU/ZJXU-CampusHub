import 'package:prism_ui/campus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/app/theme.dart';
import 'package:jxu_campus_hub/features/settings/widgets/semester_start_picker_sheet.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final align = find.byKey(const ValueKey('align-monday-button'));
  late Future<DateTime?> result;

  Future<void> openPicker(
    WidgetTester tester,
    DateTime initial, {
    double textScale = 1,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const Scaffold(),
      ),
    );
    result = showSemesterStartPickerSheet(
      tester.element(find.byType(Scaffold)),
      initialDate: initial,
    );
    await tester.pumpAndSettle();
  }

  testWidgets('描边按钮跨年对齐到本周一，点确定才返回日期', (tester) async {
    await openPicker(tester, DateTime(2026, 1, 1, 12));
    expect(tester.widget<CampusButton>(align).onPressed, isNotNull);
    expect(
      find.descendant(of: align, matching: find.byType(Icon)),
      findsOneWidget,
    );
    expect(find.text('对齐周一'), findsOneWidget);
    await tester.tap(align);
    await tester.pumpAndSettle();
    expect(find.text('2025 年 12 月 29 日 · 周一'), findsOneWidget);
    expect(tester.widget<CampusButton>(align).onPressed, isNull);
    await tester.tap(find.widgetWithText(CampusButton, '确定'));
    await tester.pumpAndSettle();
    expect(await result, DateTime(2025, 12, 29));
  });

  testWidgets('周一禁用对齐，滚轮切换到周二后可直接确认周二', (tester) async {
    await openPicker(tester, DateTime(2026, 9, 7));
    expect(tester.widget<CampusButton>(align).onPressed, isNull);
    expect(find.text('已是周一'), findsOneWidget);
    await tester.tap(find.text('08 日'));
    await tester.pumpAndSettle();
    expect(tester.widget<CampusButton>(align).onPressed, isNotNull);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(await result, DateTime(2026, 9, 8));
  });

  testWidgets('320 宽大字号时按钮换行，对齐后取消仍返回 null', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 800);
    addTearDown(tester.view.reset);
    await openPicker(tester, DateTime(2026, 9, 1), textScale: 1.5);
    final date = find.text('2026 年 9 月 1 日 · 周二');
    expect(
      tester.getRect(align).top,
      greaterThanOrEqualTo(tester.getRect(date).bottom),
    );
    await tester.tap(align);
    await tester.pumpAndSettle();
    expect(find.text('2026 年 8 月 31 日 · 周一'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(await result, isNull);
  });
}
