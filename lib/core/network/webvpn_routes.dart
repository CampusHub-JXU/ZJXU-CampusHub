/// WebVPN 校内目标到代理 URL 的纯函数映射（无 Dio / Flutter 依赖）。
///
/// 学校在夜间（约 23:00–06:00）会把 `jwzx.zjxu.edu.cn` 等校内目标的直连
/// 请求 302 改道到 `webvpn.zjxu.edu.cn/<scheme>/<加密主机>…`。本文件只提供
/// 「直连 URL → 代理 URL」与「Location 是否为本目标的代理改道」两类判定，
/// 供认证编排放到运行时使用；不做任何网络请求。
library;

class WebVpnRoutes {
  WebVpnRoutes._();

  static const String host = 'webvpn.zjxu.edu.cn';

  /// 教务 `jwzx.zjxu.edu.cn` 的加密段（2026-12-06 夜间直连 302 Location 实测）。
  static const String academicHostPrefix =
      '77726476706e69737468656265737421fae05b84692a62486b468ca88d1b203b';

  /// 学校 WebVPN 的逐 host 加密段（实测抓取；新增 host 只改这里）。
  static const Map<String, String> hostPrefixes = <String, String>{
    'jwzx.zjxu.edu.cn': academicHostPrefix,
    'twdekt.zjxu.edu.cn':
        '77726476706e69737468656265737421e4e045992c24264a74109ce29d51367bc8e6',
    'lib.zjxu.edu.cn':
        '77726476706e69737468656265737421fcfe43d23d3a7045300d8db9d6562d',
    'libapp.zjxu.edu.cn':
        '77726476706e69737468656265737421fcfe439d3720264a74109ce29d51367b2b47',
    'zhx.zjxu.edu.cn':
        '77726476706e69737468656265737421eaff59d23d3a7045300d8db9d6562d',
    'sjjx.zjxu.edu.cn':
        '77726476706e69737468656265737421e3fd4b84692a62486b468ca88d1b203b',
    'jkjy.zjxu.edu.cn':
        '77726476706e69737468656265737421fafc4b85692a62486b468ca88d1b203b',
    'mobilehall.zjxu.edu.cn': '77726476706e69737468656265737421fdf843952b3560517204c7b6924d367bdd166b13aa07',
    'ecard.zjxu.edu.cn':
        '77726476706e69737468656265737421f5f4408e237e725a661dc7a99c406d363e',
  };

  /// 把内网目标 URL 重写为 WebVPN 代理 URL；无映射或已是代理 URL 时原样返回。
  static String buildProxyUrl(String rawUrl) {
    final url = rawUrl.trim();
    if (url.isEmpty) return url;

    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return url;
    }
    if (uri.host.toLowerCase() == host) {
      return url;
    }

    final protocol = uri.scheme.toLowerCase();
    final portSegment = uri.hasPort ? '-${uri.port}' : '';
    final encryptedHost = hostPrefixes[uri.host.toLowerCase()];
    if (encryptedHost == null) {
      return url;
    }
    final query = uri.hasQuery ? '?${uri.query}' : '';
    final fragment = uri.hasFragment ? '#${uri.fragment}' : '';

    return 'https://$host/$protocol$portSegment/$encryptedHost${uri.path}$query$fragment';
  }

  /// 绝对 URL 是否已是 WebVPN 代理形态（`https://webvpn.../(http|https)[-port]/…`）。
  static bool isProxyUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || uri.host.toLowerCase() != host) return false;
    return _proxiedPath.hasMatch(uri.path.toLowerCase());
  }

  /// 是否为教务 `jwzx` 的 WebVPN 代理地址（`/https/<hash>/jwglxt/…`）。
  static bool isAcademicProxy(Uri uri) {
    if (uri.scheme.toLowerCase() != 'https' ||
        uri.host.toLowerCase() != host ||
        (uri.hasPort && uri.port != 443) ||
        uri.userInfo.isNotEmpty) {
      return false;
    }
    return _academicProxyPath.hasMatch(uri.path.toLowerCase());
  }

  /// [location] 是否把 [directTarget] 改道到该目标自己的 WebVPN 代理地址。
  ///
  /// 只认 `https://webvpn.zjxu.edu.cn` + 默认端口 + 该目标加密段前缀，
  /// 避免把任意跨域 3xx 或他人代理路径误判成「本目标被改道」。
  static bool isProxyUrlForOrigin(Uri directTarget, String location) {
    final raw = location.trim();
    if (raw.isEmpty) return false;
    final reference = Uri.tryParse(raw);
    if (reference == null) return false;
    final target = directTarget.resolveUri(reference);
    if (target.scheme.toLowerCase() != 'https' ||
        target.host.toLowerCase() != host ||
        target.port != 443 ||
        target.userInfo.isNotEmpty) {
      return false;
    }

    final expected = Uri.tryParse(buildProxyUrl(directTarget.origin));
    if (expected == null || expected.host.toLowerCase() != host) return false;
    final prefix = expected.path.toLowerCase();
    if (prefix.isEmpty) return false;
    final path = target.path.toLowerCase();
    return path == prefix || path.startsWith('$prefix/');
  }

  /// 学校是否把 `jwzx` 的直连 3xx 改道到 WebVPN。
  static bool requiresAcademicProxy(Uri source, int? status, String? location) {
    if (status != 302 && status != 307) {
      return false;
    }
    if (source.host.toLowerCase() != 'jwzx.zjxu.edu.cn' ||
        source.scheme.toLowerCase() != 'https' ||
        source.port != 443) {
      return false;
    }
    final reference = Uri.tryParse(location?.trim() ?? '');
    if (reference == null) return false;
    final target = source.resolveUri(reference);
    return target.scheme == 'https' &&
        target.host == host &&
        target.port == 443 &&
        target.userInfo.isEmpty;
  }

  /// 本机是否配置了该直连目标的 WebVPN 映射。
  static bool canProxy(Uri directTarget) {
    final proxied = buildProxyUrl(directTarget.origin);
    return proxied != directTarget.origin;
  }
}

final _proxiedPath = RegExp(r'^/https?(-\d+)?/');
final _academicProxyPath = RegExp(
  '^/https/${WebVpnRoutes.academicHostPrefix}/{1,2}jwglxt/',
);
