import 'package:flutter/widgets.dart';

/// 首页单滚动页分区控制器：dock ScrollSpy 与锚点滚动的桥。
///
/// - [HomePage] 在滚动监听里调用 [updateZone]，把当前可视分区
///   （0 = 主页，1 = 功能区）同步进来；
/// - [AppShellPage] 监听本控制器，按 [zoneIndex] 决定 dock 高亮项；
/// - dock 点击「主页 / 功能」时经 [requestHome] / [requestFunction]，
///   由 HomePage 注入的 [scrollToTop] /
///   [scrollToFunction] 实现实际滚动，禁止硬编码 offset。
class HomeZoneController extends ChangeNotifier {
  HomeZoneController._();

  static final HomeZoneController instance = HomeZoneController._();

  int _zoneIndex = 0;

  int get zoneIndex => _zoneIndex;

  /// 由 HomePage 注入；dock 触发的滚动实现。
  /// 只复用首页当前的展示数据，预览不创建第二个首页会话。
  WidgetBuilder? preview;
  Future<void> Function()? scrollToTop;
  Future<void> Function()? scrollToFunction;

  /// HomePage 滚动监听回调：仅在实际变化时 notify。
  void updateZone(int index) {
    final zone = index.clamp(0, 1);
    if (_zoneIndex == zone) return;
    _zoneIndex = zone;
    notifyListeners();
  }

  Future<void> requestHome() async => await scrollToTop?.call();

  Future<void> requestFunction() async => await scrollToFunction?.call();
}
