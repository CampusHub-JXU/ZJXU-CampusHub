import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/core/network/webvpn_compat.dart';

void main() {
  tearDown(() {
    WebVpnCompat.instance.debugReset();
    ZhengfangAuth.instance.debugReset();
  });

  group('ZhengfangAuth portal urls', () {
    test('builds an absolute WebVPN gateway login URL via WebVpnCompat', () {
      expect(
        WebVpnCompat.webVpnGatewayLoginUrl,
        'https://webvpn.zjxu.edu.cn/login',
      );
    });

    test('always builds direct jwzx portal urls', () {
      expect(ZhengfangAuth.instance.mode, ZhengfangMode.direct);
      expect(
        ZhengfangAuth.instance.buildPortalUrl(
          '/xtgl/index_initMenu.html',
          queryParameters: {'jsdm': 'xs'},
        ),
        'https://jwzx.zjxu.edu.cn/jwglxt/xtgl/index_initMenu.html?jsdm=xs',
      );
    });

    test('upgrades direct http jwzx urls to https in resolvePortalUrl', () {
      expect(
        ZhengfangAuth.instance.resolvePortalUrl(
          'http://jwzx.zjxu.edu.cn/jwglxt/xtgl/index_initMenu.html?jsdm=xs',
        ),
        ZhengfangAuth.instance.academicServiceUrl,
      );
    });

    test(
      'builds generic webvpn proxy urls via WebVpnCompat for intranet services',
      () {
        expect(
          WebVpnCompat.instance.buildProxyUrl(
            'https://mobilehall.zjxu.edu.cn/webroot/decision/view/form?op=h5',
          ),
          'https://webvpn.zjxu.edu.cn/https/77726476706e69737468656265737421fdf843952b3560517204c7b6924d367bdd166b13aa07/webroot/decision/view/form?op=h5',
        );
        expect(
          WebVpnCompat.instance.buildProxyUrl(
            'https://twdekt.zjxu.edu.cn/dekt/wx/index?_WXFTL=0',
          ),
          'https://webvpn.zjxu.edu.cn/https/77726476706e69737468656265737421e4e045992c24264a74109ce29d51367bc8e6/dekt/wx/index?_WXFTL=0',
        );
        expect(
          WebVpnCompat.instance.buildProxyUrl(
            'https://libapp.zjxu.edu.cn/Info/Thirdparty/ssoFromDingDing',
          ),
          'https://webvpn.zjxu.edu.cn/https/77726476706e69737468656265737421fcfe439d3720264a74109ce29d51367b2b47/Info/Thirdparty/ssoFromDingDing',
        );
        expect(
          WebVpnCompat.instance.buildProxyUrl(
            'http://sjjx.zjxu.edu.cn/sjjx/morenews.aspx?NewsType=gonggao',
          ),
          'https://webvpn.zjxu.edu.cn/http/77726476706e69737468656265737421e3fd4b84692a62486b468ca88d1b203b/sjjx/morenews.aspx?NewsType=gonggao',
        );
      },
    );
  });

  group('zhengfang auth url classifiers', () {
    test('treats webvpn gateway login as unauthenticated entry', () {
      expect(
        isZhengfangLoginEntryUrl('https://webvpn.zjxu.edu.cn/login'),
        isTrue,
      );
      expect(
        isZhengfangAuthenticatedUrl('https://webvpn.zjxu.edu.cn/login'),
        isFalse,
      );
    });

    test('treats index pages as authenticated destinations', () {
      expect(
        isZhengfangAuthenticatedUrl(
          'https://webvpn.zjxu.edu.cn/http/portal/jwglxt/xtgl/index_initMenu.html?jsdm=xs',
        ),
        isTrue,
      );
    });
  });

  group('zhengfang auth html classifiers', () {
    test('recognizes the real login form html', () {
      const loginHtml = '''
<title>教学管理信息服务平台</title>
<form action="/jwglxt/xtgl/login_slogin.html" method="post">
  <input type="hidden" id="csrftoken" name="csrftoken" value="token" />
  <h5>用户登录</h5>
  <input type="text" class="form-control" name="yhm" id="yhm" />
  <input type="text" class="form-control" name="mm" id="mm" />
  <input name="yzm" type="text" id="yzm" class="form-control" />
  <button type="button" id="dl">登 录</button>
</form>
<script src="/jwglxt/js/globalweb/login/login.js"></script>
''';

      expect(looksLikeZhengfangLoginHtml(loginHtml), isTrue);
    });

    test('does not treat authenticated home html as login page', () {
      const authenticatedHtml = '''
<title>教学管理信息服务平台</title>
<div>欢迎使用嘉兴大学教学综合服务平台</div>
<a href="/jwglxt/xtgl/index_initMenu.html?jsdm=xs">首页</a>
<script>window.user = { name: '测试同学' };</script>
''';

      expect(looksLikeZhengfangLoginHtml(authenticatedHtml), isFalse);
    });
  });

  group('zhengfang auth login result parsing', () {
    test('accepts relative redirect target as authenticated result', () {
      expect(
        isZhengfangAuthenticatedUrl('/jwglxt/xtgl/index_initMenu.html?jsdm=xs'),
        isTrue,
      );
    });

    test('does not treat relative login entry as authenticated result', () {
      expect(
        isZhengfangLoginEntryUrl('/jwglxt/xtgl/login_slogin.html'),
        isTrue,
      );
      expect(
        isZhengfangAuthenticatedUrl('/jwglxt/xtgl/login_slogin.html'),
        isFalse,
      );
    });

    test('accepts forced student evaluation redirect as login success', () {
      expect(
        ZhengfangAuth.instance.isLoginSuccess(
          302,
          '/jwglxt/xspjgl/xspj_cxXspjIndex.html?gnmkdm=index&layout=default',
          '',
        ),
        isTrue,
      );
      expect(
        ZhengfangAuth.instance.isLoginSuccess(
          200,
          '',
          '<form id="requestMap">'
              '<input type="hidden" id="sessionUserKey" value="x" />'
              '<input type="hidden" id="gnmkdmKey" value="N105515" />'
              '</form><script>window.location.href='
              '"/jwglxt/xspjgl/xspj_cxXspjIndex.html";</script>',
        ),
        isTrue,
      );
    });
  });
}
