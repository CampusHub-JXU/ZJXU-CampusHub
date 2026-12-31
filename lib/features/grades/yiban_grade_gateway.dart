import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../core/auth/auth_session_persistence.dart';
import '../../core/auth/cas_auth_broker.dart';
import '../../core/auth/credential_store.dart';
import '../../core/auth/login_page_detection.dart';
import '../../core/auth/protected_web_entry_preparer.dart';
import '../../core/auth/unified_auth.dart';
import '../../core/logging/app_logger.dart';
import '../../core/network/campus_network_controller.dart';
import '../../core/network/network_epoch.dart';
import '../../core/network/webvpn_routes.dart';
import 'yiban_grades_model.dart';
import 'yiban_grades_parser.dart';

enum YibanGradeLoadOutcome { ready, intermediate, authFailure, errorPage }

final class _YibanSession {
  _YibanSession(this.key, this.epoch);

  final (String?, int, int) key;
  final NetworkEpoch epoch;
  late final Future<InAppWebViewController> ready;
  Future<YibanGradesSnapshot>? fetch;
  Future<void>? launch;
  HeadlessInAppWebView? webview;
  String? proxyBase;
  void Function()? unsubscribe;
}

/// 易班「我的成绩」（FineReport 决策报表）取数网关。
///
/// 页面地址为 `mobilehall.zjxu.edu.cn/webroot/decision/view/report?op=h5&viewlet=
/// xxkj%252Fmobile%252Fgrcj.cpt`。与校园卡账单网关相同，页面在同源 Headless
/// WebView 中完成 CAS / WebVPN 会话与 FineReport 授权，Dart 在页面上下文通过
/// FineReport 的 `parameters_d` + `page_content` 接口按学年学期读取成绩单。
///
/// 为什么分两次调用：`parameters_d` 提交筛选条件（XN 学年 / XQM 学期），随后
/// `page_content` 返回该学期渲染后的单元格 JSON；页面 DOM 会虚拟化/滚动加载，
/// 直接抓正文拿不到完整成绩单。接口必须携带 `Authorization: Bearer <fine_auth_token>`
/// 与请求头 `sessionID`，否则返回 `12400007 会话失效` 或 Empty CID。
class YibanGradeGateway {
  YibanGradeGateway._();

  static final YibanGradeGateway instance = YibanGradeGateway._();

  static const reportPageUrl =
      'https://mobilehall.zjxu.edu.cn/webroot/decision/view/report'
      '?op=h5&viewlet=xxkj%252Fmobile%252Fgrcj.cpt';

  static const _originTimeout = Duration(seconds: 60);
  static const _rpcTimeout = Duration(seconds: 45);

  _YibanSession? _session;

  Future<(String?, int, int)> _captureSessionKey({
    String? expectedAccount,
    int? expectedRevision,
    int? expectedDurableEpoch,
  }) async {
    final auth = UnifiedAuthService.instance;
    final account = expectedAccount ?? auth.currentAccount;
    final revision = expectedRevision ?? auth.sessionRevision;
    final durableEpoch =
        expectedDurableEpoch ??
        (account == null
            ? 0
            : await AuthSessionPersistence.instance.readEpoch(
                CredentialSessionDomain.unified,
              ));
    return (account, revision, durableEpoch);
  }

  @visibleForTesting
  Future<String> Function()? debugUrlPreparer;

  @visibleForTesting
  Future<InAppWebViewController> debugReadyController() async {
    final session = await _getSession();
    final controller = await session.ready;
    _checkSession(session);
    return controller;
  }

  @visibleForTesting
  void debugReset() {
    unawaited(invalidate());
    debugUrlPreparer = null;
  }

  Future<YibanGradesSnapshot> fetch(List<YibanTermRef> terms) async {
    final session = await _getSession();
    _checkSession(session);
    final active = session.fetch;
    if (active != null) return active;
    final task = session.epoch.run(() => _fetchOwned(session, terms));
    session.fetch = task;
    try {
      return await task;
    } on YibanGradeAuthException {
      await _disposeOwned(session);
      rethrow;
    } finally {
      if (identical(session.fetch, task)) session.fetch = null;
    }
  }

