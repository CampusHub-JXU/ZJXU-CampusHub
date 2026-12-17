import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/features/home/widget/campus_widget_projection.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ZhengfangAuth.instance.debugReset();
  });

  tearDown(() {
    ZhengfangAuth.instance.debugReset();
  });

  test(
    'passive expiry retains offline studentId while explicit logout clears it',
    () async {
      final auth = ZhengfangAuth.instance;
      auth.debugSetSession(active: true, studentId: '20240001');
      final rev = auth.sessionRevision;

      expect(auth.isLoggedIn, isTrue);
      expect(auth.retainedStudentId, '20240001');

      // 被动会话过期：在线态置为 false，但保留离线缓存归属学号。
      final cleared = auth.clearSessionIfCurrent(
        revision: rev,
        account: '20240001',
      );
      expect(cleared, isTrue);
      expect(auth.isLoggedIn, isFalse);
      expect(auth.currentStudentId, isNull);
      expect(auth.retainedStudentId, '20240001');

      // 主动退出登录：连同离线保留学号一起清空。
      await auth.markLoggedOut();
      expect(auth.retainedStudentId, isNull);
    },
  );

  test('widget keeps schedule visible when cache exists even if courseLoggedIn is false', () {
    final stateWithCache = resolveCampusWidgetEmptyState(
      courseLoggedIn: false,
      hasScheduleCache: true,
      isBeforeSemesterStart: false,
      isAfterSemesterEnd: false,
      days: const [
        {
          'courses': [
            {'name': '高等数学'},
          ],
        },
      ],
    );
    expect(stateWithCache, isNull);

    final stateWithoutCache = resolveCampusWidgetEmptyState(
      courseLoggedIn: false,
      hasScheduleCache: false,
      isBeforeSemesterStart: false,
      isAfterSemesterEnd: false,
      days: const [],
    );
    expect(stateWithoutCache, CampusWidgetEmptyState.notLoggedIn);
  });
}
