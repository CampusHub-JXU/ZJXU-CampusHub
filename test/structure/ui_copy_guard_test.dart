import 'package:flutter_test/flutter_test.dart';

import '../../tool/check_ui_copy.dart';

void main() {
  test('拦截状态胶囊、拼接状态和 Material Chip，保留红点和操作确认', () {
    for (final body in [
      "Chip(label: Text('同步'))",
      "const FilterChip(label: Text('课程'), onSelected: null)",
      "AppStatusTag('待确认')",
      "PlainTag('已确认')",
      "Container(child: Text('换教室 · 待确认'))",
      r"CampusGlassSegmentedControl(items: {0: '已显示 ${items.length}'})",
    ]) {
      expect(
        checkUiCopy('void f() { $body; }', 'demo.dart'),
        isNotEmpty,
        reason: body,
      );
    }
    expect(
      checkUiCopy(
        "void f(){ Badge(smallSize: 8); Text('确认绑定'); Text('已确认报名成功'); }",
        'demo.dart',
      ),
      isEmpty,
    );
  });

  test('说明列表和状态提示不能变成常驻教程', () {
    final results = checkUiCopy("""
      void build(){
        _InfoNote(items: const [(Icons.timer, '按实际用水量计费，结算完成后，多余的预扣金额会原路退回。')]);
        hint='可以开始用水；开始前会再确认一次设备状态';
        Text(hint);
      }
    """, 'lib/features/demo.dart');
    expect(results, hasLength(2));
  });

  test('明文设备地址不能直接显示，允许折叠详情和脱敏尾号', () {
    for (final body in [
      'Text(device.macAddress)',
      'SelectableText(device.address)',
      r"Text('设备 ${device.macAddress}')",
      "Tile(subtitle: busy ? '正在查询并绑定…' : device.address)",
      "Text('02:00:00:00:00:01')",
      'ExpansionTile(initiallyExpanded:true, children:[Text(device.macAddress)])',
    ]) {
      final errors = checkUiCopy(
        'void build() { $body; }',
        'lib/features/demo.dart',
      );
      expect(errors.single, contains('完整 MAC'), reason: body);
      expect(errors.single, isNot(contains('02:00:00:00:00:01')));
    }
    expect(
      checkUiCopy("""
      void build(){
        ExpansionTile(title:Text('设备详情'),children:[SelectableText(device.macAddress)]);
        Text(maskMacAddress(device.macAddress));
        Tile(onTap:()=>bind(device.address));
        send(device.macAddress);
      }
    """, 'lib/features/demo.dart'),
      isEmpty,
    );
  });
  const path = 'lib/features/demo.dart';
  test('分段不能拼入计数、强制宽度或降级为旧选择器', () {
    for (final example in [
      r"CampusGlassSegmentedControl(items: {0: '通知 · $unread', 1:'首页'})",
      "CampusGlassSegmentedControl(items: dynamicLabels)",
      "SizedBox(width: narrow ? 88 : 104, child: CampusGlassSegmentedControl(items: const {0:'周',1:'日'}))",
      "Container(width: w / 3, child: CampusGlassSegmentedControl(items: const {0:'周',1:'日'}))",
      "ok ? CampusGlassSegmentedControl(items:const {0:'周',1:'日'}) : AppFilterChips(options: options)",
      "SegmentedButton<bool>(segments: data)",
    ]) {
      expect(
        checkUiCopy('Widget build()=> $example;', path),
        isNotEmpty,
        reason: example,
      );
    }
    expect(
      checkUiCopy(
        "Widget build()=> CampusGlassSegmentedControl(items:const {0:'公告',1:'提醒'});",
        path,
      ),
      isEmpty,
    );
    expect(
      checkUiCopy("Widget filters()=> AppFilterChips(options: options);", path),
      isEmpty,
    );
  });

  test('拒绝副标题、普通文字和拼接的说明文案，报告行号', () {
    for (final body in [
      "Tile(subtitle: '长按可切换自动模式')",
      "Tile(subtitle: const Text('请先选择楼层再选择房间'))",
      "const Text('结果仅供' '参考')",
      "Text('下拉刷新拉取')",
      "Text('请将二维码对准扫码设备')",
      "Text('以学校发布的信息为准')",
      "Text('For reference only')",
      "TextSpan(text: '免责声明')",
      "Semantics(child: Text('仅供参考'))",
      "Text('还有 \$n 项，不保证同步成功')",
    ]) {
      final errors = checkUiCopy('void build() {\n  $body;\n}', path);
      expect(errors.single, startsWith('$path:2:'), reason: body);
    }
  });

  test('同文件常量不能绕过检查', () {
    expect(
      checkUiCopy("const hint = '仅供参考'; void f() {Text(hint);}", path),
      hasLength(1),
    );
  });

  test('数据、系统状态、无障碍说明、注释及非 UI 字符串不误报', () {
    expect(
      checkUiCopy(r"""
      // Text('仅供参考');
      void f() {
        print('仅供参考');
        Tile(subtitle: item.room);
        Tile(subtitle: '#${item['number']}');
        Tile(subtitle: '学号 $studentId');
        Text('上次更新 $time');
        Text('刷新失败');
        Semantics(label: '拖动查看效果');
        const Semantics(label: '点击查看详情');
      }
    """, path),
      isEmpty,
    );
  });
}
