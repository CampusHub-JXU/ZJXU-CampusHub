import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/theme/surface_material.dart';
import 'package:jxu_campus_hub/shared/widgets/app_surface_style.dart';

import '../../helpers/test_setup.dart';

void main() {
  setUp(() async {
    await resetTestEnvironment();
  });

  final recipe = MaterialRecipe.resolve(SurfaceMaterialStyle.acrylic);

  test('bounded 表面只模糊，不叠提饱和颜色矩阵', () {
    final filter = acrylicBackdropFilter(recipe, sigma: 18.8, bounded: true);

    expect(filter.debugShortDescription, contains('blur('));
    expect(filter.debugShortDescription, isNot(contains('matrix(')));
  });

  test('非 bounded 表面在模糊之外叠加提饱和矩阵', () {
    final filter = acrylicBackdropFilter(recipe, sigma: 18.8, bounded: false);

    expect(filter.debugShortDescription, contains('blur('));
    expect(filter.debugShortDescription, contains('matrix('));
  });
}
