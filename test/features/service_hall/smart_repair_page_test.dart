import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/features/service_hall/smart_repair_page.dart';

void main() {
  group('SmartRepairPage', () {
    test('uses official repair list url', () {
      expect(
        SmartRepairPage.url,
        'http://jdhq.wap.zjxu.edu.cn/base/repairjx/orderList/repairId/2',
      );
    });

    test('detects outside daily repair hours', () {
      expect(
        SmartRepairPage.isOutsideRepairHours(DateTime(2026, 12, 27, 7, 29)),
        isTrue,
      );
      expect(
        SmartRepairPage.isOutsideRepairHours(DateTime(2026, 12, 27, 7, 30)),
        isFalse,
      );
      expect(
        SmartRepairPage.isOutsideRepairHours(DateTime(2026, 12, 27, 12, 0)),
        isFalse,
      );
      expect(
        SmartRepairPage.isOutsideRepairHours(DateTime(2026, 12, 27, 17, 2)),
        isFalse,
      );
      expect(
        SmartRepairPage.isOutsideRepairHours(DateTime(2026, 12, 27, 17, 3)),
        isTrue,
      );
      expect(
        SmartRepairPage.isOutsideRepairHours(DateTime(2026, 12, 27, 23, 0)),
        isTrue,
      );
    });
  });
}
