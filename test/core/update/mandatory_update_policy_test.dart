import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/update/mandatory_update_policy.dart';

void main() {
  test('minimum version is based on installed build, not marketing version', () {
    final policy = MandatoryUpdatePolicy.fromJson({'minSupportedVersionCode': 4072});
    expect(policy.requiresUpdate(4071), isTrue);
    expect(policy.requiresUpdate(4072), isFalse);
    expect(policy.requiresUpdate(4073), isFalse);
  });

  test('missing or invalid policy is not interpreted as a forced update', () {
    for (final value in [null, '4072', 0, -1, 2.5, 2100000001]) {
      expect(
        () => MandatoryUpdatePolicy.fromJson({'minSupportedVersionCode': value}),
        throwsFormatException,
      );
    }
  });
}
