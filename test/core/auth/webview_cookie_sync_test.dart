import 'dart:io' as io;

import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/auth/webview_cookie_bridge.dart';
import 'package:jxu_campus_hub/core/auth/webview_cookie_sync.dart';

import '../../helpers/fake_inappwebview.dart';

class _RecordingFlushBackend implements WebViewCookieFlushBackend {
  WebViewCookieFlushResult result = WebViewCookieFlushResult.flushed;
  final List<List<String>> calls = [];

  @override
  Future<WebViewCookieFlushResult> flush({
    List<String> probeUrls = const [],
  }) async {
    calls.add(List<String>.from(probeUrls));
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeInAppWebViewPlatform fakePlatform;
  late FakeInMemoryCookieManager memoryManager;
  late _RecordingFlushBackend flushBackend;

  setUpAll(() {
    fakePlatform = FakeInAppWebViewPlatform(
      cookieMode: FakeCookieManagerMode.inMemory,
    );
    InAppWebViewPlatform.instance = fakePlatform;
    memoryManager =
        CookieManager.instance().platform as FakeInMemoryCookieManager;
  });

  setUp(() {
    memoryManager.reset();
    flushBackend = _RecordingFlushBackend();
    WebViewCookieBridge.instance.debugBackendOverride = flushBackend;
  });

  tearDown(() {
    WebViewCookieBridge.instance.debugReset();
  });

  group('WebViewCookieSync', () {
    test(
      'preserves host-only vs domain-scoped cookies and cookie attributes',
      () async {
        final jar = CookieJar();
        final uri = Uri.parse('https://jwzx.zjxu.edu.cn/jwglxt/xtgl/');
        final futureExpiry = DateTime.now().toUtc().add(
          const Duration(hours: 2),
        );

        final hostOnly = io.Cookie('JSESSIONID', 'host-token')
          ..path = '/jwglxt'
          ..httpOnly = true
          ..secure = true;
        final domainScoped = io.Cookie('CASTGC', 'tgt-token')
          ..domain = '.zjxu.edu.cn'
          ..path = '/'
          ..maxAge = 3600
          ..expires = futureExpiry
          ..httpOnly = true
          ..secure = true;

        await jar.saveFromResponse(uri, [hostOnly, domainScoped]);

        final cookieManager = CookieManager.instance();
        await WebViewCookieSync.syncFromJar(
          cookieManager: cookieManager,
          cookieJar: jar,
          uris: [uri],
          strict: true,
          allowParentDomainCleanup: false,
        );

        final records = memoryManager.storedRecords;
        expect(records, hasLength(2));

        final jsRecord = records.firstWhere(
          (r) => r.cookie.name == 'JSESSIONID',
        );
        expect(jsRecord.cookie.value, 'host-token');
        expect(jsRecord.cookie.domain, isNull);
        expect(jsRecord.cookie.path, '/jwglxt');
        expect(jsRecord.cookie.isHttpOnly, isTrue);
        expect(jsRecord.cookie.isSecure, isTrue);

        final tgtRecord = records.firstWhere((r) => r.cookie.name == 'CASTGC');
        expect(tgtRecord.cookie.value, 'tgt-token');
        expect(tgtRecord.cookie.domain, '.zjxu.edu.cn');
        expect(tgtRecord.cookie.path, '/');
        expect(tgtRecord.maxAge, 3600);
        expect(tgtRecord.cookie.expiresDate, isNotNull);

        expect(flushBackend.calls, hasLength(1));
        expect(
          flushBackend.calls.single,
          contains('https://jwzx.zjxu.edu.cn/jwglxt/xtgl/'),
        );
      },
    );

    test(
      'deletes stale cookies absent from jar while preserving unrelated hosts',
      () async {
        final jar = CookieJar();
        final uri = Uri.parse('https://jwzx.zjxu.edu.cn/jwglxt/');
        final unrelatedUri = Uri.parse('https://opac.zjxu.edu.cn/');
        final cookieManager = CookieManager.instance();

        await cookieManager.setCookie(
          url: WebUri('https://jwzx.zjxu.edu.cn/jwglxt/'),
          name: 'STALE_JSESSIONID',
          value: 'old-value',
          path: '/jwglxt',
        );
        await cookieManager.setCookie(
          url: WebUri('https://opac.zjxu.edu.cn/'),
          name: 'OPAC_SESSION',
          value: 'keep-me',
          path: '/',
        );

        await jar.saveFromResponse(uri, [
          io.Cookie('NEW_SESSION', 'fresh-value')..path = '/jwglxt',
        ]);

        await WebViewCookieSync.syncFromJar(
          cookieManager: cookieManager,
          cookieJar: jar,
          uris: [uri],
          strict: true,
        );

        final academicCookies = await cookieManager.getCookies(
          url: WebUri('https://jwzx.zjxu.edu.cn/jwglxt/'),
        );
        expect(academicCookies.map((c) => c.name), ['NEW_SESSION']);

        final unrelatedCookies = await cookieManager.getCookies(
          url: WebUri(unrelatedUri.toString()),
        );
        expect(unrelatedCookies.map((c) => c.name), ['OPAC_SESSION']);
      },
    );

    test(
      'skips expired and empty-value cookies without calling setCookie',
      () async {
        final jar = CookieJar();
        final uri = Uri.parse('https://jwzx.zjxu.edu.cn/');
        final cookieManager = CookieManager.instance();

        await cookieManager.setCookie(
          url: WebUri(uri.toString()),
          name: 'EXPIRED_TOKEN',
          value: 'old',
          path: '/',
        );

        await jar.saveFromResponse(uri, [
          io.Cookie('ACTIVE', 'ok')..path = '/',
          io.Cookie('EXPIRED_TOKEN', 'gone')
            ..path = '/'
            ..maxAge = 0,
          io.Cookie('EMPTY_TOKEN', '')..path = '/',
        ]);

        memoryManager.operations.clear();
        await WebViewCookieSync.syncFromJar(
          cookieManager: cookieManager,
          cookieJar: jar,
          uris: [uri],
          verify: true,
        );

        expect(
          memoryManager.operations.any(
            (op) => op.startsWith('set:EMPTY_TOKEN'),
          ),
          isFalse,
        );
        expect(
          memoryManager.operations.any(
            (op) => op.startsWith('set:EXPIRED_TOKEN'),
          ),
          isFalse,
        );

        final synced = await cookieManager.getCookies(
          url: WebUri(uri.toString()),
        );
        expect(synced.map((c) => c.name), ['ACTIVE']);
      },
    );

    test('strict/verify mode fails closed when native flush fails', () async {
      final jar = CookieJar();
      final uri = Uri.parse('https://jwzx.zjxu.edu.cn/');
      await jar.saveFromResponse(uri, [io.Cookie('JSESSIONID', 'v1')]);
      flushBackend.result = WebViewCookieFlushResult.failed;

      await expectLater(
        () => WebViewCookieSync.syncFromJar(
          cookieManager: CookieManager.instance(),
          cookieJar: jar,
          uris: [uri],
          strict: true,
        ),
        throwsA(isA<WebViewCookieSyncException>()),
      );
    });
  });

  group('WebViewCookieBridge MethodChannel', () {
    const channel = MethodChannel(
      MethodChannelWebViewCookieFlushBackend.channelName,
    );

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    });

    test('maps true/false/MissingPluginException/PlatformException', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      const backend = MethodChannelWebViewCookieFlushBackend();

      // MissingPluginException -> unavailable
      expect(
        await backend.flush(probeUrls: const ['https://jwzx.zjxu.edu.cn/']),
        WebViewCookieFlushResult.unavailable,
      );

      // true -> flushed
      MethodCall? recorded;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            recorded = call;
            return true;
          });
      expect(
        await backend.flush(probeUrls: const ['https://jwzx.zjxu.edu.cn/']),
        WebViewCookieFlushResult.flushed,
      );
      expect(recorded?.method, 'flush');
      expect(recorded?.arguments, {
        'urls': ['https://jwzx.zjxu.edu.cn/'],
      });

      // false -> failed
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async => false);
      expect(await backend.flush(), WebViewCookieFlushResult.failed);

      // PlatformException -> failed
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (_) async => throw PlatformException(code: 'cookie_flush_failed'),
          );
      expect(await backend.flush(), WebViewCookieFlushResult.failed);
    });
  });
}
