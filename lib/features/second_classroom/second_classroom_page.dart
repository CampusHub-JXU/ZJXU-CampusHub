import 'package:prism_ui/campus.dart';

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/actions/campus_action_executor.dart';
import '../../core/auth/cas_auth_broker.dart';
import '../../core/auth/unified_auth.dart';
import '../../core/network/refresh_failure_message.dart';
import '../../core/logging/app_logger.dart';
import '../../core/notification/app_notification_service.dart';
import '../../core/system_surface/system_settings_launcher.dart';
import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/app_typography.dart';
import '../../shared/widgets/glass_top_bar.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_empty_view.dart';
import '../../shared/widgets/app_error_view.dart';
import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/app_filter_chips.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_search_field.dart';
import '../../shared/widgets/app_status_tag.dart';
import '../../shared/widgets/login_shell.dart';
import '../../shared/widgets/plain_list.dart';
import '../../shared/widgets/refresh_status_line.dart';
import '../../shared/widgets/skeleton_box.dart';
import '../../shared/widgets/qr_scanner_page.dart';
import '../../shared/widgets/unified_auth_protected_webview_page.dart';
import 'second_classroom_auth.dart';
import 'second_classroom_cache_store.dart';
import 'second_classroom_enroll_gateway.dart';
import 'second_classroom_model.dart';
import 'second_classroom_notification_feedback.dart';
import 'second_classroom_qr_checkin.dart';
import 'second_classroom_rules_page.dart';
import 'second_classroom_service.dart';
import 'second_classroom_subscription_service.dart';

part 'second_classroom_detail_image.dart';
part 'second_classroom_widgets.dart';

bool isSecondClassroomWeChatAuthUri(Uri uri) {
  final host = uri.host.toLowerCase();
  final path = uri.path.toLowerCase();
  final isWeChatOauth =
      host == 'open.weixin.qq.com' &&
      path.contains('/connect/oauth2/authorize');
  return isWeChatOauth || _secondClassroomWeChatLoginHosts.contains(host);
}

bool isSecondClassroomAnonymousState(Object? userState) {
  if (userState is! Map) return false;

  final hasAnonymous = userState['hasAnonymous'] == true;
  final hasGuest = userState['hasGuest'] == true;
  return hasAnonymous || hasGuest;
}

const _secondClassroomWeChatLoginHosts = {
  'open.weixin.qq.com',
  'wx.tenpay.com',
};

bool isSecondClassroomAuthProviderEntryUrl(String currentUrl) {
  final uri = Uri.tryParse(currentUrl);
  if (uri == null) return false;

  final host = uri.host.toLowerCase();
  final path = uri.path.toLowerCase();
  return host == 'twdekt.zjxu.edu.cn' &&
      path == '/dekt/' &&
      uri.queryParameters.containsKey('_auth_provider_');
}

bool isSecondClassroomLandingRootUrl(String currentUrl) {
  final uri = Uri.tryParse(currentUrl);
  if (uri == null) return false;

  final host = uri.host.toLowerCase();
  final normalizedPath = uri.path.toLowerCase();
  return host == 'twdekt.zjxu.edu.cn' &&
      (normalizedPath == '/dekt/' || normalizedPath == '/dekt');
}

class SecondClassroomPage extends StatefulWidget {
  const SecondClassroomPage({
    super.key,
    this.initialActivityId,
    this.service,
    this.subscriptionService,
    this.cacheStore,
    this.authEnsurer,
  });

  static const authEntryUrl =
      'https://twdekt.zjxu.edu.cn/dekt/?_auth_provider_=cn.xht100.skylake.modules.dd.DingDingAuthProvider&dd_code=';
  static const initialUrl = 'https://twdekt.zjxu.edu.cn/dekt/wx/index?_WXFTL=0';

  final int? initialActivityId;
  final SecondClassroomService? service;
  final SecondClassroomSubscriptionService? subscriptionService;
  final SecondClassroomCacheStore? cacheStore;

  /// 测试注入；生产使用 [SecondClassroomAuth.instance.ensureSession]。
  final Future<SecondClassroomAuthState> Function({bool force})? authEnsurer;

  @override
  State<SecondClassroomPage> createState() => _SecondClassroomPageState();
}

class _SecondClassroomPageState extends State<SecondClassroomPage> {
  final _searchController = TextEditingController();
  final _scrollController = ScrollController();

  SecondClassroomService get _service =>
      widget.service ?? SecondClassroomService.instance;

  SecondClassroomSubscriptionService get _subscriptionService =>
      widget.subscriptionService ?? SecondClassroomSubscriptionService.instance;

  SecondClassroomCacheStore get _cacheStore =>
      widget.cacheStore ?? SecondClassroomCacheStore.instance;

  SecondClassroomActivityQuery _query = const SecondClassroomActivityQuery();
  SecondClassroomCatalog? _catalog;
  List<SecondClassroomActivity> _activities = const [];
  Set<String> _subscribedKeys = const {};
  bool _loading = true;
  bool _refreshing = false;
  bool _showingCache = false;
  bool _refreshFailed = false;
  String? _refreshFailureMessage;
  bool _openingInWeChat = false;
  int? _detailLoadingId;
  int _syncGeneration = 0;
  SecondClassroomActivityQuery? _activeSyncQuery;
  DateTime? _cacheUpdatedAt;
  SecondClassroomAuthState _authState = SecondClassroomAuthState.unavailable;
  bool _authChecked = false;
  String? _error;

  _SecondClassroomTab _activeTab = _SecondClassroomTab.discover;
  SecondClassroomMySummary? _mySummary;
  List<SecondClassroomMyActivityRecord> _myActivities = const [];
  Map<int, SecondClassroomMyActivityRecord> _myRecordsByActivityId = const {};
  bool _myDataLoading = false;
  String? _myDataError;

  /// `my`（学时汇总）与 `wdhd`（报名记录）单路失败时的局部提示；两路全挂
  /// 走 `_myDataError` 整页错误。
  String? _myDataPartialHint;
  bool _myDataSilentRunning = false;

  String get _wechatPageUrl => SecondClassroomPage.initialUrl;

