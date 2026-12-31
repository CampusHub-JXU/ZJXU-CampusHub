import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_design_tokens.dart';
import '../../shared/widgets/webview_page.dart';

/// 易班「我的成绩」首次授权页：直接落到目标报表地址，减少服务大厅跳转。
///
/// 授权页由易班提供，用户只需按页面提示点击一次授权；授权完成后页面会跳到
/// 成绩报表，本页检测到成绩单内容后自动返回成绩页并触发重新同步。
class YibanAuthPage extends StatefulWidget {
  const YibanAuthPage({super.key, required this.url});

  final String url;

  @override
  State<YibanAuthPage> createState() => _YibanAuthPageState();
}

class _YibanAuthPageState extends State<YibanAuthPage> {
  int _checkGeneration = 0;

  @override
  void dispose() {
    _checkGeneration++;
    super.dispose();
  }

  Future<void> _checkAuthorized(InAppWebViewController controller) async {
    final generation = ++_checkGeneration;
    for (var i = 0; i < 25; i++) {
      if (!mounted || generation != _checkGeneration) return;
      String text = '';
      try {
        final raw = await controller.evaluateJavascript(
          source: "(document.body && document.body.innerText) || ''",
        );
        text = raw?.toString() ?? '';
      } catch (_) {
        // 页面切换中 WebView 可能短暂不可执行 JS，稍后重试。
      }
      if (!mounted || generation != _checkGeneration) return;
      if (text.contains('成绩单') || text.contains('总课程数')) {
        Navigator.of(context).pop(true);
        return;
      }
      if (text.contains('用户授权') || text.contains('易班服务协议')) {
        // 仍停留在易班授权页，等待用户点击授权。
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return WebViewPage(
      title: '易班成绩授权',
      url: widget.url,
      onLoadStop: (controller, _) => _checkAuthorized(controller),
      topNotice: Container(
        width: double.infinity,
        color: cs.secondaryContainer,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.sm,
        ),
        child: Text(
          '如出现易班授权页，请点击一次授权，完成后会自动返回成绩页',
          style: text.bodySmall?.copyWith(color: cs.onSecondaryContainer),
        ),
      ),
    );
  }
}
