import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../core/auth/academic_cas_sso_adapter.dart';
import '../../core/auth/auth_session_persistence.dart';
import '../../core/auth/credential_store.dart';
import '../../core/auth/unified_auth.dart';
import '../../core/auth/zhengfang_auth.dart';
import '../../core/logging/app_logger.dart';
import '../../core/profile/user_profile_controller.dart';
import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/app_typography.dart';
import '../../core/theme/page_transition_activity.dart';
import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/app_icon_badge.dart';
import '../../shared/widgets/app_surface_style.dart';
import '../../shared/widgets/app_tile_surface.dart';
import '../../shared/widgets/login_shell.dart';
import '../../shared/widgets/plain_list.dart';
import 'profile_overview.dart';
import 'widgets/profile_overview_section.dart';

/// 版本号签名到底栏上缘的留白（底部 inset 已含 58dp `GlassNavBar` 高度）。
const double _footerDockGap = 12;

/// 磁贴之间的间距，与功能页磁贴网格同值。
const double _tileGap = 8;

/// 手动诊断测活的瞬时状态：进行中 / 有效 / 已失效 / 网络原因无法下结论。
///
/// 页面进入时**不再**自动网络测活（docs/profile-page-refactor-plan.md §6-5）；
/// 测活降级为「账号与子系统」弹层里的手动诊断动作，结果只在弹层内展示，
/// 不改变磁贴上的本地会话状态文案——除了明确的「已失效」由
/// `validateSession` 内部撤销会话、经认证监听自然刷新。
enum _DiagnoseResult { running, valid, invalid, inconclusive }

/// 弹出教务登录界面并解析「是否登录成功」，生产默认 [showAcademicSystemLoginModal]。
///
/// 真实 [LoginWidget] 无法离线驱动到登录成功，测试注入替代件以验证
/// 「登录成功后留在本页、不自动跳转」的接线。
typedef AcademicLoginPrompt = Future<bool> Function(BuildContext context);
typedef AcademicCasSyncHandler = Future<AcademicCasSsoResult> Function();

/// 登出步骤标识：测试经 [MyPage.logoutStepGate] 按步确定性暂停/放行或注入失败。
@visibleForTesting
enum LogoutStep {
  /// 记录统一认证域的显式用户登出。
  casRecord,

  /// 记教务域「显式用户登出」。
  academicRecord,

  /// 撤销统一认证会话（`UnifiedAuthService.markLoggedOut`）。
  casSession,

  /// 撤销教务会话（`ZhengfangAuth.logout`）。
  academicSession,
}

/// 测试注入点：每个 [LogoutStep] 效果执行前调用；实现可 await 挂起流程、
/// 或抛错注入步骤失败。生产为 null（直通，零行为差异）。
typedef LogoutStepGate = Future<void> Function(LogoutStep step);

class MyPage extends StatefulWidget {
  const MyPage({
    super.key,
    this.academicLoginPrompt,
    this.logoutStepGate,
    this.academicCasSyncHandler,
    this.overviewLoader,
    this.overviewRefresher,
    this.overviewNeedsAutoRefresh,
  });

  /// 只读学习概览缓存恢复函数，由 `app/` 组合层注入，避免 feature 间横向依赖。
  final Future<ProfileOverview> Function()? overviewLoader;

  /// 学习概览远程刷新函数，由 `app/` 组合层注入（只拉取当前已登录域）。
  final Future<ProfileOverview> Function()? overviewRefresher;

  /// 自动刷新判定，由 `app/` 组合层注入；为 null 时不做自动刷新。
  final bool Function(ProfileOverview overview)? overviewNeedsAutoRefresh;

  /// 测试注入点：替换教务登录弹窗。为 null 时走生产弹窗
  /// [showAcademicSystemLoginModal]，默认行为不变。
  @visibleForTesting
  final AcademicLoginPrompt? academicLoginPrompt;

  /// 测试注入点：登出分步闸门（暂停/放行/注入失败）。生产为 null。
  @visibleForTesting
  final LogoutStepGate? logoutStepGate;

  /// 测试注入点：从已登录的一卡通 CAS 会话同步教务会话。
  @visibleForTesting
  final AcademicCasSyncHandler? academicCasSyncHandler;

  @override
  State<MyPage> createState() => _MyPageState();
}

class _MyPageState extends State<MyPage> {
  bool _campusLoggedIn = false;
  bool _academicLoggedIn = false;
  bool _syncingAcademic = false;

  /// 「账号与子系统」弹层打开期间的重入位：行磁贴去重。
  bool _sheetOpen = false;

  /// 登出「确认 + 效果」全流程去重位：进行中的重复点按一律忽略——不叠
  /// 第二个确认框、不跑第二遍登出，行上的登录/导航也暂不受理（避免与
  /// 登出交叠）。只做行为门控，不改视觉。
  bool _logoutBusy = false;

  /// 测试闸门在 initState 捕获一次：登出效果要在页面 dispose 后继续跑完，
  /// 中途不得再触碰 `widget`/`context`。
  LogoutStepGate? _logoutStepGate;

  /// 「关于」行版本号，仅取一次。
  late final Future<PackageInfo> _packageInfoFuture =
      PackageInfo.fromPlatform();

  @override
  void initState() {
    super.initState();
    _logoutStepGate = widget.logoutStepGate;
    _campusLoggedIn = UnifiedAuthService.instance.isLoggedIn;
    _academicLoggedIn = ZhengfangAuth.instance.isLoggedIn;
    UnifiedAuthService.instance.addListener(_onAuthChanged);
    ZhengfangAuth.instance.addListener(_onAuthChanged);
  }

