import 'physical_test_calculator.dart';

double? parsePhysicalTestNumber(String input) {
  final value = double.tryParse(input);
  return value != null && value.isFinite ? value : null;
}

double? parsePhysicalTestPositiveNumber(String input) {
  final value = parsePhysicalTestNumber(input);
  return value != null && value > 0 ? value : null;
}

double? parsePhysicalTestNonNegativeNumber(String input) {
  final value = parsePhysicalTestNumber(input);
  return value != null && value >= 0 ? value : null;
}

int? parsePhysicalTestRepetitions(String input) {
  final count = int.tryParse(input, radix: 10);
  return count != null && count >= 0 ? count : null;
}

double? parsePhysicalTestEndurance(String input, PhysicalTestGender gender) {
  if (gender == PhysicalTestGender.male) {
    final time = input.length == 1 ? '$input.00' : input;
    final match = RegExp(r'^(\d+)\.([0-5]\d)$').firstMatch(time);
    if (match == null) return null;

    final minutes = int.tryParse(match[1]!);
    if (minutes == null) return null;
    final total = minutes * 60.0 + int.parse(match[2]!);
    return total >= 90 ? total : null;
  }

  final parts = input.split(':');
  if (parts.length == 1) {
    // 兼容学校原始体测的「分.秒」格式（如 3.56 表示 3 分 56 秒）；避免将
    // 「3.56」或「4」误判为秒数而给耐力项直接打满分。
    final decimalMinuteMatch = RegExp(r'^(\d+)\.([0-5]\d)$').firstMatch(input);
    if (decimalMinuteMatch != null) {
      final minutes = int.tryParse(decimalMinuteMatch[1]!);
      if (minutes != null && minutes >= 1 && minutes <= 15) {
        final total = minutes * 60.0 + int.parse(decimalMinuteMatch[2]!);
        return total >= 90 ? total : null;
      }
    }
    final total = parsePhysicalTestPositiveNumber(input);
    return total != null && total >= 90 ? total : null;
  }
  if (parts.length != 2) return null;

  final minutes = int.tryParse(parts[0], radix: 10);
  final seconds = parsePhysicalTestNonNegativeNumber(parts[1]);
  if (minutes == null || minutes < 0 || seconds == null || seconds >= 60) {
    return null;
  }
  final total = minutes * 60.0 + seconds;
  return total >= 90 ? total : null;
}