  @override
  void initState() {
    super.initState();
    _searchController.text = _query.keyword;
    unawaited(_loadInitial());

    final initialActivityId = widget.initialActivityId;
    if (initialActivityId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_openActivityById(initialActivityId));
      });
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    final cachedCatalog = await _cacheStore.loadCatalog();
    final cachedActivities = await _cacheStore.loadActivities(_query);
    final subscribedKeys = await _subscriptionService.loadSubscribedKeys();
    if (!mounted) return;

    if (cachedCatalog != null || cachedActivities != null) {
      final hasCachedActivities = cachedActivities != null;
      setState(() {
        _catalog = cachedCatalog;
        _subscribedKeys = subscribedKeys;
        if (cachedActivities != null) {
          _applyCachedActivities(cachedActivities);
        }
        _loading = !hasCachedActivities;
      });
      await _ensureSecondClassroomAuth();
      await _syncActivitiesFromNetwork(
        showInitialLoading: !hasCachedActivities,
      );
      return;
    }

    await _ensureSecondClassroomAuth();
    await _syncActivitiesFromNetwork(showInitialLoading: true);
  }

  Future<SecondClassroomAuthState> _ensureSecondClassroomAuth({
    bool force = false,
    bool syncMyData = true,
  }) async {
    final ensurer =
        widget.authEnsurer ?? SecondClassroomAuth.instance.ensureSession;
    final state = await ensurer(force: force);
    if (mounted) {
      setState(() {
        _authState = state;
        _authChecked = true;
      });
    }
    if (state == SecondClassroomAuthState.authenticated) {
      if (syncMyData) {
        unawaited(_syncMyData(silent: true));
      }
    } else if (mounted) {
      setState(() {
        _eligibilityRun++;
        _eligibleOnly = false;
        _eligibleDetails.clear();
        _mySummary = null;
        _myActivities = const [];
        _myRecordsByActivityId = const {};
        _myDataError = null;
        _myDataPartialHint = null;
      });
    }
    return state;
  }

  Future<void> _syncMyData({bool silent = false}) async {
    if (_authState != SecondClassroomAuthState.authenticated) {
      final state = await _ensureSecondClassroomAuth(syncMyData: false);
      if (state != SecondClassroomAuthState.authenticated) return;
    }
    // 静默刷新幂等但不可重入：报名/取消/下拉刷新会密集触发，重叠发起只会
    // 互相覆盖同一份数据。
    if (silent && _myDataSilentRunning) return;
    if (silent) _myDataSilentRunning = true;
    if (!silent && mounted) {
      setState(() {
        _myDataLoading = true;
        _myDataError = null;
        _myDataPartialHint = null;
      });
    }
    try {
      // `my`（学时汇总）与 `wdhd`（报名记录）独立容错：单路失败保留另一路
      // 结果与既有状态，避免学时接口抖动把列表报名徽标整组清掉。
      final results = await Future.wait<({Object? value, Object? error})>([
        _isolateMyDataFailure(_service.fetchMySummary()),
        _isolateMyDataFailure(_service.fetchMyActivities()),
      ]);
      if (!mounted) return;
      final summaryResult = results[0];
      final activitiesResult = results[1];
      final summaryFailed = summaryResult.error != null;
      final activitiesFailed = activitiesResult.error != null;
      if (summaryFailed || activitiesFailed) {
        final failure = summaryFailed ? summaryResult.error : null;
        AppLogger.instance.ui(
          LogLevel.warn,
          summaryFailed && activitiesFailed
              ? '第二课堂个人学时与已报名活动同步失败'
              : summaryFailed
              ? '第二课堂个人学时同步失败（报名记录正常）'
              : '第二课堂已报名活动同步失败（学时汇总正常）',
          error: failure ?? activitiesResult.error,
        );
      }
      setState(() {
        if (!summaryFailed) {
          _mySummary = summaryResult.value as SecondClassroomMySummary;
        }
        if (!activitiesFailed) {
          final records =
              activitiesResult.value as List<SecondClassroomMyActivityRecord>;
          _myActivities = records;
          _myRecordsByActivityId = {
            for (final record in records) record.activity.id: record,
          };
        }
        if (summaryFailed && activitiesFailed) {
          _myDataError = RefreshFailureMessage.from(
            summaryResult.error!,
            fallback: '第二课堂个人数据刷新失败，请稍后重试',
          );
          _myDataPartialHint = null;
        } else if (summaryFailed) {
          _myDataError = null;
          _myDataPartialHint =
              '${RefreshFailureMessage.from(summaryResult.error!, fallback: '学时汇总刷新失败')}，已保留上次数据';
        } else if (activitiesFailed) {
          _myDataError = null;
          _myDataPartialHint =
              '${RefreshFailureMessage.from(activitiesResult.error!, fallback: '已报名活动刷新失败')}，已保留上次数据';
        } else {
          _myDataError = null;
          _myDataPartialHint = null;
        }
      });
    } finally {
      if (silent) _myDataSilentRunning = false;
      if (mounted && !silent) {
        setState(() => _myDataLoading = false);
      }
    }
  }

  /// 把单路 future 的成败打包，避免 `Future.wait` 任一失败整组丢弃。
  Future<({Object? value, Object? error})> _isolateMyDataFailure(
    Future<Object> future,
  ) async {
    try {
      return (value: await future, error: null);
    } catch (error) {
      return (value: null, error: error);
    }
  }

  Future<void> _handleSecondClassroomLogin() async {
    final loggedIn = await showUnifiedAuthLoginModal(
      context,
      title: '登录第二课堂',
      description: '登录统一认证后可查看报名状态；活动报名仍在微信中完成',
    );
    if (!loggedIn || !mounted) return;
    final state = await _ensureSecondClassroomAuth(force: true);
    if (!mounted) return;
    if (state == SecondClassroomAuthState.authenticated) {
      await _reloadActivities();
    } else {
      _showSnackBar(
        state == SecondClassroomAuthState.needsLogin
            ? RefreshFailureMessage.loginExpired
            : '第二课堂会话建立失败，请稍后重试',
      );
    }
  }

  Future<void> _retrySecondClassroomAuth() async {
    final state = await _ensureSecondClassroomAuth(force: true);
    if (!mounted) return;
    if (state == SecondClassroomAuthState.authenticated) {
      await _reloadActivities();
    }
  }

  Future<void> _reloadActivities() async {
    // 下拉刷新活动列表时联动刷新「我的二课」：列表报名徽标以 `wdhd` 为准，
    // 否则报名/取消后徽标要等到打开详情才更新。
    if (_authState == SecondClassroomAuthState.authenticated) {
      unawaited(_syncMyData(silent: true));
    }
    await _syncActivitiesFromNetwork(showInitialLoading: _activities.isEmpty);
  }

  Future<void> _syncActivitiesFromNetwork({
    required bool showInitialLoading,
  }) async {
    final query = _query.copyWith(page: 1);
    final active = _activeSyncQuery;
    if (!showInitialLoading &&
        _refreshing &&
        active != null &&
        _sameQuery(active, query)) {
      return;
    }
    final syncGeneration = ++_syncGeneration;
    _activeSyncQuery = query;

    setState(() {
      _refreshing = true;
      _refreshFailed = false;
      _refreshFailureMessage = null;
      _loading = showInitialLoading;
      _error = null;
    });

    try {
      final results = await Future.wait<Object>([
        _service.fetchCatalog(),
        _service.fetchAllActivities(query),
        _subscriptionService.loadSubscribedKeys(),
      ]);

      final catalog = results[0] as SecondClassroomCatalog;
      final page = results[1] as SecondClassroomActivityPage;
      final subscribedKeys = results[2] as Set<String>;
      await _cacheStore.saveCatalog(catalog);
      await _cacheStore.saveActivities(query, page.items);

      if (!mounted ||
          syncGeneration != _syncGeneration ||
          !_isCurrentQuery(query)) {
        return;
      }
      setState(() {
        _catalog = catalog;
        _query = query;
        _activities = page.items;
        _eligibleDetails.clear();
        _subscribedKeys = subscribedKeys;
        _cacheUpdatedAt = DateTime.now();
        _showingCache = false;
      });
      unawaited(_checkEligibility());
    } catch (error, stackTrace) {
      if (!mounted ||
          syncGeneration != _syncGeneration ||
          !_isCurrentQuery(query)) {
        return;
      }
      AppLogger.instance.ui(
        LogLevel.warn,
        '第二课堂完整活动列表同步失败',
        error: error,
        stackTrace: stackTrace,
      );
      if (_activities.isEmpty) {
        setState(
          () => _error = RefreshFailureMessage.from(
            error,
            fallback: '第二课堂活动刷新失败，请稍后重试',
          ),
        );
      } else {
        final message = RefreshFailureMessage.from(
          error,
          fallback: '第二课堂活动刷新失败',
        );
        setState(() {
          _refreshFailed = true;
          _refreshFailureMessage = message;
        });
        _showSnackBar('$message，已保留本地缓存');
      }
    } finally {
      if (mounted && syncGeneration == _syncGeneration) {
        setState(() {
          _refreshing = false;
          _loading = false;
          _activeSyncQuery = null;
        });
      }
    }
  }

  void _applyCachedActivities(SecondClassroomActivityCacheSnapshot snapshot) {
    _activities = snapshot.activities;
    _cacheUpdatedAt = snapshot.updatedAt;
    _showingCache = true;
  }

  bool _isCurrentQuery(SecondClassroomActivityQuery query) {
    return _sameQuery(_query, query);
  }

  bool _sameQuery(
    SecondClassroomActivityQuery left,
    SecondClassroomActivityQuery right,
  ) {
    return left.categoryId == right.categoryId &&
        left.status == right.status &&
        left.departmentId == right.departmentId &&
        left.sort == right.sort &&
        left.organizationType == right.organizationType &&
        left.keyword == right.keyword;
  }

  Future<void> _openInWeChat(
    String url, {
    String successMessage = '已请求打开微信，若未直达请复制关键词到微信「搜一搜」搜索「青春嘉大」完成授权',
  }) async {
    if (_openingInWeChat) return;
    _openingInWeChat = true;
    AppLogger.instance.webview(LogLevel.info, '第二课堂打开微信授权页: $url');
    try {
      if (!mounted) return;
      await CampusActionExecutor.instance.executeWechat(
        context,
        url: url,
        title: '第二课堂',
        // 第二课堂服务在「青春嘉大」公众号内；拉起失败复制关键词到微信搜索。
        searchKeyword: '青春嘉大',
        successMessage: successMessage,
      );
    } finally {
      _openingInWeChat = false;
    }
  }

  Future<void> _applyQuery(SecondClassroomActivityQuery query) async {
    final nextQuery = query.copyWith(page: 1, searchUpdate: true);
    final cachedActivities = await _cacheStore.loadActivities(nextQuery);
    final subscribedKeys = await _subscriptionService.loadSubscribedKeys();
    if (!mounted) return;

    setState(() {
      _eligibilityRun++;
      _checkingEligibility = false;
      _eligibleDetails.clear();
      _query = nextQuery;
      _subscribedKeys = subscribedKeys;
      _error = null;
      if (cachedActivities != null) {
        _applyCachedActivities(cachedActivities);
        _loading = false;
      } else {
        _activities = const [];
        _cacheUpdatedAt = null;
        _showingCache = false;
        _loading = true;
      }
    });
    await _syncActivitiesFromNetwork(
      showInitialLoading: cachedActivities == null,
    );
  }

  Future<void> _openActivityById(int activityId) async {
    await _openActivityDetail(
      SecondClassroomActivity(
        id: activityId,
        title: '活动详情',
        coverId: '',
        iconId: '',
        registrationStartAt: null,
        registrationEndAt: null,
        activityStartAt: null,
        activityEndAt: null,
        creditHours: 0,
        location: '',
        summary: '',
        contactName: '',
        contactPhone: '',
        categoryName: '',
        organizerName: '',
        capacity: 0,
        enrolledCount: 0,
        isRegistered: false,
        hasCheckedIn: false,
        hasRetaken: false,
      ),
    );
  }

  Future<void> _openActivityDetail(SecondClassroomActivity activity) async {
    if (_detailLoadingId != null) return;
    setState(() => _detailLoadingId = activity.id);
    try {
      final authState = await _ensureSecondClassroomAuth();
      if (!mounted) return;
      final detail = await _service.fetchActivityDetail(
        activity.id,
        authenticated: authState == SecondClassroomAuthState.authenticated,
      );
      if (!mounted) return;
      await _showActivityDetailSheet(detail);
    } catch (error, stackTrace) {
      AppLogger.instance.ui(
        LogLevel.warn,
        '第二课堂活动详情加载失败: ${activity.id}',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) {
        _showSnackBar('活动详情加载失败，请稍后重试');
      }
    } finally {
      if (mounted) {
        setState(() => _detailLoadingId = null);
      }
    }
  }

  Future<void> _showActivityDetailSheet(
    SecondClassroomActivityDetail initialDetail,
  ) async {
    var currentDetail = initialDetail;
    var subscribed = _isActivitySubscribed(currentDetail.activity);
    var busy = false;
    var enrolling = false;
    await showCampusBottomSheet<void>(
      context,
      scrollable: false,
      useRootNavigator: true,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (sheetContext) {
        return Theme(
          data: Theme.of(sheetContext)
              .copyWith(splashFactory: InkRipple.splashFactory),
          child: StatefulBuilder(
            builder: (context, setSheetState) {
              Future<void> refreshDetail() async {
                final authState = await _ensureSecondClassroomAuth();
                final refreshed = await _service.fetchActivityDetail(
                  currentDetail.activity.id,
                  authenticated:
                      authState == SecondClassroomAuthState.authenticated,
                );
                if (!sheetContext.mounted) return;
                setSheetState(() => currentDetail = refreshed);
                if (mounted && _eligibleOnly) {
                  setState(
                    () => _eligibleDetails[refreshed.activity.id] = refreshed,
                  );
                }
                unawaited(_syncMyData(silent: true));
              }

              return _ActivityDetailSheet(
                detail: currentDetail,
                imageUrl: _service.imageUrl(currentDetail.activity.coverId),
                subscribed: subscribed,
                busy: busy,
                enrolling: enrolling,
                onLogin: () async {
                  setSheetState(() => enrolling = true);
                  try {
                    final loggedIn = await showUnifiedAuthLoginModal(
                      sheetContext,
                      title: '登录第二课堂',
                      description: '登录统一认证后即可直接报名和查看状态',
                    );
                    if (!loggedIn || !sheetContext.mounted) return;
                    final state = await _ensureSecondClassroomAuth(force: true);
                    if (state != SecondClassroomAuthState.authenticated) {
                      _showSnackBar('第二课堂会话建立失败，请稍后重试');
                      return;
                    }
                    await refreshDetail();
                  } finally {
                    if (sheetContext.mounted) {
                      setSheetState(() => enrolling = false);
                    }
                  }
                },
                onEnroll: () async {
                  if (enrolling) return;
                  if (currentDetail.requiresRegistrationForm == true) {
                    await _openProtectedPortalWebView(
                      title: '活动报名表',
                      targetUrl: _service.activityWebUrl(
                        currentDetail.activity.id,
                      ),
                      mobile: true,
                    );
                    if (sheetContext.mounted) {
                      await refreshDetail();
                    }
                    return;
                  }
                  setSheetState(() => enrolling = true);
                  try {
                    final authState = await _ensureSecondClassroomAuth();
                    if (authState != SecondClassroomAuthState.authenticated) {
                      _showSnackBar(
                        authState == SecondClassroomAuthState.needsLogin
                            ? RefreshFailureMessage.loginExpired
                            : '第二课堂暂时无法连接，请检查网络后重试',
                      );
                      return;
                    }
                    final result = await _service.enrollActivity(
                      currentDetail.activity.id,
                    );
                    if (!sheetContext.mounted) return;
                    if (result.needsLogin) {
                      _showSnackBar(RefreshFailureMessage.loginExpired);
                      await _ensureSecondClassroomAuth(force: true);
                      return;
                    }
                    await refreshDetail();
                    if (!sheetContext.mounted) return;
                    if (currentDetail.registrationState ==
                        SecondClassroomRegistrationState.registered) {
                      _showSnackBar('报名成功');
                    } else {
                      _showSnackBar(
                        result.message.isEmpty ? '报名未完成' : result.message,
                      );
                    }
                  } catch (error) {
                    if (sheetContext.mounted) {
                      _showSnackBar(error.toString());
                    }
                  } finally {
                    if (sheetContext.mounted) {
                      setSheetState(() => enrolling = false);
                    }
                  }
                },
                onCancelEnroll: () async {
                  if (enrolling) return;
                  final confirmed = await AppFeedback.confirm(
                    sheetContext,
                    title: '取消报名',
                    message: '确定取消「${currentDetail.activity.title}」的报名吗？',
                    confirmLabel: '确认取消',
                  );
                  if (!confirmed || !sheetContext.mounted) return;
                  setSheetState(() => enrolling = true);
                  try {
                    final recordId =
                        _myRecordsByActivityId[currentDetail.activity.id]
                            ?.recordId;
                    final result = await _service.cancelRegistration(
                      currentDetail.activity.id,
                      recordId: recordId,
                    );
                    if (!sheetContext.mounted) return;
                    if (result.success) {
                      await refreshDetail();
                      if (sheetContext.mounted) _showSnackBar('已取消报名');
                    } else {
                      _showSnackBar(result.message);
                    }
                  } catch (error) {
                    if (sheetContext.mounted) {
                      _showSnackBar(error.toString());
                    }
                  } finally {
                    if (sheetContext.mounted) {
                      setSheetState(() => enrolling = false);
                    }
                  }
                },
                onOpenInWeChat: () {
                  _openInWeChat(
                    _service.activityWebUrl(currentDetail.activity.id),
                    successMessage: '已请求打开微信，若未直达请复制关键词到微信「搜一搜」搜索「青春嘉大」查看活动详情',
                  );
                },
                onToggleSubscription: () async {
                  setSheetState(() => busy = true);
                  final nextSubscribed = await _toggleSubscription(
                    currentDetail.activity,
                  );
                  if (sheetContext.mounted) {
                    setSheetState(() {
                      subscribed = nextSubscribed;
                      busy = false;
                    });
                  }
                },
              );
            },
          ),
        );
      },
    );
  }

  Future<void> _openQrCheckIn() async {
    final result = await Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute<Map<String, dynamic>>(
        builder: (_) => const QrScannerPage(
          title: '二课扫码签到',
          hint: '对准活动签到/签退二维码，或右上角从相册选图',
        ),
      ),
    );
    if (!mounted || result == null) return;
    final rawCode = (result['code'] as String?)?.trim() ?? '';
    if (rawCode.isEmpty) return;

    final target = parseSecondClassroomQrCheckIn(rawCode);
    if (target == null) {
      await showCampusBottomSheet<void>(
        context,
        useRootNavigator: true,
        constraints: const BoxConstraints(maxWidth: 640),
        builder: (dialogContext) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DefaultTextStyle.merge(
              style: CampusTokens.section,
              child: const Text('不是第二课堂签到码'),
            ),
            const SizedBox(height: 12),
            SelectableText('识别到的内容不属于学校第二课堂签到链接：\n\n$rawCode'),
            const SizedBox(height: 16),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                CampusButton(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: rawCode));
                    Navigator.of(dialogContext).pop();
                    _showSnackBar('已复制识别内容');
                  },
                  variant: CampusButtonVariant.ghost,
                  child: const Text('复制内容'),
                ),
                CampusButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('知道了'),
                ),
              ],
            ),
          ],
        ),
      );
      return;
    }

    await _openProtectedPortalWebView(
      title: target.title,
      targetUrl: target.url,
      mobile: true,
    );
    if (!mounted) return;
    unawaited(_syncMyData(silent: true));
  }

  Future<void> _openProtectedPortalWebView({
    String title = '社会实践与学分申请',
    String? targetUrl,
    bool mobile = false,
  }) async {
    final preferDesktopContent = targetUrl == null && !mobile;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => UnifiedAuthProtectedWebViewPage(
          title: title,
          url: targetUrl ?? _service.portalWebUrl(mobile: mobile),
          serviceUrl: CasService.secondClassroom.serviceUrl,
          loginDescription: '使用统一认证进入学校二课平台',
          emulateDingTalkEnvironment: !preferDesktopContent,
          preferDesktopContent: preferDesktopContent,
          preserveSessionOnAuthBounce: true,
          showWebViewBottomBackButton: true,
          prepareAuthenticatedUrl: () async {
            final state = await _ensureSecondClassroomAuth(force: true);
            if (state == SecondClassroomAuthState.needsLogin) {
              return Uri.https('newca.zjxu.edu.cn', '/cas/login', {
                'service': CasService.secondClassroom.serviceUrl,
              }).toString();
            }
            if (state != SecondClassroomAuthState.authenticated) {
              throw const SecondClassroomServiceException('第二课堂统一认证未登录');
            }
            if (targetUrl == null && !mobile) {
              final ticketEntry = await SecondClassroomAuth.instance
                  .issueWebViewEntryUrl();
              if (ticketEntry != null && ticketEntry.isNotEmpty) {
                await UnifiedAuthService.instance.syncCookiesToWebViewForUrl(
                  ticketEntry,
                );
                return ticketEntry;
              }
            }
            final resolvedUrl =
                targetUrl ?? _service.portalWebUrl(mobile: mobile);
            await UnifiedAuthService.instance.syncCookiesToWebViewForUrl(
              resolvedUrl,
            );
            return resolvedUrl;
          },
        ),
      ),
    );
  }

  Future<bool> _toggleSubscription(SecondClassroomActivity activity) async {
    final wasSubscribed = _isActivitySubscribed(activity);
    if (wasSubscribed) {
      await _subscriptionService.unsubscribeActivity(activity);
      if (mounted) {
        setState(() {
          _subscribedKeys = {..._subscribedKeys}
            ..remove(secondClassroomSubscriptionKey(activity.title));
        });
        _showSnackBar('已取消同名活动招募提醒');
      }
      return false;
    }

    await _subscriptionService.subscribe(activity);
    if (mounted) {
      setState(() {
        _subscribedKeys = {
          ..._subscribedKeys,
          secondClassroomSubscriptionKey(activity.title),
        };
      });
    }
    if (mounted) {
      await showSecondClassroomSubscriptionFeedback(context, '已订阅同名活动');
    }
    return true;
  }

  Future<void> _openSubscriptionsSheet() async {
    final subscriptions = await _subscriptionService.loadSubscriptions();
    if (!mounted) return;

    await showCampusBottomSheet<void>(
      context,
      scrollable: false,
      useRootNavigator: true,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (sheetContext) {
        var activities = subscriptions;
        return Theme(
          data: Theme.of(sheetContext)
              .copyWith(splashFactory: InkRipple.splashFactory),
          child: StatefulBuilder(
            builder: (context, setSheetState) {
              return _SubscriptionSheet(
                activities: activities,
                onOpen: (activity) {
                  Navigator.of(sheetContext).pop();
                  unawaited(_openActivityDetail(activity));
                },
                onManageRules: () {
                  Navigator.of(sheetContext).pop();
                  _openRuleManager();
                },
                onRemove: (activity) async {
                  await _subscriptionService.unsubscribeActivity(activity);
                  if (mounted) {
                    setState(() {
                      _subscribedKeys = {
                        ..._subscribedKeys,
                      }..remove(secondClassroomSubscriptionKey(activity.title));
                    });
                  }
                  if (sheetContext.mounted) {
                    setSheetState(() {
                      final key = secondClassroomSubscriptionKey(
                        activity.title,
                      );
                      activities = activities
                          .where(
                            (item) =>
                                secondClassroomSubscriptionKey(item.title) !=
                                key,
                          )
                          .toList();
                    });
                  }
                },
              );
            },
          ),
        );
      },
    );
  }

  void _openRuleManager() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const SecondClassroomRulesPage()),
    );
  }

  void _showSnackBar(String message) {
    if (!mounted) return;
    AppFeedback.toast(context, message);
  }

  Future<void> _openFilterSheet() async {
    final next = await showCampusBottomSheet<SecondClassroomActivityQuery>(
      context,
      scrollable: false,
      useRootNavigator: true,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (sheetContext) => _FilterSheet(query: _query, catalog: _catalog),
    );
    if (!mounted || next == null || _isSameFilter(next, _query)) return;
    if (next.departmentId.isNotEmpty) _eligibleOnly = false;
    await _applyQuery(next);
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: Theme.of(context).copyWith(splashFactory: InkRipple.splashFactory),
      child: Scaffold(
        appBar: GlassTopBar(
          title: _SecondClassroomTitleTabs(
            selected: _activeTab,
            myActivityCount: _myActivities.length,
            onChanged: (tab) {
              if (tab == _activeTab) return;
              setState(() => _activeTab = tab);
              if (tab == _SecondClassroomTab.mine &&
                  _authState == SecondClassroomAuthState.authenticated &&
                  _mySummary == null &&
                  !_myDataLoading) {
                unawaited(_syncMyData());
              }
            },
          ),
          actions: [
            IconButton(
              tooltip: '扫码签到',
              onPressed: _openQrCheckIn,
              icon: const Icon(Icons.qr_code_scanner_rounded),
            ),
            Builder(
              builder: (anchor) => CampusGlassIconButton(
                key: StandardComponentType.moreButton.key,
                icon: Icons.more_vert,
                label: '更多操作',
                onPressed: () async {
                  final action =
                      await showCampusGlassMenu<_SecondClassroomAction>(
                        anchor,
                        expressive: true,
                        anchorGap: 8,
                        items: {
                          _SecondClassroomAction.subscriptions:
                              _subscribedKeys.isEmpty
                              ? '订阅管理'
                              : '订阅管理 (${_subscribedKeys.length})',
                          _SecondClassroomAction.rules: '关键词订阅规则',
                          _SecondClassroomAction.webPortal: '社会实践与学分申请（校方平台）',
                          _SecondClassroomAction.wechat: '在微信中打开',
                        },
                        width: 300,
                      );
                  if (!anchor.mounted || action == null) return;
                  switch (action) {
                    case _SecondClassroomAction.subscriptions:
                      _openSubscriptionsSheet();
                    case _SecondClassroomAction.webPortal:
                      unawaited(_openProtectedPortalWebView());
                    case _SecondClassroomAction.rules:
                      _openRuleManager();
                    case _SecondClassroomAction.wechat:
                      _openInWeChat(_wechatPageUrl);
                  }
                },
              ),
            ),
          ],
        ),
        body: _activeTab == _SecondClassroomTab.mine
            ? _buildMyClassroomTab()
            : _loading
            ? const _LoadingSkeleton()
            : _error != null && _activities.isEmpty
            ? _ErrorState(message: _error!, onRetry: _loadInitial)
            : RefreshIndicator(
                onRefresh: _reloadActivities,
                child: _buildActivityList(),
              ),
      ),
    );
  }

  Widget _buildMyClassroomTab() {
    if (_authState != SecondClassroomAuthState.authenticated) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.pageMargin,
          AppSpacing.lg,
          AppSpacing.pageMargin,
          AppSpacing.xl + AppSpacing.xs,
        ),
        children: [
          _SecondClassroomAuthBanner(
            state: _authState,
            onLogin: _handleSecondClassroomLogin,
            onRetry: _retrySecondClassroomAuth,
          ),
          const SizedBox(height: AppSpacing.md),
          CampusCard(
            onTap: () => unawaited(_openProtectedPortalWebView()),
            child: const Row(
              children: [
                Icon(Icons.open_in_browser_outlined),
                SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('社会实践与学分申请（校方平台）'),
                      SizedBox(height: 2),
                      Text('打开学校二课平台'),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded),
              ],
            ),
          ),
        ],
      );
    }

    if (_myDataLoading && _mySummary == null && _myActivities.isEmpty) {
      return const _LoadingSkeleton();
    }

    if (_myDataError != null && _mySummary == null && _myActivities.isEmpty) {
      return AppErrorView(
        title: '我的二课加载失败',
        message: _myDataError!,
        onRetry: () => unawaited(_syncMyData()),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _syncMyData(),
      child: _MyClassroomView(
        summary: _mySummary,
        records: _myActivities,
        partialFailureHint: _myDataPartialHint,
        onOpenActivity: (record) => _openActivityDetail(record.activity),
        onOpenWebPortal: () => unawaited(_openProtectedPortalWebView()),
      ),
    );
  }

  Set<int> _rejected = {};
  bool _eligibleOnly = false;
  bool _checkingEligibility = false;
  int _eligibilityRun = 0;
  final _eligibleDetails = <int, SecondClassroomActivityDetail>{};

  Future<void> _setEligibleOnly(bool enabled) async {
    if (enabled && _authState != SecondClassroomAuthState.authenticated) {
      _showSnackBar('请先登录第二课堂，再核对个人报名资格');
      return;
    }
    setState(() {
      if (enabled && !_eligibleOnly) _eligibleDetails.clear();
      _eligibleOnly = enabled;
      _eligibilityRun++;
      _checkingEligibility = false;
    });
    if (_query.departmentId.isNotEmpty) {
      await _applyQuery(_query.copyWith(departmentId: ''));
    } else if (enabled) {
      await _checkEligibility();
    }
  }

  Future<void> _checkEligibility() async {
    if (!_eligibleOnly || !mounted) return;
    final run = ++_eligibilityRun;
    final revision = UnifiedAuthService.instance.sessionRevision;
    bool current() =>
        mounted &&
        run == _eligibilityRun &&
        revision == UnifiedAuthService.instance.sessionRevision;
    setState(() => _checkingEligibility = true);
    try {
      final rejected = await SecondClassroomEnrollGateway.instance
          .rejectedActivities(_activities.map((a) => a.id));
      if (!current()) return;
      setState(() => _rejected = rejected.keys.toSet());
      for (final activity in _activities) {
        if (!current()) return;
        if (_rejected.contains(activity.id)) continue;
        if (_eligibleDetails.containsKey(activity.id) ||
            _myRecordsByActivityId.containsKey(activity.id) ||
            !activity.isRecruitingAt(DateTime.now())) {
          continue;
        }
        try {
          final detail = await _service.fetchActivityDetail(
            activity.id,
            authenticated: true,
          );
          if (!current()) return;
          if (detail.activity.id == activity.id) {
            setState(() => _eligibleDetails[activity.id] = detail);
          }
        } on SecondClassroomServiceException catch (error) {
          if (error.statusCode == 404) continue;
          break;
        } catch (_) {
          break;
        }
      }
    } catch (_) {
      if (current()) _showSnackBar('报名条件暂时无法确认，请稍后刷新');
    } finally {
      if (mounted && run == _eligibilityRun) {
        setState(() {
          _checkingEligibility = false;
          if (!current()) {
            _eligibleDetails.clear();
            _eligibleOnly = false;
          }
        });
      }
    }
  }

  Widget _buildActivityList() {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final visible = _eligibleOnly
        ? _activities
              .where(
                (a) =>
                    !_rejected.contains(a.id) &&
                    !_myRecordsByActivityId.containsKey(a.id) &&
                    a.isRecruitingAt(DateTime.now()) &&
                    _eligibleDetails[a.id]?.canRegister(_mySummary) == true,
              )
              .toList()
        : _activities;
    final unknown = _eligibleOnly
        ? _activities
              .where(
                (a) =>
                    a.isRecruitingAt(DateTime.now()) &&
                    !_rejected.contains(a.id) &&
                    !_myRecordsByActivityId.containsKey(a.id) &&
                    _eligibleDetails[a.id]?.canRegister(_mySummary) == null,
              )
              .length
        : 0;
    final hasActivities = visible.isNotEmpty;
    final showFooter = hasActivities && !_refreshing;
    // 0: 顶部搜索/筛选栏；空态时 1 为空态占位；非空时 1..N 为活动卡，末尾为页脚。
    final itemCount = hasActivities
        ? 1 + visible.length + (showFooter ? 1 : 0)
        : 2;

    return ListView.builder(
      controller: _scrollController,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.pageMargin,
        AppSpacing.md,
        AppSpacing.pageMargin,
        AppSpacing.xl + AppSpacing.xs,
      ),
      itemCount: itemCount,
      itemBuilder: (context, index) {
        if (index == 0) {
          final showRefreshStatus =
              _refreshFailed || _refreshing || _showingCache;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: AppSearchField(
                      controller: _searchController,
                      hintText: '搜索活动名称、地点或组织',
                      compact: true,
                      onChanged: (_) {},
                      onSubmitted: (keyword) {
                        _applyQuery(_query.copyWith(keyword: keyword.trim()));
                      },
                      onClear: () {
                        _searchController.clear();
                        if (_query.keyword.isNotEmpty) {
                          _applyQuery(_query.copyWith(keyword: ''));
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  _FilterTriggerButton(
                    activeCount: _activeFilterCount(_query),
                    onPressed: _openFilterSheet,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              _CompactFilterBar(
                status: _query.status,
                eligibleOnly: _eligibleOnly,
                sort: _query.sort,
                onStatusChanged: (status) {
                  if (status == _query.status) return;
                  _applyQuery(_query.copyWith(status: status));
                },
                onToggleEligibleOnly: () => _setEligibleOnly(!_eligibleOnly),
                onSortChanged: (sort) {
                  if (sort == _query.sort) return;
                  _applyQuery(_query.copyWith(sort: sort));
                },
              ),
              if (_eligibleOnly) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  _checkingEligibility ? '正在核对报名条件…' : '$unknown 项资格待确认',
                  style: context.appText.meta,
                ),
              ],
              if (_authChecked &&
                  _authState != SecondClassroomAuthState.authenticated) ...[
                const SizedBox(height: AppSpacing.sm),
                _SecondClassroomAuthBanner(
                  state: _authState,
                  onLogin: _handleSecondClassroomLogin,
                  onRetry: _retrySecondClassroomAuth,
                ),
              ],
              if (showRefreshStatus) ...[
                const SizedBox(height: AppSpacing.xs),
                RefreshStatusLine(
                  updatedAt: _cacheUpdatedAt,
                  refreshing: _refreshing,
                  failed: _refreshFailed,
                  failureMessage: _refreshFailureMessage,
                  prefix: _showingCache ? '本地缓存' : null,
                  loadingLabel: '正在同步活动…',
                ),
              ],
              const SizedBox(height: AppSpacing.md),
            ],
          );
        }

        if (!hasActivities) {
          if (_eligibleOnly) {
            return Center(
              child: Text(_checkingEligibility ? '正在检查活动…' : '当前筛选下暂无确认可报名的活动'),
            );
          }
          return const _EmptyActivityState();
        }

        final activityIndex = index - 1;
        if (activityIndex < visible.length) {
          final activity = visible[activityIndex];
          final myRecord = _myRecordsByActivityId[activity.id];
          return Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            child: _ActivityCard(
              activity: activity,
              imageUrl: _service.imageUrl(activity.coverId),
              subscribed: _isActivitySubscribed(activity),
              loading: _detailLoadingId == activity.id,
              registeredLabel: myRecord?.statusLabel,
              onTap: () => _openActivityDetail(activity),
              onSubscribe: () => _toggleSubscription(activity),
            ),
          );
        }

        return Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
          child: Center(
            child: Text(
              '已加载全部活动',
              style: context.appText.meta.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
        );
      },
    );
  }

  bool _isActivitySubscribed(SecondClassroomActivity activity) {
    return _subscribedKeys.contains(
      secondClassroomSubscriptionKey(activity.title),
    );
  }
}

