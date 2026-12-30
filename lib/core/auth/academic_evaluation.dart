/// 学校强制学生评教相关的页面识别约定。
///
/// 学生未完成评教时，教务系统会把 `index_initMenu.html` 等受信入口重定向到
/// `/jwglxt/xspjgl/xspj_cxXspjIndex.html`。这不是登录失效，也不是 App 的
/// 故障，而是学校要求的业务前置步骤。
class AcademicEvaluation {
  AcademicEvaluation._();

  static const String host = 'jwzx.zjxu.edu.cn';
  static const String webVpnHost = 'webvpn.zjxu.edu.cn';
  static const String landingPath = '/jwglxt/xspjgl/xspj_cxXspjIndex.html';
  static const String defaultUrl =
      'https://jwzx.zjxu.edu.cn/jwglxt/xspjgl/xspj_cxXspjIndex.html'
      '?gnmkdm=index&layout=default';

  /// 路径是否指向强制学生评教入口（兼容 WebVPN 代理前缀与大小写）。
  static bool isEvaluationPath(String path) {
    final lower = path.toLowerCase();
    return lower.contains('/xspjgl/xspj_cxxspjindex.html');
  }

  /// URL 是否为强制学生评教入口。
  static bool isEvaluationUrl(Uri uri) => isEvaluationPath(uri.path);

  /// 从 `index_initMenu.html` 的响应 Location 判断是否跳到了评教入口。
  ///
  /// 只接受学校教务直连主机或 WebVPN 代理，跨域跳转一律不算。
  static bool isEvaluationLocation({
    required Uri requestUri,
    required String location,
    bool webVpn = false,
  }) {
    final raw = location.trim();
    if (raw.isEmpty) return false;
    final parsed = Uri.tryParse(raw);
    if (parsed == null) return false;
    final target = requestUri.resolveUri(parsed);
    if (!isEvaluationPath(target.path)) return false;
    final targetHost = target.host.toLowerCase();
    if (targetHost == host) return true;
    return webVpn && targetHost == webVpnHost;
  }

  /// 200 响应正文是否为强制评教跳转页/评教页。
  ///
  /// 真实页面（2026-12-30 诊断）同时带有 `requestMap` 表单、
  /// `sessionUserKey`、`gnmkdmKey` 与指向 `xspj_cxXspjIndex.html` 的 JS 跳转；
  /// 必须四项同时命中，避免把正常学生菜单里指向评教的链接误判为被拦截。
  static bool looksLikeEvaluationHtml(String html) {
    final lower = html.toLowerCase();
    if (lower.isEmpty) return false;
    if (lower.contains('/xtgl/index_initmenu.html') ||
        lower.contains('/xtgl/index_cxyhxxindex.html')) {
      return false;
    }
    return lower.contains('requestmap') &&
        lower.contains('sessionuserkey') &&
        lower.contains('gnmkdmkey') &&
        lower.contains('/xspjgl/xspj_cxxspjindex.html');
  }

  /// 教务正向验证允许的已认证落地路径。
  static bool isAuthenticatedLandingPath(String path) {
    final lower = path.toLowerCase();
    return lower.contains('/xtgl/index_initmenu.html') ||
        lower.contains('/xtgl/index_cxyhxxindex.html') ||
        isEvaluationPath(path);
  }
}
