/// Pure minimum-version policy. Wire into a verified manifest and bootstrap
/// before enabling it in production. Never infer a block from a failed fetch.
class MandatoryUpdatePolicy {
  const MandatoryUpdatePolicy({required this.minSupportedVersionCode});

  final int minSupportedVersionCode;

  factory MandatoryUpdatePolicy.fromJson(Map<String, dynamic> json) {
    final value = json['minSupportedVersionCode'];
    if (value is! int || value < 1 || value > 2100000000) {
      throw const FormatException('Invalid minimum supported version code');
    }
    return MandatoryUpdatePolicy(minSupportedVersionCode: value);
  }

  bool requiresUpdate(int installedVersionCode) {
    if (installedVersionCode < 1) {
      throw ArgumentError.value(installedVersionCode, 'installedVersionCode');
    }
    return installedVersionCode < minSupportedVersionCode;
  }
}
