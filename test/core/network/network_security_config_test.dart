import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Android 网络安全策略是原生直连与 WebView 的第一道门。
/// 明文白名单必须与原生 CampusDirectHttpClient.CLEARTEXT_HOSTS 保持一致，
/// 仅放行精确域名（includeSubdomains=false），禁止 base-config 整开。
/// 审计背景见 docs/network-cleartext-audit.md。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const expectedMainDomains = <String>{
    'jdhq.wap.zjxu.edu.cn',
    'ecard.zjxu.edu.cn',
    'lxxt.zjxu.edu.cn',
    'jkjy.zjxu.edu.cn',
    'jwc.zjxu.edu.cn',
    'zhx.zjxu.edu.cn',
  };

  Set<String> parseDomains(String xml) {
    return RegExp(
      r'<domain includeSubdomains="(?:true|false)">([^<]+)</domain>',
    ).allMatches(xml).map((m) => m.group(1)!).toSet();
  }

  for (final variant in ['main', 'debug']) {
    test(
      '$variant network_security_config keeps minimal exact-host cleartext allowlist',
      () {
        final file = File(
          'android/app/src/$variant/res/xml/network_security_config.xml',
        );
        expect(file.existsSync(), isTrue, reason: '${file.path} missing');
        final xml = file.readAsStringSync();
        final expected = variant == 'main'
            ? expectedMainDomains
            : {...expectedMainDomains, '10.0.2.2'};

        expect(parseDomains(xml), expected);
        // 不允许 base-config 整体放开明文，也不允许对子域名泛化放行。
        expect(xml, isNot(contains('base-config')));
        expect(xml, isNot(contains('includeSubdomains="true"')));

        for (final removed in const [
          'job.zjxu.edu.cn',
          'jdxljk.zjxu.edu.cn',
          'sjjx.zjxu.edu.cn',
        ]) {
          expect(xml, isNot(contains(removed)));
        }
      },
    );
  }

  test('Kotlin CLEARTEXT_HOSTS matches main XML non-path-scoped hosts', () {
    final xml = File('android/app/src/main/res/xml/network_security_config.xml')
        .readAsStringSync();
    final xmlHosts = parseDomains(xml)
      ..remove('jwc.zjxu.edu.cn')
      ..remove('zhx.zjxu.edu.cn');

    final kt = File(
      'android/app/src/main/kotlin/edu/zjxu/jxucampushub/platform/network/CampusDirectHttpClient.kt',
    ).readAsStringSync();
    final block = RegExp(
      r'internal val CLEARTEXT_HOSTS = setOf\(([^)]*)\)',
      dotAll: true,
    ).firstMatch(kt)?.group(1);
    expect(block, isNotNull);
    final ktHosts = RegExp(r'"([^"]+)"')
        .allMatches(block!)
        .map((m) => m.group(1)!)
        .toSet();
    expect(ktHosts, xmlHosts);
  });
}
