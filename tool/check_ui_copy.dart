import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

// Only short values or actionable system states. Put instructions in the FAQ.
const _status = {
  '微信',
  '未开启',
  '服务端已预扣',
  '正在查询并绑定…',
  '系统已要求减弱动效',
  '轻量过渡',
  '满血动效',
  '提醒可能存在延迟',
  '允许创建桌面快捷方式，再回来重试',
};

final _explanation = RegExp(
  r'不代表|不等于实际|仅作本机留档|点击.{0,8}可查看|免责声明|风险提示[:：]|仅作展示|操作说明[:：]|温馨提示[:：]|仅[供作].{0,8}参考|不保证|概不负责|不承担.{0,10}责任|'
  r'以.{1,20}为准|最终解释权|不构成.{0,12}建议|实际.{0,8}可能.{0,8}差异|'
  r'下拉.{0,6}(刷新|拉取)|(?:点按|滑动|拖动|点击).{0,14}(即可|查看|更换)|'
  r'不承诺|不对.{0,20}负责|仅用于.{0,12}展示|请将二维码对准|付款码自动定时刷新|暂停不会删除|需两次成功查询|余额缓存.{0,8}分钟|'
  r'仅显示进行中和待上课程|包含已结束的课|开启课前提醒后生效|'
  r'本页仅适用|接口升级时|登录态与.{1,24}互斥|按实际用水量计费|开关水需要|开始前会再确认|点上方刷新图标|'
  r'for(reference|informationalpurposes)only|disclaimer|noguarantees?',
  caseSensitive: false,
);

enum _Slot { subtitle, note, other }

final _mac = RegExp(
  r'\b(?:[\da-f]{2}[:-]){5}[\da-f]{2}\b',
  caseSensitive: false,
);
final _rawAddress = RegExp(
  r'\b(?:macAddress|macAddr|mac|deviceMac|bluetoothAddress|(?:device|peripheral|meter)\??\.address)\b',
  caseSensitive: false,
);
const _addressError = '完整 MAC 请移入默认折叠的设备详情；列表只显示脱敏尾号';

String? _callee(AstNode? call) => switch (call) {
  MethodInvocation m => m.methodName.name,
  InstanceCreationExpression c => c.constructorName.type.name.lexeme,
  _ => null,
};

bool _collapsed(AstNode node) {
  for (var p = node.parent; p != null; p = p.parent) {
    if (p is NamedArgument &&
        p.name.lexeme == 'children' &&
        p.parent is ArgumentList) {
      final host = _callee(p.parent?.parent);
      if (host == '_CollapsibleDeviceDetails') {
        return true;
      }
      if (host == 'ExpansionTile') {
        final args = (p.parent! as ArgumentList).arguments
            .whereType<NamedArgument>();
        return !args.any(
          (a) =>
              a.name.lexeme == 'initiallyExpanded' &&
              a.argumentExpression.toSource() != 'false',
        );
      }
    }
  }
  return false;
}

class _CopyVisitor extends RecursiveAstVisitor<void> {
  _CopyVisitor(this.checkMaterialControls);
  final bool checkMaterialControls;
  final findings = <int, String>{};
  final constants = <String, StringLiteral>{};
  final uses = <(SimpleIdentifier, _Slot)>[];

  final _segmentScopes = <AstNode>{};
  final _filterScopes = <AstNode, int>{};
  final _constantMaps = <String>{};

  bool _stableLabels(Expression? items) {
    if (items is SimpleIdentifier) return _constantMaps.contains(items.name);
    if (items is! SetOrMapLiteral) return false;
    return items.elements.every((entry) {
      if (entry is MapLiteralEntry) return entry.value is SimpleStringLiteral;
      // A fixed enum catalog has one label per option; no counters or state.
      if (entry is ForElement &&
          entry.forLoopParts is ForEachPartsWithDeclaration &&
          entry.body is MapLiteralEntry) {
        final parts = entry.forLoopParts as ForEachPartsWithDeclaration;
        final item = parts.loopVariable.name.lexeme;
        final pair = entry.body as MapLiteralEntry;
        return parts.iterable.toSource().endsWith('.values') &&
            pair.key.toSource() == item &&
            pair.value.toSource() == '$item.label';
      }
      return false;
    });
  }

