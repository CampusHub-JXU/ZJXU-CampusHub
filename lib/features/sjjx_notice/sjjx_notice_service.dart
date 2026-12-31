import 'dart:async';
import 'dart:convert';

import 'package:charset/charset.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as html_parser;

import '../../core/auth/cas_auth_broker.dart';
import '../../core/auth/cas_routed_access.dart';
import '../../core/auth/login_page_detection.dart';
import '../../core/logging/app_logger.dart';
import '../../core/network/route_failure.dart';
import '../../core/network/webvpn_compat.dart';
import 'sjjx_notice_model.dart';

const _sjjxNoticeBaseUrl = 'https://sjjx.zjxu.edu.cn/sjjx/';
const _sjjxNoticeListUrl =
    'https://sjjx.zjxu.edu.cn/sjjx/morenews.aspx?NewsType=gonggao';

/// 学校 `http://sjjx...` 已 307 跳转到 HTTPS（证书链验证通过，2026-12-31 实测）。
/// 详情链接统一升级为 HTTPS，避免 WebView/直连再走明文 HTTP。
String normalizeSjjxNoticeUrl(String rawUrl) {
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri != null &&
      uri.scheme.toLowerCase() == 'http' &&
      uri.host.toLowerCase() == 'sjjx.zjxu.edu.cn') {
    return uri.replace(scheme: 'https').toString();
  }
  return rawUrl;
}

@visibleForTesting
bool looksLikeSjjxResponseNeedsUnifiedAuth(Response<List<int>> response) {
  final exchangeHit = CasAuthBroker.isCasLoginExchange(
    realUrl: response.realUri.toString(),
    statusCode: response.statusCode,
    location: response.headers.value('location'),
    requestUri: response.requestOptions.uri,
  );
  if (exchangeHit) {
    return true;
  }

  // `isCasLoginExchange` 只为 302/303 解 location；307/308 也应按实际目标
  // 判定，避免把跳到 CAS 的 307 当成业务失败。
  final location = response.headers.value('location');
  if (location != null && location.trim().isNotEmpty) {
    final next = response.realUri.resolve(location.trim());
    if (isCasLoginUrl(next.toString())) return true;
  }

  final body = response.data;
  if (body == null || body.isEmpty) {
    return false;
  }

  final html = utf8.decode(body, allowMalformed: true);
  if (looksLikeSjjxNoticeListHtml(html)) {
    return false;
  }
  return looksLikeUnifiedAuthLoginHtml(html);
}

/// WebVPN 网关自身页面：登录页、门户、`/wengine-vpn/*` 拒绝 / cookie 检查页。
///
/// 这些页面可能以 **HTTP 200** 返回，且既不是 CAS 登录页也不是公告列表；
/// 必须作为网关失败处理，不能落到「非列表 → 读缓存」的假成功路径。
@visibleForTesting
bool isSjjxWebVpnGatewayResponse(Response<List<int>> response) {
  bool isGatewayUri(Uri uri) {
    if (uri.host.toLowerCase() != 'webvpn.zjxu.edu.cn') return false;
    final path = uri.path.toLowerCase();
    return path.startsWith('/wengine-vpn') ||
        path == '/login' ||
        path == '/m/portal' ||
        path == '/';
  }

  if (isGatewayUri(response.realUri)) return true;
  final location = response.headers.value('location');
  if (location != null && location.trim().isNotEmpty) {
    if (isGatewayUri(response.realUri.resolve(location.trim()))) return true;
  }

  final body = response.data;
  if (body == null || body.isEmpty) return false;
  final html = utf8.decode(body, allowMalformed: true).toLowerCase();
  return html.contains('/wengine-vpn/') ||
      html.contains('wengine-vpn-token-login');
}

@visibleForTesting
bool looksLikeSjjxNoticeListHtml(String html) {
  if (html.trim().isEmpty) {
    return false;
  }

  final doc = html_parser.parse(html);
  if (doc.querySelectorAll('.List_R02').isNotEmpty) {
    return true;
  }

  final title = doc.querySelector('title')?.text.trim() ?? '';
  if (!title.contains('实践')) {
    return false;
  }

  return doc.querySelector('.List_R02_L a') != null;
}

