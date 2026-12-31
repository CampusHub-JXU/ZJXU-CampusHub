import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_design_tokens.dart';
import '../../shared/widgets/glass_top_bar.dart';
import '../../shared/widgets/plain_list.dart';

/// 洗澡模块使用帮助：只保留搜不到水表的排查要点和短结算说明。
class QzxyBathHelpPage extends StatelessWidget {
  const QzxyBathHelpPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const GlassTopBar(title: Text('使用帮助')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.listGutter,
          AppSpacing.md,
          AppSpacing.listGutter,
          AppSpacing.xxl,
        ),
        children: const [
          PlainSectionHeader('搜索不到设备怎么办？'),
          PlainListGroup(
            children: [
              PlainListRow(title: '打开蓝牙和定位，允许附近设备权限', showChevron: false),
              PlainListRow(title: '靠近水表 1 米内，确认未被他人占用', showChevron: false),
              PlainListRow(title: '点「刷新状态」或「更换」重新搜索', showChevron: false),
              PlainListRow(title: '核对水表编号与宿舍房间一致', showChevron: false),
            ],
          ),
          SizedBox(height: AppSpacing.lg),
          PlainSectionHeader('结算说明'),
          PlainListGroup(
            children: [
              PlainListRow(title: '先预扣，结束后按实际用量结算', showChevron: false),
              PlainListRow(title: '遗留旧单会由下次连接者结算清除', showChevron: false),
            ],
          ),
        ],
      ),
    );
  }
}
