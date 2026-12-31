import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_design_tokens.dart';
import '../../shared/widgets/webview_page.dart';

/// 宿舍/校园设施智能报修 H5。
///
/// H5 自带顶部标题栏与底部“我的报修 / 我要报修”导航；顶栏由 App 统一
/// 提供，注入样式隐藏重复的网页顶栏，避免两套标题栏叠在一起。
class SmartRepairPage extends StatelessWidget {
  const SmartRepairPage({super.key});

  static const url =
      'http://jdhq.wap.zjxu.edu.cn/base/repairjx/orderList/repairId/2';

  static const _hideDuplicateHeaderCss = '.top { display: none !important; }';

  /// 网页端日常零星维修受理时间：每日 07:30–17:03。
  static bool isOutsideRepairHours(DateTime time) {
    final minutes = time.hour * 60 + time.minute;
    return minutes < 7 * 60 + 30 || minutes >= 17 * 60 + 3;
  }

  @override
  Widget build(BuildContext context) {
    final outsideHours = isOutsideRepairHours(DateTime.now());
    final theme = Theme.of(context);
    return WebViewPage(
      title: '寝室报修',
      url: url,
      emulateDingTalkEnvironment: false,
      showHomeButton: true,
      onHomePressed: () => context.goNamed('home'),
      customCss: _hideDuplicateHeaderCss,
      topNotice: outsideHours
          ? DecoratedBox(
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerLow,
                border: Border(
                  bottom: BorderSide(
                    color: theme.colorScheme.outlineVariant,
                    width: 0.7,
                  ),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg,
                  vertical: AppSpacing.md,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.info_outline,
                      size: 18,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        '当前不在日常报修受理时间（07:30–17:03）。此时点击“我要报修”只会提示非受理时段；紧急维修请拨越秀 83641099、梁林 83643832。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            )
          : null,
    );
  }
}
