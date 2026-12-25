import 'package:flutter_test/flutter_test.dart';

import '../../tool/check_ui_delta.dart';

void main() {
  test('local colors, radii, padding and glass overrides fail', () {
    expect(
      styleIssues("""
 void f(){
 const Color(0xff123456);
 BorderRadius.circular(12);
 const EdgeInsets.symmetric(horizontal:16);
 CampusGlassCard(opacity:0.32);
 const EdgeInsets.fromLTRB(AppSpacing.md,0,AppSpacing.md,0);
 BorderRadius.circular(AppRadius.card);
 Text('Color(0xff123456)');
 }
 """, 'lib/features/example.dart'),
      hasLength(4),
    );
  });
  test('line moves pass, duplicate violations fail', () {
    expect(added(['a:1: x'], ['a:3: x', 'a:5: x']), ['a:5: x']);
  });
}
