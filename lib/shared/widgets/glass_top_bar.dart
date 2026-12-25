import 'package:prism_ui/campus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

/// 顶栏沿用页面画布，仅操作控件绘制玻璃。
class GlassTopBar extends StatelessWidget implements PreferredSizeWidget {
  const GlassTopBar({
    super.key,
    this.title,
    this.actions,
    this.leading,
    this.automaticallyImplyLeading = true,
    this.centerTitle,
    this.bottom,
    this.titleSpacing,
    this.toolbarHeight,
    this.leadingWidth,
    this.backgroundColor,
    this.foregroundColor,
  });

  final Widget? title;
  final List<Widget>? actions;
  final Widget? leading;
  final bool automaticallyImplyLeading;
  final bool? centerTitle;
  final PreferredSizeWidget? bottom;
  final double? titleSpacing;
  final double? toolbarHeight;
  final double? leadingWidth;

  /// 显式指定背景色时跳过玻璃层（如扫码页的纯黑顶栏）。
  final Color? backgroundColor;
  final Color? foregroundColor;

  @override
  Size get preferredSize => Size.fromHeight(
    (toolbarHeight ?? kToolbarHeight) + (bottom?.preferredSize.height ?? 0),
  );

  Widget? _leading(BuildContext context) {
    final route = ModalRoute.of(context);
    final custom = leading;
    if (custom != null && custom is! BackButton) return custom;
    if (custom == null &&
        (!automaticallyImplyLeading ||
            Scaffold.maybeOf(context)?.hasDrawer == true ||
            route?.impliesAppBarDismissal != true)) {
      return null;
    }
    final close =
        custom == null && route is PageRoute && route.fullscreenDialog;
    final labels = MaterialLocalizations.of(context);
    return CampusGlassIconButton(
      icon: close ? Icons.close_rounded : Icons.arrow_back_rounded,
      label: close ? labels.closeButtonTooltip : labels.backButtonTooltip,
      onPressed:
          (custom as BackButton?)?.onPressed ??
          () => Navigator.maybePop(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final start = _leading(context);
    final buttons = actions;
    final width =
        MediaQuery.sizeOf(context).width -
        MediaQuery.paddingOf(context).horizontal;
    final startWidth = leadingWidth ?? 60;
    return AppBar(
      // 玻璃按钮的阴影需要越过工具栏边界自然衰减。
      clipBehavior: Clip.none,
      title: title,
      actionsPadding: const EdgeInsetsDirectional.only(end: 12),
      actions: buttons == null || buttons.isEmpty
          ? buttons
          : [
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth:
                      (width -
                              (start == null ? 0 : startWidth) -
                              12 -
                              (title == null ? 0 : 100))
                          .clamp(0.0, double.infinity),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (i, button) in buttons.indexed) ...[
                        if (i > 0) const SizedBox(width: 8),
                        if (button is IconButton)
                          CampusGlassAction(child: button)
                        else
                          button,
                      ],
                    ],
                  ),
                ),
              ),
            ],
      leading: start == null
          ? null
          : Padding(
              padding: const EdgeInsetsDirectional.only(start: 12),
              child: Center(child: start),
            ),
      automaticallyImplyLeading: automaticallyImplyLeading,
      centerTitle: centerTitle,
      bottom: bottom,
      titleSpacing: titleSpacing,
      toolbarHeight: toolbarHeight,
      leadingWidth: start == null ? leadingWidth : startWidth,
      foregroundColor: foregroundColor,
      backgroundColor: backgroundColor ?? Colors.transparent,
      // 透明背景会让 AppBar 把状态栏图标判成浅色（estimateBrightnessForColor
      // 把透明当深色）；玻璃顶栏实际是浅色表面，这里按主题亮度显式指定。
      // 显式 backgroundColor 的调用方（如扫码页纯黑顶栏）保持 AppBar 默认推导。
      systemOverlayStyle: backgroundColor == null
          ? (isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
                .copyWith(statusBarColor: Colors.transparent)
          : null,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
    );
  }
}
