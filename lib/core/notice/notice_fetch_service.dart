import 'dart:async';

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

import '../auth/cas_auth_broker.dart';
import '../auth/unified_auth.dart';
import '../network/campus_network_controller.dart';
import '../network/network_epoch.dart';
import '../logging/app_logger.dart';
import 'jwc_html_fetch.dart';
import 'notice_model.dart';

const _jwcNoticeBaseUrl = 'https://jwc.zjxu.edu.cn/';
const _jwcNoticeListUrl = 'https://jwc.zjxu.edu.cn/list.jsp';

String? _decodeBodyAsUtf8(List<int>? body) {
  if (body == null || body.isEmpty) return null;
  return utf8.decode(body, allowMalformed: true);
}

/// 单次抓取的结果状态。
enum NoticeFetchStatus {
  /// 抓取并解析成功（列表结构存在；条目可能合法为空）。
  ok,

  /// 统一认证会话失效：后台同步应结束本轮，前台据此引导登录。
  authRequired,

  /// 网络失败、响应异常、页面结构缺失等一切不可用情况。
  unavailable,
}

/// 原始抓取结果。后台同步依赖「永不抛异常」的收敛保证：任何逃逸异常都
/// 映射为 [NoticeFetchStatus.unavailable]。
class NoticeFetchResult {
  const NoticeFetchResult._(this.status, this.notices, this.totalPages);

  factory NoticeFetchResult.ok(List<Notice> notices, {int? totalPages}) =>
      NoticeFetchResult._(
        NoticeFetchStatus.ok,
        List.unmodifiable(notices),
        totalPages,
      );

  const NoticeFetchResult.authRequired()
    : this._(NoticeFetchStatus.authRequired, const [], null);

  const NoticeFetchResult.unavailable()
    : this._(NoticeFetchStatus.unavailable, const [], null);

  final NoticeFetchStatus status;
  final List<Notice> notices;
  final int? totalPages;

  bool get isOk => status == NoticeFetchStatus.ok;
}

@visibleForTesting
bool looksLikeNoticeResponseNeedsUnifiedAuth(Response<List<int>> response) {
  return CasAuthBroker.isCasLoginExchange(
    realUrl: response.realUri.toString(),
    statusCode: response.statusCode,
    location: response.headers.value('location'),
    requestUri: response.requestOptions.uri,
    html: _decodeBodyAsUtf8(response.data),
  );
}

@visibleForTesting
List<Notice> parseJwcNoticeListHtml(String html) {
  return parseNoticeListDocument(html_parser.parse(html));
}

@visibleForTesting
List<Notice> parseNoticeListDocument(Document doc) {
  final listItems = doc.querySelectorAll('#ul1 li');
  final notices = <Notice>[];

  for (final item in listItems) {
    final link = item.querySelector('a.a1') ?? item.querySelector('a');
    if (link == null) continue;

    final title = link.text
        .trim()
        .replaceFirst(RegExp(r'\s*new$', caseSensitive: false), '')
        .trim();
    final href = link.attributes['href']?.trim() ?? '';
    if (title.isEmpty || href.isEmpty) continue;

    final dateText = item.querySelector('span.fr')?.text.trim() ?? item.text;
    final dateMatch = RegExp(r'20\d{2}[-./]\d{1,2}[-./]\d{1,2}')
        .firstMatch(dateText);
    final date = dateMatch?.group(0)?.replaceAll('/', '-').replaceAll('.', '-');

    notices.add(
      Notice(
        title: title,
        url: Uri.parse(_jwcNoticeBaseUrl).resolve(href).toString(),
        category: '通知公告',
        date: date,
      ),
    );
  }

  // 教务处列表页本身不严格按日期排（置顶/补录混排），按发布日期
  // 倒序重排后再交给展示与同步。
  return Notice.sortByDateDescStable(notices);
}

int? _extractJwcNoticeTotalPages(String html) {
  final doc = html_parser.parse(html);
  final pagerText = doc.querySelector('.pb_sys_common')?.text ?? '';
  final ratioMatch = RegExp(r'\b\d+\s*/\s*(\d+)\b').firstMatch(pagerText);
  if (ratioMatch != null) {
    return int.tryParse(ratioMatch.group(1) ?? '');
  }

  final lastPageHref = doc.querySelector('.p_last a')?.attributes['href'] ?? '';
  final pageMatch = RegExp(r'[?&]PAGENUM=(\d+)').firstMatch(lastPageHref);
  return int.tryParse(pageMatch?.group(1) ?? '');
}

enum NoticeFetchSource { sync, notificationCenter, aiExport, unspecified }

class NoticeService {
  NoticeService._();
  static final NoticeService instance = NoticeService._();

  final _inFlight = <(NetworkEpoch, int, int), _NoticeFlight>{};
  (NetworkEpoch, int, int)? _pageCount;

  Dio? _noticeDio;

  // ── 原始抓取协议：前台展示与后台同步共用 ────────────────────────────

