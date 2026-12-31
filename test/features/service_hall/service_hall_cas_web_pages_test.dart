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

    test('嘉大AI使用根域 CAS 回调并带尾斜杠的资源地址', () {
      expect(JiaAiPage.serviceUrl, 'https://heling.zjxu.edu.cn/');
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
      final jiaAi = Uri.parse(JiaAiPage.serviceUrl);
      expect(
        isCasTicketCallbackForService(
          Uri.parse('https://heling.zjxu.edu.cn/?ticket=ST-2'),
          jiaAi,
        ),
        isTrue,
      );
      expect(
        isCasTicketCallbackForService(
          Uri.parse(
            'https://newca.zjxu.edu.cn/cas/login?service=https%3A%2F%2Fheling.zjxu.edu.cn%2F',
          ),
          jiaAi,
        ),
        isFalse,
      );
      expect(
        isCasTicketCallbackForService(
          Uri.parse('https://heling.zjxu.edu.cn/chat/'),
          jiaAi,
        ),
        isFalse,
      );
    });
  });
}