  @override
  void dispose() {
    UnifiedAuthService.instance.removeListener(_onAuthChanged);
    ZhengfangAuth.instance.removeListener(_onAuthChanged);
    super.dispose();
  }

  /// 本地会话状态是唯一事实源：页面进入与子页面返回都**不做**网络测活
  /// （测活降级为弹层里的手动诊断），只按内存会话记录重渲染。
  /// 明确的会话失效由各域自身的校验/业务管线撤销并通知，这里不主动探测。
  void _onAuthChanged() {
    if (!mounted) return;
    setState(() {
      _campusLoggedIn = UnifiedAuthService.instance.isLoggedIn;
      _academicLoggedIn = ZhengfangAuth.instance.isLoggedIn;
    });
  }

  /// 概览区块的身份 key 组成：统一认证账号优先，其次教务学号。
  /// 只用于隔离 State，不参与任何鉴权判断。
  String get _overviewIdentityKey {
    final campus = UnifiedAuthService.instance.verifiedAccount ?? '';
    final academic = ZhengfangAuth.instance.verifiedStudentId ?? '';
    return '$campus|$academic';
  }

  /// 一卡通磁贴动作：未登录先弹统一认证登录（成功后留在本页）；
  /// 已登录打开「账号与子系统」证据弹层，主操作进一卡通。
  Future<void> _openCampusCardAction() async {
    if (_logoutBusy || _sheetOpen) return;
    if (!_campusLoggedIn) {
      await showUnifiedAuthLoginModal(
        context,
        title: '登录一卡通',
        description: '登录后可查看一卡通余额与账单，并自动尝试同步教务会话',
        alsoEstablishAcademicSession: true,
      );
      _onAuthChanged();
      return;
    }
    await _openCampusCardSheet();
  }

  /// 教务磁贴动作：始终打开子系统状态/诊断弹层——弹层是教务域的统一入口，
  /// 未登录时的「重新登录」、未同步时的「从一卡通同步教务会话」都在其中；
  /// 否则未登录态直弹登录会让同步入口不可达。
  Future<void> _openAcademicAction() async {
    if (_logoutBusy || _sheetOpen) return;
    await _openAcademicSheet();
  }

  /// 「账号与子系统」弹层的统一宿主：打开前并行读取凭据快照，避免弹层内部
  /// 再做一次异步首帧闪变；弹层关闭（含登录模态叠在其上又收起）后返回。
  ///
  /// 轻提示可能落在弹层关闭之后（如同步完成时收起弹层），提前捕获根
  /// messenger 供 [_toast] 使用；弹层本身不复制会话状态，打开期间随父页
  /// 重建（认证监听 → 父页 setState → 整棵子树含弹层内容重新求值）。
  Future<void> _openSheet({required Widget sheet}) async {
    if (_sheetOpen) return;
    _sheetOpen = true;
    _lastRootMessenger = ScaffoldMessenger.maybeOf(context);
    try {
      await AppFeedback.sheet<void>(
        context,
        scrollControlled: true,
        builder: (_) => sheet,
      );
    } finally {
      _sheetOpen = false;
    }
  }

  /// 弹层外层的根 messenger：弹层关闭后轻提示的落点。
  ScaffoldMessengerState? _lastRootMessenger;

  void _toast(String message) {
    final messenger = _lastRootMessenger;
    if (messenger != null) {
      AppFeedback.toastOn(messenger, message);
    } else if (mounted) {
      AppFeedback.toast(context, message);
    }
  }

  /// 一卡通证据弹层：会话/账号/凭据三证据 + 进一卡通主操作 + 手动诊断。
  Future<void> _openCampusCardSheet() => _openSheet(
    sheet: _CampusSheet(
      onOpenCampusCard: () {
        // 先收起弹层再导航，返回时落在「我的」页而不是弹层。
        Navigator.of(context, rootNavigator: true).pop();
        unawaited(_navigateToCampusCard());
      },
      onRelogin: () => unawaited(_promptUnifiedRelogin()),
      onDiagnose: _validateCampusSafely,
    ),
  );

  /// 教务证据弹层：会话/学号两证据 + 进教务主操作 + 重新登录/同步/诊断。
  Future<void> _openAcademicSheet() => _openSheet(
    sheet: _AcademicSheet(
      onOpenPortal: () {
        Navigator.of(context, rootNavigator: true).pop();
        unawaited(_navigateToAcademicPortal());
      },
      onRelogin: () => unawaited(_promptAcademicRelogin()),
      onSyncViaCas: () => unawaited(_syncAcademicViaCas()),
      // 同步进行中/一卡通会话随父页重建传入即可：弹层在页面子树内。
      isSyncBusy: () => _syncingAcademic,
      isCampusLoggedIn: () => _campusLoggedIn,
      onDiagnose: _validateAcademicSafely,
    ),
  );

  /// 手动诊断：统一认证测活。null = 网络原因无法下结论；异常同义。
  Future<_DiagnoseResult> _validateCampusSafely() async {
    final validation = await _validateSafely(
      UnifiedAuthService.instance.validateSession(),
    );
    return switch (validation) {
      true => _DiagnoseResult.valid,
      false => _DiagnoseResult.invalid,
      null => _DiagnoseResult.inconclusive,
    };
  }

  /// 手动诊断：教务测活（revokeOnInvalid 走默认撤销——用户显式点了「检测」，
  /// 与进入页面时的被动探测语义不同）。
  Future<_DiagnoseResult> _validateAcademicSafely() async {
    final validation = await _validateSafely(
      ZhengfangAuth.instance.validateSession(caller: 'my_page_diagnose'),
    );
    return switch (validation) {
      true => _DiagnoseResult.valid,
      false => _DiagnoseResult.invalid,
      null => _DiagnoseResult.inconclusive,
    };
  }

