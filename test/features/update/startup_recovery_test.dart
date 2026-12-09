import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/update/mandatory_update_controller.dart';
import 'package:jxu_campus_hub/core/update/mandatory_update_store.dart';
import 'package:jxu_campus_hub/features/update/mandatory_update_page.dart';
import 'package:jxu_campus_hub/features/update/startup_recovery_page.dart';
import 'package:jxu_campus_hub/main.dart';
import 'package:jxu_campus_hub/shared/widgets/external_url_launcher.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(debugResetExternalUrlLauncher);

  testWidgets('cold-start gate can show update UI before initialization', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final pendingPrefs = Completer<SharedPreferences>();
    final mandatory = MandatoryUpdateController.test(
      store: MandatoryUpdateStore(prefsProvider: () => pendingPrefs.future),
      buildIdentityProvider: () async =>
          const InstalledBuildIdentity(versionCode: 2076),
      latestReleaseLoader: () async => throw StateError('offline'),
    )..debugSkipRemoteRefresh = true;
    var initialized = false;
    var suspensions = 0;
    late Widget recovery;
    var showedApp = false;
    final started = startForegroundApp(
      mandatory: mandatory,
      initialize: () async => initialized = true,
      onBlocked: () => suspensions++,
      showApp: () => showedApp = true,
      mountRecovery: (widget) => recovery = widget,
    );

    final dispatcher = tester.binding.platformDispatcher;
    addTearDown(dispatcher.clearPlatformBrightnessTestValue);
    dispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pumpWidget(recovery);
    final startup = find.byType(StartupSplashPage);
    expect(startup, findsOneWidget);
    expect(
      find.descendant(of: startup, matching: find.byType(Image)),
      findsOneWidget,
    );
    expect(find.text('打开官方更新下载页'), findsNothing);
    expect(
      Theme.of(tester.element(startup)).scaffoldBackgroundColor,
      const Color(0xFFF7F8FA),
    );

    dispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pump();
    expect(
      Theme.of(tester.element(startup)).scaffoldBackgroundColor,
      const Color(0xFF111317),
    );
    expect(initialized, isFalse);

    // 本地策略读取超时仍须阻断，直至迟到的快照确认可以放行。
    await tester.pump(mandatory.evaluationBudget);
    await tester.pump();
    expect(find.byType(MandatoryUpdatePage), findsOneWidget);
    expect(find.textContaining('获取更新清单失败'), findsOneWidget);
    expect(find.text('打开官方更新下载页'), findsOneWidget);
    expect(initialized, isFalse);
    expect(suspensions, 1);

    pendingPrefs.complete(prefs);
    await tester.pump();
    await tester.pump();
    expect(await started, isTrue);
    expect(initialized, isTrue);
    expect(showedApp, isTrue);
  });

  testWidgets('initialization failure leaves external APK recovery usable', (
    tester,
  ) async {
    final initialization = Completer<void>();
    final mandatory = MandatoryUpdateController.test(
      buildIdentityProvider: () async =>
          const InstalledBuildIdentity(versionCode: 2076),
    )..debugSkipRemoteRefresh = true;
    Uri? openedUri;
    LaunchMode? launchMode;
    debugUrlLauncherOverride =
        (uri, {mode = LaunchMode.platformDefault}) async {
          openedUri = uri;
          launchMode = mode;
          return true;
        };
    late Widget recovery;
    final started = startForegroundApp(
      mandatory: mandatory,
      initialize: () => initialization.future,
      onBlocked: () => fail('allowed build blocked'),
      showApp: () => fail('business app mounted after failed initialization'),
      mountRecovery: (widget) => recovery = widget,
    );

    await tester.pumpWidget(recovery);
    expect(find.byType(StartupSplashPage), findsOneWidget);
    expect(find.text('打开官方更新下载页'), findsNothing);
    initialization.completeError(StateError('initialization failed'));
    await tester.pump();
    expect(await started, isFalse);
    await tester.pump();
    expect(find.text('CampusHub 启动失败'), findsOneWidget);
    expect(find.textContaining('请勿先卸载旧版'), findsOneWidget);

    await tester.tap(find.text('打开官方更新下载页'));
    await tester.pump();
    expect(
      openedUri.toString(),
      'https://github.com/CampusHub-JXU/ZJXU-CampusHub/releases/latest',
    );
    expect(launchMode, LaunchMode.externalApplication);
  });
}