/// AppBar ⋮ 菜单里的动作。
enum _SecondClassroomAction { subscriptions, webPortal, rules, wechat }

/// 页面顶部二段切换。
enum _SecondClassroomTab { discover, mine }

/// 状态 chip 行里平铺的状态；「全部活动（含未开放）」收进筛选弹层。
const _statusChipValues = [
  SecondClassroomActivityStatus.all,
  SecondClassroomActivityStatus.recruiting,
  SecondClassroomActivityStatus.warming,
  SecondClassroomActivityStatus.running,
  SecondClassroomActivityStatus.ended,
];

/// 弹层里生效中的筛选数：组织类型、分类、学院、含未开放活动。
int _activeFilterCount(SecondClassroomActivityQuery query) {
  var count = 0;
  if (query.organizationType != SecondClassroomOrganizationType.all) count++;
  if (query.categoryId.isNotEmpty) count++;
  if (query.departmentId.isNotEmpty) count++;
  if (query.status == SecondClassroomActivityStatus.allIncludingUnauthorized) {
    count++;
  }
  return count;
}

bool _isSameFilter(
  SecondClassroomActivityQuery a,
  SecondClassroomActivityQuery b,
) {
  return a.organizationType == b.organizationType &&
      a.categoryId == b.categoryId &&
      a.departmentId == b.departmentId &&
      a.status == b.status;
}