  /// 抓取一页通知列表。
  ///
  /// 永不抛异常：共享 CAS 资源入口复用 Cookie 并完成站点真实回调。
  /// 会话明确失效归入 authRequired，其余一切异常
  /// 归入 unavailable，保留旧快照的决定权交给调用方。
  Future<NoticeFetchResult> fetchNoticesRaw({
    int page = 1,
    CancelToken? cancelToken,
    DateTime? deadline,
    NoticeFetchSource source = NoticeFetchSource.unspecified,
  }) async {
    if (cancelToken?.isCancelled == true ||
        (deadline != null && !deadline.isAfter(DateTime.now()))) {
      return const NoticeFetchResult.unavailable();
    }
    final epoch = CampusNetworkController.instance.operationEpoch;
    final revision = UnifiedAuthService.instance.sessionRevision;
    final key = (epoch, revision, page);
    final active = _inFlight[key];
    AppLogger.instance.network(
      LogLevel.info,
      '通知公告请求 | source=${source.name} page=$page epoch=${epoch.id} joined=${active != null}',
    );
    final flight = active ?? _NoticeFlight();
    if (active == null) {
      _inFlight[key] = flight;
      final detach = epoch.cancelOnRetirement(flight.token);
      flight.future = epoch
          .run(() => _fetchPage(key, flight.token, null))
          .whenComplete(() {
            detach();
            if (identical(_inFlight[key], flight)) _inFlight.remove(key);
          });
    }
    flight.waiters++;
    Timer? timer;
    final timedOut = Completer<NoticeFetchResult>();
    if (deadline != null) {
      timer = Timer(deadline.difference(DateTime.now()), () {
        timedOut.complete(const NoticeFetchResult.unavailable());
      });
    }
    try {
      return await Future.any([
        flight.future,
        if (cancelToken != null)
          cancelToken.whenCancel.then(
            (_) => const NoticeFetchResult.unavailable(),
          ),
        if (timer != null) timedOut.future,
      ]);
    } finally {
      timer?.cancel();
      if (--flight.waiters == 0 && identical(_inFlight[key], flight)) {
        _inFlight.remove(key);
        flight.token.cancel('No remaining notice waiters');
      }
    }
  }

  Future<NoticeFetchResult> _fetchPage(
    (NetworkEpoch, int, int) key,
    CancelToken? cancelToken,
    DateTime? deadline,
  ) async {
    final (epoch, revision, page) = key;
    if (!epoch.isCurrent) return const NoticeFetchResult.unavailable();
    final result = await fetchJwcHtml(
      _buildNoticePageUrl(page, epoch, revision),
      failureLabel: '通知公告抓取失败: page=$page',
      dio: _noticeDio,
      cancelToken: cancelToken,
      deadline: deadline,
    );
    if (!epoch.isCurrent ||
        revision != UnifiedAuthService.instance.sessionRevision) {
      return const NoticeFetchResult.unavailable();
    }
    return switch (result) {
      JwcHtmlAuthRequired() => const NoticeFetchResult.authRequired(),
      JwcHtmlUnavailable() => const NoticeFetchResult.unavailable(),
      JwcHtmlOk(:final html) => _parseListPage(html, key),
    };
  }

  NoticeFetchResult _parseListPage(String html, (NetworkEpoch, int, int) key) {
    final (epoch, revision, page) = key;
    try {
      final doc = html_parser.parse(html);
      if (doc.querySelector('#ul1') == null) {
        // 回退链路已过滤登录页；列表结构缺失视为改版/异常页，不可信。
        AppLogger.instance.network(LogLevel.warn, '通知公告页面缺少列表结构: page=$page');
        return const NoticeFetchResult.unavailable();
      }

      final notices = parseNoticeListDocument(doc);
      final totalPages = _extractJwcNoticeTotalPages(html);
      if (totalPages != null &&
          (page == 1 ||
              _pageCount?.$1 != epoch ||
              _pageCount?.$2 != revision)) {
        _pageCount = (epoch, revision, totalPages);
      }
      AppLogger.instance.network(
        LogLevel.info,
        '通知公告第 $page 页抓取成功，共 ${notices.length} 条',
      );
      return NoticeFetchResult.ok(notices, totalPages: totalPages);
    } catch (error, stackTrace) {
      AppLogger.instance.network(
        LogLevel.warn,
        '通知公告抓取失败: page=$page',
        error: error,
        stackTrace: stackTrace,
      );
      return const NoticeFetchResult.unavailable();
    }
  }

  String _buildNoticePageUrl(int page, NetworkEpoch epoch, int revision) {
    final queryParameters = <String, String>{
      'urltype': 'tree.TreeTempUrl',
      'wbtreeid': '1046',
    };
    if (page > 1) {
      final cached = _pageCount;
      final totalPages =
          cached != null && cached.$1 == epoch && cached.$2 == revision
          ? cached.$3
          : null;
      if (totalPages != null && totalPages > 0) {
        queryParameters['totalpage'] = '$totalPages';
      }
      queryParameters['PAGENUM'] = '$page';
    }

    return Uri.parse(_jwcNoticeListUrl)
        .replace(queryParameters: queryParameters)
        .toString();
  }

  @visibleForTesting
  void debugSetDio(Dio? dio) {
    _noticeDio = dio;
  }

  @visibleForTesting
  void debugReset() {
    _pageCount = null;
    _inFlight.clear();
    _noticeDio = null;
  }
}

final class _NoticeFlight {
  final token = CancelToken();
  late Future<NoticeFetchResult> future;
  int waiters = 0;
}
