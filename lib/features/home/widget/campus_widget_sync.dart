import 'dart:async';

import '../../../core/async/debouncer.dart';
import '../../../core/auth/unified_auth.dart';
import '../../../core/auth/zhengfang_auth.dart';
import '../../../core/notice/notice_sync_store.dart';
import '../../../core/semester/semester_calendar.dart';
import '../../../core/system_surface/domain_event_bus.dart';
import '../../../core/system_surface/campus_widget_bridge.dart';
import '../../../core/theme/app_theme_controller.dart';
import '../../../core/theme/personalization_controller.dart';
import 'campus_widget_projection.dart';

/// 桌面组件刷新调度（PRD §14）。
///
/// 触发点（缓存恢复 / 前台 / 课表 / 成绩考试 / 校园卡 / 电费 / 通知变化）统一
/// 走这里 debounce，避免高频写原生状态。
class CampusWidgetSync {
  CampusWidgetSync._();

  static final CampusWidgetSync instance = CampusWidgetSync._();

  final Debouncer _debouncer = Debouncer(const Duration(milliseconds: 800));
  bool _started = false;

  /// 订阅影响模块数据的全局状态，变化时 debounce 同步（PRD §14）。
  ///
  /// 课表/成绩/考试/校园卡/电费在数据真正落库时由各自 service 发布到对应
  /// [DomainEventBus] 域，这里聚合订阅全部业务域；首页刷新路径也会显式
  /// requestSync()。统一认证 / 教务身份变化同样重推一次：投影只读各 service
  /// 的 owner 归属校验结果（登出 / 换号后校园卡余额与电费立即回落占位符），
  /// 不发起网络、不发布总线事件，因此不会形成 notify → fetch → notify 循环。
  void start() {
    if (_started) return;
    _started = true;
    DomainEventBus.instance.addListener(CampusDomain.values, requestSync);
    NoticeSyncStore.instance.unreadSummary.addListener(requestSync);
    SemesterCalendar.instance.semesterStartDate.addListener(requestSync);
    PersonalizationController.instance.fullDayCoursesEnabled.addListener(
      requestSync,
    );
    // 主题色是桌面组件强调色（快照 theme）的来源：改色后立即重推。
    AppThemeController.instance.seedColor.addListener(requestSync);
    UnifiedAuthService.instance.addListener(requestSync);
    ZhengfangAuth.instance.addListener(_onAcademicAuthChanged);
  }

  void _onAcademicAuthChanged() {
    if (ZhengfangAuth.instance.isLoggedIn) {
      _debouncer.cancel();
      unawaited(syncNow());
    } else {
      requestSync();
    }
  }

  /// 请求一次（debounced）同步；从缓存读取，不触发网络。
  ///
  /// debounce 归零时（测试环境）直接同步，不创建 Timer，避免测试结束后
  /// 仍有 pending timer 触发 binding 断言。
  void requestSync() {
    _debouncer.cancel();
    if (_debouncer.delay == Duration.zero) {
      unawaited(_sync());
      return;
    }
    _debouncer.run(() => unawaited(_sync()));
  }

  /// 测试用：调整 debounce 窗口（`Duration.zero` 走同步路径）。
  void debugSetDebounce(Duration value) => _debouncer.delay = value;

  /// 立即同步（测试/关键路径用）。
  Future<void> syncNow() => _sync();

  Future<void> _sync() async {
    try {
      final projection = buildCampusWidgetProjection();
      await CampusWidgetBridge.instance.pushSnapshot(projection.toMap());
    } catch (_) {
      // 桌面同步失败不影响 App 主流程。
    }
  }

  void debugReset() {
    _debouncer.cancel();
  }
}
