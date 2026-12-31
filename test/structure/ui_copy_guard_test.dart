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
      expect(errors.any((e) => e.contains('完整 MAC')), isTrue, reason: body);
      expect(
        errors.every((e) => !e.contains('02:00:00:00:00:01')),
        isTrue,
        reason: body,
      );
    }
    expect(
      checkUiCopy("""
      void build(){
        _CollapsibleDeviceDetails(title:'设备详情',children:[SelectableText(device.macAddress)]);
        Text(maskMacAddress(device.macAddress));
        Tile(onTap:()=>bind(device.address));
        send(device.macAddress);
      }
    """, 'lib/features/demo.dart'),
      isEmpty,
    );
  });
  const path = 'lib/features/demo.dart';
  test('业务页禁止直接手写原生 MD3 按钮、加载圈、折叠栏、滑杆和日期时间选择器', () {
    for (final example in [
      "FilledButton(onPressed: () {}, child: Text('ok'))",
      "FilledButton.tonal(onPressed: () {}, child: Text('ok'))",
      "FilledButton.tonalIcon(onPressed: () {}, icon: Icon(Icons.add), label: Text('ok'))",
      "ElevatedButton(onPressed: () {}, child: Text('ok'))",
      "OutlinedButton(onPressed: () {}, child: Text('ok'))",
      "CircularProgressIndicator()",
      "ExpansionTile(title: Text('详情'), children: [])",
      "Slider(value: 1, min: 0, max: 2, onChanged: (_) {})",
      "showDatePicker(context: context, initialDate: now, firstDate: now, lastDate: now)",
      "showTimePicker(context: context, initialTime: time)",
      "showDateRangePicker(context: context, firstDate: now, lastDate: now)",
    ]) {
      expect(
        checkUiCopy('void f() { $example; }', path),
        isNotEmpty,
        reason: example,
      );
    }
    expect(
      checkUiCopy(
        "void f() { CampusButton(onPressed: () {}, child: Text('ok')); CampusSpinner(); CampusSlider(value: 1, onChanged: (_) {}); }",
        path,
      ),
      isEmpty,
    );
  });

  test('禁止非交互纯色药丸文字胶囊和拼接复合读数胶囊', () {
    for (final example in [
      r"""Container(
        padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: sf.brandTint, borderRadius: BorderRadius.circular(6)),
        child: Text('$v dp · 紧凑'),
      )""",
      """Container(
        decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(6)),
        child: Text('56 dp'),
      )""",
      """DecoratedBox(
        decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(6)),
        child: Text('已开启'),
      )""",
    ]) {
      expect(
        checkUiCopy('Widget f() => $example;', path),
        isNotEmpty,
        reason: example,
      );
    }
    // 纯文本读数和可交互筛选按钮允许保留。
    expect(
      checkUiCopy(r"""Widget f() => Column(children: [
          Text('$v dp'),
          InkWell(child: Container(
            decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(8)),
            child: Text('选项'),
          )),
        ]);""", path),
      isEmpty,
    );
  });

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

  test('禁止在 UI 字符串中使用中圆点「·」拼接，允许正则字符类', () {
    expect(
      checkUiCopy("Widget f() => Text('4 学分 · 考试');", path).join('\n'),
      contains('禁止使用「·」'),
    );
    expect(
      checkUiCopy(r"Widget f() => Text('$a · $b');", path).join('\n'),
      contains('禁止使用「·」'),
    );
    expect(checkUiCopy(r"final r = RegExp(r'^[\s·/\-]+');", path), isEmpty);
  });

  test('反小论文：拦截单行多句说明与超长句子，不误伤插值文案', () {
    for (final body in [
      "Text('第一句说明已经写完了。第二句继续解释为什么这样处理。')",
      "AppFeedback.confirm(context, message: '水表上有一条未结算记录。先上传清除旧记录再预扣费用，请稍后操作。')",
      "Text('${'啊' * 60}')",
    ]) {
      final errors = checkUiCopy('void build() {\n  $body;\n}', path);
      expect(errors, hasLength(1), reason: body);
      expect(errors.single, contains('文案'));
    }
    expect(
      checkUiCopy(r"""
        void build() {
          Text('教师：${course.teacherName.isEmpty ? scheduleUnknownText : course.teacherName}');
          Text('先预扣，结束后按实际用量结算');
        }
        """, path),
      isEmpty,
    );
  });
}
