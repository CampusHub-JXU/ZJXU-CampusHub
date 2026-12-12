import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/notice/notice_fetch_service.dart';
import 'package:jxu_campus_hub/core/notice/notice_model.dart';
import 'package:jxu_campus_hub/core/notice/notice_sync_store.dart';
import 'package:jxu_campus_hub/core/theme/app_design_tokens.dart';
import 'package:jxu_campus_hub/core/theme/app_typography.dart';
import 'package:jxu_campus_hub/features/notification_center/notification_center_page.dart';
import 'package:jxu_campus_hub/features/notification_center/notice_group_section.dart';
import 'package:jxu_campus_hub/shared/widgets/plain_list.dart';

import '../../helpers/mock_http_client_adapter.dart';
import '../../helpers/test_setup.dart';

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

  // ── 旧结构（cdf8ecc）就地重建：仅用于在几何上量出「变宽了多少」 ──────────

  Widget legacyCampusList(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.listGutter,
        AppSpacing.listGroupGap / 2,
        AppSpacing.listGutter,
        AppSpacing.listGroupGap / 2,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const NoticeGroupHeader('未读', trailing: '1 条'),
          PlainListGroup(
            children: [
              InkWell(
                onTap: () {},
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    kPlainListRowInset - 4,
                    12,
                    kPlainListRowInset,
                    12,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Builder(
                              builder: (context) => Text(
                                title,
                                style: context.appText.rowTitle.copyWith(
                                  height: 1.4,
                                  fontWeight: FontWeight.w400,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Builder(
                              builder: (context) =>
                                  Text(date, style: context.appText.secondary),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── 1a. 同视口 before/after：新列表标题有效行宽明确更宽 ─────────────────

  testWidgets('几何：同视口下无框列表的标题有效宽度比旧分组卡片更宽', (tester) async {
    const width = 412.0;
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(width, 900);
    tester.view.devicePixelRatio = 1.0;

    // 旧结构（就地重建 cdf8ecc）。
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: legacyCampusList(longTitle))),
    );
    await tester.pump();
    final legacyWidth = tester.getSize(find.text(longTitle)).width;

    // 新结构（真实页面）。
    await resetTestEnvironment();
    seedInbox();
    stubEmptyOlderPages();
    addTearDown(NoticeSyncStore.instance.debugReset);
    await tester.pumpWidget(const MaterialApp(home: NotificationCenterPage()));
    await tester.pumpAndSettle();
    final newWidth = tester.getSize(find.text(longTitle)).width;

    expect(find.byType(PlainListGroup), findsNothing);
    // 旧：listGutter(24) + 行内 inset(12) + 圆点列(12) + 右 inset(16) + 右 gutter(24)。
    expect(legacyWidth, moreOrLessEquals(width - 88, epsilon: 1.0));
    // 新：只剩 pageMargin(16) + 圆点列(12) + 右 pageMargin(16)。
    expect(newWidth, moreOrLessEquals(width - 44, epsilon: 1.0));
    expect(
      newWidth - legacyWidth,
      greaterThanOrEqualTo(40),
      reason: '同宽下标题有效行宽应明显增加（旧 $legacyWidth → 新 $newWidth）',
    );
  });

  // ── 1b. 全宽度 / 缩放 / 深浅色：对齐、边距、行长、点按区 ────────────────

  testWidgets('几何：320/360/412 × 1.0/1.5/2.0 × 深/浅色下对齐且不溢出', (tester) async {
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

    for (final width in [320.0, 360.0, 412.0]) {
      for (final scale in [1.0, 1.5, 2.0]) {
        for (final brightness in Brightness.values) {
          tester.view.physicalSize = Size(width, 900);
          tester.view.devicePixelRatio = 1.0;
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          tester.platformDispatcher.platformBrightnessTestValue = brightness;

          await resetTestEnvironment();
          seedInbox();
          stubEmptyOlderPages();
          addTearDown(NoticeSyncStore.instance.debugReset);
          await tester.pumpWidget(
            MaterialApp(
              home: NotificationCenterPage(
                key: ValueKey('$width-$scale-${brightness.name}'),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final reason = 'width=$width scale=$scale brightness=$brightness';
          expect(tester.takeException(), isNull, reason: reason);
          expect(find.byType(PlainListGroup), findsNothing, reason: reason);

          final titleRect = tester.getRect(find.text(longTitle));
          final headerRect = tester.getRect(find.text('未读'));
          final rowRect = tester.getRect(
            find
                .ancestor(
                  of: find.text(longTitle),
                  matching: find.byType(InkWell),
                )
                .first,
          );

          // 分组标题与行标题首字对齐，都从 pageMargin + markerWidth 起排。
          const expectedLeft =
              NoticeListMetrics.pageMargin + NoticeListMetrics.markerWidth;
          expect(
            titleRect.left,
            moreOrLessEquals(expectedLeft, epsilon: 1.0),
            reason: reason,
          );
          expect(
            headerRect.left,
            moreOrLessEquals(expectedLeft, epsilon: 1.0),
            reason: reason,
          );
          // 右侧只剩一层 pageMargin。
          expect(
            titleRect.right,
            moreOrLessEquals(
              width - NoticeListMetrics.pageMargin,
              epsilon: 1.0,
            ),
            reason: reason,
          );
          // 整行点按区不低于 48dp。
          expect(
            rowRect.height,
            greaterThanOrEqualTo(48 - 0.5),
            reason: reason,
          );
        }
      }
    }
    NoticeSyncStore.instance.debugReset();
  });
}
