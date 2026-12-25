import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import 'check_ui_copy.dart';

class _Style extends RecursiveAstVisitor<void> {
  final issues = <int, String>{};
  @override
  void visitArgumentList(ArgumentList node) {
    final name = switch (node.parent) {
      MethodInvocation m => [
        if (m.target != null) m.target!.toSource(),
        m.methodName.name,
      ].join('.'),
      InstanceCreationExpression c => c.constructorName.toSource(),
      _ => '',
    };
    for (final arg in node.arguments) {
      final v = arg.argumentExpression;
      if (v is! IntegerLiteral && v is! DoubleLiteral) continue;
      if (num.tryParse(v.toSource()) == 0) continue;
      final rule = switch (name) {
        'Color' || 'Color.fromARGB' || 'Color.fromRGBO' => '使用主题颜色',
        'BorderRadius.circular' || 'Radius.circular' => '使用 AppRadius',
        'EdgeInsets.all' ||
        'EdgeInsets.symmetric' ||
        'EdgeInsets.only' ||
        'EdgeInsets.fromLTRB' => '使用 AppSpacing',
        _
            when name.startsWith('CampusGlass') &&
                arg is NamedArgument &&
                const {
                  'opacity',
                  'alpha',
                  'tintOpacity',
                  'blur',
                  'blurSigma',
                }.contains(arg.name.lexeme) =>
          '玻璃材质跟随全局设置',
        _ => null,
      };
      if (rule != null) issues[node.offset] = '$rule — $name${node.toSource()}';
    }
    super.visitArgumentList(node);
  }
}

List<String> styleIssues(String source, String path) {
  final parsed = parseString(
    content: source,
    path: path,
    throwIfDiagnostics: false,
  );
  final visitor = _Style();
  parsed.unit.accept(visitor);
  return [
    for (final e in visitor.issues.entries)
      '$path:${parsed.lineInfo.getLocation(e.key).lineNumber}: ${e.value}',
  ];
}

List<String> added(List<String> before, List<String> after) {
  String key(String line) => line.replaceFirst(RegExp(r':\d+: '), ': ');
  final existing = before.map(key).toList();
  return [
    for (final line in after)
      if (!existing.remove(key(line))) line,
  ];
}

void main(List<String> args) {
  if (args.length != 2) {
    stderr.writeln(
      'Usage: dart tool/check_ui_delta.dart <base-dir> <head-dir>',
    );
    exitCode = 2;
    return;
  }
  final [base, head] = args;
  var inherited = 0;
  var failures = 0;
  for (final file in Directory(
    '$head/lib',
  ).listSync(recursive: true, followLinks: false).whereType<File>()) {
    final path = file.path.substring(head.length + 1).replaceAll('\\', '/');
    if (!path.endsWith('.dart') || path.endsWith('.g.dart')) continue;
    final old = File('$base/$path');
    final before = old.existsSync() ? old.readAsStringSync() : '';
    final after = file.readAsStringSync();
    if (before == after) continue;
    List<String> scan(String source) => [
      ...checkUiCopy(source, path),
      if (path.startsWith('lib/features/') ||
          path.startsWith('lib/shared/widgets/'))
        ...styleIssues(source, path),
    ];
    final current = scan(after);
    final violations = added(scan(before), current);
    failures += violations.length;
    inherited += current.length - violations.length;
    for (final line in violations) {
      stderr.writeln(line);
    }
  }
  stdout.writeln(
    'Changed files: $failures new UI violations, $inherited inherited',
  );
  if (failures > 0) exitCode = 1;
}
