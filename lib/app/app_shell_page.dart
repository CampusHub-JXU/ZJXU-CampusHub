import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_ui/liquid_glass.dart' as prism;

import '../core/theme/glass_style_controller.dart';
import '../features/home/home_zone_controller.dart';
import '../shared/widgets/glass_nav_bar.dart';
import '../shared/widgets/world_notice_ticker.dart';

/// 底部 dock 的四个 destination 与路由 branch 的对应关系：
/// - 0「主页」→ branch0 的首屏区（zone 0）；
/// - 1「今天」→ branch0 的今天区锚点段落（zone 1）；
/// - 2「功能」→ branch0 的功能区锚点段落（zone 2）；
/// - 3「我的」→ branch1。
class AppShellPage extends StatefulWidget {
  const AppShellPage({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  State<AppShellPage> createState() => _AppShellPageState();
}

class _AppShellPageState extends State<AppShellPage> {
  static bool _noticeDismissedThisSession = false;
  @override
  void initState() {
    super.initState();
    GlassStyleController.instance.restore();
    // ScrollSpy：首页分区变化时刷新 dock 高亮。
    HomeZoneController.instance.addListener(_onZoneChanged);
  }

  @override
  void dispose() {
    HomeZoneController.instance.removeListener(_onZoneChanged);
    super.dispose();
  }

  void _onZoneChanged() {
    if (!mounted) return;
    setState(() {});
  }

  /// dock 当前高亮项：
  /// - 在 branch1（我的）时固定高亮第 3 项；
  /// - 在 branch0（首页单滚动页）时按 ScrollSpy 分区高亮 主页 / 今天 / 功能。
  int get _highlightIndex {
    if (widget.navigationShell.currentIndex == 1) return 3;
    return HomeZoneController.instance.zoneIndex.clamp(0, 2);
  }

  /// dock 点击状态机：
  /// - 主页：不在 branch0 → goBranch(0)（不传 initialLocation，保留
  ///   branch0 已有栈与滚动位置），postFrame 滚到页面顶部；
  ///   已在 branch0 → 直接滚到顶部。
  /// - 今天：不在 branch0 → goBranch(0)，postFrame 滚到今天区锚点；
  ///   已在 branch0 → 直接滚到锚点。
  /// - 功能：不在 branch0 → goBranch(0)，postFrame 滚到功能区锚点；
  ///   已在 branch0 → 直接滚到锚点。
  /// - 我的：goBranch(1)，重复点击时回到 branch 初始 location（旧行为）。
  void _onDestinationSelected(int index) {
    final shell = widget.navigationShell;
    switch (index) {
      case 0:
        _ensureHomeBranchThen(() => HomeZoneController.instance.requestHome());
      case 1:
        _ensureHomeBranchThen(() => HomeZoneController.instance.requestToday());
      case 2:
        _ensureHomeBranchThen(
          () => HomeZoneController.instance.requestFunction(),
        );
      case 3:
        shell.goBranch(1, initialLocation: shell.currentIndex == 1);
    }
  }

  /// 保证落在 branch0 后再执行滚动请求。
  ///
  /// 分支容器使 HomePage 保持挂载，滚动实现
  /// 总是可用；先 goBranch 再 postFrame 是为了让路由切换先落地。
  void _ensureHomeBranchThen(Future<void> Function() request) {
    final shell = widget.navigationShell;
    if (shell.currentIndex != 0) {
      // 不传 initialLocation：恢复 branch0 上次的位置而非重置。
      shell.goBranch(0);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        request();
      });
    } else {
      request();
    }
  }

  @override
  Widget build(BuildContext context) {
    final shell = Scaffold(
      extendBody: true,
      body: WorldNoticeTicker(
        initiallyDismissed: _noticeDismissedThisSession,
        onDismissed: () => _noticeDismissedThisSession = true,
        child: widget.navigationShell,
      ),
      bottomNavigationBar: GlassNavBar(
        currentIndex: _highlightIndex,
        onDestinationSelected: _onDestinationSelected,
        destinations: const [
          GlassNavBarDestination(
            icon: Icons.home_rounded,
            selectedIcon: Icons.home_rounded,
            label: '主页',
          ),
          GlassNavBarDestination(
            icon: Icons.calendar_month_rounded,
            selectedIcon: Icons.calendar_month_rounded,
            label: '今天',
          ),
          GlassNavBarDestination(
            icon: Icons.grid_view_rounded,
            selectedIcon: Icons.grid_view_rounded,
            label: '功能',
          ),
          GlassNavBarDestination(
            icon: Icons.person_rounded,
            selectedIcon: Icons.person_rounded,
            label: '我的',
          ),
        ],
      ),
    );
    return prism.LiquidGlassHost(enabled: true, child: shell);
  }
}

/// 即时切换当前分支。各分支保留固定槽位及导航状态，只有当前分支绘制并运行动画。
class AppShellBranchContainer extends StatelessWidget {
  const AppShellBranchContainer({
    super.key,
    required this.currentIndex,
    required this.children,
  });

  final int currentIndex;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        for (var i = 0; i < children.length; i++)
          Offstage(
            offstage: i != currentIndex,
            child: TickerMode(
              enabled: i == currentIndex,
              child: IgnorePointer(
                ignoring: i != currentIndex,
                child: children[i],
              ),
            ),
          ),
      ],
    );
  }
}
