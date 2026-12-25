import 'package:prism_ui/campus.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/cas_auth_broker.dart';
import '../../core/notice/notice_detail.dart';
import '../../core/notice/notice_fetch_service.dart';
import '../../core/network/campus_network_controller.dart';
import '../../core/notice/notice_model.dart';
import '../../core/notice/notice_relevance.dart';
import '../../core/notice/notice_sync_service.dart';
import '../../core/notice/notice_sync_store.dart';
import '../../core/notification/feature_notification_inbox.dart';
import '../../core/profile/user_profile_controller.dart';
import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/app_typography.dart';
import '../sjjx_notice/sjjx_notice_model.dart';
import '../sjjx_notice/sjjx_notice_service.dart';
import 'campus_notice_site_search.dart';
import 'notice_group_section.dart';
import 'practice_notice_list_view.dart';
import '../../shared/widgets/glass_top_bar.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_empty_view.dart';
import '../../shared/widgets/app_error_view.dart';
import '../../shared/widgets/app_filter_chips.dart';
import '../../shared/widgets/skeleton_box.dart';
import '../../shared/widgets/app_search_field.dart';
import '../../shared/widgets/app_status_tag.dart';
import '../../shared/widgets/copy_text_feedback.dart';
import '../../shared/widgets/auth_required_view.dart';
import '../../shared/widgets/login_shell.dart';

class NotificationCenterPage extends StatefulWidget {
  const NotificationCenterPage({
    super.key,
    this.practiceNoticeLoader,
    this.debugOnPracticeTabReady,
  });

  /// 实践通知数据源。为 null 时用
  /// [SjjxNoticeService.instance.fetchAllNotices]（真实抓取，走 CAS/WebVPN）。
  /// 测试可注入合成数据，避免请求真实校园环境。
  final Future<List<SjjxNotice>> Function()? practiceNoticeLoader;

  /// 测试钩子：实践通知 Tab 挂载后回传它的重新加载入口，用于确定性地驱动
  /// 同一次挂载内的多次 `_load`（验证迟到结果不覆盖新结果）。生产传 null。
  @visibleForTesting
  final void Function(Future<void> Function() reload)? debugOnPracticeTabReady;

  @override
  State<NotificationCenterPage> createState() => _NotificationCenterPageState();
}