  /// 测活兜底：validateSession 理论上内部吞网络异常返回 null，但部分路径
  /// （如 DioClient 未初始化）仍可能抛出；这里统一归入 null = 无法下结论。
  Future<bool?> _validateSafely(Future<bool?> validation) async {
    try {
      return await validation;
    } catch (_) {
      return null;
    }
  }

  /// 弹层内「重新登录一卡通」：登录模态叠在弹层之上，成功后弹层随父页重建。
  Future<void> _promptUnifiedRelogin() async {
    if (_logoutBusy) return;
    await showUnifiedAuthLoginModal(
      context,
      title: '登录一卡通',
      description: '登录后可查看一卡通余额与账单，并自动尝试同步教务会话',
      alsoEstablishAcademicSession: true,
    );
  }

  /// 弹层内「重新登录教务」：登录模态叠在弹层之上，成功与否都留在本页。
  Future<void> _promptAcademicRelogin() async {
    if (_logoutBusy) return;
    final prompt = widget.academicLoginPrompt ?? showAcademicSystemLoginModal;
    await prompt(context);
  }

  Future<void> _syncAcademicViaCas() async {
    if (_logoutBusy || _syncingAcademic || !_campusLoggedIn) return;
    setState(() => _syncingAcademic = true);
    try {
      final result =
          await (widget.academicCasSyncHandler?.call() ??
              ZhengfangAuth.instance.establishSessionViaCas(automatic: false));
      if (!mounted) return;
      switch (result) {
        case AcademicCasSsoSuccess():
          _toast('已从一卡通同步教务会话');
        case AcademicCasSsoFailure(:final message):
          _toast(message.isNotEmpty ? message : '同步教务会话失败，请稍后重试');
      }
    } catch (_) {
      if (mounted) {
        _toast('同步教务会话失败，请检查网络或一卡通状态');
      }
    } finally {
      if (mounted) {
        setState(() => _syncingAcademic = false);
      }
    }
  }

  /// 进一卡通首页；返回后按本地会话状态重渲染（不做网络测活）。
  Future<void> _navigateToCampusCard() async {
    if (!mounted) return;
    await context.pushNamed('campus-card');
    await _refreshAfterReturn();
  }

  /// 进教务 H5 门户：受信入口由受保护页面内部 headless 选路（直连 / WebVPN）
  /// 并同步本次 mode 的 Cookie；不再手工 buildPortalUrl / syncCookiesToWebView，
  /// 也不再把裸 URL 传给通用 external-webview。
  Future<void> _navigateToAcademicPortal() async {
    if (!mounted) return;
    await context.pushNamed(
      'external-webview',
      extra: {'title': '教务系统', 'academicEntry': true},
    );
    await _refreshAfterReturn();
  }

  /// 从子页面返回后刷新登录状态。
  ///
  /// push 的 Future 在返回转场**开始**时就完成；此时立刻 setState 会让正在
  /// 快照的本页重绘、重新栅格化整页（亚克力模糊 + Shader），返回动画卡顿。
  /// 等转场落定（带看门狗）再刷新。
  Future<void> _refreshAfterReturn() async {
    if (!mounted) return;
    await PageTransitionActivity.instance.whenIdle();
    if (!mounted) return;
    // 返回后只按本地会话状态重渲染，不做网络测活（见 _onAuthChanged）。
    _onAuthChanged();
  }

  /// 「退出登录」行：先弹确认框，确认后按固定顺序执行「显式用户登出」。
  ///
  /// 确认 + 登出全程 [_logoutBusy] 去重：进行中的重复点按一律忽略（不叠
  /// 第二个确认框、不跑第二遍登出）。
  Future<void> _promptLogout() async {
    if (_logoutBusy) return;
    _logoutBusy = true;
    try {
      final confirmed = await AppFeedback.confirm(
        context,
        title: '退出登录',
        message: '退出后，统一认证与教务都需要重新登录才能继续使用。',
        confirmLabel: '退出登录',
        cancelLabel: '返回',
        destructive: true,
      );
      // 一旦用户确认，四步效果与 mounted 无关地执行完毕：中途页面被销毁
      // 绝不允许留下「只撤销了一域」的半套登出。
      if (!confirmed) return;
      await _finishLogout();
    } finally {
      _logoutBusy = false;
    }
  }

  /// 失败反馈「重试」入口：整套登出再跑一遍（同样去重）。
  Future<void> _retryLogout() async {
    if (_logoutBusy) return;
    _logoutBusy = true;
    try {
      await _finishLogout();
    } finally {
      _logoutBusy = false;
    }
  }

  /// 执行登出效果并收尾：效果（[_performLogout]）不看 mounted，只有下面的
  /// 状态刷新与反馈属于 UI/context 工作，才用 mounted 门住。
  Future<void> _finishLogout() async {
    final outcome = await _performLogout();
    if (!mounted) return;
    _onAuthChanged();
    if (!mounted) return;
    _showLogoutFeedback(outcome);
  }

