import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/auth/auth_expiry_notifier.dart';

void main() {
  setUp(AuthExpiryNotifier.instance.debugReset);
  tearDown(AuthExpiryNotifier.instance.debugReset);

  test(
    'same-domain expiry is deduplicated and cleared after recovery',
    () async {
      final notifier = AuthExpiryNotifier.instance;
      expect(
        await notifier.report(
          domain: AuthExpiryDomain.unified,
          account: 'fixture-account',
          message: '统一认证登录已过期，请重新登录',
        ),
        isTrue,
      );
      expect(notifier.notice.value?.message, '统一认证登录已过期，请重新登录');
      expect(
        await notifier.report(
          domain: AuthExpiryDomain.unified,
          account: 'fixture-account',
          message: '重复事件',
        ),
        isFalse,
      );

      await notifier.markRecovered(domain: AuthExpiryDomain.unified);
      expect(notifier.notice.value, isNull);
      expect(
        await notifier.report(
          domain: AuthExpiryDomain.unified,
          account: 'fixture-account',
          message: '统一认证登录已过期，请重新登录',
        ),
        isTrue,
      );
    },
  );

  test('different expiry domains remain independently reportable', () async {
    final notifier = AuthExpiryNotifier.instance;
    expect(
      await notifier.report(
        domain: AuthExpiryDomain.academic,
        account: 'fixture-account',
        message: '教务登录已过期，请重新登录',
      ),
      isTrue,
    );
    expect(
      await notifier.report(
        domain: AuthExpiryDomain.secondClassroom,
        account: 'fixture-account',
        message: '第二课堂登录已过期，请重新登录',
      ),
      isTrue,
    );
    expect(notifier.notice.value?.domain, AuthExpiryDomain.secondClassroom);
  });

  test(
    'academic follow-up is coalesced behind a recent unified expiry',
    () async {
      final notifier = AuthExpiryNotifier.instance;
      expect(
        await notifier.report(
          domain: AuthExpiryDomain.unified,
          account: 'fixture-account',
          message: '统一认证登录已过期，请重新登录',
        ),
        isTrue,
      );
      expect(
        await notifier.report(
          domain: AuthExpiryDomain.academic,
          account: 'fixture-account',
          message: '教务登录已过期，请重新登录',
        ),
        isFalse,
      );
      expect(notifier.notice.value?.domain, AuthExpiryDomain.unified);
    },
  );

  test('recovering another domain keeps the active notice intact', () async {
    final notifier = AuthExpiryNotifier.instance;
    expect(
      await notifier.report(
        domain: AuthExpiryDomain.unified,
        account: 'fixture-account',
        message: '统一认证登录已过期，请重新登录',
      ),
      isTrue,
    );

    await notifier.markRecovered(domain: AuthExpiryDomain.secondClassroom);
    await notifier.markRecovered(domain: AuthExpiryDomain.academic);

    expect(notifier.notice.value?.domain, AuthExpiryDomain.unified);
  });

  test('recovering the reported domain clears its own notice', () async {
    final notifier = AuthExpiryNotifier.instance;
    expect(
      await notifier.report(
        domain: AuthExpiryDomain.secondClassroom,
        account: 'fixture-account',
        message: '第二课堂登录已过期，请重新登录',
      ),
      isTrue,
    );

    await notifier.markRecovered(domain: AuthExpiryDomain.secondClassroom);

    expect(notifier.notice.value, isNull);
  });
}