  void _checkSegments(ArgumentList node) {
    final items = node.arguments
        .whereType<NamedArgument>()
        .where((a) => a.name.lexeme == 'items')
        .firstOrNull;
    if (!_stableLabels(items?.argumentExpression)) {
      findings[node.offset] = '玻璃分段只用固定标题，未读数、数量和进度放在分段外';
    }
    for (
      AstNode? p = node.parent?.parent;
      p is NamedArgument && p.name.lexeme == 'child';
      p = p.parent?.parent?.parent
    ) {
      final args = p.parent;
      if (args is! ArgumentList) break;
      final host = _callee(args.parent);
      if (const {
            'SizedBox',
            'Container',
            'ConstrainedBox',
            'LimitedBox',
            'FractionallySizedBox',
          }.contains(host) &&
          args.arguments.whereType<NamedArgument>().any(
            (a) =>
                const {
                  'width',
                  'widthFactor',
                  'dimension',
                  'maxWidth',
                  'constraints',
                }.contains(a.name.lexeme) &&
                a.argumentExpression.toSource() != 'double.infinity',
          )) {
        findings[args.offset] = '玻璃分段由父布局和标签决定宽度，禁止外层硬编码宽度或按屏宽分档';
      }
    }
  }

  @override
  void visitArgumentList(ArgumentList node) {
    final name = _callee(node.parent);
    if (const {
      'SegmentedButton',
      'TabBar',
      'CupertinoSegmentedControl',
      'CupertinoSlidingSegmentedControl',
    }.contains(name)) {
      findings[node.offset] = '页面分段使用 CampusGlassSegmentedControl，禁止回退旧控件';
    }
    if (name == 'CampusGlassSegmentedControl' || name == 'AppFilterChips') {
      final scope =
          node.thisOrAncestorOfType<MethodDeclaration>() ??
          node.thisOrAncestorOfType<FunctionDeclaration>() ??
          node.root;
      if (name == 'CampusGlassSegmentedControl') {
        _segmentScopes.add(scope);
        _checkSegments(node);
      } else {
        _filterScopes[scope] = node.offset;
      }
    }
    if (const {
      'Chip',
      'RawChip',
      'ChoiceChip',
      'InputChip',
      'FilterChip',
      'ActionChip',
    }.contains(name)) {
      findings[node.offset] = '禁止使用 Material Chip，状态使用普通文字，筛选使用共享控件';
    }
    if (checkMaterialControls) {
      final target = switch (node.parent) {
        MethodInvocation m => m.target?.toSource(),
        InstanceCreationExpression c => c.constructorName.type.name.lexeme,
        _ => null,
      };
      final rawName = switch (node.parent) {
        MethodInvocation m => m.methodName.name,
        InstanceCreationExpression c => c.constructorName.type.name.lexeme,
        _ => null,
      };
      if (target == 'FilledButton' ||
          const {
            'FilledButton',
            'ElevatedButton',
            'OutlinedButton',
          }.contains(rawName)) {
        findings[node.offset] = '按钮请使用 CampusButton，禁止直接手写 MD3 按钮';
      } else if (rawName == 'CircularProgressIndicator') {
        findings[node.offset] =
            '加载指示器请使用 CampusSpinner，禁止直接手写 CircularProgressIndicator';
      } else if (rawName == 'ExpansionTile') {
        findings[node.offset] = '折叠详情请使用自定义折叠行，禁止直接手写 ExpansionTile';
      } else if (rawName == 'Slider') {
        findings[node.offset] = '滑杆请使用 CampusSlider，禁止直接手写 MD3 Slider';
      } else if (const {
        'showDatePicker',
        'showTimePicker',
        'showDateRangePicker',
      }.contains(rawName)) {
        findings[node.offset] =
            '日期/时间选择请使用 showAppDatePicker / showAppTimePicker';
      }
    }
    if (checkMaterialControls &&
        const {'Container', 'DecoratedBox'}.contains(name)) {
      _checkTintedTextPill(node);
    }
    super.visitArgumentList(node);
  }

