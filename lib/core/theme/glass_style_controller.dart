import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'surface_material.dart';

/// 全局表面材质开关中心。
///
/// 亚克力是表现层增强：低端机或用户偏好下可整体降级为实色表面。
/// 所有材质组件（AppTileSurface、AppBar/底栏及各页卡片）统一从这里读取开关，
/// 避免各页各自持有一套开关导致状态不同步。
///
/// 亚克力**始终开启**，用户侧不再提供开关：全局表面固定为
/// [SurfaceMaterialStyle.acrylic]（真实背景模糊 + 颗粒），模糊强度与透明度固定为
/// [kSurfaceBlurBase] / [kSurfaceTintOpacity]。旧版本持久化的开关 / 风格 / 模糊 /
/// 透明度 / 闪粉键在 [restore] 时一律清除，旧的取值不会复活。
/// [enabled] 仍保留为可监听值，只供测试切到实色路径（[setEnabled]）。
class GlassStyleController {
  GlassStyleController._();

  static final GlassStyleController instance = GlassStyleController._();

  static const _keyEnabled = 'glass_material_enabled_v1';
  static const _keyBlurSigma = 'glass_blur_sigma_v1';
  static const _keyTintOpacity = 'glass_tint_opacity_v1';
  static const _keyMaterialStyle = 'glass_material_style_v1';
  static const _keyFrostGrain = 'frost_grain_enabled_v1';

  /// 亚克力是否开启：生产环境恒为 true；测试可经 [setEnabled] 切到实色。
  final ValueNotifier<bool> enabled = ValueNotifier<bool>(true);

  bool _restored = false;

  /// 当前表面材质风格，由 [enabled] 决定：开 = 亚克力，关 = 实色。
  /// 渲染配方见 [MaterialRecipe]。
  SurfaceMaterialStyle get materialStyle =>
      enabled.value ? SurfaceMaterialStyle.acrylic : SurfaceMaterialStyle.solid;

  Future<void> restore() async {
    if (_restored) return;
    final prefs = await SharedPreferences.getInstance();
    enabled.value = true;
    _restored = true;
    // 开关与可调的风格/模糊/透明度（含已下线的磨砂闪粉）均已下线，清掉残留键，
    // 避免日后误读。
    for (final key in _retiredKeys) {
      if (prefs.containsKey(key)) await prefs.remove(key);
    }
  }

  static const _retiredKeys = [
    _keyEnabled,
    _keyBlurSigma,
    _keyTintOpacity,
    _keyMaterialStyle,
    _keyFrostGrain,
  ];

  /// 仅测试：切换亚克力 / 实色路径（不落盘）。
  @visibleForTesting
  Future<void> setEnabled(bool value) async => enabled.value = value;

  /// 仅测试：让下一次 [restore] 重新读盘（验证旧键清理）。
  @visibleForTesting
  void debugMarkUnrestored() => _restored = false;

  @visibleForTesting
  Future<void> debugReset() async {
    enabled.value = true;
    _restored = true;
    final prefs = await SharedPreferences.getInstance();
    for (final key in _retiredKeys) {
      await prefs.remove(key);
    }
  }
}
