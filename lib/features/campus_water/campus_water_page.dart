import 'package:material_ui/material_ui.dart';

import '../../core/actions/campus_action_executor.dart';
import '../../core/actions/campus_action_ids.dart';
import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/app_typography.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/glass_top_bar.dart';

/// 校园饮水机扫码打水入口。
///
/// 现场设备支持微信与支付宝两条官方通道：
/// - 微信：打开微信扫一扫，进入卡博士小程序设备详情（储值消费）；
/// - 支付宝：打开支付宝扫一扫，实时免密支付。
///
/// 设备屏幕二维码每隔数十秒会变化，且被扫描后立即刷新，因此不在 App 内
/// 预扫二维码，而是直接把用户送到对应 App 的扫一扫界面，避免二维码失效。
class CampusWaterPage extends StatefulWidget {
  const CampusWaterPage({super.key});

  /// 支付宝“扫一扫”固定入口。
  static const alipayScanUri = 'alipays://platformapi/startapp?appId=10000007';

  /// 微信“扫一扫”入口；Android 原生侧会转换为微信 launcher 的扫码快捷方式。
  static const wechatScanUri = 'weixin://scanqrcode';

  @override
  State<CampusWaterPage> createState() => _CampusWaterPageState();
}

class _CampusWaterPageState extends State<CampusWaterPage> {
  bool _launching = false;

  Future<void> _scanWithWechat() async {
    if (_launching) return;
    setState(() => _launching = true);
    try {
      final result = await CampusActionExecutor.instance.execute(
        context,
        CampusActionIds.campusWaterWechatScan,
      );
      if (!mounted || result.isSuccess) return;
      final message = result.message;
      if (message != null && message.isNotEmpty) {
        AppFeedback.toast(context, message);
      }
    } finally {
      if (mounted) {
        setState(() => _launching = false);
      }
    }
  }

  Future<void> _scanWithAlipay() async {
    if (_launching) return;
    setState(() => _launching = true);
    try {
      await CampusActionExecutor.instance.execute(
        context,
        CampusActionIds.campusWaterScan,
      );
    } finally {
      if (mounted) {
        setState(() => _launching = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = context.appText;
    return Scaffold(
      appBar: GlassTopBar(title: const Text('扫码打水')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.pageMargin,
          AppSpacing.sm,
          AppSpacing.pageMargin,
          AppSpacing.xl,
        ),
        children: [
          _ScanOptionCard(
            key: const Key('campus_water_wechat_scan'),
            icon: Icons.chat_rounded,
            iconColor: cs.primary,
            iconBackground: cs.primaryContainer,
            title: '微信扫一扫',
            detail: '打开卡博士小程序，先充值到项目钱包后消费',
            onTap: _launching ? null : _scanWithWechat,
          ),
          const SizedBox(height: AppSpacing.sm),
          _ScanOptionCard(
            key: const Key('campus_water_alipay_scan'),
            icon: Icons.account_balance_wallet_outlined,
            iconColor: cs.tertiary,
            iconBackground: cs.tertiaryContainer,
            title: '支付宝扫一扫',
            detail: '实时免密支付，按实际用水结算',
            onTap: _launching ? null : _scanWithAlipay,
          ),
          const SizedBox(height: AppSpacing.md),
          Center(
            child: Text(
              '开水 0.35 元/升，冷水 0.3 元/升',
              style: text.meta.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScanOptionCard extends StatelessWidget {
  const _ScanOptionCard({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.iconBackground,
    required this.title,
    required this.detail,
    required this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final Color iconBackground;
  final String title;
  final String detail;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = context.appText;
    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: iconBackground,
              borderRadius: BorderRadius.circular(AppRadius.control),
            ),
            child: Icon(icon, color: iconColor, size: 22),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: text.rowTitleStrong),
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  detail,
                  style: text.meta.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          Icon(
            Icons.chevron_right_rounded,
            color: onTap == null ? cs.outline : cs.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}
