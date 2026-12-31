import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:prism_ui/campus.dart';
import 'package:jxu_campus_hub/shared/widgets/app_filter_chips.dart';
import 'package:jxu_campus_hub/core/notification/feature_notification_inbox.dart';

import 'package:jxu_campus_hub/core/notice/notice_fetch_service.dart';
import 'package:jxu_campus_hub/core/notice/notice_model.dart';
import 'package:jxu_campus_hub/core/notice/notice_sync_store.dart';
import 'package:jxu_campus_hub/features/notification_center/notification_center_page.dart';
import 'package:jxu_campus_hub/shared/widgets/login_shell.dart';

import '../../helpers/mock_http_client_adapter.dart';
import '../../helpers/test_setup.dart';

Notice _notice(int n) => Notice(
  title: '通知$n',
  url:
      'https://jwc.zjxu.edu.cn/content.jsp?urltype=news.NewsContentUrl'
      '&wbtreeid=1046&wbnewsid=$n',
  category: '通知公告',
  date: '2026-09-01',
);

const _jwcLoginHtml = '''
<html>
  <head><title>统一身份认证平台</title></head>
  <body>
    <form id="fm1"><input name="execution" /></form>
  </body>
</html>
''';

String _listHtml(Iterable<Notice> notices) =>
    '<ul id="ul1">${notices.map((n) {
      final id = Uri.parse(n.url).queryParameters['wbnewsid'];
      return '<li class="clearfix">'
          '<a class="a1" href="content.jsp?urltype=news.NewsContentUrl'
          '&wbtreeid=1046&wbnewsid=$id">${n.title}</a></li>';
    }).join()}</ul>';

