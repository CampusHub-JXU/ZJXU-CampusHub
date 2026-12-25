import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';

/// Page-level screen. Exact gestures and request counts belong in widget tests.
class _RefreshVisitor extends RecursiveAstVisitor<void> {
  bool button = false;
  bool pull = false;
  bool shortList = false;

  @override
  void visitArgumentList(ArgumentList node) {
    final name = switch (node.parent) {
      MethodInvocation m => m.methodName.name,
      InstanceCreationExpression c => c.constructorName.type.name.lexeme,
      _ => '',
    };
    final args = {
      for (final a in node.arguments.whereType<NamedArgument>())
        a.name.lexeme: a.argumentExpression,
    };
    if (name == 'RefreshIndicator' && args.containsKey('onRefresh')) {
      pull = true;
    }
    if (name == 'AlwaysScrollableScrollPhysics') shortList = true;
    if (name == 'RefreshStatusLine' && args.containsKey('onRefresh')) {
      button = true;
    }
    if (name.endsWith('IconButton') ||
        name == 'DetailAction' ||
        name == 'PopupMenuItem' ||
        name.endsWith('Button') ||
        name == 'icon') {
      final caption =
          args['label'] ?? args['tooltip'] ?? args['title'] ?? args['child'];
      if ((caption?.toSource().contains('刷新') ?? false) ||
          (name.endsWith('IconButton') &&
              (args['icon']?.toSource().contains('Icons.refresh') ?? false))) {
        button = true;
      }
    }
    super.visitArgumentList(node);
  }
}

String? _issue(String source) {
  final check = _RefreshVisitor();
  parseString(content: source).unit.accept(check);
  if (check.button && !check.pull) return '刷新按钮缺少下拉刷新';
  if (check.pull && !check.shortList) return '短列表和空态必须允许下拉';
  return null;
}

void main() {
  test('按钮不能替代下拉刷新，短列表也要能拉动', () {
    expect(_issue("void f(){RefreshStatusLine(onRefresh: load);}"), isNotNull);
    expect(
      _issue(
        "void f(){IconButton(icon: Icon(Icons.refresh), onPressed: load);}",
      ),
      isNotNull,
    );
    expect(
      _issue("void f(){RefreshIndicator(onRefresh: load, child: ListView());}"),
      isNotNull,
    );
    expect(
      _issue(
        "void f(){RefreshIndicator(onRefresh: load, child: ListView(physics: const AlwaysScrollableScrollPhysics()));}",
      ),
      isNull,
    );
    expect(_issue("void f(){RefreshStatusLine(refreshing:true);}"), isNull);
  });
  test('数据页刷新入口必须配套手势', () {
    final failures = <String>[];
    for (final file in Directory(
      'lib/features',
    ).listSync(recursive: true, followLinks: false).whereType<File>()) {
      if (!file.path.endsWith('_page.dart') &&
          !file.path.endsWith('_view.dart')) {
        continue;
      }
      final source = file.readAsStringSync();
      if (!source.contains('刷新') &&
          !source.contains('refresh') &&
          !source.contains('Refresh')) {
        continue;
      }
      final issue = _issue(source);
      if (issue != null) failures.add('${file.path}  $issue');
    }
    expect(failures, isEmpty);
  });
}
