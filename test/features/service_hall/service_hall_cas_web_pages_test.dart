import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/features/service_hall/service_hall_cas_web_pages.dart';

void main() {
  group('服务大厅统一认证业务页', () {
    test('心理健康使用易班配置的官方 HTTP SSO 地址', () {
      expect(
        MentalHealthPage.serviceUrl,
        'http://jdxljk.zjxu.edu.cn/user/web-v2/sso',
      );
    });

    test('识别目标服务的 CAS 票据回调', () {
      final mental = Uri.parse(MentalHealthPage.serviceUrl);
      expect(
        isCasTicketCallbackForService(
          Uri.parse('http://jdxljk.zjxu.edu.cn/user/web-v2/sso?ticket=ST-1'),
          mental,
        ),
        isTrue,
      );
    });
  });
}
