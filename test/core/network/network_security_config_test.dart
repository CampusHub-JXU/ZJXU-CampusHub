import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Android 网络安全策略是原生直连的第一道门：main 与 debug 两个变体都必须
/// 放行学校仍在使用明文 HTTP 的 CAS 回调域，否则发布包或调试包会表现不一致。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const requiredDomains = ['jwc.zjxu.edu.cn', 'zhx.zjxu.edu.cn'];

  for (final variant in ['main', 'debug']) {
    test(
      '$variant network_security_config allows legacy CAS callback domains',
      () {
        final file = File(
          'android/app/src/$variant/res/xml/network_security_config.xml',
        );
        expect(file.existsSync(), isTrue, reason: '${file.path} missing');
        final xml = file.readAsStringSync();
        for (final domain in requiredDomains) {
          expect(
            xml,
            contains('<domain includeSubdomains="false">$domain</domain>'),
            reason: '$domain must stay cleartext-allowed in $variant',
          );
        }
        // 不允许 base-config 整体放开明文。
        expect(xml, isNot(contains('base-config')));
      },
    );
  }
}