@visibleForTesting
String decodeSjjxNoticeHtml(Response<List<int>> response) {
  final body = response.data;
  if (body == null || body.isEmpty) {
    return '';
  }

  final contentType = (response.headers.value(Headers.contentTypeHeader) ?? '')
      .toLowerCase();
  if (contentType.contains('utf-8')) {
    return utf8.decode(body, allowMalformed: true);
  }
  if (contentType.contains('gbk') ||
      contentType.contains('gb2312') ||
      contentType.contains('gb18030')) {
    return gbk.decode(body, allowMalformed: true);
  }

  final utf8Html = utf8.decode(body, allowMalformed: true);
  if (looksLikeUnifiedAuthLoginHtml(utf8Html)) {
    return utf8Html;
  }
  return gbk.decode(body, allowMalformed: true);
}

@visibleForTesting
List<SjjxNotice> parseSjjxNoticeListHtml(String html) {
  final doc = html_parser.parse(html);
  final items = doc.querySelectorAll('.List_R02');
  final notices = <SjjxNotice>[];

  for (final item in items) {
    final linkEl = item.querySelector('.List_R02_L a');
    final dateEl = item.querySelector('.List_R02_R');
    if (linkEl == null) continue;

    final rawTitle = linkEl.attributes['title']?.trim() ?? '';
    final href = linkEl.attributes['href']?.trim() ?? '';
    if (rawTitle.isEmpty || href.isEmpty) continue;

    final rawText = linkEl.text.trim();
    final catMatch = RegExp(r'^\[(.+?)\]').firstMatch(rawText);
    final category = catMatch?.group(1) ?? '其他';

    final dateText = dateEl?.text.trim() ?? '';
    final dateMatch = RegExp(r'20\d{2}[-/]\d{1,2}[-/]\d{1,2}')
        .firstMatch(dateText);
    final date = dateMatch?.group(0)?.replaceAll('/', '-');

    notices.add(
      SjjxNotice(
        title: rawTitle,
        url: normalizeSjjxNoticeUrl(
          href.startsWith('http') ? href : '$_sjjxNoticeBaseUrl$href',
        ),
        category: category,
        date: date,
      ),
    );
  }

  return notices;
}

class SjjxNoticeService {
  SjjxNoticeService._();
  static final SjjxNoticeService instance = SjjxNoticeService._();

  List<SjjxNotice>? _cachedNotices;

