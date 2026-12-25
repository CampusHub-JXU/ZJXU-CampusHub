import 'dart:async';
import 'dart:math' show Random;
import 'dart:ui' show ImageFilter;

import 'package:prism_ui/campus.dart';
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
import '../../core/update/update_checker.dart';
import '../../shared/widgets/app_bento_tile.dart';
import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/app_icon_badge.dart';
import '../../shared/widgets/login_shell.dart';
import '../../shared/widgets/plain_list.dart';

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
  });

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

  int _seed = Random().nextInt(1 << 30);

  String _scramble(String number) {
    if (number.isEmpty) return '';
    final digits = number.split('')..shuffle(Random(_seed));
    if (digits.join() == number) digits.add(digits.removeAt(0));
    return digits.join() == number ? '•' * number.length : digits.join();
  }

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

  /// 一卡通磁贴动作：未登录弹统一认证登录；已登录直达一卡通页面。
  /// 长按打开子系统状态/诊断弹层，不打断日常点击。
  Future<void> _openCampusCardAction() async {
    if (_logoutBusy || _sheetOpen) return;
    if (!_campusLoggedIn) {
      await showUnifiedAuthLoginModal(
        context,
        title: '登录一卡通',
        alsoEstablishAcademicSession: true,
      );
      _onAuthChanged();
      return;
    }
    await _navigateToCampusCard();
  }

  /// 教务磁贴动作：已登录直达教务系统；未登录但一卡通已登录先静默同步一次，
  /// 否则弹教务登录。长按打开子系统状态/诊断弹层。
  Future<void> _openAcademicAction() async {
    if (_logoutBusy || _sheetOpen || _syncingAcademic) return;
    if (_academicLoggedIn) {
      await _navigateToAcademicPortal();
      return;
    }
    if (_campusLoggedIn) {
      await _syncAcademicViaCas();
      if (_academicLoggedIn && mounted) {
        await _navigateToAcademicPortal();
        return;
      }
    }
    if (!mounted) return;
    await _promptAcademicRelogin();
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

    {
      final outcome = await _revokeSessionStep(
        LogoutStep.casSession,
        '统一认证会话撤销',
        failures,
        casFingerprint,
        CredentialSessionDomain.unified,
        () => campusAuth.sessionRevision,
        () => campusAuth.isLoggedIn ? campusAuth.currentAccount : null,
        () => campusAuth.revokeSession(expectedEpoch: casFingerprint.epoch),
      );
      if (outcome == _RevokeOutcome.preserved) preserved.add('统一认证');
    }
    {
      final outcome = await _revokeSessionStep(
        LogoutStep.academicSession,
        '教务会话撤销',
        failures,
        academicFingerprint,
        CredentialSessionDomain.academic,
        () => academicAuth.sessionRevision,
        () => academicAuth.isLoggedIn ? academicAuth.currentStudentId : null,
        () => academicAuth.revokeSession(
          expectedEpoch: academicFingerprint.epoch,
        ),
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
    Future<bool> Function() effect,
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

      return await effect() ? _RevokeOutcome.revoked : _RevokeOutcome.preserved;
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
    final hidden = UserProfileController.instance.hideNumbers;
    final campusId = UnifiedAuthService.instance.verifiedAccount;
    final studentId = ZhengfangAuth.instance.verifiedStudentId;
    final year = UserProfileController.instance.effectiveEnrollmentYear;
    final badge = studentId != null && year != null ? '$year 级' : null;
    Widget icon(IconData data) => AppIconBadge(
      icon: data,
      size: AppIconBadgeSize.small,
      accentColor: cs.primary,
    );
    Widget accountCard({
      required String id,
      required String title,
      required IconData symbol,
      required bool signedIn,
      required String? titleBadge,
      required String numberLabel,
      required String? number,
      required VoidCallback onTap,
      required VoidCallback? onLongPress,
    }) {
      final status = _statusLabel(signedIn);
      final subtitle = number == null
          ? null
          : '$numberLabel ${hidden ? '已隐藏' : number}';
      return Expanded(
        child: Semantics(
          key: Key('my_${id}_card'),
          button: true,
          container: true,
          excludeSemantics: true,
          label: [title, status, ?subtitle, ?titleBadge].join('，'),
          onTap: onTap,
          onLongPress: onLongPress,
          child: AppBentoTile(
            icon: symbol,
            leading: icon(symbol),
            title: title,
            titleBadge: titleBadge == null ? null : PlainTag(titleBadge),
            subtitle: number == null
                ? null
                : hidden
                ? Row(
                    children: [
                      Text('$numberLabel '),
                      Flexible(
                        child: ImageFiltered(
                          imageFilter: ImageFilter.blur(sigmaX: 4, sigmaY: 4),
                          child: Text(_scramble(number)),
                        ),
                      ),
                    ],
                  )
                : Text(subtitle!),
            trailing: Text(
              status,
              key: Key('my_${id}_status'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.appText.meta.copyWith(
                color: signedIn ? cs.onSurfaceVariant : cs.primary,
                fontWeight: signedIn ? FontWeight.w400 : FontWeight.w600,
              ),
            ),
            onTap: onTap,
            onLongPress: onLongPress,
          ),
        ),
      );
    }

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.xl,
            AppSpacing.lg,
            MediaQuery.paddingOf(context).bottom + AppSpacing.xl,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _MyHeader(
                onToggle: campusId == null && studentId == null
                    ? null
                    : () {
                        unawaited(
                          UserProfileController.instance.toggleNumbers(),
                        );
                        setState(() => _seed = Random().nextInt(1 << 30));
                      },
                onLogout: loggedIn ? () => unawaited(_promptLogout()) : null,
              ),
              const SizedBox(height: AppSpacing.xl),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    accountCard(
                      id: 'campus',
                      symbol: Icons.badge_outlined,
                      signedIn: _campusLoggedIn,
                      onLongPress: _campusLoggedIn
                          ? () => unawaited(_openCampusCardSheet())
                          : null,
                      title: '一卡通',
                      titleBadge: null,
                      numberLabel: '一卡通号',
                      number: campusId,
                      onTap: () => unawaited(_openCampusCardAction()),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    accountCard(
                      id: 'academic',
                      symbol: Icons.school_outlined,
                      signedIn: _academicLoggedIn,
                      onLongPress: () => unawaited(_openAcademicSheet()),
                      title: '教务系统',
                      titleBadge: badge,
                      numberLabel: '学号',
                      number: studentId,
                      onTap: () => unawaited(_openAcademicAction()),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.xl),
              PlainListGroup(
                children: [
                  PlainListRow(
                    key: const Key('my_settings'),
                    leading: icon(Icons.settings_outlined),
                    title: '设置',
                    onTap: () async {
                      await context.pushNamed('settings');
                      await _refreshAfterReturn();
                    },
                  ),
                  PlainListRow(
                    key: const Key('my_feedback'),
                    leading: icon(Icons.feedback_outlined),
                    title: '意见反馈',
                    onTap: () => context.pushNamed('feedback'),
                  ),
                  ValueListenableBuilder(
                    valueListenable: UpdateChecker.instance.availableRelease,
                    builder: (context, release, _) =>
                        FutureBuilder<PackageInfo>(
                          future: _packageInfoFuture,
                          builder: (context, snapshot) {
                            final leading = icon(Icons.info_outline_rounded);
                            return PlainListRow(
                              leading: release == null
                                  ? leading
                                  : Badge(
                                      key: const ValueKey('about-update-dot'),
                                      smallSize: 8,
                                      child: leading,
                                    ),
                              title: '关于',
                              value: release != null
                                  ? '新版本 v${release.version}'
                                  : snapshot.hasData
                                  ? 'v${snapshot.data!.version}'
                                  : null,
                              emphasizeValue: release != null,
                              onTap: () => context.pushNamed('about'),
                            );
                          },
                        ),
                  ),
                  PlainListRow(
                    leading: icon(Icons.favorite_border_rounded),
                    title: '支持作者',
                    onTap: () => _openSheet(sheet: const _SupportAuthorSheet()),
                  ),
                ],
              ),
            ],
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
  const _MyHeader({required this.onLogout, required this.onToggle});
  final VoidCallback? onToggle;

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
        if (onToggle != null) ...[
          CampusGlassIconButton(
            key: const Key('my_numbers'),
            onPressed: onToggle!,
            icon: UserProfileController.instance.hideNumbers
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,
            label: UserProfileController.instance.hideNumbers ? '显示号码' : '隐藏号码',
          ),
          const SizedBox(width: AppSpacing.sm),
        ],
        if (onLogout != null)
          CampusGlassIconButton(
            key: const Key('my_logout'),
            onPressed: onLogout!,
            icon: Icons.logout_rounded,
            label: '退出登录',
          ),
      ],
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
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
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
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.roomy,
          AppSpacing.xs,
          AppSpacing.roomy,
          AppSpacing.lg,
        ),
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

class _SupportAuthorSheet extends StatelessWidget {
  const _SupportAuthorSheet();

  @override
  Widget build(BuildContext context) {
    return _SheetScaffold(
      title: '微信赞赏码',
      evidence: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 370),
            child: AspectRatio(
              aspectRatio: 1,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.control),
                child: Image.asset(
                  'assets/brand/wechat_reward.png',
                  fit: BoxFit.contain,
                  semanticLabel: 'FHfanshu 的微信赞赏码',
                ),
              ),
            ),
          ),
        ),
      ],
      actions: [
        Text(
          '截图后，可在微信扫一扫中从相册识别',
          textAlign: TextAlign.center,
          style: context.appText.secondary,
        ),
      ],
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
        CampusButton(
          variant: CampusButtonVariant.secondary,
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
        _SheetEvidenceRow(
          label: '一卡通号',
          value: UserProfileController.instance.hideNumbers
              ? '已隐藏'
              : auth.verifiedAccount ?? '--',
        ),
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
          CampusButton(
            key: const Key('my_sheet_cas_open'),
            onPressed: widget.onOpenCampusCard,
            child: const Text('打开一卡通'),
          ),
        ] else ...[
          CampusButton(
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
          value: UserProfileController.instance.hideNumbers
              ? '已隐藏'
              : auth.verifiedStudentId ?? '--',
        ),
      ],
      actions: [
        if (loggedIn) ...[
          CampusButton(
            key: const Key('my_sheet_academic_open'),
            onPressed: widget.onOpenPortal,
            child: const Text('打开教务系统'),
          ),
          const SizedBox(height: 8),
        ],
        if (!loggedIn) ...[
          CampusButton(
            key: const Key('my_sheet_academic_relogin'),
            onPressed: widget.onRelogin,
            child: const Text('重新登录'),
          ),
          const SizedBox(height: 8),
        ],
        if (canSync) ...[
          CampusButton(
            variant: CampusButtonVariant.secondary,
            key: const Key('my_sync_academic_via_cas'),
            onPressed: syncBusy ? null : widget.onSyncViaCas,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.sync_rounded, size: 18),
                const SizedBox(width: 8),
                Flexible(child: Text(syncBusy ? '正在同步教务会话…' : '从一卡通同步教务会话')),
              ],
            ),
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