  static final _tintedColor = RegExp(
    r'brandTint|primaryContainer|secondaryContainer|tertiaryContainer|errorContainer|withValues\s*\(\s*alpha\s*:',
  );

  bool _isInteractiveBox(AstNode node) {
    for (var p = node.parent; p != null; p = p.parent) {
      if (p is MethodDeclaration || p is FunctionDeclaration) break;
      final host = _callee(p);
      if (const {'InkWell', 'GestureDetector', 'PressEffect'}.contains(host)) {
        return true;
      }
    }
    return false;
  }

  bool _isAllowedTagClass(AstNode node) {
    final cls = node.thisOrAncestorOfType<ClassDeclaration>();
    return cls != null &&
        const {
          '_NewFeatureTag',
          'AppStatusTag',
        }.contains(cls.namePart.typeName.lexeme);
  }

  void _checkTintedTextPill(ArgumentList args) {
    final width = args.arguments
        .whereType<NamedArgument>()
        .where((a) => a.name.lexeme == 'width')
        .firstOrNull
        ?.argumentExpression;
    if (width?.toSource() == 'double.infinity') return;

    final child = args.arguments
        .whereType<NamedArgument>()
        .where((a) => a.name.lexeme == 'child')
        .firstOrNull
        ?.argumentExpression;
    if (child == null || _callee(child) != 'Text') return;

    final decoration = args.arguments
        .whereType<NamedArgument>()
        .where((a) => a.name.lexeme == 'decoration')
        .firstOrNull
        ?.argumentExpression;
    final decSource = decoration?.toSource() ?? '';
    final hasRoundedTintedBox =
        decoration != null &&
        decSource.contains('borderRadius') &&
        _tintedColor.hasMatch(decSource);
    if (!hasRoundedTintedBox) return;

    final childSource = child.toSource();
    if (childSource.contains('·')) {
      findings[args.offset] = '禁止纯色/半透明药丸徽章拼接复合读数（如 "56 dp · 紧凑"），请去掉底框并用纯文本读数';
      return;
    }
    if (!_isInteractiveBox(args) && !_isAllowedTagClass(args)) {
      findings[args.offset] = '禁止非交互纯色/半透明圆角文字胶囊，请直接用纯文本或共享状态组件';
    }
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    if (node.isConst &&
        node.initializer is SetOrMapLiteral &&
        _stableLabels(node.initializer)) {
      _constantMaps.add(node.name.lexeme);
    }
    if (node.initializer case final StringLiteral literal) {
      constants[node.name.lexeme] = literal;
    }
    super.visitVariableDeclaration(node);
  }

