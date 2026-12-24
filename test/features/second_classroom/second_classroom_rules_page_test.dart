import 'package:prism_ui/campus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_rules_page.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_subscription_service.dart';

import '../../helpers/test_setup.dart';

void main() {
  setUp(resetTestEnvironment);

  testWidgets(
    'newly added rule can be deleted and stays deleted after reopening',
    (tester) async {
      final service = SecondClassroomSubscriptionService(
        nowProvider: () => DateTime(2026, 12, 1, 10, 0, 0, 123, 456),
      );
      await tester.pumpWidget(
        MaterialApp(home: SecondClassroomRulesPage(service: service)),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '虚构 活动');
      await tester.pump();
      await tester.tap(find.widgetWithText(CampusButton, '添加'));
      await tester.pumpAndSettle();
      expect(await service.loadRuleSubscriptions(), hasLength(1));
      expect(find.byTooltip('删除规则'), findsOneWidget);
      await tester.tap(find.byTooltip('删除规则'));
      await tester.pumpAndSettle();
      expect(await service.loadRuleSubscriptions(), isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        MaterialApp(home: SecondClassroomRulesPage(service: service)),
      );
      await tester.pumpAndSettle();
      expect(find.text('暂无关键词规则'), findsOneWidget);
      expect(find.byTooltip('删除规则'), findsNothing);
    },
  );

  testWidgets('failed persistence keeps the rule visible for retry', (
    tester,
  ) async {
    final service = _FailingDelete();
    await service.addRuleSubscription('虚构活动');
    await tester.pumpWidget(
      MaterialApp(home: SecondClassroomRulesPage(service: service)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('删除规则'));
    await tester.pumpAndSettle();
    expect(find.text('虚构活动'), findsOneWidget);
    expect(find.text('删除失败，请重试'), findsOneWidget);
    expect(await service.loadRuleSubscriptions(), hasLength(1));
  });
}

class _FailingDelete extends SecondClassroomSubscriptionService {
  @override
  Future<void> removeRuleSubscription(
    SecondClassroomRuleSubscription rule,
  ) async => throw StateError('write failed');
}
