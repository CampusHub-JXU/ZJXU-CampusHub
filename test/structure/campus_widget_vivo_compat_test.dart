import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// vivo / iQOO OriginOS 原子组件兼容的结构性回归断言。
///
/// 只读取 manifest / Kotlin 源码文本，锁住 vivo 官方规范要求的三项契约：
/// 1. 三个组件 receiver 均声明 vivo_widget / vivoWidgetVersion /
///    vivo.widget.description 元数据，并按 vivo 示例导出；
/// 2. 声明 JUMP_ORIGIN 权限，端内添加时优先跳转原子组件库详情页；
/// 3. Android 12+ 一键添加回调 PendingIntent 必须是可变的（vivo 官方要求）。
///
/// 真正的 OriginOS 放置效果仍需 vivo / iQOO 真机验收。
void main() {
  const manifestPath = 'android/app/src/main/AndroidManifest.xml';
  const pinSupportPath =
      'android/app/src/main/kotlin/edu/zjxu/jxucampushub/platform/PinRequestSupport.kt';
  const handlerPath =
      'android/app/src/main/kotlin/edu/zjxu/jxucampushub/platform/widget/WidgetChannelHandler.kt';

  String read(String path) {
    final file = File(path);
    expect(file.existsSync(), isTrue, reason: 'Missing $path');
    return file.readAsStringSync();
  }

  String receiverBlock(String manifest, String provider) {
    final pattern = RegExp(
      '<receiver\\s+android:name="${RegExp.escape(provider)}"[\\s\\S]*?</receiver>',
    );
    final match = pattern.firstMatch(manifest);
    expect(match, isNotNull, reason: 'receiver $provider not declared');
    return match!.group(0)!;
  }

  test('三个组件 receiver 都带 vivo 原子组件元数据并导出', () {
    final manifest = read(manifestPath);
    expect(
      manifest,
      contains('com.bbk.launcher2.permission.JUMP_ORIGIN'),
      reason: 'vivo 原子组件库详情页跳转必须声明 JUMP_ORIGIN 权限',
    );

    for (final (provider, description) in const [
      (
        '.widget.CampusWidgetSmallProvider',
        '@string/campus_widget_small_description',
      ),
      (
        '.widget.CampusWidgetProvider',
        '@string/campus_widget_medium_description',
      ),
      (
        '.widget.CampusWidgetLargeProvider',
        '@string/campus_widget_large_description',
      ),
    ]) {
      final receiver = receiverBlock(manifest, provider);
      expect(receiver, contains('android:exported="true"'));
      expect(receiver, contains('android:name="vivo_widget"'));
      expect(receiver, contains('android:value="true"'));
      expect(receiver, contains('android:name="vivoWidgetVersion"'));
      expect(receiver, contains('android:value="1"'));
      expect(receiver, contains('android:name="vivo.widget.description"'));
      expect(receiver, contains(description));
    }
  });

  test('vivo / iQOO 优先跳转原子组件库详情页', () {
    final support = read(pinSupportPath);
    expect(support, contains('VivoOriginWidgets'));
    expect(support, contains('"vivo"'));
    expect(support, contains('"com.bbk.launcher2"'));
    expect(support, contains('"origin"'));
    expect(support, contains('"classname"'));
    expect(support, contains('"comType"'));
    expect(support, contains('"locType"'));

    final handler = read(handlerPath);
    expect(
      handler,
      contains(
        'VivoOriginWidgets.openWidgetLibrary(activity, kind.providerClass.name)',
      ),
    );
    expect(handler, contains('PinRequestResult.PICKER_OPENED'));
  });

  test('Android 12+ 一键添加回调 PendingIntent 使用 FLAG_MUTABLE', () {
    final handler = read(handlerPath);
    expect(handler, contains('PendingIntent.FLAG_MUTABLE'));
    expect(handler, isNot(contains('PendingIntent.FLAG_IMMUTABLE')));
    expect(
      handler,
      contains('PendingIntent.FLAG_UPDATE_CURRENT or mutability'),
    );
  });
}