void main() {
  test('jwc notice urls are protected by unified auth', () {
    expect(
      shouldOpenCampusNoticeViaUnifiedAuth(
        'https://jwc.zjxu.edu.cn/content.jsp?id=1',
      ),
      isTrue,
    );
    expect(
      shouldOpenCampusNoticeViaUnifiedAuth(
        'https://www.zjxu.edu.cn/content.jsp?id=1',
      ),
      isFalse,
    );
    expect(shouldOpenCampusNoticeViaUnifiedAuth('not-a-url'), isFalse);
  });

  group('campus notice tab paging', () {
    late MockHttpClientAdapter adapter;
    late List<int> requestedPages;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      await resetTestEnvironment();
      NoticeService.instance.debugReset();
      NoticeSyncStore.instance
        ..debugReset()
        ..debugReloadNoop = true
        ..debugInjectState(
          NoticeSyncSnapshot(
            snapshotIds: const {},
            inbox: [for (var i = 1; i <= 12; i++) _notice(i)],
            unreadIds: const {},
            pendingNotifyIds: const {},
            notifiedIds: const {},
            pendingBackfillPage: null,
            baselineBuilt: true,
          ),
        );
      adapter = MockHttpClientAdapter();
      requestedPages = [];
      adapter.register('GET', '/list.jsp', (options) async {
        final page =
            int.tryParse(options.uri.queryParameters['PAGENUM'] ?? '1') ?? 1;
        requestedPages.add(page);
        // 第 2 页与收件箱末尾重叠（11、12），用来验证按 id 去重。
        final content = switch (page) {
          2 => [_notice(11), _notice(12), _notice(13), _notice(14)],
          3 => [_notice(15)],
          _ => const <Notice>[],
        };
        return ResponseBody.fromString(_listHtml(content), 200);
      });
      NoticeService.instance.debugSetDio(
        Dio(BaseOptions(responseType: ResponseType.bytes))
          ..httpClientAdapter = adapter,
      );
    });

    tearDown(() {
      NoticeService.instance.debugReset();
      NoticeSyncStore.instance.debugReset();
    });

    testWidgets('窄屏双倍字号与未读变化均保留等宽玻璃分段，点击和滑动可切换', (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: const NotificationCenterPage(),
        ),
      );
      await tester.pumpAndSettle();
      final tabs = find.byType(CampusGlassSegmentedControl<int>);
      expect(tabs, findsOneWidget);
      final before = tester.getRect(tabs);
      final inbox = FeatureNotificationInbox.instance;
      final saved = inbox.items.value;
      addTearDown(() => inbox.items.value = saved);
      inbox.items.value = List.generate(
        101,
        (i) => FeatureNotificationItem(
          id: '$i',
          featureId: 'demo',
          featureLabel: '提醒',
          title: '通知$i',
          body: '内容',
          createdAt: DateTime(2026),
        ),
      );
      for (final count in [1, 999, 0]) {
        NoticeSyncStore.instance.unreadSummary.value = NoticeUnreadSummary(
          count: count,
          latest: const [],
        );
        await tester.pumpAndSettle();
        expect(find.bySubtype<AppFilterChips>(), findsNothing);
        expect(tester.getRect(tabs), before);
        for (final label in ['教务处公告', '实践通知', '应用提醒']) {
          final text = find.descendant(of: tabs, matching: find.text(label));
          expect(text, findsOneWidget);
          expect(
            tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
            isFalse,
          );
        }
        if (count > 0) {
          expect(find.byTooltip('全部标为已读（$count 条未读）'), findsOneWidget);
        }
      }
      await tester.tap(find.text('应用提醒'));
      await tester.pumpAndSettle();
      expect(tester.widget<CampusGlassSegmentedControl<int>>(tabs).value, 2);
      expect(find.byTooltip('全部标为已读（101 条未读）'), findsOneWidget);
      await tester.fling(find.byType(TabBarView), const Offset(280, 0), 800);
      await tester.pumpAndSettle();
      expect(tester.widget<CampusGlassSegmentedControl<int>>(tabs).value, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('顶栏使用实色，滚动页不创建 BackdropFilter', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: NotificationCenterPage()),
      );
      await tester.pumpAndSettle();

      expect(find.byType(BackdropFilter), findsNothing);
    });

    testWidgets('内存已有收件箱时首帧直接展示，不等待磁盘重载', (tester) async {
      NoticeSyncStore.instance
        ..debugReloadNoop = false
        ..debugDirectoryProvider = () => Completer<Directory>().future;
      await tester.pumpWidget(
        const MaterialApp(home: NotificationCenterPage()),
      );
      await tester.pump();

      expect(find.text('通知1'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      // 清掉页脚自动分页触发的请求计时器。
      await tester.pumpAndSettle();
    });

    testWidgets('failed refresh shows an error on an empty inbox', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('notice-refresh-test');
      addTearDown(() => dir.delete(recursive: true));
      NoticeSyncStore.instance.debugDirectoryProvider = () async => dir;
      NoticeSyncStore.instance.debugInjectState(
        NoticeSyncSnapshot(
          snapshotIds: const {},
          inbox: const [],
          unreadIds: const {},
          pendingNotifyIds: const {},
          notifiedIds: const {},
          pendingBackfillPage: null,
          baselineBuilt: false,
        ),
      );
      adapter.registerText(
        'GET',
        '/list.jsp',
        '<title>Insert title here</title>',
      );
      await tester.pumpWidget(
        const MaterialApp(home: NotificationCenterPage()),
      );
      await tester.pumpAndSettle();

      expect(find.text('暂无教务处公告'), findsOneWidget);
      expect(find.textContaining('下拉'), findsNothing);
      expect(find.text('刷新'), findsOneWidget);
      final refresh = tester.widget<RefreshIndicator>(
        find.byType(RefreshIndicator).first,
      );
      await tester.runAsync(refresh.onRefresh);
      await tester.pumpAndSettle();

      expect(find.text('教务处通知同步失败，请稍后重试'), findsOneWidget);
      expect(find.textContaining('暂无教务处公告'), findsNothing);
    });

    testWidgets('登录成功后重新加载收件箱列表，即使未读摘要未变化', (tester) async {
      final dir = Directory.systemTemp.createTempSync(
        'notice-login-reload-test',
      );
      addTearDown(() => dir.delete(recursive: true));
      NoticeSyncStore.instance
        ..debugReset()
        ..debugReloadNoop = true
        ..debugDirectoryProvider = () async => dir;
      await tester.runAsync(
        () => NoticeSyncStore.instance.commitSync(
          NoticeSyncCommit(
            baselineNotices: [_notice(1)],
            baselineComplete: true,
            now: DateTime(2026, 9, 1),
          ),
        ),
      );
      adapter.register('GET', '/list.jsp', (options) async {
        return ResponseBody.fromString(_jwcLoginHtml, 200);
      });

      await tester.pumpWidget(
        const MaterialApp(home: NotificationCenterPage()),
      );
      await tester.pumpAndSettle();
      expect(find.text('通知1'), findsOneWidget);

      final refresh = tester.widget<RefreshIndicator>(
        find.byType(RefreshIndicator).first,
      );
      await tester.runAsync(refresh.onRefresh);
      await tester.pumpAndSettle();
      expect(find.text('统一认证已失效，请登录后恢复同步'), findsOneWidget);

      // 模拟另一个写者把新公告写入磁盘：新条目只进收件箱基线，不增加未读摘要。
      await tester.runAsync(
        () => NoticeSyncStore.instance.commitSync(
          NoticeSyncCommit(
            baselineNotices: [_notice(2)],
            now: DateTime(2026, 9, 2),
          ),
        ),
      );
      await tester.pump();
      expect(NoticeSyncStore.instance.unreadSummary.value.count, 0);
      expect(find.text('通知2'), findsNothing);
      adapter.register('GET', '/list.jsp', (options) async {
        final page =
            int.tryParse(options.uri.queryParameters['PAGENUM'] ?? '1') ?? 1;
        return ResponseBody.fromString(
          page == 1 ? _listHtml([_notice(1)]) : '<ul id="ul1"></ul>',
          200,
        );
      });

      await tester.tap(find.text('登录'));
      await tester.pumpAndSettle();
      expect(find.byType(LoginShell), findsOneWidget);
      Navigator.of(tester.element(find.byType(LoginShell))).pop(true);
      await tester.pumpAndSettle();
      expect(find.byType(LoginShell), findsNothing);
      // 登录后同步走真实文件锁与磁盘读取：逐轮放行真实事件循环并刷新帧。
      for (var i = 0; i < 60; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
        if (find.text('统一认证已失效，请登录后恢复同步').evaluate().isEmpty) {
          break;
        }
      }
      await tester.pumpAndSettle();

      expect(find.text('统一认证已失效，请登录后恢复同步'), findsNothing);
      expect(find.text('通知2'), findsOneWidget);
    });

    testWidgets(
      'scrolling to the bottom loads older pages without duplicates',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(home: NotificationCenterPage()),
        );
        await tester.pumpAndSettle();

        // 顶部的类型 chip 条也是（横向）Scrollable，这里要的是纵向列表。
        final list = find
            .byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            )
            .first;
        await tester.dragUntilVisible(
          find.text('通知15', skipOffstage: false),
          list,
          const Offset(0, -300),
          maxIteration: 60,
        );
        await tester.pumpAndSettle();

        expect(find.text('通知15'), findsOneWidget);
        expect(find.text('通知13', skipOffstage: false), findsOneWidget);
        expect(find.text('通知12', skipOffstage: false), findsOneWidget);
        // 第 4 页返回空 → 停止；不会再继续请求。
        expect(requestedPages, [2, 3, 4]);
      },
    );
  });
}
