import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/auth/academic_cas_sso_adapter.dart';
import 'package:jxu_campus_hub/core/auth/auth_failure.dart';
import 'package:jxu_campus_hub/core/auth/auth_rate_limiter.dart';
import 'package:jxu_campus_hub/core/auth/auth_recovery_state_store.dart';
import 'package:jxu_campus_hub/core/network/campus_network_controller.dart';

import '../../helpers/test_setup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await resetTestEnvironment();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel(CampusNetworkController.channelName),
          null,
        );
  });

  test('non-Android platform degrades safely as no-op', () async {
    final controller = CampusNetworkController.instance;
    controller.debugIsAndroidOverride = false;

    await controller.start();
    expect(controller.generation, 0);
    expect(controller.snapshot.value, isNull);
    expect(AcademicCasSsoAdapter.instance.networkGenerationProvider(), 0);
    expect(await controller.runDiagnostics(), isNull);
  });

  test('MissingPluginException degrades without throwing', () async {
    final controller = CampusNetworkController.instance;
    controller.debugIsAndroidOverride = true;

    await controller.start();
    expect(controller.generation, 0);
    expect(controller.snapshot.value, isNull);
  });

  test(
    'diagnostics rejects a response after a newer snapshot was applied',
    () async {
      final controller = CampusNetworkController.instance;
      controller.debugIsAndroidOverride = true;
      final reply = Completer<Object?>();
      controller.debugChannelInvoker = (method, _) async =>
          method == 'runDiagnostics' ? reply.future : {'generation': 2};
      final result = expectLater(
        controller.runDiagnostics(),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'generation_changed',
          ),
        ),
      );
      await controller.refreshSnapshot();
      reply.complete({
        'snapshot': {'generation': 1},
        'probes': [],
      });
      await result;
      expect(controller.generation, 2);
    },
  );

  test('Android channel event updates snapshot, adapter generation, and resets network limiter', () async {
    final controller = CampusNetworkController.instance;
    controller.debugIsAndroidOverride = true;
    controller.debugChannelInvoker = (method, arguments) async {
      if (method == 'getNetworkSnapshot') {
        return <String, Object?>{
          'generation': 1,
          'hasPhysicalNetwork': true,
          'transportType': 'wifi',
          'validated': true,
          'vpnActive': false,
          'defaultNetworkIsVpn': false,
          'hasIpv4': true,
          'hasIpv6': false,
          'privateDnsActive': false,
          'privateDnsServerName': null,
          'vpnBypassPolicyStatus': 'available',
        };
      }
      return null;
    };

    await controller.start();
    expect(controller.generation, 1);
    expect(AcademicCasSsoAdapter.instance.networkGenerationProvider(), 1);
    expect(controller.snapshot.value?.transportType, 'wifi');

    // 网络故障退避与服务端 429 限流并存。
    final rateLimiter = AuthRateLimiter.instance;
    await rateLimiter.recordFailure(
      AuthRecoveryDomain.cas,
      account: 'U1',
      reason: 'dns_failed',
      failureKind: AuthFailureKind.dnsOrConnectionFailed,
      networkGeneration: 1,
    );
    await rateLimiter.recordFailure(
      AuthRecoveryDomain.cas,
      account: 'U1',
      reason: 'http_429',
      serverRateLimited: true,
      retryAfter: const Duration(minutes: 5),
      networkGeneration: 1,
    );

    // 模拟原生通道推送世代变化事件（Wi-Fi -> Cellular + VPN）。
    const codec = StandardMethodCodec();
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          CampusNetworkController.channelName,
          codec.encodeMethodCall(
            const MethodCall('onNetworkGenerationChanged', <String, Object?>{
              'generation': 2,
              'hasPhysicalNetwork': true,
              'transportType': 'cellular',
              'validated': true,
              'vpnActive': true,
              'defaultNetworkIsVpn': true,
              'hasIpv4': true,
              'hasIpv6': true,
              'privateDnsActive': true,
              'privateDnsServerName': 'dns.alidns.com',
              'vpnBypassPolicyStatus': 'available',
            }),
          ),
          (_) {},
        );
    await Future<void>.delayed(Duration.zero);

    expect(controller.generation, 2);
    expect(controller.snapshot.value?.transportType, 'cellular');
    expect(controller.snapshot.value?.vpnActive, isTrue);
    expect(AcademicCasSsoAdapter.instance.networkGenerationProvider(), 2);

    // 网络切换仅清理网络相关退避，保留服务端 429 退避。
    await expectLater(
      rateLimiter.check(
        AuthRecoveryDomain.cas,
        account: 'U1',
        origin: AuthRequestOrigin.automatic,
      ),
      throwsA(
        isA<AuthRateLimitException>().having(
          (e) => e.serverRateLimited,
          'serverRateLimited',
          isTrue,
        ),
      ),
    );
  });
}