  Future<YibanGradesSnapshot> _fetchOwned(
    _YibanSession session,
    List<YibanTermRef> terms,
  ) async {
    final controller = await session.ready;
    _checkSession(session);
    final base = session.proxyBase;
    if (base == null) throw const YibanGradeException('易班成绩页面地址不可用');
    final snapshot = await _evaluateFetch(session, controller, base, terms);
    _checkSession(session);
    return snapshot;
  }

  Future<YibanGradesSnapshot> _evaluateFetch(
    _YibanSession session,
    InAppWebViewController controller,
    String base,
    List<YibanTermRef> terms,
  ) async {
    await controller.evaluateJavascript(source: _script(base, terms));
    final deadline = DateTime.now().add(_rpcTimeout);
    while (true) {
      if (DateTime.now().isAfter(deadline)) {
        throw const YibanGradeException('易班成绩加载超时，请稍后重试');
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));
      _checkSession(session);
      Object? raw;
      try {
        raw = await controller
            .evaluateJavascript(source: "window.__jxuYibanRpc || ''")
            .timeout(const Duration(seconds: 8));
      } catch (_) {
        continue;
      }
      _checkSession(session);
      final payload = _unwrap(raw);
      if (payload.isEmpty) continue;
      final decoded = jsonDecode(payload);
      if (decoded is! Map<String, dynamic>) {
        throw const YibanGradeException('易班成绩数据格式异常');
      }
      final error = decoded['err'];
      if (error != null) {
        final code = error.toString();
        if (code == 'YIBAN_AUTH_REQUIRED') {
          throw const YibanGradeAuthException('请先在服务大厅「我的成绩」完成易班授权');
        }
        throw YibanGradeException('易班成绩加载失败：$code');
      }
      return _parseTerms(decoded['terms']);
    }
  }

  static YibanGradesSnapshot _parseTerms(Object? rawTerms) {
    if (rawTerms is! List) {
      throw const YibanGradeException('易班成绩数据格式异常');
    }
    final terms = <String, YibanTermGrades>{};
    for (final rawTerm in rawTerms) {
      if (rawTerm is! Map) continue;
      final year = YibanTermRef.normalizeAcademicYear(
        rawTerm['xn']?.toString() ?? '',
      );
      final semester = rawTerm['xqm']?.toString().trim() ?? '';
      if (year.isEmpty || semester.isEmpty) continue;
      final rows = rawTerm['rows'];
      if (rows is! List) continue;
      final ref = YibanTermRef(academicYear: year, semester: semester);
      final parsed = YibanGradesParser.parseTerm(ref: ref, rows: rows);
      terms[ref.key] = parsed;
    }
    return YibanGradesSnapshot(terms: Map.unmodifiable(terms));
  }

  static String _unwrap(Object? raw) {
    if (raw == null) return '';
    if (raw is Map) return jsonEncode(raw);
    var text = raw.toString().trim();
    for (var i = 0; i < 3; i++) {
      if (!text.startsWith('"') || text.length < 2) break;
      try {
        final decoded = jsonDecode(text);
        if (decoded is String) {
          text = decoded.trim();
        } else {
          return jsonEncode(decoded);
        }
      } catch (_) {
        return '';
      }
    }
    return text;
  }

  bool _owns(_YibanSession session) =>
      identical(_session, session) &&
      session.epoch.isCurrent &&
      _identityMatches(session.key);

  bool _identityMatches((String?, int, int) key) {
    final auth = UnifiedAuthService.instance;
    return auth.currentAccount == key.$1 && auth.sessionRevision == key.$2;
  }

  void _checkSession(_YibanSession session) {
    session.epoch.check();
    if (!_owns(session)) {
      throw const YibanGradeAuthException('统一认证会话已变更，请重新登录');
    }
  }

  Future<_YibanSession> _getSession({
    String? expectedAccount,
    int? expectedRevision,
    int? expectedDurableEpoch,
  }) async {
    final epoch = NetworkEpoch.scoped ?? CampusNetworkController.instance.epoch;
    final key = await _captureSessionKey(
      expectedAccount: expectedAccount,
      expectedRevision: expectedRevision,
      expectedDurableEpoch: expectedDurableEpoch,
    );
    epoch.check();
    if (!_identityMatches(key)) {
      throw const YibanGradeAuthException('统一认证会话已变更，请重新登录');
    }
    final existing = _session;
    if (existing != null && existing.key == key && existing.epoch == epoch) {
      return existing;
    }
    if (existing != null) unawaited(_disposeOwned(existing));
    final session = _YibanSession(key, epoch);
    _session = session;
    session.unsubscribe = epoch.onRetirement(
      (_) => unawaited(_disposeOwned(session)),
    );
    session.ready = epoch.run(() async {
      try {
        return await _start(session);
      } catch (_) {
        await _disposeOwned(session);
        rethrow;
      }
    });
    return session;
  }

  static final _webVpnReportPathPattern = RegExp(
    '^/https?(?:-\\d+)?/${WebVpnRoutes.hostPrefixes['mobilehall.zjxu.edu.cn']!}/{1,2}webroot/decision/view/report(?:/|\$)',
    caseSensitive: false,
  );

  @visibleForTesting
  static YibanGradeLoadOutcome classifyLoadedUrl(String? rawUrl) {
    final trimmed = rawUrl?.trim() ?? '';
    if (trimmed.isEmpty || trimmed == 'about:blank') {
      return YibanGradeLoadOutcome.intermediate;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return YibanGradeLoadOutcome.errorPage;

    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    final path = uri.path.toLowerCase();

    if ((scheme == 'https' || scheme == 'http') &&
        host == 'mobilehall.zjxu.edu.cn' &&
        (path == '/webroot/decision/view/report' ||
            path.startsWith('/webroot/decision/view/report/'))) {
      return YibanGradeLoadOutcome.ready;
    }
    if (scheme == 'https' &&
        host == WebVpnRoutes.host &&
        !uri.hasPort &&
        uri.userInfo.isEmpty &&
        _webVpnReportPathPattern.hasMatch(uri.path)) {
      return YibanGradeLoadOutcome.ready;
    }

    if (isCasLoginUrl(trimmed) ||
        isWebVpnGatewayLoginUrl(trimmed) ||
        isWebVpnPortalUrl(trimmed) ||
        path.contains('/webroot/decision/login')) {
      return YibanGradeLoadOutcome.authFailure;
    }

    final ticket = uri.queryParameters['ticket'] ?? '';
    if (ticket.startsWith('ST-')) {
      return YibanGradeLoadOutcome.intermediate;
    }
    if (host == 'newca.zjxu.edu.cn' &&
        (path.startsWith('/casclient/') ||
            path.startsWith('/cas/') ||
            path.startsWith('/oauth/') ||
            path.startsWith('/oauth2/'))) {
      return YibanGradeLoadOutcome.intermediate;
    }
    if (host == 'mobilehall.zjxu.edu.cn' &&
        (path.contains('/casclient/') ||
            path.endsWith('/ssologin.html') ||
            path.contains('/ssologin') ||
            path.contains('/oauth/'))) {
      return YibanGradeLoadOutcome.intermediate;
    }
    if (host == WebVpnRoutes.host &&
        (path.contains('/casclient/') ||
            path.contains('/ssologin') ||
            path.contains('/wengine-vpn/') ||
            path.contains('/cas/') ||
            path.contains('/oauth/') ||
            path.contains('/oauth2/'))) {
      return YibanGradeLoadOutcome.intermediate;
    }

    return YibanGradeLoadOutcome.errorPage;
  }

  Future<String> _prepareReportPage() => ProtectedWebEntryPreparer.prepare(
    targetUrl: reportPageUrl,
    serviceUrl: CasService.campusCardStatus.serviceUrl,
    gatewayTimeoutMessage: '易班成绩服务暂时无法连接',
    authTimeoutMessage: '统一认证暂时无法连接',
  );

  Future<InAppWebViewController> _start(_YibanSession session) async {
    final String url;
    try {
      url = await (debugUrlPreparer ?? _prepareReportPage)();
    } on CasAuthExpiredException {
      throw const YibanGradeAuthException();
    } on TimeoutException {
      throw const YibanGradeException('易班成绩服务暂时无法连接，请稍后重试');
    }
    _checkSession(session);
    final index = url.indexOf('/webroot/decision');
    session.proxyBase = index <= 0 ? null : url.substring(0, index);
    AppLogger.instance.network(LogLevel.info, '易班成绩：加载移动大厅成绩报表');

    final ready = Completer<void>();
    final webview = HeadlessInAppWebView(
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        domStorageEnabled: true,
        mixedContentMode: MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
        thirdPartyCookiesEnabled: true,
        transparentBackground: true,
      ),
      onLoadStop: (controller, uri) async {
        if (!_owns(session) || ready.isCompleted) return;
        final reported = uri?.toString().trim() ?? '';
        var loadedUrl = reported;
        if (loadedUrl.isEmpty) {
          try {
            loadedUrl = (await controller.getUrl())?.toString().trim() ?? '';
          } catch (_) {}
        }
        if (!_owns(session) || ready.isCompleted) return;
        final outcome = classifyLoadedUrl(loadedUrl);
        switch (outcome) {
          case YibanGradeLoadOutcome.ready:
            final reportIdx = loadedUrl.indexOf('/webroot/decision');
            if (reportIdx > 0) {
              session.proxyBase = loadedUrl.substring(0, reportIdx);
            }
            if (!ready.isCompleted) ready.complete();
          case YibanGradeLoadOutcome.intermediate:
            AppLogger.instance.network(LogLevel.debug, '易班成绩：等待中间跳转完成');
          case YibanGradeLoadOutcome.authFailure:
            AppLogger.instance.network(LogLevel.warn, '易班成绩：页面落入登录页，认证会话未就绪');
            if (!ready.isCompleted) {
              ready.completeError(const YibanGradeAuthException());
            }
          case YibanGradeLoadOutcome.errorPage:
            AppLogger.instance.network(LogLevel.warn, '易班成绩：页面未到达目标成绩地址');
            if (!ready.isCompleted) {
              ready.completeError(
                const YibanGradeException('易班成绩页面未正常打开，请稍后重试'),
              );
            }
        }
      },
      onReceivedError: (controller, request, error) {
        if (!_owns(session) || ready.isCompleted) return;
        if (request.isForMainFrame != true) return;
        ready.completeError(const YibanGradeException('易班成绩页面加载失败，请稍后重试'));
      },
      onReceivedHttpError: (controller, request, errorResponse) {
        if (!_owns(session) || ready.isCompleted) return;
        if (request.isForMainFrame != true) return;
        final status = errorResponse.statusCode ?? 0;
        if (status == 401 || status == 403) {
          ready.completeError(const YibanGradeAuthException());
        } else if (status >= 400) {
          ready.completeError(YibanGradeException('易班成绩页面加载失败（HTTP $status）'));
        }
      },
    );
    session.webview = webview;
    try {
      await (session.launch = webview.run());
    } catch (_) {
      _checkSession(session);
      throw const YibanGradeException('易班成绩页面启动失败，请重试');
    }
    _checkSession(session);
    final controller = webview.webViewController;
    if (controller == null) {
      throw const YibanGradeException('易班成绩页面启动失败，请重试');
    }
    final unsubscribe = session.epoch.onRetirement((change) {
      if (!ready.isCompleted) ready.completeError(change);
    });
    try {
      await Future.wait<void>([
        ready.future.timeout(_originTimeout),
        controller.loadUrl(urlRequest: URLRequest(url: WebUri(url))),
      ], eagerError: true);
    } on TimeoutException {
      throw const YibanGradeException('易班成绩页面加载超时，请稍后重试');
    } finally {
      unsubscribe();
    }
    _checkSession(session);
    AppLogger.instance.network(LogLevel.info, '易班成绩：页面就绪');
    return controller;
  }

  Future<void> _disposeOwned(_YibanSession session) async {
    if (!identical(_session, session)) return;
    _session = null;
    session.unsubscribe?.call();
    try {
      await session.launch;
    } catch (_) {}
    try {
      await session.webview?.dispose();
    } catch (_) {}
  }

  Future<void> invalidate() async {
    final session = _session;
    if (session != null) await _disposeOwned(session);
  }

  /// 准备可在可见 WebView 中直接打开的「我的成绩」地址。
  ///
  /// 用于首次易班授权：不经过服务大厅首页，直接落到目标报表页；CAS/WebVPN
  /// 路由与 WebView cookie 同步逻辑和后台取数完全复用。
  Future<String> prepareAuthorizationUrl() async {
    try {
      return await _prepareReportPage();
    } on CasAuthExpiredException {
      throw const YibanGradeAuthException();
    } on TimeoutException {
      throw const YibanGradeException('易班成绩服务暂时无法连接，请稍后重试');
    }
  }

  static String _script(String base, List<YibanTermRef> terms) {
    final config = jsonEncode({
      'base': base,
      'terms': [
        for (final term in terms)
          {'xn': term.academicYear, 'xqm': term.semester},
      ],
    });
    return '''
(function(){
  window.__jxuYibanRpc = '';
  var cfg = $config;
  function sleep(ms){
    return new Promise(function(resolve){ setTimeout(resolve, ms); });
  }
  function readCookie(name){
    var parts = (document.cookie || '').split(';');
    for (var i = 0; i < parts.length; i++) {
      var part = parts[i].trim();
      if (part.indexOf(name + '=') === 0) return part.substring(name.length + 1);
    }
    return '';
  }
  function readSid(){
    try {
      if (window.FR && FR.SessionMgr) {
        var direct = FR.SessionMgr.sessionID;
        if (direct) return String(direct);
        if (typeof FR.SessionMgr.getSessionID === 'function') {
          var got = FR.SessionMgr.getSessionID();
          if (got) return String(got);
        }
        if (typeof FR.SessionMgr.get === 'function') {
          var viaGet = FR.SessionMgr.get();
          if (viaGet) return String(viaGet);
        }
      }
    } catch (_) {}
    try {
      var html = document.documentElement.innerHTML || '';
      var anchor = html.indexOf('get sessionID()');
      if (anchor >= 0) {
        var tail = html.substring(anchor, anchor + 140);
        var quote = tail.indexOf("'");
        if (quote >= 0) {
          var end = tail.indexOf("'", quote + 1);
          if (end > quote + 1) return tail.substring(quote + 1, end);
        }
      }
    } catch (_) {}
    try {
      var entries = performance.getEntriesByType('resource') || [];
      for (var i = entries.length - 1; i >= 0; i--) {
        var name = entries[i].name || '';
        var idx = name.indexOf('sessionID=');
        if (idx >= 0) {
          var value = name.substring(idx + 10).split('&')[0];
          if (value.length >= 8) return value;
        }
      }
    } catch (_) {}
    return '';
  }
  function cellText(cell){
    if (!cell) return '';
    var value = cell.text;
    if (value === undefined && cell.value && typeof cell.value === 'object' && cell.value.text !== undefined) {
      value = cell.value.text;
    }
    return value === undefined || value === null ? '' : String(value).replace(/\\s+/g, ' ').trim();
  }
  function slimRows(json){
    var rows = [];
    var detail = (json && json.pageContent && json.pageContent.detail) || [];
    for (var d = 0; d < detail.length; d++) {
      var rawRows = (detail[d] && detail[d].cellData && detail[d].cellData.rows) || [];
      for (var r = 0; r < rawRows.length; r++) {
        var rawCells = (rawRows[r] && rawRows[r].cells) || [];
        var cells = [];
        for (var c = 0; c < rawCells.length; c++) {
          var text = cellText(rawCells[c]);
          if (text) cells.push({col: rawCells[c].col, text: text});
        }
        if (cells.length) rows.push({cells: cells});
      }
    }
    return rows;
  }
  function headers(withContentType){
    var sid = readSid();
    var token = readCookie('fine_auth_token');
    var h = {
      'Accept': 'application/json, text/plain, */*',
      'terminal': 'H5',
      'clientType': 'mobile/h5_5.0',
      '__device__': 'unknown',
      'deviceType': 'unknown',
      'Cache-Control': 'no-cache',
      'sessionID': sid
    };
    if (token) h['Authorization'] = 'Bearer ' + token;
    if (withContentType) h['Content-Type'] = 'application/x-www-form-urlencoded';
    return h;
  }
  async function waitReady(){
    for (var i = 0; i < 80; i++) {
      var body = (document.body && document.body.innerText) || '';
      if (body.indexOf('用户授权') >= 0 && body.indexOf('成绩单') < 0) {
        throw new Error('YIBAN_AUTH_REQUIRED');
      }
      if (readSid() && readCookie('fine_auth_token') && (body.indexOf('成绩单') >= 0 || body.indexOf('总课程数') >= 0)) return;
      await sleep(250);
    }
    throw new Error('易班成绩页面加载超时');
  }
  async function fetchTerm(term){
    var sid = readSid();
    var params = JSON.stringify({XN: term.xn, XQM: term.xqm, SEARCH: '查询', default_formcancel: '取消'});
    var body = '__parameters__=' + encodeURIComponent(encodeURIComponent(params));
    var pr = await fetch(cfg.base + '/webroot/decision/view/report?op=fr_dialog&cmd=parameters_d', {
      method: 'POST',
      credentials: 'include',
      headers: headers(true),
      body: body
    });
    if (!pr.ok) throw new Error('筛选请求异常 HTTP ' + pr.status);
    var gr = await fetch(cfg.base + '/webroot/decision/view/report?toVanCharts=true&dynamicHyperlink=true&op=page_content&cmd=json&sessionID=' + encodeURIComponent(sid) + '&features_accept=progress-bar-cell-json&fine_api_v_json=3&pn=1&__fr_locale__=zh_CN', {
      credentials: 'include',
      headers: headers(false)
    });
    if (!gr.ok) throw new Error('成绩数据请求异常 HTTP ' + gr.status);
    var raw = await gr.text();
    var json;
    try { json = JSON.parse(raw); } catch (_) { throw new Error('成绩数据格式异常'); }
    if (json && json.errorCode) throw new Error(json.errorMsg || String(json.errorCode));
    return {xn: term.xn, xqm: term.xqm, rows: slimRows(json)};
  }
  (async function(){
    try {
      await waitReady();
      var out = [];
      for (var i = 0; i < cfg.terms.length; i++) {
        out.push(await fetchTerm(cfg.terms[i]));
      }
      window.__jxuYibanRpc = JSON.stringify({terms: out});
    } catch (e) {
      var msg = String((e && e.message) || e || 'unknown');
      if (msg === 'YIBAN_AUTH_REQUIRED') {
        window.__jxuYibanRpc = JSON.stringify({err: 'YIBAN_AUTH_REQUIRED', message: msg});
      } else {
        window.__jxuYibanRpc = JSON.stringify({err: msg});
      }
    }
  })();
})();
''';
  }
}

class YibanGradeAuthException extends YibanGradeException {
  const YibanGradeAuthException([super.message = '登录已失效，请重新登录统一认证']);
}

class YibanGradeException implements Exception {
  const YibanGradeException(this.message);

  final String message;

  @override
  String toString() => message;
}