  _Slot? slot(AstNode node) {
    _Slot? result;
    for (var p = node.parent; p != null; p = p.parent) {
      if (p is NamedArgument) {
        final outer = p.parent?.parent;
        if (const {'label', 'hint', 'value'}.contains(p.name.lexeme) &&
            (outer is MethodInvocation &&
                    outer.methodName.name == 'Semantics' ||
                outer is InstanceCreationExpression &&
                    outer.constructorName.type.name.lexeme == 'Semantics')) {
          return null;
        }
        final name = p.name.lexeme;
        if (name == 'items' &&
            const {
              '_InfoNote',
              'InfoNote',
              'HelpNotes',
              'DisclaimerCard',
            }.contains(_callee(outer))) {
          return _Slot.note;
        }
        if (name == 'subtitle' ||
            name == 'subTitle' ||
            name == 'subtitleText') {
          // The catalog uses this field for search and accessibility hints.
          final call = outer;
          if (call is MethodInvocation &&
                  call.methodName.name == 'FeatureEntryDefinition' ||
              call is InstanceCreationExpression &&
                  call.constructorName.type.name.lexeme ==
                      'FeatureEntryDefinition') {
            return _Slot.other;
          }
          return _Slot.subtitle;
        }
        if (const {
          'value',
          'message',
          'note',
          'description',
          'helperText',
          'hintText',
          'label',
          'title',
          'text',
        }.contains(name)) {
          result = _Slot.other;
        }
      }
      if (p is ArgumentList) {
        final call = p.parent;
        final name = _callee(call);
        if (const {
          'Text',
          'SelectableText',
          'TextSpan',
          'AppStatusTag',
          'PlainTag',
          'CampusChip',
          'CampusGlassSegmentedControl',
          'Badge',
          'RichText',
          'AppBanner',
          '_InfoNote',
          'InfoNote',
        }.contains(name)) {
          result = _Slot.other;
        }
      }
      if (p is AssignmentExpression &&
          const {
            'hint',
            'subtitle',
            'description',
            'note',
          }.contains(p.leftHandSide.toSource())) {
        result = _Slot.other;
      }
      if (p is FunctionBody || p is Block) break;
    }
    return result;
  }

  bool _inDialogOrMessage(AstNode node) {
    for (
      var p = node.parent;
      p != null && p is! MethodDeclaration;
      p = p.parent
    ) {
      if (p is NamedArgument &&
          const {'message', 'builder'}.contains(p.name.lexeme)) {
        return true;
      }
    }
    return false;
  }

  String _visibleTextOf(StringLiteral node) {
    if (node is SimpleStringLiteral) return node.value;
    if (node is StringInterpolation) {
      final buffer = StringBuffer();
      for (final element in node.elements) {
        if (element is InterpolationString) {
          buffer.write(element.value);
        } else {
          buffer.write('xx');
        }
      }
      return buffer.toString();
    }
    return node.stringValue ?? '';
  }

  void check(StringLiteral literal, _Slot mode, int offset) {
    final raw = literal.stringValue ?? literal.toSource();
    final value = _visibleTextOf(literal)
        .replaceAll(RegExp(r'''[\s'"\u200b]+'''), '');
    if (value.isEmpty) return;
    // 反小论文：单行多句说明或超长句子同样拦截（弹窗 message 不豁免，折叠详情豁免）。
    if (!_collapsed(literal)) {
      final sentenceMarks = RegExp(r'[。；;！？]').allMatches(value).length;
      final runes = value.runes.length;
      if (runes >= 24 && sentenceMarks >= 2) {
        findings[offset] = 'UI 文案最多一句短提示，多句解释请收进文档站';
        return;
      }
      if (runes >= 56) {
        findings[offset] = 'UI 文案过长（≥56 字），请精简为一句话';
        return;
      }
    }
    if (_status.contains(raw)) return;
    if (RegExp(r'(^|[·•])(待确认|已确认|已显示)(?:[0-9]+|\$.*)?$').hasMatch(value)) {
      findings[offset] = '禁止确认状态胶囊，请使用未读红点和逐条确认';
      return;
    }
    if (_mac.hasMatch(raw) && !_collapsed(literal)) {
      findings[offset] = _addressError;
      return;
    }
    if ((mode == _Slot.note && value.runes.length >= 20) ||
        (mode == _Slot.other &&
            raw.contains('\n') &&
            value.runes.length >= 30 &&
            !_inDialogOrMessage(literal)) ||
        (mode == _Slot.subtitle && literal.stringValue != null) ||
        _explanation.hasMatch(value)) {
      final preview = raw.replaceAll('\n', ' ');
      findings[offset] =
          'UI 说明文字请移到文档站（campushub-web/docs/faq/features.md） — $preview';
    }
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    // Only check displayed data. Binding and communication still need the address.
    if (_rawAddress.hasMatch(node.name) || node.name == 'address') {
      final expr =
          node.parent is PrefixedIdentifier || node.parent is PropertyAccess
          ? node.parent!
          : node;
      if (_rawAddress.hasMatch(expr.toSource()) &&
          slot(node) != null &&
          !_collapsed(node)) {
        var visible = true;
        for (
          var ancestor = expr.parent;
          ancestor != null;
          ancestor = ancestor.parent
        ) {
          if (ancestor is BinaryExpression &&
              const {'==', '!='}.contains(ancestor.operator.lexeme)) {
            visible = false;
            break;
          }
          if (ancestor is ArgumentList) {
            final name = _callee(ancestor.parent);
            if (const {
              'maskMac',
              'maskedMac',
              'macSuffix',
              'formatMaskedMac',
              'maskMacAddress',
            }.contains(name)) {
              visible = false;
            }
            break;
          }
        }
        if (visible) findings[expr.offset] = _addressError;
      }
    }
    if (node.parent is ArgumentList || node.parent is NamedArgument) {
      final mode = slot(node);
      if (mode != null) uses.add((node, mode));
    }
    super.visitSimpleIdentifier(node);
  }

