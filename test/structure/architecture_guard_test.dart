import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tools/architecture/check_import_boundaries.dart';

void main() {
  test('主仓与 campus_ui 遵守平台启动和 UI 包依赖边界', () {
    final violations = collectBoundaryViolations();
    expect(
      violations,
      isEmpty,
      reason:
          '架构边界违例（新增违例必须修复，不得加入 allowlist）：\n'
          '${violations.join('\n')}',
    );
  });

  group('架构守卫样例', () {
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('arch_guard_');
      addTearDown(() => dir.deleteSync(recursive: true));
    });

    void write(String path, String source) {
      File('${dir.path}/$path')
        ..createSync(recursive: true)
        ..writeAsStringSync(source);
    }

    List<BoundaryViolation> scan() => collectBoundaryViolations(
      root: '${dir.path}/lib',
      campusUiRoot: '${dir.path}/packages/campus_ui/lib',
    );

    test('拦截 feature 直接创建 MethodChannel', () {
      write(
        'lib/features/demo/bad.dart',
        "const channel = MethodChannel('x');",
      );
      expect(scan().single.rule, contains('MethodChannel'));
    });

    test('拦截 feature 直接导入 prism_ui 和条件导入', () {
      write(
        'lib/features/demo/a.dart',
        "import 'package:prism_ui/prism_ui.dart';",
      );
      write('lib/features/demo/b.dart', '''
import 'fallback.dart'
    if (dart.library.io) "package:prism_ui/src/glass.dart" as glass;
''');
      final violations = scan();
      expect(violations.map((v) => v.file), [
        endsWith('/a.dart'),
        endsWith('/b.dart'),
      ]);
      expect(violations.map((v) => v.rule), everyElement(contains('prism_ui')));
    });

    test('拦截 campus_ui 反向导入宿主', () {
      write(
        'packages/campus_ui/lib/src/bad.dart',
        'import\n "package:jxu_campus_hub/app/theme.dart" show AppTheme;',
      );
      final violation = scan().single;
      expect(violation.file, endsWith('/campus_ui/lib/src/bad.dart'));
      expect(violation.rule, contains('jxu_campus_hub'));
    });

    test('允许业务通过 campus_ui 使用玻璃组件，忽略注释、字符串与范围外文件', () {
      write('lib/features/demo/page.dart', '''
import 'package:campus_ui/campus_ui.dart';
// import 'package:prism_ui/prism_ui.dart';
const example = "import 'package:prism_ui/prism_ui.dart';";
''');
      write('packages/campus_ui/lib/src/glass.dart', '''
/* import 'package:jxu_campus_hub/main.dart'; */
import 'package:prism_ui/prism_ui.dart';
''');
      write('lib/shared/demo.dart', "import 'package:prism_ui/prism_ui.dart';");
      write(
        'packages/campus_ui/test/demo.dart',
        "import 'package:jxu_campus_hub/main.dart';",
      );
      expect(scan(), isEmpty);
    });
  });
}
