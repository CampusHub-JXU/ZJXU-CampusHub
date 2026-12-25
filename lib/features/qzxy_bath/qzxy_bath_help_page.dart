import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/app_typography.dart';
import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/app_tile_surface.dart';
import '../../shared/widgets/external_url_launcher.dart';
import '../../shared/widgets/glass_top_bar.dart';
import '../../shared/widgets/plain_list.dart';

/// 洗澡模块使用帮助：搜索不到设备、操作指引、预扣/共享水表说明与官方客服。
class QzxyBathHelpPage extends StatelessWidget {
  const QzxyBathHelpPage({super.key});

  static const String officialServicePhone = '15915345825';

  Future<void> _callService(BuildContext context) async {
    final ok = await launchExternalUriFromWebView(
      Uri(scheme: 'tel', path: QzxyBathHelpPage.officialServicePhone),
      logPrefix: '洗澡官方客服',
    );
    if (!ok && context.mounted) {
      AppFeedback.toast(context, '无法调起拨号，请手动拨打 $officialServicePhone');
    }
  }

  Future<void> _copyPhone(BuildContext context) async {
    try {
      await Clipboard.setData(const ClipboardData(text: officialServicePhone));
      if (context.mounted) AppFeedback.toast(context, '已复制官方客服电话');
    } on PlatformException {
      if (context.mounted) AppFeedback.toast(context, '复制失败，请重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = context.appText;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: const GlassTopBar(title: Text('使用帮助')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.listGutter,
          AppSpacing.md,
          AppSpacing.listGutter,
          AppSpacing.xxl,
        ),
        children: [
          const PlainSectionHeader('搜索不到设备怎么办？'),
          AppTileSurface(
            blurred: false,
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _HelpStep(
                  index: '1',
                  text: '确认手机蓝牙已打开，并已允许本 App 使用「附近设备 / 蓝牙」权限；Android 12 及以上通常还需要打开定位开关。',
                ),
                const _HelpStep(
                  index: '2',
                  text: '靠近水表 1 米内，避开墙角、金属柜门遮挡；水表需要通电并处于可连接状态。',
                ),
                const _HelpStep(
                  index: '3',
                  text: '回到洗澡页重新刷新，或点「刷新状态」重新扫描连接；也可用「更换」里的「搜索附近水表」重新选择。',
                ),
                const _HelpStep(
                  index: '4',
                  text: '如果水表正被另一台手机或微信小程序占用，先断开对方再试。',
                ),
                const _HelpStep(
                  index: '5',
                  text: '对照水表上的二维码或 12 位编号，确认绑定的是这间宿舍的水表；仍搜不到时可提交故障报修。',
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          const PlainSectionHeader('操作指引'),
          AppTileSurface(
            blurred: false,
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _HelpStep(
                  index: '1',
                  text: '登录趣智校园账号后绑定宿舍水表；旧绑定可通过「更换」重新扫码或搜索附近水表。',
                ),
                const _HelpStep(
                  index: '2',
                  text: '点「开始用水」并确认预扣金额，手机要保持在热水器旁边；水表空闲才会放行。',
                ),
                const _HelpStep(
                  index: '3',
                  text: '洗完点「结束用水」停止放水，等待服务端按实际用量结算并清除水表记录；不要直接杀后台或离开蓝牙范围。',
                ),
                const _HelpStep(
                  index: '4',
                  text: '在洗澡页底部可查看「历史账单」，核对订单金额、时间、预扣与钱包支付明细。',
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          const PlainSectionHeader('预扣与共享水表说明'),
          AppTileSurface(
            blurred: false,
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('开始用水时服务端会先预扣一笔费用，结束用水后按实际用量多退少补。', style: text.body),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  '如果手机信号差、忘记点「结束用水」或中途断开蓝牙，消费记录可能暂存在水表里。按官方小程序同样的规则，下一位同学连接水表时会先上传并结算这条旧记录，再开始新的用水；旧记录的消费不会记到当前账号。',
                  style: text.body,
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  '若长时间没有收到预扣退款，请先核对「历史账单」；仍有疑问可联系官方客服核实。',
                  style: text.body,
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          const PlainSectionHeader('官方客服'),
          PlainListGroup(
            children: [
              PlainListRow(
                leading: Icon(Icons.support_agent_rounded, color: cs.primary),
                title: '趣智校园客服电话',
                subtitle: QzxyBathHelpPage.officialServicePhone,
                showChevron: false,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: '拨打客服电话',
                      onPressed: () => unawaited(_callService(context)),
                      icon: const Icon(Icons.call_outlined),
                    ),
                    IconButton(
                      tooltip: '复制客服电话',
                      onPressed: () => unawaited(_copyPhone(context)),
                      icon: const Icon(Icons.copy_outlined),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Text('客服电话来自趣智校园官方隐私政策。', style: text.meta),
        ],
      ),
    );
  }
}

class _HelpStep extends StatelessWidget {
  const _HelpStep({required this.index, required this.text});

  final String index;
  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final body = context.appText.body;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: cs.primaryContainer,
              shape: BoxShape.circle,
            ),
            child: Text(
              index,
              style: context.appText.tag.copyWith(color: cs.onPrimaryContainer),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: Text(text, style: body)),
        ],
      ),
    );
  }
}
