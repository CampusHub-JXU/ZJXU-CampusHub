import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/preferences/preferred_campus.dart';

void main() {
  for (final campus in [PreferredCampus.lianglin, PreferredCampus.pinghu]) {
    test('${campus.label} 只省略开头的本校区，保留独立校名及教室内的分隔符', () {
      for (final prefix in [campus.label, '嘉兴大学${campus.label}']) {
        for (final separator in ['', ' ', ' · ', '-', '/']) {
          expect(
            stripPreferredCampusPrefix(' $prefix$separator外B-305 ', campus),
            '外B-305',
          );
        }
        for (final raw in [prefix, '$prefix ·', '前往$prefix', '越秀校区 外B-305']) {
          expect(stripPreferredCampusPrefix(raw, campus), raw);
        }
      }
    });
  }
  test('跨校区和未设置保留完整地点', () {
    for (final campus in [PreferredCampus.none, PreferredCampus.lianglin]) {
      expect(
        stripPreferredCampusPrefix(' 平湖校区 博学楼501 ', campus),
        '平湖校区 博学楼501',
      );
    }
  });
}
