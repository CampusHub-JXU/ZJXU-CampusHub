import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/campus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:jxu_campus_hub/core/wechat/wechat_launcher.dart';
import 'package:jxu_campus_hub/features/campus_water/campus_water_page.dart';
import 'package:jxu_campus_hub/shared/widgets/external_url_launcher.dart';

class _FakeWechatGateway implements WechatGateway {
  _FakeWechatGateway({
    this.openUrlResult = const WechatLaunchResult(
      status: WechatLaunchStatus.launched,
      sanitizedUrl: CampusWaterPage.wechatScanUri,
    ),
  });

  final WechatLaunchResult openUrlResult;
  final WechatLaunchResult openAppResult = const WechatLaunchResult(
    status: WechatLaunchStatus.launched,
    sanitizedUrl: '',
  );
  final List<String> openedUrls = [];
  int openAppCalls = 0;

  @override
  Future<WechatLaunchResult> openUrl(String sanitizedUrl) async {
    openedUrls.add(sanitizedUrl);
    return openUrlResult;
  }

  @override
  Future<WechatLaunchResult> openApp() async {
    openAppCalls++;
    return openAppResult;
  }

  @override
  Future<WechatLaunchResult> openOfficialAccount(String username) async {
    return openUrlResult;
  }
}

void main() {
  setUp(() {
    WechatLauncher.instance.setGatewayForTesting(null);
    debugResetExternalUrlLauncher();
  });

  tearDown(() {
    WechatLauncher.instance.setGatewayForTesting(null);
    debugResetExternalUrlLauncher();
  });

  testWidgets('展示微信与支付宝双通道和收费标准，不堆叠使用说明', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: CampusWaterPage()));

    expect(find.text('扫码打水'), findsOneWidget);
    expect(find.text('微信扫一扫'), findsOneWidget);
    expect(find.text('支付宝扫一扫'), findsOneWidget);
    final scanIcons = tester
        .widgetList<CampusScanIcon>(find.byType(CampusScanIcon))
        .toList();
    expect(scanIcons.map((w) => w.channel).toList(), [
      CampusScanChannel.wechat,
      CampusScanChannel.alipay,
    ]);
    expect(find.textContaining('开水 0.35 元/升'), findsOneWidget);
    expect(find.textContaining('冷水 0.3 元/升'), findsOneWidget);
    expect(find.text('使用提示'), findsNothing);
    expect(find.textContaining('二维码会动态刷新'), findsNothing);
    expect(find.textContaining('不要离开卡博士设备详情页'), findsNothing);
  });

  for (final brightness in Brightness.values) {
    testWidgets('窄屏大字号不溢出 $brightness', (tester) async {
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: const MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(1.6)),
            child: CampusWaterPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('微信扫一扫'), findsOneWidget);
      expect(find.text('支付宝扫一扫'), findsOneWidget);
    });
  }

  testWidgets('微信按钮打开微信扫一扫', (tester) async {
    final gateway = _FakeWechatGateway();
    WechatLauncher.instance.setGatewayForTesting(gateway);
    await tester.pumpWidget(const MaterialApp(home: CampusWaterPage()));

    await tester.tap(find.byKey(const Key('campus_water_wechat_scan')));
    await tester.pumpAndSettle();

    expect(gateway.openedUrls, [CampusWaterPage.wechatScanUri]);
    expect(gateway.openAppCalls, 0);
  });

  testWidgets('未安装微信时提示改用支付宝', (tester) async {
    final gateway = _FakeWechatGateway(
      openUrlResult: const WechatLaunchResult(
        status: WechatLaunchStatus.notInstalled,
        sanitizedUrl: CampusWaterPage.wechatScanUri,
      ),
    );
    WechatLauncher.instance.setGatewayForTesting(gateway);
    await tester.pumpWidget(const MaterialApp(home: CampusWaterPage()));

    await tester.tap(find.byKey(const Key('campus_water_wechat_scan')));
    await tester.pumpAndSettle();

    expect(find.textContaining('未检测到微信'), findsOneWidget);
    expect(gateway.openAppCalls, 0);
  });

  testWidgets('微信扫一扫无入口时回退打开微信并提示手动扫码', (tester) async {
    final gateway = _FakeWechatGateway(
      openUrlResult: const WechatLaunchResult(
        status: WechatLaunchStatus.noHandler,
        sanitizedUrl: CampusWaterPage.wechatScanUri,
      ),
    );
    WechatLauncher.instance.setGatewayForTesting(gateway);
    await tester.pumpWidget(const MaterialApp(home: CampusWaterPage()));

    await tester.tap(find.byKey(const Key('campus_water_wechat_scan')));
    await tester.pumpAndSettle();

    expect(gateway.openedUrls, [CampusWaterPage.wechatScanUri]);
    expect(gateway.openAppCalls, 1);
    expect(find.textContaining('请手动点击扫一扫'), findsOneWidget);
  });

  testWidgets('支付宝按钮通过外部应用启动扫码', (tester) async {
    final calls = <Uri>[];
    debugUrlLauncherOverride =
        (uri, {mode = LaunchMode.platformDefault}) async {
          calls.add(uri);
          return true;
        };
    await tester.pumpWidget(const MaterialApp(home: CampusWaterPage()));

    await tester.tap(find.byKey(const Key('campus_water_alipay_scan')));
    await tester.pumpAndSettle();

    expect(calls, [Uri.parse(CampusWaterPage.alipayScanUri)]);
  });

  testWidgets('支付宝无法启动时提示手动扫码', (tester) async {
    debugUrlLauncherOverride =
        (uri, {mode = LaunchMode.platformDefault}) async {
          return false;
        };
    await tester.pumpWidget(const MaterialApp(home: CampusWaterPage()));

    await tester.tap(find.byKey(const Key('campus_water_alipay_scan')));
    await tester.pumpAndSettle();

    expect(find.textContaining('无法唤起支付宝，请手动打开支付宝扫一扫'), findsOneWidget);
  });
}