/// 搜索框右侧紧凑筛选按钮，与 40dp `AppSearchField(compact: true)` 等高对齐。
class _FilterTriggerButton extends StatelessWidget {
  const _FilterTriggerButton({
    required this.activeCount,
    required this.onPressed,
  });

  final int activeCount;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final active = activeCount > 0;
    return SizedBox(
      height: 40,
      child: Material(
        color: active ? cs.primaryContainer : cs.surfaceContainerHighest,
        borderRadius: AppRadius.inputBorder,
        child: InkWell(
          borderRadius: AppRadius.inputBorder,
          onTap: onPressed,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.tune_rounded,
                  size: 18,
                  color: active ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                ),
                const SizedBox(width: 4),
                Text(
                  active ? '筛选（$activeCount）' : '筛选',
                  style: context.appText.secondary.copyWith(
                    color: active ? cs.onPrimaryContainer : cs.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 列表上方单行筛选条：状态下拉 + 「仅看可报名」开关 + 右侧排序下拉。
class _CompactFilterBar extends StatelessWidget {
  const _CompactFilterBar({
    required this.status,
    required this.eligibleOnly,
    required this.sort,
    required this.onStatusChanged,
    required this.onToggleEligibleOnly,
    required this.onSortChanged,
  });

  final SecondClassroomActivityStatus status;
  final bool eligibleOnly;
  final SecondClassroomActivitySort sort;
  final ValueChanged<SecondClassroomActivityStatus> onStatusChanged;
  final VoidCallback onToggleEligibleOnly;
  final ValueChanged<SecondClassroomActivitySort> onSortChanged;

  String get _statusLabel => switch (status) {
    SecondClassroomActivityStatus.all => '全部状态',
    SecondClassroomActivityStatus.allIncludingUnauthorized => '含未开放',
    _ => status.label,
  };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = context.appText;
    final statusFiltered = status != SecondClassroomActivityStatus.all;

    return SizedBox(
      width: double.infinity,
      child: Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.xs,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Builder(
                builder: (anchor) => Tooltip(
                  message: '活动状态',
                  child: InkWell(
                    onTap: () async {
                      final picked =
                          await showCampusGlassMenu<
                            SecondClassroomActivityStatus
                          >(
                            anchor,
                            expressive: true,
                            selected: _statusChipValues.contains(status)
                                ? status
                                : SecondClassroomActivityStatus.all,
                            items: {
                              for (final v in _statusChipValues)
                                v: v == SecondClassroomActivityStatus.all
                                    ? '全部'
                                    : v.label,
                            },
                            width: 184,
                            anchorGap: 8,
                          );
                      if (anchor.mounted && picked != null) {
                        onStatusChanged(picked);
                      }
                    },
                    child: Container(
                      height: 32,
                      padding: const EdgeInsets.only(
                        left: AppSpacing.md,
                        right: AppSpacing.compact,
                      ),
                      decoration: BoxDecoration(
                        color: statusFiltered
                            ? cs.secondaryContainer
                            : cs.surfaceContainerLow,
                        borderRadius: AppRadius.chipBorder,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _statusLabel,
                            style: text.secondary.copyWith(
                              color: statusFiltered
                                  ? cs.onSecondaryContainer
                                  : cs.onSurface,
                              fontWeight: statusFiltered
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                            ),
                          ),
                          Icon(
                            Icons.arrow_drop_down_rounded,
                            size: 18,
                            color: statusFiltered
                                ? cs.onSecondaryContainer
                                : cs.onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Material(
                color: eligibleOnly
                    ? cs.primaryContainer
                    : cs.surfaceContainerLow,
                borderRadius: AppRadius.chipBorder,
                child: InkWell(
                  borderRadius: AppRadius.chipBorder,
                  onTap: onToggleEligibleOnly,
                  child: Container(
                    height: 32,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                    ),
                    alignment: Alignment.center,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (eligibleOnly) ...[
                          Icon(
                            Icons.check_rounded,
                            size: 15,
                            color: cs.onPrimaryContainer,
                          ),
                          const SizedBox(width: 4),
                        ],
                        Text(
                          '仅看可报名',
                          style: text.secondary.copyWith(
                            color: eligibleOnly
                                ? cs.onPrimaryContainer
                                : cs.onSurface,
                            fontWeight: eligibleOnly
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          Builder(
            builder: (anchor) => Tooltip(
              message: '排序',
              child: InkWell(
                onTap: () async {
                  final picked =
                      await showCampusGlassMenu<SecondClassroomActivitySort>(
                        anchor,
                        expressive: true,
                        selected: sort,
                        items: {
                          for (final v in SecondClassroomActivitySort.values)
                            v: v.label,
                        },
                        width: 184,
                        anchorGap: 8,
                      );
                  if (anchor.mounted && picked != null) onSortChanged(picked);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.xs,
                    vertical: AppSpacing.compact,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        sort.label,
                        style: text.secondary.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      Icon(
                        Icons.arrow_drop_down_rounded,
                        size: 18,
                        color: cs.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 「筛选」弹层：组织类型 / 活动分类 / 所属学院用换行 chip，最下方一个
/// 「全部活动（含未开放）」开关；「完成」时把草稿查询带回页面。
class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.query, required this.catalog});

  final SecondClassroomActivityQuery query;
  final SecondClassroomCatalog? catalog;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late SecondClassroomActivityQuery _draft = widget.query;

  /// 关掉「含未开放」开关时回到的状态：打开前若本就是含未开放，则回到「全部」。
  late final SecondClassroomActivityStatus _chipStatus =
      widget.query.status ==
          SecondClassroomActivityStatus.allIncludingUnauthorized
      ? SecondClassroomActivityStatus.all
      : widget.query.status;

  void _reset() {
    setState(() {
      _draft = _draft.copyWith(
        organizationType: SecondClassroomOrganizationType.all,
        categoryId: '',
        departmentId: '',
        status: _chipStatus,
      );
    });
  }

  List<AppFilterOption<String>> _options(
    List<SecondClassroomFilterOption> options,
  ) {
    return [
      const AppFilterOption('', '全部'),
      for (final option in options) AppFilterOption(option.value, option.text),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final catalog = widget.catalog;
    final includeAll =
        _draft.status == SecondClassroomActivityStatus.allIncludingUnauthorized;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.8,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.listGutter,
                0,
                AppSpacing.listGutter,
                AppSpacing.md,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const PlainSectionHeader('组织类型'),
                  AppFilterChips<SecondClassroomOrganizationType>(
                    wrap: true,
                    padding: EdgeInsets.zero,
                    options: [
                      for (final value
                          in SecondClassroomOrganizationType.values)
                        AppFilterOption(
                          value,
                          value == SecondClassroomOrganizationType.all
                              ? '全部'
                              : value.label,
                        ),
                    ],
                    selected: _draft.organizationType,
                    onSelected: (value) => setState(() {
                      _draft = _draft.copyWith(organizationType: value);
                    }),
                  ),
                  if (catalog != null && catalog.categories.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.listGroupGap),
                    const PlainSectionHeader('活动分类'),
                    AppFilterChips<String>(
                      wrap: true,
                      padding: EdgeInsets.zero,
                      options: _options(catalog.categories),
                      selected: _draft.categoryId,
                      onSelected: (value) => setState(() {
                        _draft = _draft.copyWith(categoryId: value);
                      }),
                    ),
                  ],
                  if (catalog != null && catalog.departments.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.listGroupGap),
                    const PlainSectionHeader('所属学院'),
                    AppFilterChips<String>(
                      wrap: true,
                      padding: EdgeInsets.zero,
                      options: _options(catalog.departments),
                      selected: _draft.departmentId,
                      onSelected: (value) => setState(() {
                        _draft = _draft.copyWith(departmentId: value);
                      }),
                    ),
                  ],
                  const SizedBox(height: AppSpacing.listGroupGap),
                  PlainListGroup(
                    children: [
                      PlainSwitchRow(
                        title: '全部活动（含未开放）',
                        value: includeAll,
                        onChanged: (value) => setState(() {
                          _draft = _draft.copyWith(
                            status: value
                                ? SecondClassroomActivityStatus
                                      .allIncludingUnauthorized
                                : _chipStatus,
                          );
                        }),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.listGutter,
              AppSpacing.sm,
              AppSpacing.listGutter,
              AppSpacing.lg,
            ),
            child: Row(
              children: [
                Expanded(
                  child: CampusButton(
                    onPressed: _reset,
                    variant: CampusButtonVariant.secondary,
                    child: const Text('重置'),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: CampusButton(
                    onPressed: () => Navigator.of(context).pop(_draft),
                    child: const Text('完成'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
