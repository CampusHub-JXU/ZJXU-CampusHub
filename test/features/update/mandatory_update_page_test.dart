import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/app/app_bootstrap_controller.dart';
import 'package:jxu_campus_hub/app/routes.dart';
import 'package:jxu_campus_hub/core/auth/automatic_login.dart';
import 'package:jxu_campus_hub/core/update/apk_update_controller.dart';
import 'package:jxu_campus_hub/core/update/mandatory_update_controller.dart';
import 'package:jxu_campus_hub/core/update/mandatory_update_service.dart';
import 'package:jxu_campus_hub/core/update/mandatory_update_store.dart';
import 'package:jxu_campus_hub/core/update/update_model.dart';
import 'package:jxu_campus_hub/features/update/mandatory_update_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/fake_apk_update_transport.dart';
import '../../helpers/mock_http_client_adapter.dart';
import '../../helpers/test_setup.dart';

void main() {
  setUp(() async {
    await resetTestEnvironment();
  });

  tearDown(() {
    AppBootstrapController.instance.debugReset();
    MandatoryUpdateController.instance.debugReset();
    ApkUpdateController.instance.debugReset();
  });

  test(
    'AppBootstrapController aborts before auth/cache init when blocked',
    () async {
      final adapter = MockHttpClientAdapter();
      adapter.registerJson('GET', '/update-policy.json', <String, dynamic>{
        'schemaVersion': 1,
        'minSupportedVersionCode': 2075,
        'updatedAt': '2026-12-06T00:00:00Z',
        'message': '必须升级',
      });
      final dio = Dio()..httpClientAdapter = adapter;
      MandatoryUpdateController.instance.debugConfigure(
        store: MandatoryUpdateStore(),
        service: MandatoryUpdateService(
          dio: dio,
          policyUrls: const <String>[
            'https://download.fhfanshu.xyz/update-policy.json',
          ],
        ),
        buildIdentityProvider: () async =>
            const InstalledBuildIdentity(versionCode: 2070, abi: 'arm64-v8a'),
        latestReleaseLoader: () async => AppRelease(
          version: '1.2.3',
          changelog: 'mandatory',
          downloadUrl: 'https://example.com/a.apk',
          releaseUrl: 'https://example.com/r',
          publishedAt: DateTime.utc(2026, 12, 6),
        ),
        skipRemoteRefresh: false,
      );

      var authInvoked = false;
      AppBootstrapController
          .instance
          .debugWarmUpStepOverrides[AppBootstrapController
          .warmUpStepZhengfangAuth] = () async {
        authInvoked = true;
      };
      AppBootstrapController.instance.debugAutomaticLoginAttemptOverride =
          (_, {expectedAccount}) async {
            authInvoked = true;
            return AutomaticLoginOutcome.notEligible;
          };

      await AppBootstrapController.instance.warmUpAfterFirstFrame();

      expect(MandatoryUpdateController.instance.isBlocked, isTrue);
      expect(authInvoked, isFalse);
      expect(AppBootstrapController.instance.navigationReady.value, isFalse);
    },
  );

  testWidgets('MandatoryUpdatePage prevents pop and keeps block after cancel', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final transport = FakeApkUpdateTransport()
      ..startResult = const ApkUpdateState(
        phase: ApkUpdatePhase.downloading,
        version: '1.2.3',
        releaseTag: 'v1.2.3',
        bytesDownloaded: 256,
        totalBytes: 1024,
        source: ApkDownloadSource.delta,
      );
    final updater = fakeApkUpdateController(transport);
    addTearDown(updater.debugReset);

    final adapter = MockHttpClientAdapter();
    adapter.registerJson('GET', '/update-policy.json', <String, dynamic>{
      'schemaVersion': 1,
      'minSupportedVersionCode': 2075,
      'updatedAt': '2026-12-06T00:00:00Z',
      'message': '当前版本已停止服务，请升级至 v1.2.3',
    });
    final mandatory = MandatoryUpdateController.test(
      store: MandatoryUpdateStore(),
      service: MandatoryUpdateService(
        dio: Dio()..httpClientAdapter = adapter,
        policyUrls: const <String>[
          'https://download.fhfanshu.xyz/update-policy.json',
        ],
      ),
      buildIdentityProvider: () async =>
          const InstalledBuildIdentity(versionCode: 2070, abi: 'arm64-v8a'),
      latestReleaseLoader: () async => managedTestRelease(version: '1.2.3'),
    );
    await tester.runAsync(() async {
      await mandatory.ensureEvaluatedBeforeNetwork();
      await mandatory.loadLatestRelease(force: true);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: MandatoryUpdatePage(
          mandatoryController: mandatory,
          updateController: updater,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(find.text('需要更新才能继续使用'), findsOneWidget);
    expect(find.text('当前版本已停止服务，请升级至 v1.2.3'), findsOneWidget);
    final popScope = tester.widget<PopScope<dynamic>>(
      find.byType(PopScope<dynamic>),
    );
    expect(popScope.canPop, isFalse);

    await tester.tap(find.text('立即下载更新 (v1.2.3)'));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(transport.startCalls, 1);
    expect(find.text('取消本次下载'), findsOneWidget);

    await tester.tap(find.text('取消本次下载'));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(transport.cancelCalls, 1);
    expect(mandatory.isBlocked, isTrue);
  });

  testWidgets(
    'appRouter redirects business/deep-link routes to /mandatory-update when blocked',
    (tester) async {
      final adapter = MockHttpClientAdapter();
      adapter.registerJson('GET', '/update-policy.json', <String, dynamic>{
        'schemaVersion': 1,
        'minSupportedVersionCode': 2075,
        'updatedAt': '2026-12-06T00:00:00Z',
      });
      MandatoryUpdateController.instance.debugConfigure(
        store: MandatoryUpdateStore(),
        service: MandatoryUpdateService(
          dio: Dio()..httpClientAdapter = adapter,
          policyUrls: const <String>[
            'https://download.fhfanshu.xyz/update-policy.json',
          ],
        ),
        buildIdentityProvider: () async =>
            const InstalledBuildIdentity(versionCode: 2070, abi: 'arm64-v8a'),
        latestReleaseLoader: () async => managedTestRelease(version: '1.2.3'),
        skipRemoteRefresh: false,
      );
      await tester.runAsync(() async {
        await MandatoryUpdateController.instance.ensureEvaluatedBeforeNetwork();
        await MandatoryUpdateController.instance.loadLatestRelease(force: true);
      });

      await tester.pumpWidget(MaterialApp.router(routerConfig: appRouter));
      await tester.pump();
      await tester.pump();
      expect(find.byType(MandatoryUpdatePage), findsOneWidget);

      appRouter.go('/settings');
      await tester.pump();
      await tester.pump();
      expect(find.byType(MandatoryUpdatePage), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      MandatoryUpdateController.instance.debugReset();
    },
  );
}
