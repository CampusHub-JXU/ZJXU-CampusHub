import 'package:prism_ui/campus.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/cas_auth_broker.dart';
import '../../core/auth/protected_web_entry_preparer.dart';
import '../../shared/widgets/glass_top_bar.dart';
import '../../shared/widgets/app_error_view.dart';
import '../../shared/widgets/unified_auth_protected_webview_page.dart';
import '../../shared/widgets/webview_page.dart';
import '../../shared/widgets/ecard_protected_page.dart';

class ServiceHallPage extends StatefulWidget {
  const ServiceHallPage({super.key});

  static const titleText = '服务大厅';

  /// 直连入口（校园网内可用，也用作微信侧打开的目标）。
  static const homeUrl =
      'https://mobilehall.zjxu.edu.cn/mportal/start/index.html#/business/ydd/portal/home';
  static const authLoginDescription = '服务大厅经 WebVPN 访问，请先完成统一认证登录';

  /// 测试替身：跳过真实网关/CAS 网络准备。
  @visibleForTesting
  static Future<String> Function()? debugPrepareEntryOverride;

  /// 站内入口准备（PRD 0.7.0 §27）。
  ///
  /// 设备抓包（2026-09-12）显示：直连 mobilehall 会 302 到 WebVPN 网关，
  /// 而服务大厅 SPA 自身跳的 CAS service 是 ydd 通道
  /// （`https://newca.zjxu.edu.cn/casClient/login/ydd`）。所以校外访问要先
  /// 建好 wengine 网关会话 + ydd 通道会话，再按选路结果给出最终地址；
  /// 具体顺序集中在 [ProtectedWebEntryPreparer]。
  static Future<String> prepareEntry() async {
    final override = debugPrepareEntryOverride;
    if (override != null) return override();

    return ProtectedWebEntryPreparer.prepare(
      targetUrl: homeUrl,
      serviceUrl: CasService.ydd.serviceUrl,
      gatewayTimeoutMessage: '服务大厅网关暂时无法连接',
      authTimeoutMessage: '服务大厅认证暂时无法连接',
    );
  }

  @override
  State<ServiceHallPage> createState() => _ServiceHallPageState();
}

class _ServiceHallPageState extends State<ServiceHallPage> {
  bool _cardRecordsUnavailable = false;

  /// 校园卡消费记录（校内端口 8013）改道到独立受保护页面按选路打开。
  Future<NavigationActionPolicy?> _handleNavigationRequest(
    InAppWebViewController controller,
    Uri uri,
  ) async {
    if (uri.scheme == 'http' &&
        uri.host == 'xyk.zjxu.edu.cn' &&
        uri.port == 80 &&
        uri.userInfo.isEmpty &&
        uri.path == '/api/cas_wap_login_back') {
      await controller.loadUrl(
        urlRequest: URLRequest(
          url: WebUri.uri(uri.replace(scheme: 'https', port: 443)),
        ),
      );
      return NavigationActionPolicy.CANCEL;
    }
    if (!ServiceHallCardRecordsPage.isCardRecordsUri(uri)) return null;
    if (!mounted) return NavigationActionPolicy.CANCEL;
    unawaited(
      context.pushNamed(
        'service-hall-card-records',
        extra: ServiceHallCardRecordsPage.routeExtraForUri(uri),
      ),
    );
    return NavigationActionPolicy.CANCEL;
  }

  Future<bool> _handleLoadFailure(WebViewMainFrameLoadFailure failure) async {
    final uri = Uri.tryParse(failure.url);
    if (uri == null ||
        uri.origin != 'http://ecard.zjxu.edu.cn:8013' ||
        uri.userInfo.isNotEmpty ||
        uri.path.toLowerCase() != '/login.aspx' ||
        (failure.type != WebResourceErrorType.CANNOT_CONNECT_TO_HOST &&
            failure.type != WebResourceErrorType.TIMEOUT)) {
      return false;
    }
    if (!mounted) return false;
    setState(() => _cardRecordsUnavailable = true);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    if (_cardRecordsUnavailable) {
      return Scaffold(
        appBar: GlassTopBar(title: const Text(ServiceHallPage.titleText)),
        body: AppErrorView(
          title: '校园卡消费记录暂时无法连接',
          message: '校园卡账单可查看最近 5 笔消费。',
          retryLabel: '打开校园卡账单',
          onRetry: () => context.pushNamed('campus-card-bill'),
          secondaryAction: CampusButton(
            onPressed: () => setState(() => _cardRecordsUnavailable = false),
            variant: CampusButtonVariant.ghost,
            child: const Text('重新进入服务大厅'),
          ),
        ),
      );
    }
    return UnifiedAuthProtectedWebViewPage(
      title: ServiceHallPage.titleText,
      url: ServiceHallPage.homeUrl,
      serviceUrl: CasService.ydd.serviceUrl,
      prepareAuthenticatedUrl: ServiceHallPage.prepareEntry,
      loginDescription: ServiceHallPage.authLoginDescription,
      showWebViewBottomBackButton: true,
      showHomeButton: true,
      allowCampusCasHandoff: true,
      onNavigationRequest: _handleNavigationRequest,
      onMainFrameLoadFailure: _handleLoadFailure,
      onHomePressed: () => context.goNamed('home'),
    );
  }
}
