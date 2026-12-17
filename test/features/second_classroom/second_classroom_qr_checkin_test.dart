import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_qr_checkin.dart';

void main() {
  group('parseSecondClassroomQrCheckIn', () {
    test('parses real health-run check-in QR URL', () {
      const sample =
          'https://twdekt.zjxu.edu.cn/dekt/mobile/hdsm?code=3139&action=qd&dynamic=false';
      final target = parseSecondClassroomQrCheckIn(sample);

      expect(target, isNotNull);
      expect(target!.url, sample);
      expect(target.title, '第二课堂扫码签到');
      expect(target.activityCode, '3139');
      expect(target.action, 'qd');
    });

    test('parses checkout QR and upgrades http to https', () {
      final target = parseSecondClassroomQrCheckIn(
        'http://twdekt.zjxu.edu.cn/dekt/mobile/hdsm?code=4201&action=qt&dynamic=true',
      );

      expect(target, isNotNull);
      expect(
        target!.url,
        'https://twdekt.zjxu.edu.cn/dekt/mobile/hdsm?code=4201&action=qt&dynamic=true',
      );
      expect(target.title, '第二课堂扫码签退');
      expect(target.activityCode, '4201');
      expect(target.action, 'qt');
    });

    test('rejects non-second-classroom hosts and invalid payloads', () {
      expect(
        parseSecondClassroomQrCheckIn('https://example.com/dekt/mobile/hdsm'),
        isNull,
      );
      expect(
        parseSecondClassroomQrCheckIn('https://twdekt.zjxu.edu.cn/other'),
        isNull,
      );
      expect(parseSecondClassroomQrCheckIn('just-some-random-text'), isNull);
      expect(parseSecondClassroomQrCheckIn('   '), isNull);
    });
  });
}
