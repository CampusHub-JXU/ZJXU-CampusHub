// Preview scenes use test-only fixture hooks.
// ignore_for_file: invalid_use_of_visible_for_testing_member

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/auth/cas_auth_broker.dart';
import 'package:jxu_campus_hub/core/notice/notice_fetch_service.dart';
import 'package:jxu_campus_hub/core/notice/notice_model.dart';
import 'package:jxu_campus_hub/core/notice/notice_sync_store.dart';
import 'package:jxu_campus_hub/features/notification_center/notification_center_page.dart';
import 'package:jxu_campus_hub/features/sjjx_notice/sjjx_notice_model.dart';

import '../../test/helpers/mock_http_client_adapter.dart';
import '../../test/helpers/preview_support.dart';
import '../../test/helpers/test_setup.dart';

/// 站内检索「零结果」合成页（结构照博达 VSB `sousuo.jsp`；非真实内容）。
const String _siteSearchEmptyPage = '''
<html><body>
<select id="orderSelect"><option value="1">时间排序：是</option></select>
<table class=listFrame cellspacing=1></table>
共有 0 条
</body></html>
''';

void main() {
  const longTitle = '关于2026级学生合成测试通知的课程教学安排相关事项的说明与补充通知（示例）';
  const date = '2026-09-04';

  // ── 夹具 ────────────────────────────────────────────────────────────────

  /// 校内公告「更早」在线分页：注入一个返回空列表的假适配器，让 `_hasMore`
  /// 立刻收敛为 false（否则页脚会一直转圈，`pumpAndSettle` 永不结束）。
  void stubEmptyOlderPages() {
    final adapter = MockHttpClientAdapter();
    adapter.register(
      'GET',
      '/list.jsp',
      (_) async => ResponseBody.fromString('<ul id="ul1"></ul>', 200),
    );
    NoticeService.instance.debugReset();
    NoticeService.instance.debugSetDio(
      Dio(BaseOptions(responseType: ResponseType.bytes))
        ..httpClientAdapter = adapter,
    );
    addTearDown(NoticeService.instance.debugReset);
  }

  void seedInbox({int extra = 0}) {
    final notices = <Notice>[
      const Notice(
        title: longTitle,
        url: 'https://jwc.zjxu.edu.cn/info/1094/90001.htm?wbnewsid=90001',
        category: '通知公告',
        date: date,
      ),
      for (var i = 0; i < extra; i++)
        Notice(
          title: '合成通知示例 ${i.toString().padLeft(2, '0')}',
          url:
              'https://jwc.zjxu.edu.cn/info/1094/${91000 + i}.htm'
              '?wbnewsid=${91000 + i}',
          category: '通知公告',
          date: '2026-09-0${(i % 9) + 1}',
        ),
    ];
    NoticeSyncStore.instance
      ..debugReset()
      ..debugReloadNoop = true
      ..debugInjectState(
        NoticeSyncSnapshot(
          snapshotIds: const {},
          inbox: notices,
          unreadIds: {notices.first.id},
          pendingNotifyIds: const {},
          notifiedIds: const {},
          pendingBackfillPage: null,
          baselineBuilt: true,
        ),
      );
  }

  List<SjjxNotice> practiceNotices(int count) => [
    for (var i = 0; i < count; i++)
      SjjxNotice(
        title: i == 0
            ? '实践通知合成超长标题示例：关于组织参与各类学科竞赛与创新训练项目的通知（示例）'
            : '实践通知示例 ${i.toString().padLeft(4, '0')}',
        url: 'http://sjjx.zjxu.edu.cn/sjjx/detail.aspx?nid=$i',
        category: const ['学科竞赛', '毕业设计', '实验教学'][i % 3],
        date: '2026-01-${(i % 28 + 1).toString().padLeft(2, '0')}',
      ),
  ];

  // ── 2. 视觉预览（仅 ） ──────────────────────────────

  void previewTest(String name, Future<void> Function(WidgetTester) body) {
    testWidgets('preview: $name', (tester) async {
      await resetTestEnvironment();
      await body(tester);
    });
  }

  previewTest('notice_wide_list_light', (tester) async {
    seedInbox(extra: 6);
    stubEmptyOlderPages();
    addTearDown(NoticeSyncStore.instance.debugReset);
    await pumpPreviewScene(
      tester,
      (_) => const NotificationCenterPage(),
      logicalSize: const Size(412, 904),
    );
    await expectPreviewGolden(tester, 'notice_wide_list_light');
  });

  previewTest('notice_wide_list_dark', (tester) async {
    seedInbox(extra: 6);
    stubEmptyOlderPages();
    addTearDown(NoticeSyncStore.instance.debugReset);
    await pumpPreviewScene(
      tester,
      (_) => const NotificationCenterPage(),
      brightness: Brightness.dark,
      logicalSize: const Size(412, 904),
    );
    await expectPreviewGolden(tester, 'notice_wide_list_dark');
  });

  previewTest('notice_wide_list_search_light', (tester) async {
    seedInbox(extra: 6);
    stubEmptyOlderPages();
    addTearDown(NoticeSyncStore.instance.debugReset);
    // 站内检索：预览环境本来就会屏蔽外网；这里注入一个合成的「零结果」页，
    // 让 golden 稳定落在「本地最近通知 + 无结果提示」两个无框分区上。
    CasAuthBroker.debugGetResourceOverride =
        (
          url, {
          dio,
          needsLogin,
          cancelToken,
          Duration? timeout,
          deadline,
        }) async => Response(
          data: utf8.encode(_siteSearchEmptyPage),
          requestOptions: RequestOptions(path: url),
          statusCode: 200,
        );
    addTearDown(() => CasAuthBroker.debugGetResourceOverride = null);
    await pumpPreviewScene(
      tester,
      (_) => const NotificationCenterPage(),
      logicalSize: const Size(412, 904),
    );
    await tester.tap(find.byIcon(Icons.search_rounded));
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, '合成');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump();
    await expectPreviewGolden(tester, 'notice_wide_list_search_light');
  });

  previewTest('notice_wide_list_practice_light', (tester) async {
    seedInbox();
    stubEmptyOlderPages();
    addTearDown(NoticeSyncStore.instance.debugReset);
    await pumpPreviewScene(
      tester,
      (_) => NotificationCenterPage(
        practiceNoticeLoader: () async => practiceNotices(60),
      ),
      logicalSize: const Size(412, 904),
    );
    await tester.tap(find.text('实践通知'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await expectPreviewGolden(tester, 'notice_wide_list_practice_light');
  });
}