  /// 显式用户登出（四步顺序固定，勿改动）：先记两域「显式登出」语义，再撤销会话。
  ///
  /// - **绝不**调用 `logoutWebVpn()`（会 `deleteAll()` 整个统一认证 CookieJar）。
  /// - 每步 best-effort：单步失败记日志并继续后续步骤；失败与跳过都如实回报。
  /// - 「不误杀新登录」：确认时捕获会话指纹（sessionRevision + 身份 + 持久
  ///   epoch），撤销前逐域复核；期间落成新登录（指纹变化）则跳过该域撤销，
  ///   绝不撤销更新的会话。复核必须**同时**在闸门之前和之后各做一次：只在
  ///   闸门之前检查，会让「挂起期间落成的新登录」在闸门放行后被误撤销。
  /// - 四步效果与 mounted 无关；dispose 只影响 UI 收尾，不得中断效果。
  /// - 下游副作用（epay100 / 日历同步 / 桌面组件 / 电费提醒 / 各服务缓存）
  ///   由各自监听器自动收敛，这里不手动触发。
  Future<_LogoutOutcome> _performLogout() async {
    final failures = <String>[];
    final preserved = <String>[];
    final campusAuth = UnifiedAuthService.instance;
    final academicAuth = ZhengfangAuth.instance;

    // 确认时刻的会话指纹：与随后几步 await 之间落成的新登录区分开。
    final casFingerprint = await _captureFingerprint(
      CredentialSessionDomain.unified,
      () => campusAuth.sessionRevision,
      () => campusAuth.isLoggedIn ? campusAuth.currentAccount : null,
    );
    final academicFingerprint = await _captureFingerprint(
      CredentialSessionDomain.academic,
      () => academicAuth.sessionRevision,
      () => academicAuth.isLoggedIn ? academicAuth.currentStudentId : null,
    );

    await _logoutStep(
      LogoutStep.casRecord,
      '统一认证显式登出记录',
      failures,
      campusAuth.recordExplicitLogout,
    );
    await _logoutStep(
      LogoutStep.academicRecord,
      '教务显式登出记录',
      failures,
      academicAuth.recordExplicitLogout,
    );

    if (campusAuth.isLoggedIn) {
      final outcome = await _revokeSessionStep(
        LogoutStep.casSession,
        '统一认证会话撤销',
        failures,
        casFingerprint,
        CredentialSessionDomain.unified,
        () => campusAuth.sessionRevision,
        () => campusAuth.isLoggedIn ? campusAuth.currentAccount : null,
        () => campusAuth.markLoggedOut(),
      );
      if (outcome == _RevokeOutcome.preserved) preserved.add('统一认证');
    }
    if (academicAuth.isLoggedIn) {
      final outcome = await _revokeSessionStep(
        LogoutStep.academicSession,
        '教务会话撤销',
        failures,
        academicFingerprint,
        CredentialSessionDomain.academic,
        () => academicAuth.sessionRevision,
        () => academicAuth.isLoggedIn ? academicAuth.currentStudentId : null,
        () => academicAuth.logout(),
      );
      if (outcome == _RevokeOutcome.preserved) preserved.add('教务');
    }
    return _LogoutOutcome(failures: failures, preserved: preserved);
  }

  /// 单步撤销会话（含「不误杀新登录」复核）：
  ///
  /// 1. 闸门**之前**先复核一次指纹——已变化则直接跳过（不进闸门、不执行效果）；
  /// 2. 过闸门（测试可长时间挂起、也可注入失败）；
  /// 3. 闸门放行后**再复核一次**——这是关键补丁：挂起期间可能落成新登录，
  ///    只在闸门之前检查会让新会话被随后的无条件撤销误杀；
  /// 4. 复核通过才执行真正的撤销。
  ///
  /// 闸门/效果抛错 → 记失败并继续后续步骤；复核发现新登录 → 保留（不撤销）。
  Future<_RevokeOutcome> _revokeSessionStep(
    LogoutStep step,
    String label,
    List<String> failures,
    _SessionFingerprint fingerprint,
    CredentialSessionDomain domain,
    int Function() revisionOf,
    String? Function() identityOf,
    Future<void> Function() effect,
  ) async {
    try {
      final unchangedBefore = await _fingerprintUnchanged(
        fingerprint,
        domain,
        revisionOf,
        identityOf,
      );
      if (!unchangedBefore) return _RevokeOutcome.preserved;

      final gate = _logoutStepGate;
      if (gate != null) await gate(step);

      // 闸门之后、真正撤销之前重新校验：这是「持有 gate await 后身份再校验」
      // 的落点，不能只在 await 之前检查。
      final unchangedAfter = await _fingerprintUnchanged(
        fingerprint,
        domain,
        revisionOf,
        identityOf,
      );
      if (!unchangedAfter) return _RevokeOutcome.preserved;

      await effect();
      return _RevokeOutcome.revoked;
    } catch (error, stackTrace) {
      failures.add(label);
      AppLogger.instance.auth(
        LogLevel.warn,
        '「我的」页登出步骤失败（继续后续步骤）：$label',
        error: error,
        stackTrace: stackTrace,
      );
      return _RevokeOutcome.failed;
    }
  }

