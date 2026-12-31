import 'package:dio/dio.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/auth/academic_web_entry_preparer.dart';
import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/core/network/webview_direct_route.dart';
import 'package:jxu_campus_hub/shared/widgets/academic_evaluation_page.dart';
import 'package:jxu_campus_hub/shared/widgets/webview_page.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_inappwebview.dart';
import '../../helpers/test_setup.dart';

const _evaluationUrl =
    'https://jwzx.zjxu.edu.cn/jwglxt/xspjgl/xspj_cxXspjIndex.html'
    '?gnmkdm=index&layout=default';

class _FakePreparer extends AcademicWebEntryPreparer {
  _FakePreparer(this.results);

  final List<AcademicWebEntryResult> results;
  int calls = 0;

  @override
  Future<AcademicWebEntryResult> prepare({
    bool useWebVpn = false,
    String jsdm = 'xs',
    CancelToken? cancelToken,
    Duration totalBudget = AcademicWebEntryPreparer.defaultTotalBudget,
  }) async {
    final index = calls < results.length ? calls : results.length - 1;
    calls++;
    return results[index];
  }
}

class _FakeProxyBackend implements WebViewProxyBackend {
  @override
  Future<bool> isSupported() async => true;

  @override
  Future<void> setDirect() async {}

  @override
  Future<void> clear() async {}
}

WebViewDirectRoute _fakeRoute() => WebViewDirectRoute(
  backend: _FakeProxyBackend(),
  isDartRouteDirect: () async => false,
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    InAppWebViewPlatform.instance = FakeInAppWebViewPlatform(
      cookieMode: FakeCookieManagerMode.acceptOnly,
      withController: true,
    );
  });

  setUp(() async {
    await resetTestEnvironment();
  });

  testWidgets('展示必填说明并加载学校评教入口', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AcademicEvaluationPage(
          initialUrl: _evaluationUrl,
          initialHeaders: const {'Referer': 'test'},
          preparer: _FakePreparer([
            AcademicWebEntryNeedsEvaluation(
              url: _evaluationUrl,
              headers: const <String, String>{},
            ),
          ]),
          webViewDirectRoute: _fakeRoute(),
        ),
      ),
    );
    await _settle(tester);

    expect(find.byType(WebViewPage), findsOneWidget);
    expect(find.textContaining('学生评教是学校必填项'), findsOneWidget);
    expect(find.textContaining('不是 App 故障'), findsOneWidget);
    expect(find.text('我已完成'), findsOneWidget);
  });

  testWidgets('点击我已完成并刷新确认成功后返回 true', (tester) async {
    final preparer = _FakePreparer([
      AcademicWebEntryReady(
        url: _evaluationUrl,
        headers: const <String, String>{},
      ),
    ]);
    var refreshCalls = 0;
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  result = await Navigator.of(context).push<bool>(
                    MaterialPageRoute<bool>(
                      builder: (_) => AcademicEvaluationPage(
                        initialUrl: _evaluationUrl,
                        preparer: preparer,
                        webViewDirectRoute: _fakeRoute(),
                        refreshAction: () async {
                          refreshCalls++;
                          return true;
                        },
                      ),
                    ),
                  );
                },
                child: const Text('打开评教'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开评教'));
    await _settle(tester);
    expect(find.byType(AcademicEvaluationPage), findsOneWidget);

    await tester.tap(find.text('我已完成'));
    await _settle(tester);

    expect(refreshCalls, 1);
    expect(result, isTrue);
  });

  testWidgets('登录后检测到强制评教时直接进入评教页', (tester) async {
    final auth = ZhengfangAuth.instance;
    auth.debugSetSession(active: true, studentId: 'A');
    auth.markStudentEvaluationRequired(url: _evaluationUrl);
    final preparer = _FakePreparer([
      AcademicWebEntryNeedsEvaluation(
        url: _evaluationUrl,
        headers: const <String, String>{},
      ),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  await openAcademicEvaluationIfRequired(
                    context,
                    preparer: preparer,
                    webViewDirectRoute: _fakeRoute(),
                  );
                },
                child: const Text('登录完成'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('登录完成'));
    await _settle(tester);

    expect(preparer.calls, 1);
    expect(find.byType(AcademicEvaluationPage), findsOneWidget);
    expect(find.textContaining('学生评教是学校必填项'), findsOneWidget);
  });

  testWidgets('刷新确认失败时留在评教页并提示', (tester) async {
    final preparer = _FakePreparer([
      AcademicWebEntryNeedsEvaluation(
        url: _evaluationUrl,
        headers: const <String, String>{},
      ),
    ]);
    var refreshCalls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: AcademicEvaluationPage(
          initialUrl: _evaluationUrl,
          preparer: preparer,
          webViewDirectRoute: _fakeRoute(),
          refreshAction: () async {
            refreshCalls++;
            return false;
          },
        ),
      ),
    );
    await _settle(tester);

    await tester.tap(find.text('我已完成'));
    await _settle(tester);

    expect(refreshCalls, 1);
    expect(find.byType(AcademicEvaluationPage), findsOneWidget);
    expect(find.byType(WebViewPage), findsOneWidget);
  });
}
