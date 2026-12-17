import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jxu_campus_hub/core/notification/feature_notification_inbox.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await FeatureNotificationInbox.instance.debugReset();
  });

  test(
    'records per-feature unread items and deduplicates by dedupeKey',
    () async {
      final inbox = FeatureNotificationInbox.instance;
      await inbox.record(
        featureId: 'second-classroom',
        featureLabel: '第二课堂',
        title: '健康跑开招了',
        body: '命中关键词「健康跑」',
        dedupeKey: 'sc:3139',
      );
      await inbox.record(
        featureId: 'grades',
        featureLabel: '成绩查询',
        title: '考试成绩更新',
        body: '高等数学',
        dedupeKey: 'grades:1',
      );
      // 同 dedupeKey 覆盖旧项，不重复计数
      await inbox.record(
        featureId: 'second-classroom',
        featureLabel: '第二课堂',
        title: '健康跑开招了',
        body: '命中关键词「健康跑」（更新）',
        dedupeKey: 'sc:3139',
      );

      expect(inbox.items.value, hasLength(2));
      expect(inbox.unreadCountFor('second-classroom'), 1);
      expect(inbox.unreadCountFor('grades'), 1);
      expect(inbox.totalUnreadCount, 2);
    },
  );

  test(
    'markFeatureRead clears only target feature and persists on reload',
    () async {
      final inbox = FeatureNotificationInbox.instance;
      await inbox.record(
        featureId: 'dorm-electricity',
        featureLabel: '宿舍电费',
        title: '寝室电费不足',
        body: '剩余 8 度',
        dedupeKey: 'dorm:1',
      );
      await inbox.record(
        featureId: 'grades',
        featureLabel: '成绩查询',
        title: '考试成绩更新',
        body: '大学英语',
        dedupeKey: 'grades:2',
      );

      await inbox.markFeatureRead('dorm-electricity');
      expect(inbox.unreadCountFor('dorm-electricity'), 0);
      expect(inbox.unreadCountFor('grades'), 1);
      expect(inbox.totalUnreadCount, 1);

      await inbox.load(force: true);
      expect(inbox.unreadCountFor('dorm-electricity'), 0);
      expect(inbox.unreadCountFor('grades'), 1);

      await inbox.markAllRead();
      expect(inbox.totalUnreadCount, 0);
    },
  );
}
