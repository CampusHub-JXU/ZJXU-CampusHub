import 'package:material_ui/material_ui.dart';

import 'package:prism_ui/campus.dart' show CampusRadius, CampusSpace;

import 'app_preferences_controller.dart';

/// Floating controls, content cards and nested items share the fork's radii.
abstract final class AppRadius {
  static const tag = CampusRadius.sm,
      control = tag,
      badge = tag,
      badgeSmall = tag;
  static const input = control, chip = control;

  /// 小方标圆角（design-guidelines 的 tag=6 档，避免 tag 字牌变胶囊）。
  static const tagMark = 6.0;
  static const cell = CampusRadius.dense;
  static const card = CampusRadius.lg, tile = card;
  static const sheet = CampusRadius.sheet, floating = sheet;
  static const pill = CampusRadius.pill;
  static BorderRadius get cardBorder => BorderRadius.circular(card);
  static BorderRadius get cardAltBorder => BorderRadius.circular(card);
  static BorderRadius get tileBorder => BorderRadius.circular(tile);
  static BorderRadius get inputBorder => BorderRadius.circular(input);
  static BorderRadius get chipBorder => BorderRadius.circular(chip);
  static BorderRadius get sheetBorder => BorderRadius.circular(sheet);
}

abstract final class AppLayout {
  static const double contentMaxWidth = 640;
  static const contentPadding = EdgeInsets.fromLTRB(
    AppSpacing.lg,
    AppSpacing.md,
    AppSpacing.lg,
    AppSpacing.xxl,
  );
}

class AppSpacing {
  AppSpacing._();

  static const double xxs = 2;
  static const double xs = CampusSpace.xs;
  static const double compact = 6;
  static const double sm = CampusSpace.sm;
  static const double md = CampusSpace.md;
  static const double lg = CampusSpace.lg;
  static const double roomy = CampusSpace.xl;
  static const double xl = CampusSpace.xxl;
  static const double xxl = lg * 2;

  /// 数据页 / 表单页（C、D 型）左右留白。
  static const double pageMargin = lg;

  /// Tab 页与分组列表页（A、B 型：我的 / 设置 / 关于 / 首页功能区）左右留白。
  /// 页边距只有 [pageMargin] 与本值两档（docs/ui-unification-plan.md §4.2）。
  static const double listGutter = xl;

  /// 分组列表页的组间距。
  static const double listGroupGap = roomy;
}

/// 动效节奏（Motion）单一来源。
///
/// 底部分支即时换页，dock 指示器提供局部动效。页面 push / pop 用有方向的位移
/// 表达层级。动效采用减速曲线收尾，并尊重系统「移除动画」（[reduced]）。
class AppMotion {
  AppMotion._();

  /// 微反馈：dock 选中指示器、图标切换。
  static const Duration quick = Duration(milliseconds: 150);

  /// 层级跳转：全宽横向滑入和返回，按 [emphasized] 曲线减速落位。
  static const Duration page = Duration(milliseconds: 260);

  /// 页内自动滚动（dock 主页 / 功能锚点）。
  static const Duration scroll = Duration(milliseconds: 360);

  /// 入场 / 正向：起步快、收尾慢。
  static const Curve standard = Curves.easeOutCubic;

  /// 层级跳转位移：Material 3 emphasized（Android `fast_out_extra_slow_in`）。
  static const Curve emphasized = Curves.fastEaseInToSlowEaseOut;

  /// [emphasized] 的镜像：路由倒放（pop）时同样先快后慢。
  static const Curve emphasizedReverse = FlippedCurve(emphasized);

  /// 先订阅 MediaQuery，确保应用开关和系统无障碍变化都能触发重建。
  static bool reduced(BuildContext context) =>
      (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
      AppPreferencesController.instance.state.reduceMotion;
}