  /// 单步登出效果的 best-effort 包装：测试闸门 → 执行；失败记日志并计入
  /// [failures]（绝不静默当作成功），且绝不中断后续步骤。
  Future<void> _logoutStep(
    LogoutStep step,
    String label,
    List<String> failures,
    Future<void> Function() effect,
  ) async {
    try {
      final gate = _logoutStepGate;
      if (gate != null) await gate(step);
      await effect();
    } catch (error, stackTrace) {
      failures.add(label);
      AppLogger.instance.auth(
        LogLevel.warn,
        '「我的」页登出步骤失败（继续后续步骤）：$label',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// 如实反馈：失败绝不静默当作成功——明示「未完全完成」并给可重试动作；
  /// 跳过新会话撤销也要说明。全部成功时不打扰（两行状态即真实反馈），并
  /// 清掉可能残留的旧失败提示，避免继续宣称「未完全完成」。
  void _showLogoutFeedback(_LogoutOutcome outcome) {
    if (outcome.failures.isEmpty && outcome.preserved.isEmpty) {
      AppFeedback.dismiss(context);
      return;
    }
    final message = <String>[
      if (outcome.failures.isNotEmpty)
        '退出登录未完全完成（${outcome.failures.join('、')}），可重试',
      if (outcome.preserved.isNotEmpty) '登出过程中有新的登录，已保留新会话',
    ].join('；');
    AppFeedback.toast(
      context,
      message,
      actionLabel: outcome.failures.isEmpty ? null : '重试',
      onAction: () => unawaited(_retryLogout()),
    );
  }

  String _statusLabel(bool loggedIn) => loggedIn ? '已登录' : '去登录';

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final loggedIn = _campusLoggedIn || _academicLoggedIn;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: CustomScrollView(
          slivers: [
            // 内容不满一屏时撑到视口高度，让 [Spacer] 把底部版本号锚到
            // 页面底缘；大字号/内容超屏时自然回退为普通滚动，避免外层
            // IntrinsicHeight 每帧触发整页内在尺寸测量。
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  kPlainListGutter,
                  AppSpacing.xl,
                  kPlainListGutter,
                  0,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _MyHeader(
                      onLogout: loggedIn
                          ? () => unawaited(_promptLogout())
                          : null,
                    ),
                    // 身份摘要：仅已验证身份时展示，只读、不可编辑。
                    // 学号/年级之外没有可靠来源（姓名/学院），不猜。
                    if (loggedIn) const _IdentitySummary(),
                    const SizedBox(height: AppSpacing.xl),
                    const PlainSectionHeader('账号与子系统'),
                    // 主副层级：一卡通（统一身份认证）是主账号，全宽主卡；
                    // 教务系统由一卡通 CAS 派生，作紧凑次级行紧随其下。
                    _PrimaryAccountCard(
                      icon: Icons.badge_outlined,
                      title: '一卡通',
                      subtitle: '统一身份认证 · 主账号',
                      loggedIn: _campusLoggedIn,
                      status: _statusLabel(_campusLoggedIn),
                      statusKey: const Key('my_campus_status'),
                      // 已登录开证据/操作弹层；未登录先弹统一认证登录。
                      onTap: () => unawaited(_openCampusCardAction()),
                    ),
                    const SizedBox(height: _tileGap),
                    _SecondaryAccountRow(
                      icon: Icons.school_outlined,
                      title: '教务系统',
                      subtitle: _academicLoggedIn ? '已关联一卡通认证' : '由一卡通统一认证派生',
                      loggedIn: _academicLoggedIn,
                      status: _statusLabel(_academicLoggedIn),
                      statusKey: const Key('my_academic_status'),
                      onTap: () => unawaited(_openAcademicAction()),
                    ),
                    if (loggedIn) ...[
                      const SizedBox(height: _tileGap),
                      ProfileOverviewSection(
                        // 按当前已验证身份重建：换号时新 State 会重新读缓存、
                        // 重新判定自动刷新，旧账号的 GPA / 余额绝不残留。
                        key: ValueKey('profile-overview-$_overviewIdentityKey'),
                        enabled: loggedIn,
                        loader: widget.overviewLoader,
                        refresher: widget.overviewRefresher,
                        needsAutoRefresh: widget.overviewNeedsAutoRefresh,
                      ),
                    ],
                    const SizedBox(height: AppSpacing.xl),
                    const PlainSectionHeader('通用'),
                    _MyTile(
                      key: const Key('my_settings'),
                      icon: Icons.settings_outlined,
                      title: '设置',
                      onTap: () async {
                        await context.pushNamed('settings');
                        await _refreshAfterReturn();
                      },
                    ),
                    const SizedBox(height: _tileGap),
                    _MyTile(
                      key: const Key('my_feedback'),
                      icon: Icons.feedback_outlined,
                      title: '意见反馈',
                      onTap: () => context.pushNamed('feedback'),
                    ),
                    const Spacer(),
                    _buildFooter(context, cs),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 底部签名：锚在悬浮导航条上方，点按进「关于」。
  Widget _buildFooter(BuildContext context, ColorScheme cs) {
    return Padding(
      padding: EdgeInsets.only(
        top: AppSpacing.xl,
        bottom: MediaQuery.paddingOf(context).bottom + _footerDockGap,
      ),
      child: Center(
        child: FutureBuilder<PackageInfo>(
          future: _packageInfoFuture,
          builder: (context, snapshot) => TextButton(
            onPressed: () => context.pushNamed('about'),
            style: TextButton.styleFrom(
              foregroundColor: cs.onSurfaceVariant,
              textStyle: const TextStyle(fontSize: 12),
            ),
            child: Text(
              snapshot.hasData ? '嘉兴大学 v${snapshot.data!.version}' : '嘉兴大学',
            ),
          ),
        ),
      ),
    );
  }
}

/// 单步会话撤销的结果：已撤销 / 因有更新的登录而保留 / 执行失败。
enum _RevokeOutcome { revoked, preserved, failed }

/// 登出收尾依据：失败步骤与「已保留新登录」的域。
class _LogoutOutcome {
  const _LogoutOutcome({required this.failures, required this.preserved});

  /// 失败步骤的显示名（执行顺序）。
  final List<String> failures;

  /// 因「有更新的登录」而跳过撤销的域显示名。
  final List<String> preserved;
}

/// 确认时刻的会话指纹：内存 sessionRevision（同账号重登也会推进）+
/// 身份 + 持久 epoch 三元组。任一可观察变化即视为「有更新的登录」。
class _SessionFingerprint {
  const _SessionFingerprint({
    required this.revision,
    required this.identity,
    required this.epoch,
  });

  final int revision;
  final String? identity;

  /// 持久身份纪元；null = 读不到，退化为「revision + 身份」比较。
  final int? epoch;
}

/// 读持久 epoch；失败只记日志并返回 null（退化比较），不吞调用方流程。
Future<int?> _readPersistedEpochSafe(CredentialSessionDomain domain) async {
  try {
    return await AuthSessionPersistence.instance.readEpoch(domain);
  } catch (error, stackTrace) {
    AppLogger.instance.auth(
      LogLevel.warn,
      '读取会话持久 epoch 失败（退化为 revision + 身份比较）',
      error: error,
      stackTrace: stackTrace,
    );
    return null;
  }
}

/// 捕获会话指纹。epoch 读取是异步的：期间身份若已变化则重取一次，
/// 尽量让三元组来自同一时刻。
Future<_SessionFingerprint> _captureFingerprint(
  CredentialSessionDomain domain,
  int Function() revisionOf,
  String? Function() identityOf,
) async {
  var revision = revisionOf();
  var identity = identityOf();
  var epoch = await _readPersistedEpochSafe(domain);
  if (revisionOf() != revision || identityOf() != identity) {
    revision = revisionOf();
    identity = identityOf();
    epoch = await _readPersistedEpochSafe(domain);
  }
  return _SessionFingerprint(
    revision: revision,
    identity: identity,
    epoch: epoch,
  );
}

/// 撤销前复核：revision / 身份 / 持久 epoch 任一变化即视为「有更新的登录」，
/// 不得撤销。捕获侧 epoch 不可读时退化为前两项比较；复核侧 epoch 读失败
/// 时保守判为「已变化」（宁可漏撤销、不误杀新登录）。
Future<bool> _fingerprintUnchanged(
  _SessionFingerprint fingerprint,
  CredentialSessionDomain domain,
  int Function() revisionOf,
  String? Function() identityOf,
) async {
  if (revisionOf() != fingerprint.revision) return false;
  if (identityOf() != fingerprint.identity) return false;
  final capturedEpoch = fingerprint.epoch;
  if (capturedEpoch == null) return true;
  return await _readPersistedEpochSafe(domain) == capturedEpoch;
}

/// 顶部：大标题「我的」；
/// 有登录时行尾放低调的登出入口。
class _MyHeader extends StatelessWidget {
  const _MyHeader({required this.onLogout});

  final VoidCallback? onLogout;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Text(
            '我的',
            style: Theme.of(context).textTheme.headlineMedium!
                .copyWith(color: cs.onSurface),
          ),
        ),
        if (onLogout != null)
          IconButton(
            key: const Key('my_logout'),
            onPressed: onLogout,
            icon: const Icon(Icons.logout_rounded, size: 20),
            tooltip: '退出登录',
            style: IconButton.styleFrom(
              foregroundColor: cs.onSurfaceVariant,
              minimumSize: const Size(44, 44),
              maximumSize: const Size(44, 44),
            ),
          ),
      ],
    );
  }
}

/// 主账号卡（「老大」）：一卡通 / 统一身份认证，全宽横向磁贴。
///
/// 徽标 + 标题 + 副标题（主账号语义）+ 本地会话状态，右侧淡色微箭头。
/// 已登录带主色圆点，未登录把「去登录」染主色作为行动提示。
class _PrimaryAccountCard extends StatelessWidget {
  const _PrimaryAccountCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.loggedIn,
    required this.status,
    required this.onTap,
    this.statusKey,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool loggedIn;
  final String status;
  final Key? statusKey;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(AppRadius.control);
    return Semantics(
      button: true,
      label: title,
      child: AppHardTileShell(
        radius: AppRadius.control,
        child: AppTileSurface(
          borderRadius: radius,
          padding: const EdgeInsets.all(16),
          blurred: false,
          onTap: onTap,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              AppIconBadge(
                icon: icon,
                accentColor: cs.primary,
                size: AppIconBadgeSize.large,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.appText.rowTitleStrong.copyWith(
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.appText.meta,
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    _AccountStatusLine(
                      loggedIn: loggedIn,
                      status: status,
                      statusKey: statusKey,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: cs.onSurfaceVariant.withValues(alpha: 0.45),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 次级账号行（「老二」）：教务系统由一卡通 CAS 派生，作紧凑次级卡片。
///
/// 视觉上比主卡更矮、更轻：小徽标 + 单行标题/状态 + 一行派生来源说明。
class _SecondaryAccountRow extends StatelessWidget {
  const _SecondaryAccountRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.loggedIn,
    required this.status,
    required this.onTap,
    this.statusKey,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool loggedIn;
  final String status;
  final Key? statusKey;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(AppRadius.control);
    return Semantics(
      button: true,
      label: title,
      child: AppHardTileShell(
        radius: AppRadius.control,
        child: AppTileSurface(
          borderRadius: radius,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          blurred: false,
          onTap: onTap,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              AppIconBadge(
                icon: icon,
                accentColor: cs.onSurfaceVariant,
                size: AppIconBadgeSize.small,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.appText.rowTitle.copyWith(
                              height: 1.2,
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        _AccountStatusLine(
                          loggedIn: loggedIn,
                          status: status,
                          statusKey: statusKey,
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.appText.meta,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: cs.onSurfaceVariant.withValues(alpha: 0.45),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 账号状态行：已登录带主色圆点 + 灰字，未登录「去登录」染主色作行动提示。
class _AccountStatusLine extends StatelessWidget {
  const _AccountStatusLine({
    required this.loggedIn,
    required this.status,
    this.statusKey,
  });

  final bool loggedIn;
  final String status;
  final Key? statusKey;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (loggedIn) ...[
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: cs.primary,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
        ],
        Flexible(
          child: Text(
            status,
            key: statusKey,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.appText.meta.copyWith(
              fontSize: 12,
              height: 1.25,
              fontWeight: loggedIn ? null : FontWeight.w600,
              color: loggedIn ? cs.onSurfaceVariant : cs.primary,
            ),
          ),
        ),
      ],
    );
  }
}

/// 独立磁贴：与首页功能区宽磁贴同一配方（[AppHardTileShell] + [AppTileSurface]
/// 实底无模糊 + 裸图标 + 标题 + 淡色微箭头）。
class _MyTile extends StatelessWidget {
  const _MyTile({
    super.key,
    required this.icon,
    required this.title,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(AppRadius.control);
    return Semantics(
      button: true,
      label: title,
      child: AppHardTileShell(
        radius: AppRadius.control,
        child: AppTileSurface(
          borderRadius: radius,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          blurred: false,
          onTap: onTap,
          child: Row(
            children: [
              AppIconBadge(
                icon: icon,
                accentColor: cs.primary,
                size: AppIconBadgeSize.medium,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.appText.rowTitleStrong.copyWith(
                        height: 1.2,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: cs.onSurfaceVariant.withValues(alpha: 0.45),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 身份摘要：已验证身份时的只读一行（学号 · 年级），不做磁贴、不可点。
///
/// 学号取统一认证已验证账号、其次教务已验证学号；年级复用
/// [UserProfileController.effectiveEnrollmentYear]（同样来自已验证身份）。
/// 姓名 / 学院 / 专业在仓库里没有可靠持久来源，一律不展示、不猜测。
class _IdentitySummary extends StatelessWidget {
  const _IdentitySummary();

  @override
  Widget build(BuildContext context) {
    final studentId =
        UnifiedAuthService.instance.verifiedAccount ??
        ZhengfangAuth.instance.verifiedStudentId;
    final enrollmentYear =
        UserProfileController.instance.effectiveEnrollmentYear;
    final parts = <String>[
      if (studentId != null) '学号 $studentId',
      if (enrollmentYear != null) '$enrollmentYear 级',
    ];
    if (parts.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const Key('my_identity'),
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        parts.join(' · '),
        key: const Key('my_identity_text'),
        style: context.appText.meta,
      ),
    );
  }
}

/// 弹层证据行：标签在左、值在右。登录态类值染色由调用方决定。
class _SheetEvidenceRow extends StatelessWidget {
  const _SheetEvidenceRow({
    required this.label,
    required this.value,
    this.valueKey,
    this.emphasize = false,
  });

  final String label;
  final String value;
  final Key? valueKey;
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = context.appText;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Text(label, style: text.meta),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              value,
              key: valueKey,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: text.body.copyWith(
                fontWeight: emphasize ? FontWeight.w600 : null,
                color: emphasize ? cs.primary : cs.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 弹层通用骨架：标题 + 证据行 + 操作区。实色圆角面板由弹层路由
/// （亚克力）承载，这里只排版内容。
class _SheetScaffold extends StatelessWidget {
  const _SheetScaffold({
    required this.title,
    required this.evidence,
    required this.actions,
  });

  final String title;
  final List<Widget> evidence;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              textAlign: TextAlign.center,
              style: context.appText.section,
            ),
            const SizedBox(height: 10),
            ...evidence,
            const SizedBox(height: 14),
            ...actions,
          ],
        ),
      ),
    );
  }
}

/// 「检测会话状态」手动诊断块：按钮 + 结果行。结果只如实表达三种结局——
/// 有效 / 已失效 / 网络原因无法下结论，不做「未知」等含糊文案。
class _DiagnoseSection extends StatefulWidget {
  // 必须带稳定 key：上方主操作按钮会随会话态切换（打开/重新登录），
  // 无 key 时按位置匹配会丢掉诊断结果状态。
  const _DiagnoseSection({
    super.key,
    required this.buttonKey,
    required this.onDiagnose,
  });

  final Key buttonKey;

  /// 执行一次网络测活并归一化结局；抛出的异常由上层归入无法下结论。
  final Future<_DiagnoseResult> Function() onDiagnose;

  @override
  State<_DiagnoseSection> createState() => _DiagnoseSectionState();
}

class _DiagnoseSectionState extends State<_DiagnoseSection> {
  _DiagnoseResult? _result;

  Future<void> _run() async {
    setState(() => _result = _DiagnoseResult.running);
    final result = await widget.onDiagnose();
    if (mounted) setState(() => _result = result);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final result = _result;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton(
          key: widget.buttonKey,
          onPressed: result == _DiagnoseResult.running ? null : _run,
          child: Text(result == _DiagnoseResult.running ? '正在检测…' : '检测会话状态'),
        ),
        if (result != null && result != _DiagnoseResult.running) ...[
          const SizedBox(height: 6),
          Center(
            child: Text(
              switch (result) {
                _DiagnoseResult.valid => '会话有效',
                _DiagnoseResult.invalid => '会话已失效，请重新登录',
                _DiagnoseResult.inconclusive => '网络异常，无法确认，请稍后再试',
                _DiagnoseResult.running => '',
              },
              style: context.appText.meta.copyWith(
                color: result == _DiagnoseResult.invalid
                    ? cs.error
                    : cs.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// 一卡通弹层：三证据（会话 / 账号 / 已保存凭据）+ 主操作 + 手动诊断。
/// 凭据只证明「存在」，永不展示内容（账号或密码）。
class _CampusSheet extends StatefulWidget {
  const _CampusSheet({
    required this.onOpenCampusCard,
    required this.onRelogin,
    required this.onDiagnose,
  });

  final VoidCallback onOpenCampusCard;
  final VoidCallback onRelogin;
  final Future<_DiagnoseResult> Function() onDiagnose;

  @override
  State<_CampusSheet> createState() => _CampusSheetState();
}

class _CampusSheetState extends State<_CampusSheet> {
  bool? _hasCredential;

  @override
  void initState() {
    super.initState();
    // 弹层在独立路由里，不在页面子树内：父页认证监听触发的重建到不了
    // 这里，证据与会话态必须自行订阅认证通知。
    UnifiedAuthService.instance.addListener(_onAuthChanged);
    CredentialStore.instance.loadUnifiedAuthCredentials().then((credentials) {
      if (mounted) setState(() => _hasCredential = credentials != null);
    });
  }

  @override
  void dispose() {
    UnifiedAuthService.instance.removeListener(_onAuthChanged);
    super.dispose();
  }

  void _onAuthChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final auth = UnifiedAuthService.instance;
    final loggedIn = auth.isLoggedIn;
    final hasCredential = _hasCredential;
    return _SheetScaffold(
      title: '一卡通',
      evidence: [
        _SheetEvidenceRow(
          label: '统一认证会话',
          valueKey: const Key('my_sheet_cas_session'),
          value: loggedIn ? '已登录（本地记录）' : '未登录',
          emphasize: loggedIn,
        ),
        _SheetEvidenceRow(label: '账号', value: auth.verifiedAccount ?? '--'),
        _SheetEvidenceRow(
          label: '已保存的登录凭据',
          valueKey: const Key('my_sheet_cas_credential'),
          value: switch (hasCredential) {
            null => '--',
            true => '已保存（不展示内容）',
            false => '未保存',
          },
        ),
      ],
      actions: [
        if (loggedIn) ...[
          FilledButton(
            key: const Key('my_sheet_cas_open'),
            onPressed: widget.onOpenCampusCard,
            child: const Text('打开一卡通'),
          ),
        ] else ...[
          FilledButton(
            key: const Key('my_sheet_cas_relogin'),
            onPressed: widget.onRelogin,
            child: const Text('重新登录'),
          ),
        ],
        const SizedBox(height: 8),
        _DiagnoseSection(
          key: const Key('my_sheet_cas_diagnose_section'),
          buttonKey: const Key('my_sheet_cas_diagnose'),
          onDiagnose: widget.onDiagnose,
        ),
      ],
    );
  }
}

/// 教务子系统弹层：两证据（会话 / 学号）+ 进教务主操作 + 重新登录 / 同步 /
/// 手动诊断等次级操作。「从一卡通同步教务会话」只在一卡通已登录且教务
/// 未登录时出现（沿用原磁贴的展示条件）。
class _AcademicSheet extends StatefulWidget {
  const _AcademicSheet({
    required this.onOpenPortal,
    required this.onRelogin,
    required this.onSyncViaCas,
    required this.isSyncBusy,
    required this.isCampusLoggedIn,
    required this.onDiagnose,
  });

  final VoidCallback onOpenPortal;
  final VoidCallback onRelogin;
  final VoidCallback onSyncViaCas;
  final bool Function() isSyncBusy;
  final bool Function() isCampusLoggedIn;
  final Future<_DiagnoseResult> Function() onDiagnose;

  @override
  State<_AcademicSheet> createState() => _AcademicSheetState();
}

class _AcademicSheetState extends State<_AcademicSheet> {
  @override
  void initState() {
    super.initState();
    // 弹层在独立路由里，不在页面子树内：父页认证监听触发的重建到不了
    // 这里，证据与会话态必须自行订阅两域认证通知（同步条件依赖一卡通会话）。
    ZhengfangAuth.instance.addListener(_onChanged);
    UnifiedAuthService.instance.addListener(_onChanged);
  }

  @override
  void dispose() {
    ZhengfangAuth.instance.removeListener(_onChanged);
    UnifiedAuthService.instance.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final auth = ZhengfangAuth.instance;
    final loggedIn = auth.isLoggedIn;
    final syncBusy = widget.isSyncBusy();
    final canSync = widget.isCampusLoggedIn() && !loggedIn;
    return _SheetScaffold(
      title: '教务系统',
      evidence: [
        _SheetEvidenceRow(
          label: '教务会话',
          valueKey: const Key('my_sheet_academic_session'),
          value: loggedIn ? '已登录（本地记录）' : '未登录',
          emphasize: loggedIn,
        ),
        _SheetEvidenceRow(
          label: '已验证学号',
          value: auth.verifiedStudentId ?? '--',
        ),
      ],
      actions: [
        if (loggedIn) ...[
          FilledButton(
            key: const Key('my_sheet_academic_open'),
            onPressed: widget.onOpenPortal,
            child: const Text('打开教务系统'),
          ),
          const SizedBox(height: 8),
        ],
        if (!loggedIn) ...[
          FilledButton(
            key: const Key('my_sheet_academic_relogin'),
            onPressed: widget.onRelogin,
            child: const Text('重新登录'),
          ),
          const SizedBox(height: 8),
        ],
        if (canSync) ...[
          OutlinedButton.icon(
            key: const Key('my_sync_academic_via_cas'),
            onPressed: syncBusy ? null : widget.onSyncViaCas,
            icon: const Icon(Icons.sync_rounded, size: 18),
            label: Text(syncBusy ? '正在同步教务会话…' : '从一卡通同步教务会话'),
          ),
          const SizedBox(height: 8),
        ],
        // 诊断始终可见：失效撤销后结果文案必须保留在弹层里如实反馈，
        // 不能随会话态翻转一起卸载。
        _DiagnoseSection(
          key: const Key('my_sheet_academic_diagnose_section'),
          buttonKey: const Key('my_sheet_academic_diagnose'),
          onDiagnose: widget.onDiagnose,
        ),
      ],
    );
  }
}
