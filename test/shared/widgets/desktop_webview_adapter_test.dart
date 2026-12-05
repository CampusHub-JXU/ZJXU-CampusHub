import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/shared/widgets/desktop_webview_adapter.dart';

void main() {
  group('buildDesktopWebViewAdapterScript', () {
    test('mobileAdapted mode installs mobile viewport, Layui drawer, and iframe hooks', () {
      final script = buildDesktopWebViewAdapterScript(
        mode: DesktopWebViewLayoutMode.mobileAdapted,
      );

      expect(
        script,
        contains('window.__jxucApplyDesktopAdapter("mobileAdapted")'),
      );
      expect(
        script,
        contains(
          'width=device-width, initial-scale=1.0, maximum-scale=3.0, user-scalable=yes',
        ),
      );
      expect(script, contains('__mainContentIFrame'));
      expect(script, contains('#__topMenu'));
      expect(script, contains('#__leftMenu'));
      expect(script, contains('.layui-side'));
      expect(script, contains('.layui-body'));
      expect(script, contains('.layui-layer'));
      expect(script, contains('#jxuc-menu-toggle'));
      expect(script, contains('#jxuc-drawer-backdrop'));
      expect(script, contains('iframe.addEventListener(\'load\''));
      expect(script, contains('MutationObserver'));
    });

    test('desktopOverview mode restores fixed desktop overview viewport', () {
      final script = buildDesktopWebViewAdapterScript(
        mode: DesktopWebViewLayoutMode.desktopOverview,
      );

      expect(
        script,
        contains('window.__jxucApplyDesktopAdapter("desktopOverview")'),
      );
      expect(
        script,
        contains(
          'width=1200, user-scalable=yes, minimum-scale=0.2, maximum-scale=3.0',
        ),
      );
      expect(script, contains('removeAdaptation'));
    });
  });
}
