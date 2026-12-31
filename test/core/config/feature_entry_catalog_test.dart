import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/actions/campus_action_ids.dart';
import 'package:jxu_campus_hub/core/theme/app_colors.dart';
import 'package:jxu_campus_hub/core/config/feature_entry_catalog.dart';

void main() {
  test('功能入口配置包含生产展示与路由所需字段并保持排序', () {
    final entries = AppFeaturesConfig.entries;
    final library = entries.firstWhere((entry) => entry.id == 'library');
    final secondClassroom = entries.firstWhere(
      (entry) => entry.id == 'second-classroom',
    );
    final changxing = entries.firstWhere(
      (entry) => entry.id == 'changxing-jiada',
    );

    expect(entries.map((entry) => entry.id).toSet(), hasLength(entries.length));
    final water = entries.singleWhere(
      (entry) => entry.id == 'campus-drinking-water',
    );
    expect(water.category, FeatureEntryCategory.life);
    expect(water.primaryActionId, CampusActionIds.campusWaterOpen);
    expect(water.primaryActionId, 'campus-water.open');
    expect(water.subtitle, contains('微信'));
    expect(water.keywords, contains('卡博士'));
    expect(entries, AppFeaturesConfig.entries);
    expect(
      entries.map((entry) => entry.sortOrder),
      orderedEquals(<int>[
        5,
        10,
        15,
        17,
        20,
        25,
        30,
        39,
        40,
        41,
        42,
        45,
        46,
        47,
        50,
        52,
        55,
        60,
        65,
        70,
        75,
        80,
        85,
      ]),
    );
    expect(library.title, '图书馆');
    expect(library.subtitle, isNotEmpty);
    expect(library.primaryActionId, CampusActionIds.libraryOpen);
    expect(library.icon, Icons.local_library_outlined);
    expect(library.accentColor, AppColors.info);
    expect(
      secondClassroom.primaryActionId,
      CampusActionIds.secondClassroomOpen,
    );
    expect(changxing.primaryActionId, CampusActionIds.changxingJiadaOpen);
    expect(changxing.accentColor, const Color(0xFF2EA567));
    final physicalTest = entries.firstWhere(
      (entry) => entry.id == 'physical-test',
    );
    expect(physicalTest.title, '体测成绩');
    expect(physicalTest.primaryActionId, CampusActionIds.physicalTestOpen);
    // 洗澡入口按服务商命名，避免与饮水/支付宝扫码打水或其他宿舍洗澡程序冲突。
    final qzxyBath = entries.firstWhere((entry) => entry.id == 'qzxy-bath');
    expect(qzxyBath.title, '洗澡');
    expect(qzxyBath.primaryActionId, CampusActionIds.qzxyBathOpen);
    expect(qzxyBath.sortOrder, 39);
    expect(qzxyBath.isNew, isTrue);
    expect(entries.where((entry) => entry.isNew).map((entry) => entry.id), [
      'qzxy-bath',
    ]);
    expect(qzxyBath.keywords, contains('趣智校园'));
    expect(qzxyBath.primaryActionId, isNot('campus-water.scan'));
    // 学业情况已并入成绩页，不再单独占一个功能入口；搜索仍能命中成绩。
    expect(entries.where((entry) => entry.id == 'academic-progress'), isEmpty);
    final grades = entries.firstWhere((entry) => entry.id == 'grades');
    expect(grades.keywords, contains('学业情况'));
  });

  test('每个功能入口都归入一个分类，搜索别名不为空白', () {
    for (final entry in AppFeaturesConfig.entries) {
      expect(FeatureEntryCategory.values, contains(entry.category));
      for (final keyword in entry.keywords) {
        expect(keyword.trim(), isNotEmpty, reason: entry.id);
      }
    }
    expect(
      AppFeaturesConfig.entries.map((entry) => entry.category).toSet(),
      FeatureEntryCategory.values.toSet(),
    );
  });
}
