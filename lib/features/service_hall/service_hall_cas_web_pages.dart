import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/campus.dart';

import '../../core/auth/cas_auth_broker.dart';
import '../../core/auth/unified_auth.dart';
import '../../shared/widgets/unified_auth_protected_webview_page.dart';

/// 统一认证服务型入口页：先在 Dart 侧换取一次性票据，再让 WebView 带着
/// 票据打开业务页面，由业务页面自己完成会话建立与跳转。
///
/// 与 [CasAuthBroker.getResource] 的资源预热不同，部分校内平台把 CAS ticket
/// 放在 `#/sso?ticket=...` 这类前端路由里，必须由页面 JS 消费；因此这里只
/// 截取 CAS 302 的 Location，不提前请求回调地址，避免一次性票据被 HTTP 层
/// 消费掉，也避免在 Dart 侧等待一个永远不会建立 cookie 的页面。
class CasTicketWebPage extends StatelessWidget {
  const CasTicketWebPage({
    super.key,
    required this.title,
    required this.serviceUrl,
    required this.loginDescription,
    required this.preparationFailureMessage,
  });

  final String title;
  final String serviceUrl;
  final String loginDescription;
  final String preparationFailureMessage;

  @override
  Widget build(BuildContext context) {
    return UnifiedAuthProtectedWebViewPage(
      title: title,
      url: serviceUrl,
      prepareAuthenticatedUrl: () => prepareCasTicketUrl(serviceUrl),
      loginDescription: loginDescription,
      preparationFailureMessage: preparationFailureMessage,
      preparationFailureAction: CampusButton(
        onPressed: () => context.pop(),
        variant: CampusButtonVariant.ghost,
        child: const Text('返回上一页'),
      ),
      emulateDingTalkEnvironment: false,
      showHomeButton: true,
      onHomePressed: () => context.goNamed('home'),
    );
  }
}

/// 判断 [next] 是否为目标服务的 CAS 票据回调地址。
bool isCasTicketCallbackForService(Uri next, Uri service) {
  return next.host.toLowerCase() == service.host.toLowerCase() &&
      (next.queryParametersAll['ticket']?.isNotEmpty ?? false);
}

/// 换取目标服务的 CAS 一次性票据回调地址，返回给 WebView 自己加载。
Future<String> prepareCasTicketUrl(String serviceUrl) async {
  final auth = UnifiedAuthService.instance;
  await auth.restoreSession(syncWebViewCookies: false);
  if (!auth.isLoggedIn) {
    throw const CasAuthExpiredException();
  }
  final service = Uri.parse(serviceUrl);
  final casLogin = Uri.https(
    'newca.zjxu.edu.cn',
    '/cas/login',
    <String, String>{'service': serviceUrl},
  );
  Uri? callback;
  await CasAuthBroker.getResource(
    casLogin.toString(),
    stopAtRedirect: (next) {
      if (isCasTicketCallbackForService(next, service)) {
        callback = next;
        return true;
      }
      return false;
    },
  );
  final resolved = callback;
  if (resolved == null) {
    throw StateError('统一认证未返回业务票据');
  }
  try {
    await auth
        .syncCookiesToWebViewForUrl(serviceUrl)
        .timeout(const Duration(seconds: 10));
  } catch (_) {
    // WebView 加载票据回调后会由业务页面自行完成会话建立。
  }
  return resolved.toString();
}

class MentalHealthPage extends StatelessWidget {
  const MentalHealthPage({super.key});

  static const serviceUrl = 'http://jdxljk.zjxu.edu.cn/user/web-v2/sso';

  @override
  Widget build(BuildContext context) {
    return const CasTicketWebPage(
      title: '心理健康',
      serviceUrl: serviceUrl,
      loginDescription: '心理健康平台需先完成统一认证',
      preparationFailureMessage: '心理健康暂时无法连接',
    );
  }
}

class JiaAiPage extends StatelessWidget {
  const JiaAiPage({super.key});

  static const serviceUrl = 'https://heling.zjxu.edu.cn/';

  @override
  Widget build(BuildContext context) {
    return const CasTicketWebPage(
      title: '嘉大AI',
      serviceUrl: serviceUrl,
      loginDescription: '嘉大AI 需先完成统一认证',
      preparationFailureMessage: '嘉大AI暂时无法连接',
    );
  }
}
