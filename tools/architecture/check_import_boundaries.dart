// 架构边界守卫（PRD 0.7.0 §4）。
//
// 分层方向（core/shared 不得依赖 app/features、feature 之间不得横向依赖）
// 由 test/structure/import_layering_test.dart 覆盖；本守卫检查平台启动和 UI 包边界：
//   1. feature 不得直接创建 MethodChannel
//   2. feature 不得直接 launchUrl
//   3. feature 不得直接调用 WechatLauncher（系统入口必须经 CampusAction）
//   4. feature 不得直接导入 prism_ui
//   5. campus_ui 不得导入宿主应用
//
// 用法：
//   dart run tools/architecture/check_import_boundaries.dart
// 退出码 0 = 通过，1 = 存在违例。
import 'dart:io';

/// 历史直连 allowlist（棘轮只减不增）。Phase A5 已全部迁移，保持为空。
const allowedWechatLauncherFeatureFiles = <String>{};

class BoundaryViolation {
  const BoundaryViolation(this.file, this.rule);

  final String file;
  final String rule;

  @override
  String toString() => '$file: $rule';
}

final _methodChannelPattern = RegExp(r'\bMethodChannel\s*\(');
final _launchUrlPattern = RegExp(r'(?<![A-Za-z0-9_])launchUrl\s*\(');
final _wechatLauncherPattern = RegExp(r'\bWechatLauncher\b');

// 跳过注释和普通字符串，只检查 import 到分号之间的 URI（含条件导入）。
final _tokens = RegExp(
  r'''//[^\n]*|/\*[\s\S]*?\*/|'''
  r'''("{3}|'{3}|['"])((?:\\.|(?!\1)[\s\S])*)\1|\bimport\b|;''',
);

bool _importsPackage(String source, String package) {
  final prefix = 'package:$package/';
  if (!source.contains(prefix)) return false;
  var inImport = false;
  for (final token in _tokens.allMatches(source)) {
    if (token[0] == 'import') inImport = true;
    if (token[0] == ';') inImport = false;
    if (inImport && (token[2]?.startsWith(prefix) ?? false)) {
      return true;
    }
  }
  return false;
}

Iterable<File> _dartFiles(String root) sync* {
  final dir = Directory(root);
  if (!dir.existsSync()) return;
  for (final entity in dir.listSync(recursive: true)) {
    if (entity is File && entity.path.endsWith('.dart')) yield entity;
  }
}

List<BoundaryViolation> collectBoundaryViolations({
  String root = 'lib',
  String campusUiRoot = 'packages/campus_ui/lib',
}) {
  final violations = <BoundaryViolation>[];
  for (final entity in _dartFiles('$root/features')) {
    final posix = entity.path.replaceAll('\\', '/');
    final text = entity.readAsStringSync();
    if (_importsPackage(text, 'prism_ui')) {
      violations.add(
        BoundaryViolation(
          posix,
          'feature 不得直接导入 prism_ui，请使用 package:campus_ui/campus_ui.dart',
        ),
      );
    }
    if (_methodChannelPattern.hasMatch(text)) {
      violations.add(BoundaryViolation(posix, 'feature 不得直接创建 MethodChannel'));
    }
    if (_launchUrlPattern.hasMatch(text)) {
      violations.add(BoundaryViolation(posix, 'feature 不得直接 launchUrl'));
    }
    if (_wechatLauncherPattern.hasMatch(text) &&
        !allowedWechatLauncherFeatureFiles.contains(posix)) {
      violations.add(
        BoundaryViolation(
          posix,
          'feature 不得直接调用 WechatLauncher（必须经 CampusAction）',
        ),
      );
    }
  }

  for (final entity in _dartFiles(campusUiRoot)) {
    if (_importsPackage(entity.readAsStringSync(), 'jxu_campus_hub')) {
      violations.add(
        BoundaryViolation(
          entity.path.replaceAll('\\', '/'),
          'campus_ui 不得导入宿主应用 jxu_campus_hub',
        ),
      );
    }
  }

  violations.sort((a, b) => a.toString().compareTo(b.toString()));
  return violations;
}

void main() {
  final violations = collectBoundaryViolations();
  if (violations.isEmpty) {
    stdout.writeln('架构边界守卫通过：未发现平台启动或 UI 包依赖违例。');
    return;
  }
  stderr.writeln('架构边界守卫失败，发现 ${violations.length} 条违例：');
  for (final violation in violations) {
    stderr.writeln('  - $violation');
  }
  exitCode = 1;
}
