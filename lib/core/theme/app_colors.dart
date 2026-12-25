import 'package:material_ui/material_ui.dart';

/// 全局品牌/语义色常量。
///
/// 自 `app/theme.dart` 抽出：core/shared 层（如 feature_entry_catalog）
/// 需要引用品牌色但不得反向依赖 app 层，故下沉至 core/theme。
class AppColors {
  AppColors._();

  // Primary - Wine Red
  static const Color primary = Color(0xFF8B1A2D);

  // Secondary - Gold
  static const Color gold = Color(0xFFD4AF37);

  // Android RemoteViews card backgrounds used for accent contrast checks.
  static const Color widgetCardLight = Colors.white;
  static const Color widgetCardDark = Color(0xFF1C1D21);

  // Semantic
  static const Color warning = Color(0xFFF57C00);
  static const Color info = Color(0xFF1565C0);
}
