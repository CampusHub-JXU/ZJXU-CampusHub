import 'package:material_ui/material_ui.dart';

import 'package:prism_ui/campus.dart' show CampusRadius;

import 'app_preferences_controller.dart';

/// Floating controls, content cards and nested items share the fork's radii.
abstract final class AppRadius {
  static const tag = CampusRadius.sm,
      control = tag,
      badge = tag,
      badgeSmall = tag;
  static const input = control, chip = control;
  static const cell = CampusRadius.dense;
  static const card = CampusRadius.lg, cardAlt = card, tile = card;
  static const sheet = CampusRadius.sheet, floating = sheet;
  static const pill = CampusRadius.pill, dock = pill, segment = pill;
  static BorderRadius get cardBorder => BorderRadius.circular(card);
  static BorderRadius get cardAltBorder => BorderRadius.circular(cardAlt);
  static BorderRadius get tileBorder => BorderRadius.circular(tile);
  static BorderRadius get inputBorder => BorderRadius.circular(input);
  static BorderRadius get chipBorder => BorderRadius.circular(chip);
  static BorderRadius get sheetBorder => BorderRadius.circular(sheet);
  static BorderRadius get dockBorder => BorderRadius.circular(dock);
  static BorderRadius get cellBorder => BorderRadius.circular(cell);
}

/// Apple-flavored continuous-corner shapes (squircle).
///
/// [RoundedSuperellipseBorder] reproduces the iOS-style "liquid" corner where
/// the corner curvature eases continuously instead of a circular arc.
class AppShape {
  AppShape._();

  static RoundedSuperellipseBorder card({BorderSide side = BorderSide.none}) =>
      RoundedSuperellipseBorder(borderRadius: AppRadius.cardBorder, side: side);

  static RoundedSuperellipseBorder cardAlt({
    BorderSide side = BorderSide.none,
  }) => RoundedSuperellipseBorder(
    borderRadius: AppRadius.cardAltBorder,
    side: side,
  );

  static RoundedSuperellipseBorder sheet() => RoundedSuperellipseBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.sheet)),
  );

  static BorderRadius get floatingBorder =>
      BorderRadius.circular(AppRadius.floating);
}

class AppSpacing {
  AppSpacing._();

  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 30;

  /// 首页大区块分隔（资产行 → 校园公告这类「内容板块」切换点），
  /// 高于普通模块间距、远低于功能区锚点的 72 呼吸留白。
  static const double sectionBreak = 40;

  /// 数据页 / 表单页（C、D 型）左右留白。
  static const double pageMargin = 16;

  /// Tab 页与分组列表页（A、B 型：我的 / 设置 / 关于 / 首页功能区）左右留白。
  /// 页边距只有 [pageMargin] 与本值两档（docs/ui-unification-plan.md §4.2）。
  static const double listGutter = 24;

  /// 分组列表页的组间距。
  static const double listGroupGap = 20;

  /// Home card internal padding.
  static const double cardPadding = 16;

  /// Service Hub grid gap.
  static const double gridGap = 14;

  /// Service Hub section vertical gap.
  static const double sectionGap = 30;
}

/// Elevation tokens. Each level encodes the blur radius, offset and alpha used
/// to build a [BoxShadow]. Keep alpha low — the app prefers subtle borders over
/// heavy shadows.
class AppElevation {
  AppElevation._();

  static const BoxShadow level1 = BoxShadow(
    color: Color(0x0A000000),
    blurRadius: 8,
    offset: Offset(0, 3),
  );

  /// Used by AppCard with frosted glass enabled.
  static const BoxShadow level2 = BoxShadow(
    color: Color(0x0F000000),
    blurRadius: 14,
    offset: Offset(0, 3),
  );

  static const BoxShadow level3 = BoxShadow(
    color: Color(0x14000000),
    blurRadius: 10,
    offset: Offset(0, 2),
  );

  /// Builds a shadow with a theme-derived color, keeping the token geometry.
  static BoxShadow withColor(BoxShadow token, Color color) {
    return BoxShadow(
      color: color.withValues(alpha: token.color.a),
      blurRadius: token.blurRadius,
      offset: token.offset,
    );
  }
}

/// Standard icon badge sizes. Collapses the four ad-hoc sizes
/// (36/38/40 + radii 9/10/12/13 + icon 20/21/22) into two tiers.
class AppBadgeSize {
  AppBadgeSize._();

  /// Small badge — home small cards & list rows（v2 基准：36dp 底座 + 20dp 图标
  /// + 12dp 圆角）。
  static const double smallBox = 36;
  static const double smallIcon = 20;
  static const double smallRadius = AppRadius.badge;

  /// Medium badge — service hub tiles.
  static const double mediumBox = 38;
  static const double mediumIcon = 21;
  static const double mediumRadius = AppRadius.badge;

  /// Large badge — My page status cards.
  static const double largeBox = 40;
  static const double largeIcon = 22;
  static const double largeRadius = AppRadius.badge;
}

/// 动效节奏（Motion）单一来源。
///
/// 底部分支即时换页，dock 指示器提供局部动效。页面 push / pop 用有方向的位移
/// 表达层级。动效采用减速曲线收尾，并尊重系统「移除动画」（[reduced]）。
class AppMotion {
  AppMotion._();

  /// 微反馈：dock 选中指示器、图标切换。
  static const Duration quick = Duration(milliseconds: 150);

  /// 同级切换：欢迎页内容交叉淡化。
  static const Duration switchFade = Duration(milliseconds: 180);

  /// 层级跳转：全宽横向滑入和返回，按 [emphasized] 曲线减速落位。
  static const Duration page = Duration(milliseconds: 260);

  /// 页内自动滚动（dock 主页 / 功能锚点）。
  static const Duration scroll = Duration(milliseconds: 360);

  /// 入场 / 正向：起步快、收尾慢。
  static const Curve standard = Curves.easeOutCubic;

  /// 返回 / 反向：[standard] 的镜像，倒放时仍是先快后慢。
  static const Curve standardReverse = Curves.easeInCubic;

  /// 层级跳转位移：Material 3 emphasized（Android `fast_out_extra_slow_in`）。
  static const Curve emphasized = Curves.fastEaseInToSlowEaseOut;

  /// [emphasized] 的镜像：路由倒放（pop）时同样先快后慢。
  static const Curve emphasizedReverse = FlippedCurve(emphasized);

  /// 先订阅 MediaQuery，确保应用开关和系统无障碍变化都能触发重建。
  static bool reduced(BuildContext context) =>
      (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
      AppPreferencesController.instance.state.reduceMotion;
}
