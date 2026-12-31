import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/shuati/shuati_legacy_backup.dart';
import 'package:jxu_campus_hub/core/shuati/shuati_legacy_recovery.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  const summary = ShuatiLegacySummary(
    databasePath: '/data/docs/shuati.db',
    bankCount: 2,
    questionCount: 128,
    recordCount: 56,
  );

  Future<void> pumpHarness(
    WidgetTester tester,
    Future<bool> Function(BuildContext context) run, {
    required void Function(Future<bool> result) onResult,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => onResult(run(context)),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('无旧数据时直接返回 true，不弹窗', (tester) async {
    bool? done;
    await pumpHarness(
      tester,
      (context) => ShuatiLegacyRecovery.confirmIfNeeded(
        context,
        inspect: () async => null,
      ),
      onResult: (f) async => done = await f,
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(done, isTrue);
    expect(find.text('检测到旧版刷题数据'), findsNothing);
  });

  testWidgets('点「直接打开」后记住选择，后续不再弹窗', (tester) async {
    bool? done;
    var inspectCount = 0;
    await pumpHarness(
      tester,
      (context) => ShuatiLegacyRecovery.confirmIfNeeded(
        context,
        inspect: () async {
          inspectCount++;
          return summary;
        },
      ),
      onResult: (f) async => done = await f,
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('检测到旧版刷题数据'), findsOneWidget);
    expect(find.textContaining('128 道题'), findsOneWidget);

    await tester.tap(find.text('直接打开'));
    await tester.pumpAndSettle();
    expect(done, isTrue);
    expect(find.text('检测到旧版刷题数据'), findsNothing);

    // 再次点击直接返回 true，不再弹窗。
    done = null;
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(done, isTrue);
    expect(inspectCount, 1);
  });

  testWidgets('点「导出备份」保存成功后返回 true 并记住已处理', (tester) async {
    bool? done;
    String? savedName;
    String? savedExt;
    Uint8List? savedBytes;

    await pumpHarness(
      tester,
      (context) => ShuatiLegacyRecovery.confirmIfNeeded(
        context,
        inspect: () async => summary,
        exportJson: () async => '{"version":3}',
        saveFile: (fileName, extension, bytes) async {
          savedName = fileName;
          savedExt = extension;
          savedBytes = bytes;
          return '/storage/emulated/0/Download/$fileName';
        },
      ),
      onResult: (f) async => done = await f,
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('导出备份'));
    await tester.pumpAndSettle();

    expect(done, isTrue);
    expect(savedName, endsWith('.json'));
    expect(savedExt, 'json');
    expect(String.fromCharCodes(savedBytes!), '{"version":3}');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('shuati_legacy_backup_handled'), isTrue);
  });

  testWidgets('另存备份被取消时不打开网页也不标记已处理，可重试成功', (tester) async {
    bool? done;
    var cancelNext = true;
    await pumpHarness(
      tester,
      (context) => ShuatiLegacyRecovery.confirmIfNeeded(
        context,
        inspect: () async => summary,
        exportJson: () async => '{"version":3}',
        saveFile: (fileName, extension, bytes) async {
          if (cancelNext) return null;
          return '/storage/emulated/0/Download/$fileName';
        },
      ),
      onResult: (f) async => done = await f,
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('导出备份'));
    await tester.pumpAndSettle();
    expect(done, isFalse);
    expect(find.text('检测到旧版刷题数据'), findsNothing);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('shuati_legacy_backup_handled'), isNull);

    cancelNext = false;
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('导出备份'));
    await tester.pumpAndSettle();
    expect(done, isTrue);
  });
}