  Future<List<SjjxNotice>> fetchAllNotices() async {
    try {
      AppLogger.instance.network(LogLevel.info, '开始加载实践通知列表');
      final resp = await _getDirect(_sjjxNoticeListUrl);

      final html = decodeSjjxNoticeHtml(resp);
      if (!looksLikeSjjxNoticeListHtml(html)) {
        throw StateError('实践通知响应缺少列表结构');
      }
      final parsed = parseSjjxNoticeListHtml(html);
      final viaWebVpn = resp.realUri.host == 'webvpn.zjxu.edu.cn';
      final notices = viaWebVpn
          ? parsed
                .map(
                  (notice) => SjjxNotice(
                    title: notice.title,
                    url: WebVpnCompat.instance.buildProxyUrl(notice.url),
                    category: notice.category,
                    date: notice.date,
                  ),
                )
                .toList()
          : parsed;
      if (notices.isEmpty) {
        final doc = html_parser.parse(html);
        final title = doc.querySelector('title')?.text.trim() ?? '';
        final itemCount = doc.querySelectorAll('.List_R02').length;
        AppLogger.instance.network(
          LogLevel.warn,
          '实践通知解析结果为空: title=$title, itemCount=$itemCount, bytes=${resp.data!.length}',
        );
      }
      AppLogger.instance.network(
        LogLevel.info,
        '实践通知列表加载成功，共 ${notices.length} 条',
      );

      _cachedNotices = notices;
      return notices;
    } on CasAuthExpiredException {
      // 明确认证失效：绝不能用旧缓存冒充本次加载成功。
      rethrow;
    } on RouteFailure {
      // 网关失败同样不是成功；旧缓存不能在用户不知情时顶替。
      rethrow;
    } catch (error, stackTrace) {
      final cachedNotices = _cachedNotices;
      // 只有传输层「拿不到响应」才允许回退缓存。HTTP 200 但内容不是列表、
      // 结构损坏、网关拒绝页等都属于「拿到了错误页面」，必须如实失败，
      // 否则旧缓存会把一次失败伪装成认证 / 加载成功。
      if (cachedNotices != null && _isTransientNetworkFailure(error)) {
        AppLogger.instance.network(
          LogLevel.warn,
          '实践通知加载失败，回退缓存 ${cachedNotices.length} 条',
          error: error,
          stackTrace: stackTrace,
        );
        return cachedNotices;
      }
      AppLogger.instance.network(
        LogLevel.error,
        '实践通知加载失败',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  static bool _isTransientNetworkFailure(Object error) => switch (error) {
    DioException(:final type) => switch (type) {
      DioExceptionType.connectionError ||
      DioExceptionType.connectionTimeout ||
      DioExceptionType.receiveTimeout ||
      DioExceptionType.sendTimeout => true,
      _ => false,
    },
    TimeoutException() => true,
    _ => false,
  };

  Dio? _testDio;

  Future<Response<List<int>>> _getDirect(String url) async {
    var response = await _fetch(url);
    if (looksLikeSjjxResponseNeedsUnifiedAuth(response)) {
      throw const CasAuthExpiredException();
    }
    if (_isList(response)) return _ensureBusinessUrl(response);

    // 校外直连可能被网关拦到登录 / 拒绝页（含 HTTP 200 + `/wengine-vpn/*`
    // 页面）。先补建网关会话，再按登记代理路径重试一次。
    if (isSjjxWebVpnGatewayResponse(response)) {
      await CasRoutedAccess.ensureGateway(null, null);
      response = await _fetch(WebVpnCompat.instance.buildProxyUrl(url));
      if (looksLikeSjjxResponseNeedsUnifiedAuth(response)) {
        throw const CasAuthExpiredException();
      }
      if (_isList(response)) return _ensureBusinessUrl(response);
      if (isSjjxWebVpnGatewayResponse(response)) {
        throw RouteFailure(RouteFailureReason.webVpnGatewayFailed);
      }
      throw StateError('实践通知响应缺少列表结构');
    }

    // 直连已经落到 WebVPN 代理域：按代理地址重试一次（旧行为保留），但只有
    // 最终仍拿不到列表就如实失败。
    if (response.realUri.host == 'webvpn.zjxu.edu.cn') {
      final proxyUrl = WebVpnCompat.instance.buildProxyUrl(url);
      if (proxyUrl != url) {
        response = await _fetch(proxyUrl);
        if (looksLikeSjjxResponseNeedsUnifiedAuth(response)) {
          throw const CasAuthExpiredException();
        }
        if (_isList(response)) return _ensureBusinessUrl(response);
      }
    }
    throw StateError('实践通知响应缺少列表结构');
  }

  Future<Response<List<int>>> _fetch(String url) {
    return CasAuthBroker.getResource(
      url,
      dio: _testDio,
      needsLogin: looksLikeSjjxResponseNeedsUnifiedAuth,
      // 登录 / 网关跳转不再继续跟随，避免把 3xx 消费成下一跳后丢失归因。
      stopAtRedirect: (next) => classifyLoginUrl(next.toString()) != null,
    );
  }

  static bool _isList(Response<List<int>> response) =>
      looksLikeSjjxNoticeListHtml(decodeSjjxNoticeHtml(response));

  /// 列表页的最终地址必须仍属于实践教学站点（直连）或为其登记的 WebVPN
  /// 代理前缀；其他地址上的同名 HTML 不能当作成功响应。
  static Response<List<int>> _ensureBusinessUrl(Response<List<int>> response) {
    if (_isSjjxBusinessUrl(response.realUri)) return response;
    throw StateError('实践通知响应地址异常');
  }

  static bool _isSjjxBusinessUrl(Uri uri) {
    if (uri.host.toLowerCase() == 'sjjx.zjxu.edu.cn') {
      return uri.scheme == 'https' && uri.path.startsWith('/sjjx/');
    }
    final proxyPath = uri.path;
    final httpProxyRoot = Uri.parse(
      WebVpnCompat.instance.buildProxyUrl('http://sjjx.zjxu.edu.cn/sjjx/'),
    );
    final httpsProxyRoot = Uri.parse(
      WebVpnCompat.instance.buildProxyUrl(_sjjxNoticeBaseUrl),
    );
    return uri.host.toLowerCase() == httpProxyRoot.host &&
        (proxyPath.startsWith(httpProxyRoot.path) ||
            proxyPath.startsWith(httpsProxyRoot.path));
  }

  @visibleForTesting
  void debugSetDio(Dio? dio) => _testDio = dio;

  @visibleForTesting
  void debugReset() {
    _testDio = null;
    _cachedNotices = null;
  }
}
