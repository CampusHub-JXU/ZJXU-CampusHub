import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/update/mandatory_update_policy.dart';

void main() {
  group('MandatoryUpdatePolicy', () {
    test('parses valid schema v1 policy with split-ABI thresholds', () {
      final policy = MandatoryUpdatePolicy.tryFromJson(<String, dynamic>{
        'schemaVersion': 1,
        'minSupportedVersionCode': 2072,
        'minSupportedVersionCodeByAbi': <String, dynamic>{
          'armeabi-v7a': 3072,
          'arm64-v8a': 4072,
        },
        'updatedAt': '2026-12-06T08:00:00Z',
        'message': '请立即更新。',
        'releaseTag': 'v1.2.2',
      });
      expect(policy, isNotNull);
      expect(policy!.thresholdForAbi('armeabi-v7a'), 3072);
      expect(policy.thresholdForAbi('arm64-v8a'), 4072);
      expect(policy.thresholdForAbi('x86_64'), 2072);

      expect(
        policy.isVersionBlocked(versionCode: 3071, abi: 'armeabi-v7a'),
        isTrue,
      );
      expect(
        policy.isVersionBlocked(versionCode: 3072, abi: 'armeabi-v7a'),
        isFalse,
      );
      expect(
        policy.isVersionBlocked(versionCode: 4071, abi: 'arm64-v8a'),
        isTrue,
      );
      expect(
        policy.isVersionBlocked(versionCode: 4072, abi: 'arm64-v8a'),
        isFalse,
      );
    });

    test('fails open (returns null) for unknown schema or corrupt fields', () {
      expect(
        MandatoryUpdatePolicy.tryFromJson(<String, dynamic>{
          'schemaVersion': 2,
          'minSupportedVersionCode': 999999,
          'updatedAt': '2026-12-06T08:00:00Z',
        }),
        isNull,
      );
      expect(
        MandatoryUpdatePolicy.tryFromJson(<String, dynamic>{
          'schemaVersion': 1,
          'minSupportedVersionCode': 0,
          'updatedAt': '2026-12-06T08:00:00Z',
        }),
        isNull,
      );
      expect(
        MandatoryUpdatePolicy.tryFromJson(<String, dynamic>{
          'schemaVersion': 1,
          'minSupportedVersionCode': 2072,
          'updatedAt': 'not-a-date',
        }),
        isNull,
      );
      expect(MandatoryUpdatePolicy.tryFromJson('corrupt'), isNull);
    });
  });
}