  @override
  void visitSimpleStringLiteral(SimpleStringLiteral node) => inspect(node);
  @override
  void visitStringInterpolation(StringInterpolation node) {
    inspect(node);
    super.visitStringInterpolation(node);
  }

  @override
  void visitAdjacentStrings(AdjacentStrings node) {
    inspect(node);
    super.visitAdjacentStrings(node);
  }

  bool _insideRegExp(AstNode node) {
    for (var p = node.parent; p != null; p = p.parent) {
      if (p is ArgumentList) return _callee(p.parent) == 'RegExp';
      if (p is FunctionBody || p is Block) break;
    }
    return false;
  }

  void inspect(StringLiteral node) {
    if (node.parent is AdjacentStrings || node.parent is IndexExpression) {
      return;
    }
    final raw = node.stringValue ?? node.toSource();
    if (raw.contains('·') &&
        node.parent is! InterpolationString &&
        !_insideRegExp(node)) {
      findings[node.offset] = '禁止使用「·」拼接 UI 文案，请改用独立组件、留白、空格、括号或冒号分隔';
    }
    final mode = slot(node);
    if (mode != null) check(node, mode, node.offset);
  }
}

List<String> checkUiCopy(String source, String path) {
  final unit = parseString(
    content: source,
    path: path,
    throwIfDiagnostics: false,
  );
  final checkMaterialControls =
      path.startsWith('lib/features/') ||
      path.startsWith('lib/shared/widgets/');
  final visitor = _CopyVisitor(checkMaterialControls);
  unit.unit.accept(visitor);
  for (final scope in visitor._segmentScopes) {
    final offset = visitor._filterScopes[scope];
    if (offset != null) {
      visitor.findings[offset] = '玻璃分段不能按宽度或数据回退 AppFilterChips，独立筛选器请分开构建';
    }
  }
  for (final (use, mode) in visitor.uses) {
    final literal = visitor.constants[use.name];
    if (literal != null) visitor.check(literal, mode, use.offset);
  }
  return [
    for (final entry in visitor.findings.entries)
      '$path:${unit.lineInfo.getLocation(entry.key).lineNumber}: ${entry.value}',
  ];
}

void main() {
  var count = 0;
  final errors = <String>[];
  for (final root in ['lib', 'packages/prism_ui/lib']) {
    for (final file in Directory(
      root,
    ).listSync(recursive: true, followLinks: false).whereType<File>()) {
      if (!file.path.endsWith('.dart') || file.path.endsWith('.g.dart')) {
        continue;
      }
      final path = file.path.replaceAll('\\', '/');
      final source = file.readAsStringSync();

      count++;
      errors.addAll(checkUiCopy(source, path));
    }
  }
  for (final error in errors) {
    stderr.writeln(error);
  }
  if (errors.isNotEmpty) exitCode = 1;
  stdout.writeln('UI copy: $count Dart files, ${errors.length} violations');
}
