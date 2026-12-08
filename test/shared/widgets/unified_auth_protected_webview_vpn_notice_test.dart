import 'package:material_ui/material_ui.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/network/campus_network_controller.dart';
import 'package:jxu_campus_hub/shared/widgets/unified_auth_protected_webview_page.dart';
import 'package:jxu_campus_hub/shared/widgets/webview_page.dart';

import '../../helpers/fake_inappwebview.dart';
import '../../helpers/test_setup.dart';

const _vpnNoticeText = '已启用 VPN 或代理，可能影响网页加载';
const _resource = 'https://jwc.zjxu.edu.cn/list.jsp';

/// 让页面直接进入 [WebViewPage] 分支：`prepareAuthenticatedUrl` 返回非登录页
/// 的业务地址即可，无需真实会话或 CAS 预热。
Future<void> _pumpPage(WidgetTester tester, {Key? key}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: UnifiedAuthProtectedWebViewPage(
        key: key,
        title: '通知',
        url: _resource,
        prepareAuthenticatedUrl: () async => _resource,
        autoPromptLogin: false,
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

void _installVpnActiveSnapshot() {
  CampusNetworkController.instance.debugApplySnapshot(
    const CampusNetworkSnapshot(
      generation: 1,
      hasPhysicalNetwork: true,
      transportType: 'wifi',
      validated: true,
      vpnActive: true,
      defaultNetworkIsVpn: false,
      hasIpv4: true,
      hasIpv6: true,
      privateDnsActive: false,
      privateDnsServerName: null,
      vpnBypassPolicyStatus: 'vpn_policy_unblocked',
    ),
    notifyRateLimiter: false,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    InAppWebViewPlatform.instance = FakeInAppWebViewPlatform(
      cookieMode: FakeCookieManagerMode.acceptOnly,
    );
  });

  setUp(() async {
    await resetTestEnvironment();
    UnifiedAuthProtectedWebViewPageState.debugResetVpnBannerDismissal();
  });

  tearDown(() {
    UnifiedAuthProtectedWebViewPageState.debugResetVpnBannerDismissal();
    CampusNetworkController.instance.debugReset();
  });

  testWidgets('shows VPN notice when vpnActive is true', (tester) async {
    _installVpnActiveSnapshot();

    await _pumpPage(tester);

    expect(find.byType(WebViewPage), findsOneWidget);
    expect(find.text(_vpnNoticeText), findsOneWidget);
  });

  testWidgets('dismissing the notice hides it', (tester) async {
    _installVpnActiveSnapshot();

    await _pumpPage(tester);
    expect(find.text(_vpnNoticeText), findsOneWidget);

    await tester.tap(find.byTooltip('关闭提示'));
    await tester.pump();

    expect(find.text(_vpnNoticeText), findsNothing);
  });

  testWidgets('dismissal persists across page instances in one process', (
    tester,
  ) async {
    _installVpnActiveSnapshot();

    await _pumpPage(tester, key: const ValueKey('page-1'));
    expect(find.text(_vpnNoticeText), findsOneWidget);
    await tester.tap(find.byTooltip('关闭提示'));
    await tester.pump();
    expect(find.text(_vpnNoticeText), findsNothing);

    // 全新页面实例（新 State），VPN 仍为 true：banner 不应再次出现。
    await _pumpPage(tester, key: const ValueKey('page-2'));
    expect(find.byType(WebViewPage), findsOneWidget);
    expect(find.text(_vpnNoticeText), findsNothing);

    // 复位静态标记后重新挂载，banner 恢复，保证测试之间不互相污染。
    UnifiedAuthProtectedWebViewPageState.debugResetVpnBannerDismissal();
    await _pumpPage(tester, key: const ValueKey('page-3'));
    expect(find.text(_vpnNoticeText), findsOneWidget);
  });
}
