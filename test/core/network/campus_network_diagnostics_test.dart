import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/network/campus_network_diagnostics.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'sanitizes query parameters, jsessionid, and secrets in report',
    () async {
      final report = await CampusNetworkDiagnostics.instance.run(
        isAndroidOverride: true,
        diagnosticsRunner: () async => <String, Object?>{
          'snapshot': <String, Object?>{
            'generation': 4,
            'hasPhysicalNetwork': true,
            'transportType': 'wifi',
            'validated': true,
            'vpnActive': true,
            'defaultNetworkIsVpn': true,
            'hasIpv4': true,
            'hasIpv6': true,
            'privateDnsActive': false,
            'privateDnsServerName': null,
            'vpnBypassPolicyStatus': 'available',
          },
          'probes': <Object?>[
            <String, Object?>{
              'target': 'https://newca.zjxu.edu.cn/cas/login?service=SECRET',
              'routeMode': 'native_direct_bound',
              'networkGeneration': 4,
              'transportType': 'wifi',
              'dnsSummary': 'dual',
              'fakeIpDetected': false,
              'statusCode': 302,
              'redirectTarget': 'http://jwzx.zjxu.edu.cn/jwglxt/zfssologin;jsessionid=JSID?verify=TOKEN&userName=20250001',
              'errorCode': null,
              'latencyMs': 42,
              'chain': <Object?>[
                <String, Object?>{
                  'target': 'https://jwc.zjxu.edu.cn/list.jsp?wbtreeid=SECRET',
                  'statusCode': 302,
                  'errorCode': null,
                },
                <String, Object?>{
                  'target': 'http://jwc.zjxu.edu.cn/system/resource/code/auth/clogin.jsp;jsessionid=JSID?ticket=ST-SECRET',
                  'statusCode': 302,
                  'errorCode': null,
                },
              ],
            },
            <String, Object?>{
              'target': 'https://jwzx.zjxu.edu.cn/jwglxt/',
              'routeMode': 'system_default_route',
              'networkGeneration': 4,
              'transportType': 'wifi',
              'dnsSummary': 'ipv4',
              'fakeIpDetected': true,
              'statusCode': null,
              'redirectTarget': null,
              'errorCode': 'fake_ip_detected',
              'latencyMs': 18,
            },
          ],
        },
      );

      final text = report.formatReport();
      expect(report.platformSupported, isTrue);
      expect(report.probes, hasLength(2));
      expect(text, contains('networkGeneration=4'));
      expect(text, contains('fakeIp=true'));
      expect(text, contains('error=fake_ip_detected'));
      expect(
        text,
        contains('redirect=http://jwzx.zjxu.edu.cn/jwglxt/zfssologin'),
      );
      expect(text, isNot(contains('SECRET')));
      expect(text, isNot(contains('JSID')));
      expect(text, isNot(contains('TOKEN')));
      expect(text, isNot(contains('20250001')));
      expect(report.probes.first.redirectChain, hasLength(2));
      expect(text, contains('hop1 https://jwc.zjxu.edu.cn/list.jsp'));
      expect(
        text,
        contains(
          'hop2 http://jwc.zjxu.edu.cn/system/resource/code/auth/clogin.jsp',
        ),
      );
    },
  );

  test('non-Android platform reports unsupported gracefully', () async {
    final report = await CampusNetworkDiagnostics.instance.run(
      isAndroidOverride: false,
    );
    expect(report.platformSupported, isFalse);
    expect(report.probes, isEmpty);
    expect(report.formatReport(), contains('platformSupported=false'));
  });
}