class _NotificationCenterPageState extends State<NotificationCenterPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _searchController = TextEditingController();
  String _query = '';
  bool _searchOpen = false;
  int _unreadCount = NoticeSyncStore.instance.unreadSummary.value.count;
  int _reminderUnreadCount = FeatureNotificationInbox.instance.totalUnreadCount;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(_onTabChanged);
    NoticeSyncStore.instance.unreadSummary.addListener(_onUnreadChanged);
    FeatureNotificationInbox.instance.items.addListener(_onUnreadChanged);
  }

  @override
  void dispose() {
    _tabController.removeListener(_onTabChanged);
    NoticeSyncStore.instance.unreadSummary.removeListener(_onUnreadChanged);
    FeatureNotificationInbox.instance.items.removeListener(_onUnreadChanged);
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onTabChanged() {
    if (!_tabController.indexIsChanging) setState(() {});
  }

  void _onUnreadChanged() {
    if (!mounted) return;
    setState(() {
      _unreadCount = NoticeSyncStore.instance.unreadSummary.value.count;
      _reminderUnreadCount = FeatureNotificationInbox.instance.totalUnreadCount;
    });
  }

  void _toggleSearch() {
    setState(() {
      _searchOpen = !_searchOpen;
      if (!_searchOpen) {
        _searchController.clear();
        _query = '';
      }
    });
  }

  Future<void> _markAllRead() {
    if (_tabController.index == 2) {
      return FeatureNotificationInbox.instance.markAllRead();
    }
    return NoticeSyncStore.instance.markAllRead();
  }

  @override
  Widget build(BuildContext context) {
    final canMarkAllRead =
        (_tabController.index == 0 && _unreadCount > 0) ||
        (_tabController.index == 2 && _reminderUnreadCount > 0);
    return Scaffold(
      appBar: GlassTopBar(
        centerTitle: _searchOpen ? false : null,
        titleSpacing: _searchOpen ? 0 : null,
        title: _searchOpen
            ? AppSearchField(
                controller: _searchController,
                hintText: '搜索标题、类型或日期',
                compact: true,
                autofocus: true,
                onChanged: (value) => setState(() => _query = value),
                onClear: () => setState(() {
                  _searchController.clear();
                  _query = '';
                }),
              )
            : const Text('通知'),
        actions: [
          IconButton(
            onPressed: _toggleSearch,
            tooltip: _searchOpen ? '关闭搜索' : '搜索',
            icon: Icon(
              _searchOpen ? Icons.close_rounded : Icons.search_rounded,
            ),
          ),
          IconButton(
            onPressed: canMarkAllRead ? _markAllRead : null,
            tooltip: '全部标为已读',
            icon: const Icon(Icons.done_all_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.sm,
              AppSpacing.lg,
              AppSpacing.xs,
            ),
            child: _NoticeTabPills(
              controller: _tabController,
              unreadCount: _unreadCount,
              reminderUnreadCount: _reminderUnreadCount,
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _CampusNoticeTab(query: _query),
                _PracticeNoticeTab(
                  query: _query,
                  loader: widget.practiceNoticeLoader,
                  onReady: widget.debugOnPracticeTabReady,
                ),
                _AppRemindersTab(query: _query),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 分类切换：教务处公告（带未读数）/ 实践通知 / 应用提醒（汇总各功能提醒）。
class _NoticeTabPills extends StatelessWidget {
  const _NoticeTabPills({
    required this.controller,
    required this.unreadCount,
    required this.reminderUnreadCount,
  });

  final TabController controller;
  final int unreadCount;
  final int reminderUnreadCount;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final labels = {
          0: unreadCount > 0 ? '教务处公告 · $unreadCount' : '教务处公告',
          1: '实践通知',
          2: reminderUnreadCount > 0 ? '应用提醒 · $reminderUnreadCount' : '应用提醒',
        };
        final segmentWidth = (MediaQuery.sizeOf(context).width - 32) / 3;
        if (labels.values.every(
          (label) =>
              label.runes.length * MediaQuery.textScalerOf(context).scale(14) <=
              segmentWidth - 8,
        )) {
          return CampusGlassSegmentedControl<int>(
            items: labels,
            value: controller.index,
            onChanged: controller.animateTo,
          );
        }
        return AppFilterChips<int>(
          padding: EdgeInsets.zero,
          options: [
            for (final entry in labels.entries)
              AppFilterOption(entry.key, entry.value),
          ],
          selected: controller.index,
          onSelected: controller.animateTo,
        );
      },
    );
  }
}

/// Both gestures share one request; the empty state never implies a successful sync.
class _EmptyInbox extends StatefulWidget {
  const _EmptyInbox({
    required this.title,
    required this.icon,
    required this.refresh,
  });
  final String title;
  final IconData icon;
  final Future<void> Function() refresh;

  @override
  State<_EmptyInbox> createState() => _EmptyInboxState();
}

class _EmptyInboxState extends State<_EmptyInbox> {
  Future<void>? _active;
  Future<void> _run() {
    final active = _active;
    if (active != null) return active;
    final task = Future<void>.sync(widget.refresh).whenComplete(() {
      if (mounted) {
        setState(() {
          _active = null;
        });
      }
    });
    if (mounted) {
      setState(() {
        _active = task;
      });
    }
    return task;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return RefreshIndicator(
      onRefresh: _run,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.listGutter,
                AppSpacing.xl,
                AppSpacing.listGutter,
                kToolbarHeight + AppSpacing.xl,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(widget.icon, size: 38, color: cs.onSurfaceVariant),
                  const SizedBox(height: 14),
                  Text(widget.title, style: context.appText.rowTitleStrong),
                  const SizedBox(height: 18),
                  CampusButton.icon(
                    onPressed: _active == null ? _run : null,
                    icon: _active == null
                        ? const Icon(Icons.refresh_rounded, size: 18)
                        : const CampusSpinner(size: 16),
                    label: Text(_active == null ? '刷新' : '正在刷新'),
                    variant: CampusButtonVariant.secondary,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NoticeSkeleton extends StatelessWidget {
  const _NoticeSkeleton();
  @override
  Widget build(BuildContext context) => Semantics(
    label: '正在获取通知',
    child: ListView.separated(
      padding: const EdgeInsets.all(AppSpacing.lg),
      itemCount: 6,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (_, i) => SkeletonCard(lines: i.isEven ? 3 : 2),
    ),
  );
}

class _AppRemindersTab extends StatelessWidget {
  const _AppRemindersTab({this.query = ''});

  final String query;

  String _formatTime(DateTime dt) {
    final now = DateTime.now();
    final sameDay =
        now.year == dt.year && now.month == dt.month && now.day == dt.day;
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    if (sameDay) return '$hh:$mm';
    return '${dt.month}/${dt.day} $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<FeatureNotificationItem>>(
      valueListenable: FeatureNotificationInbox.instance.items,
      builder: (context, allItems, _) {
        final filtered = allItems.where((item) {
          return _noticeMatchesQuery(item.title, query) ||
              _noticeMatchesQuery(item.body, query) ||
              _noticeMatchesQuery(item.featureLabel, query);
        }).toList();
        if (filtered.isEmpty) {
          if (query.isNotEmpty) {
            return const AppEmptyView(
              icon: Icons.search_off_rounded,
              title: '没有匹配的提醒',
              message: '试试更换搜索关键词',
            );
          }
          return _EmptyInbox(
            title: '暂无应用提醒',
            icon: Icons.notifications_none_rounded,
            refresh: () => FeatureNotificationInbox.instance.load(force: true),
          );
        }
        final cs = Theme.of(context).colorScheme;
        return RefreshIndicator(
          onRefresh: () => FeatureNotificationInbox.instance.load(force: true),
          child: ListView.separated(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.pageMargin,
              AppSpacing.xs,
              AppSpacing.pageMargin,
              AppSpacing.xl,
            ),
            itemCount: filtered.length,
            separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
            itemBuilder: (context, index) {
              final item = filtered[index];
              return CampusCard(
                onTap: () {
                  unawaited(
                    FeatureNotificationInbox.instance.markRead(item.id),
                  );
                  final route = item.routeName;
                  if (route != null && route.isNotEmpty) {
                    context.pushNamed(route);
                  }
                },
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (!item.read) ...[
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: cs.error,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                        AppStatusTag(item.featureLabel),
                        const Spacer(),
                        Text(
                          _formatTime(item.createdAt),
                          style: context.appText.meta,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      item.title,
                      style: context.appText.rowTitle.copyWith(
                        fontWeight: item.read
                            ? FontWeight.w500
                            : FontWeight.w700,
                      ),
                    ),
                    if (item.body.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        item.body,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: context.appText.secondary,
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }
}

/// 通知过滤：标题 / 类型 / 日期任一字段命中即保留（大小写不敏感）。
bool _noticeMatchesQuery(String? text, String query) {
  if (query.isEmpty) return true;
  final value = (text ?? '').trim().toLowerCase();
  return value.contains(query);
}

// --- Campus notices tab ---

class _CampusNoticeTab extends StatefulWidget {
  const _CampusNoticeTab({this.query = ''});

  final String query;

  @override
  State<_CampusNoticeTab> createState() => _CampusNoticeTabState();
}

class _CampusNoticeTabState extends State<_CampusNoticeTab>
    with AutomaticKeepAliveClientMixin {
  List<Notice> _notices = const [];
  Set<String> _unreadIds = const {};
  bool _loading = true;
  bool _authRequired = false;
  bool _refreshUnavailable = false;

  /// 收件箱之外的更早通知：在线分页拉取，只在内存里展示——不写收件箱，
  /// 否则会污染未读与待播报队列。收件箱通常覆盖前两页，分页从第 2 页起，
  /// 与收件箱重叠的条目按 id 去重。
  List<Notice> _older = const [];
  int _nextPage = _olderFirstPage;
  bool _hasMore = true;
  bool _loadingMore = false;
  bool _loadMoreFailed = false;
  int _olderEpoch = 0;

  static const int _olderFirstPage = 2;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    NoticeSyncStore.instance.unreadSummary.addListener(_onStoreChanged);
    // 首页 / 后台任务通常已把收件箱加载到内存：有缓存就先直接展示，
    // 不等磁盘 reload，避免进页先闪一帧 loading 再整页重建造成突兀卡顿。
    final cached = NoticeSyncStore.instance;
    if (cached.state.inbox.isNotEmpty) {
      _notices = NoticeRelevance.orderByRelevanceThenDate(
        cached.visibleInbox.toList(growable: false),
        UserProfileController.instance.effectiveEnrollmentYear,
      );
      _unreadIds = Set<String>.of(cached.state.unreadIds);
      _loading = false;
    }
    _reloadFromDisk();
  }

  @override
  void dispose() {
    NoticeSyncStore.instance.unreadSummary.removeListener(_onStoreChanged);
    super.dispose();
  }

  /// 收件箱数据源是磁盘状态：进页面先无条件重载（后台 isolate 可能刚
  /// 写入过新通知，且 reload 不受网络节流影响），此后的写操作经
  /// unreadSummary 通知回流刷新。
  Future<void> _reloadFromDisk() async {
    await NoticeSyncStore.instance.reload();
    if (!mounted) return;
    _applySnapshot(clearLoading: true);
  }

  void _onStoreChanged() {
    if (!mounted) return;
    _applySnapshot(clearLoading: true);
  }

  void _applySnapshot({bool clearLoading = false}) {
    final snapshot = NoticeSyncStore.instance.state;
    // 收件箱本身已按日期倒序；再按用户年级把明确不相关的沉底。
    final nextNotices = NoticeRelevance.orderByRelevanceThenDate(
      NoticeSyncStore.instance.visibleInbox.toList(growable: false),
      UserProfileController.instance.effectiveEnrollmentYear,
    );
    final nextUnreadIds = Set<String>.of(snapshot.unreadIds);
    final nextLoading = clearLoading ? false : _loading;
    if (nextLoading == _loading &&
        _sameNoticeList(_notices, nextNotices) &&
        _sameStringSet(_unreadIds, nextUnreadIds)) {
      return;
    }
    setState(() {
      _notices = nextNotices;
      _unreadIds = nextUnreadIds;
      _loading = nextLoading;
    });
  }

  static bool _sameNoticeList(List<Notice> a, List<Notice> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final left = a[i];
      final right = b[i];
      if (left.id != right.id ||
          left.title != right.title ||
          left.url != right.url ||
          left.category != right.category ||
          left.date != right.date) {
        return false;
      }
    }
    return true;
  }

  static bool _sameStringSet(Set<String> a, Set<String> b) {
    if (identical(a, b)) return true;
    return a.length == b.length && a.containsAll(b);
  }

  /// 手动刷新：force 同步（绕过时间节流、不弹系统通知）后重载收件箱。
  /// 同步结果中的认证失效要显式呈现——收件箱有历史数据时不能只表现为
  /// 「刷新没反应」。
  Future<void> _refresh() async {
    _resetOlder();
    try {
      final outcome = await NoticeSyncService.instance.sync(
        trigger: NoticeSyncTrigger.manualRefresh,
      );
      if (!mounted) return;
      setState(() {
        _authRequired =
            !outcome.skipped &&
            outcome.fetchStatus == NoticeFetchStatus.authRequired;
        _refreshUnavailable =
            !outcome.skipped &&
            outcome.fetchStatus == NoticeFetchStatus.unavailable;
      });
    } finally {
      // 已读内容变化时未读摘要可能保持不变，刷新后仍需同步完整列表。
      await _reloadFromDisk();
    }
  }

  void _resetOlder() {
    _olderEpoch++;
    if (!mounted) return;
    setState(() {
      _older = const [];
      _nextPage = _olderFirstPage;
      _hasMore = true;
      _loadingMore = false;
      _loadMoreFailed = false;
    });
  }

  /// 滚动到列表底部时由页脚触发：抓取下一页并去重追加。
  /// 刷新 / 登录会推进 epoch，迟到的旧结果直接丢弃。
  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore) return;
    final epoch = _olderEpoch;
    final page = _nextPage;
    setState(() {
      _loadingMore = true;
      _loadMoreFailed = false;
    });
    final network = CampusNetworkController.instance.operationEpoch;
    final result = await NoticeService.instance.fetchNoticesRaw(
      page: page,
      source: NoticeFetchSource.notificationCenter,
    );
    if (!mounted || epoch != _olderEpoch) return;
    switch (network.isCurrent ? result.status : NoticeFetchStatus.unavailable) {
      case NoticeFetchStatus.ok:
        final seen = <String>{
          for (final n in _notices) n.id,
          for (final n in _older) n.id,
        };
        final fresh = [
          for (final n in result.notices)
            if (seen.add(n.id)) n,
        ];
        final totalPages = result.totalPages;
        setState(() {
          _older = [..._older, ...fresh];
          _nextPage = page + 1;
          _hasMore =
              result.notices.isNotEmpty &&
              (totalPages == null || page < totalPages);
          _loadingMore = false;
        });
      case NoticeFetchStatus.authRequired:
        setState(() {
          _authRequired = true;
          _loadMoreFailed = true;
          _loadingMore = false;
        });
      case NoticeFetchStatus.unavailable:
        setState(() {
          _loadMoreFailed = true;
          _loadingMore = false;
        });
    }
  }

  Future<void> _presentLoginPrompt() async {
    final ok = await showUnifiedAuthLoginModal(context, title: '登录统一认证');
    if (!ok || !mounted) return;
    _resetOlder();
    final outcome = await NoticeSyncService.instance.sync(
      trigger: NoticeSyncTrigger.afterLogin,
    );
    if (!mounted) return;
    setState(() {
      _authRequired =
          !outcome.skipped &&
          outcome.fetchStatus == NoticeFetchStatus.authRequired;
      _refreshUnavailable =
          !outcome.skipped &&
          outcome.fetchStatus == NoticeFetchStatus.unavailable;
    });
    await NoticeSyncStore.instance.reload();
  }

  void _openNotice(Notice notice) {
    if (_unreadIds.contains(notice.id)) {
      unawaited(NoticeSyncStore.instance.markRead([notice.id]));
    }
    if (notice.isGradeRelease) {
      context.pushNamed('grades');
      return;
    }
    if (isJwcNoticeDetailUrl(notice.url)) {
      context.pushNamed(
        'notice-detail',
        extra: {'title': notice.title, 'url': notice.url},
      );
      return;
    }
    context.pushNamed(
      'external-webview',
      extra: {
        'title': notice.title,
        'url': notice.url,
        'emulateDingTalkEnvironment': false,
        'requireUnifiedAuthProtection': shouldOpenCampusNoticeViaUnifiedAuth(
          notice.url,
        ),
        'serviceUrl': notice.url,
        'loginDescription': '通知公告可直连访问，但需先完成统一认证',
        'showWebViewBottomBackButton': true,
        'warmUpAsResource': true,
      },
    );
  }

  Widget _tileFor(Notice notice) => _NoticeTile(
    title: notice.title,
    date: notice.date,
    unread: _unreadIds.contains(notice.id),
    onTap: () => _openNotice(notice),
    onLongPress: notice.isGradeRelease
        ? null
        : () => copyTextWithFeedback(context, notice.url),
  );

  Widget? _buildSyncBanner() {
    if (!_authRequired && !_refreshUnavailable) return null;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.pageMargin,
        vertical: AppSpacing.xs,
      ),
      child: AppBanner(
        icon: _authRequired ? Icons.lock_outline : Icons.error_outline,
        tone: AppBannerTone.error,
        message: _authRequired ? '统一认证已失效，请登录后恢复同步' : '教务处通知同步失败，请稍后重试',
        actionLabel: _authRequired ? '登录' : '重试',
        onAction: _authRequired ? _presentLoginPrompt : _refresh,
      ),
    );
  }

  /// 搜索态：先列本地收件箱命中（最近同步的一批，零延迟），再接教务处
  /// 站内全文检索补齐更早的通知（去重）。
  Widget _buildSearchResults(String query) {
    final local = _notices
        .where(
          (notice) =>
              _noticeMatchesQuery(notice.title, query) ||
              _noticeMatchesQuery(notice.category, query) ||
              _noticeMatchesQuery(notice.date, query),
        )
        .toList(growable: false);
    return ListView(
      padding: const EdgeInsets.only(bottom: AppSpacing.xl),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        if (local.isNotEmpty)
          NoticeGroupSection(
            title: '最近通知',
            trailing: '${local.length} 条',
            children: [for (final n in local) _tileFor(n)],
          ),
        CampusNoticeSiteSearch(
          query: widget.query,
          excludeIds: {for (final n in local) n.id},
          tileBuilder: _tileFor,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_loading) return const _NoticeSkeleton();
    final query = widget.query.trim().toLowerCase();
    if (query.isNotEmpty) return _buildSearchResults(query);
    final syncBanner = _buildSyncBanner();
    if (_notices.isEmpty) {
      if (syncBanner == null) {
        return _EmptyInbox(
          title: '暂无教务处公告',
          icon: Icons.article_outlined,
          refresh: _refresh,
        );
      }
      return RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [syncBanner],
        ),
      );
    }
    // 未读、已读与在线分页各自惰性构建。
    final unread = [
      for (final n in _notices)
        if (_unreadIds.contains(n.id)) n,
    ];
    final read = [
      for (final n in _notices)
        if (!_unreadIds.contains(n.id)) n,
    ];
    final showFooter = _hasMore || _loadMoreFailed;
    return RefreshIndicator(
      onRefresh: _refresh,
      child: CustomScrollView(
        slivers: [
          const SliverToBoxAdapter(child: SizedBox(height: 4)),
          if (syncBanner != null) SliverToBoxAdapter(child: syncBanner),
          if (unread.isNotEmpty)
            ..._buildNoticeGroupSlivers(
              title: '未读',
              trailing: '${unread.length} 条',
              notices: unread,
            ),
          if (read.isNotEmpty)
            ..._buildNoticeGroupSlivers(
              title: unread.isEmpty ? '最近' : '已读',
              notices: read,
            ),
          if (_older.isNotEmpty)
            ..._buildNoticeGroupSlivers(title: '更早', notices: _older),
          if (showFooter) SliverToBoxAdapter(child: _buildLoadMoreFooter()),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }

  /// 惰性分组 Sliver：与 [NoticeGroupSection] 保持完全一致的边距与表头，
  /// 但每条通知行由 [SliverList.builder] 按可视区域按需构建。
  List<Widget> _buildNoticeGroupSlivers({
    required String title,
    String? trailing,
    required List<Notice> notices,
  }) {
    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(
          NoticeListMetrics.pageMargin,
          AppSpacing.listGroupGap / 2,
          NoticeListMetrics.pageMargin,
          0,
        ),
        sliver: SliverToBoxAdapter(
          child: NoticeGroupHeader(
            title,
            trailing: trailing,
            leadingGap: NoticeListMetrics.markerWidth,
          ),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(
          NoticeListMetrics.pageMargin - 8,
          0,
          NoticeListMetrics.pageMargin - 8,
          AppSpacing.listGroupGap / 2,
        ),
        sliver: SliverList.builder(
          itemCount: notices.length,
          itemBuilder: (context, index) => _tileFor(notices[index]),
        ),
      ),
    ];
  }

  /// 列表页脚：惰性构建即「滚到底部」，此时自动拉下一页；失败后停止自动
  /// 重试，改为点击重试，避免断网时反复请求。
  Widget _buildLoadMoreFooter() {
    if (_loadMoreFailed) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: Center(
          child: CampusButton(
            onPressed: _authRequired ? _presentLoginPrompt : _loadMore,
            variant: CampusButtonVariant.ghost,
            child: Text(_authRequired ? '登录后加载更早通知' : '加载失败，点击重试'),
          ),
        ),
      );
    }
    if (!_loadingMore) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_loadMore());
      });
    }
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
      child: Center(
        child: SizedBox.square(dimension: 22, child: CampusSpinner()),
      ),
    );
  }
}

// --- Practice notices tab ---

class _PracticeNoticeTab extends StatefulWidget {
  const _PracticeNoticeTab({this.query = '', this.loader, this.onReady});

  final String query;
  final Future<List<SjjxNotice>> Function()? loader;

  /// 测试钩子：State 挂载后回传 `_load` 入口（生产为 null）。
  final void Function(Future<void> Function() reload)? onReady;

  @override
  State<_PracticeNoticeTab> createState() => _PracticeNoticeTabState();
}

class _PracticeNoticeTabState extends State<_PracticeNoticeTab>
    with AutomaticKeepAliveClientMixin {
  List<SjjxNotice> _notices = [];
  bool _loading = true;
  bool _authRequired = false;
  String? _error;

  /// 加载纪元：同一 Tab 内每次 `_load` 自增的调用序计数器。它只保证
  /// **同一次挂载内、后发起的请求胜出**（迟到旧结果直接丢弃），
  /// **不是账号身份隔离**：不读取任何账号 / 会话 revision。
  /// 跨账号（A 账号在途响应落到 B 登录态）的安全性本轮**未验证**；
  /// `SjjxNoticeService._cachedNotices` 全局兜底缓存仍非按账号作用域
  /// （既有行为，本 PR 未改）。
  int _loadEpoch = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
    widget.onReady?.call(_load);
  }

  Future<void> _load() async {
    final epoch = ++_loadEpoch;
    setState(() {
      _loading = true;
      _error = null;
      _authRequired = false;
    });
    try {
      final notices =
          await (widget.loader ?? SjjxNoticeService.instance.fetchAllNotices)();
      if (!mounted || epoch != _loadEpoch) return;
      setState(() {
        _notices = notices;
        _loading = false;
      });
    } on CasAuthExpiredException {
      if (!mounted || epoch != _loadEpoch) return;
      setState(() {
        _authRequired = true;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || epoch != _loadEpoch) return;
      setState(() {
        _error = '加载失败';
        _loading = false;
      });
    }
  }

  Future<void> _presentLoginPrompt() async {
    final ok = await showUnifiedAuthLoginModal(context, title: '登录统一认证');
    if (ok && mounted) {
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_loading) return const _NoticeSkeleton();
    if (_authRequired) {
      return AuthRequiredView(
        title: '登录后查看实践通知',
        message: '实践通知需要统一认证会话（校外经 WebVPN 访问），登录后即可刷新。',
        buttonLabel: '登录统一认证',
        onAction: _presentLoginPrompt,
        icon: Icons.sports_kabaddi_outlined,
      );
    }
    if (_error != null) {
      return AppErrorView(title: _error!, onRetry: _load);
    }
    if (_notices.isEmpty) {
      return _EmptyInbox(
        title: '暂无实践通知',
        icon: Icons.article_outlined,
        refresh: _load,
      );
    }
    final query = widget.query.trim().toLowerCase();
    final matchedNotices = query.isEmpty
        ? _notices
        : _notices
              .where(
                (notice) =>
                    _noticeMatchesQuery(notice.title, query) ||
                    _noticeMatchesQuery(notice.category, query) ||
                    _noticeMatchesQuery(notice.date, query),
              )
              .toList();
    if (matchedNotices.isEmpty) {
      return const AppEmptyView(
        title: '没有匹配的通知',
        icon: Icons.search_off_rounded,
      );
    }
    // 完整匹配数据留在内存，列表只惰性构建可见窗口：顶部显示总匹配数，行本身
    // 查询变化经 resetKey 重置窗口与滚动位置。
    return PracticeNoticeListView(
      resetKey: query,
      headerTitle: query.isEmpty ? '全部' : '匹配结果',
      headerTrailing: '${matchedNotices.length} 条',
      itemCount: matchedNotices.length,
      onRefresh: _load,
      itemBuilder: (context, index) {
        final notice = matchedNotices[index];
        return PracticeNoticeRow(
          title: notice.title,
          date: notice.date,
          tag: notice.category,
          onTap: () => _openPracticeNotice(notice),
          onLongPress: () => copyTextWithFeedback(context, notice.url),
        );
      },
    );
  }

  /// 与实践通知原有语义一致：点开外部 WebView（同旧实现，不带统一认证保护 /
  /// 预热），长按复制链接。
  void _openPracticeNotice(SjjxNotice notice) {
    context.pushNamed(
      'external-webview',
      extra: {
        'title': notice.title,
        'url': notice.url,
        'emulateDingTalkEnvironment': false,
      },
    );
  }
}

// --- Shared tile ---

/// 无框通知行：未读圆点 + 标题 + 日期，例外标签（如分类差异明显的实践
/// 通知）才追加小色块；「每条都一样」的标签不再展示。行本身没有卡片 / 轮廓 /
/// 分隔线，水平边距由外层分组（[NoticeGroupSection]）保留一层
/// [NoticeListMetrics.pageMargin]，未读圆点占最小固定列、读 / 未读标题首字对齐。
class _NoticeTile extends StatelessWidget {
  const _NoticeTile({
    required this.title,
    required this.date,
    required this.onTap,
    this.onLongPress,
    this.unread = false,
  });

  final String title;
  final String? date;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool unread;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = context.appText;
    final publishDate = (date ?? '').trim();
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.card),
      onTap: onTap,
      onLongPress: onLongPress,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: NoticeListMetrics.minRowHeight,
        ),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: NoticeListMetrics.rowVerticalPadding,
          ),
          decoration: BoxDecoration(
            color: unread
                ? Color.alphaBlend(
                    cs.primary.withValues(alpha: .055),
                    cs.surfaceContainerLowest,
                  )
                : cs.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(AppRadius.card),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 圆点列固定宽度：已读 / 未读行的标题保持同一条左缘。
              SizedBox(
                width: NoticeListMetrics.markerWidth,
                child: unread
                    ? Padding(
                        padding: const EdgeInsets.only(top: AppSpacing.sm),
                        child: Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: cs.primary,
                            shape: BoxShape.circle,
                          ),
                        ),
                      )
                    : null,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 未读标题加粗，保持两种状态的文字左缘对齐。
                    // 长标题给到 3 行后省略，日期始终可见。
                    Text(
                      title,
                      style: text.rowTitle.copyWith(
                        height: 1.4,
                        fontWeight: unread ? FontWeight.w700 : FontWeight.w500,
                        color: unread ? cs.onSurface : cs.onSurfaceVariant,
                      ),
                      maxLines: NoticeListMetrics.titleMaxLines,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (publishDate.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Icon(
                            Icons.calendar_today_outlined,
                            size: 13,
                            color: cs.onSurfaceVariant,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              publishDate,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.meta.copyWith(
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 16,
                            color: cs.outline,
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

bool shouldOpenCampusNoticeViaUnifiedAuth(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return false;
  return uri.host.toLowerCase() == 'jwc.zjxu.edu.cn';
}
