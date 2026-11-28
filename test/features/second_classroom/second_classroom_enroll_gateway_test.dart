import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jxu_campus_hub/core/auth/unified_auth.dart';
import 'package:jxu_campus_hub/core/network/dio_client.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_auth.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_enroll_gateway.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_model.dart';

import '../../helpers/test_setup.dart';

void main() {
  setUp(() async {
    await resetTestEnvironment();
    // 内存 Cookie 存储仍会解析目录路径，测试环境没有 path_provider。
    DioClient.instance.debugCookieDirectoryPathProvider = (folderName) async {
      final dir = await Directory.systemTemp.createTemp('sc_enroll_test_');
      return '${dir.path}/$folderName/';
    };
  });

  group('auto enroll switch', () {
    test('defaults to disabled', () async {
      expect(
        await SecondClassroomEnrollGateway.instance.isAutoEnrollEnabled(),
        isFalse,
      );
    });

    test('round trips through shared preferences', () async {
      final gateway = SecondClassroomEnrollGateway();
      await gateway.setAutoEnrollEnabled(true);
      expect(await gateway.isAutoEnrollEnabled(), isTrue);
      expect(
        await SecondClassroomEnrollGateway.instance.isAutoEnrollEnabled(),
        isTrue,
      );

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(SecondClassroomEnrollGateway.autoEnrollKey), isTrue);

      await gateway.setAutoEnrollEnabled(false);
      expect(await gateway.isAutoEnrollEnabled(), isFalse);
      expect(
        prefs.getBool(SecondClassroomEnrollGateway.autoEnrollKey),
        isFalse,
      );
    });
  });

  group('submit', () {
    test('returns needsLogin when no account is verified', () async {
      final gateway = SecondClassroomEnrollGateway();
      final result = await gateway.submit(_activity);
      expect(result, SecondClassroomEnrollResult.needsLogin);
      expect(gateway.lastFailureReason, isNull);
    });

    test('clears the previous failure reason before running', () async {
      final gateway = SecondClassroomEnrollGateway()
        ..lastFailureReason = '上次失败';
      await gateway.submit(_activity);
      expect(gateway.lastFailureReason, isNull);
    });

    test(
      'returns needsLogin when the second classroom session fails',
      () async {
        UnifiedAuthService.instance.debugSetSession(
          active: true,
          account: '20240001',
        );
        final gateway = SecondClassroomEnrollGateway();

        final result = await gateway.submit(_activity);

        // 测试环境无法建立第二课堂会话，必须停在 needsLogin 而不是写入报名缓存。
        expect(result, SecondClassroomEnrollResult.needsLogin);
        final prefs = await SharedPreferences.getInstance();
        expect(
          prefs.getKeys().where(
            (key) => key.startsWith('second_classroom_enroll_v1_'),
          ),
          isEmpty,
        );
      },
    );

    test('rejects activities without a valid id', () async {
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '20240001',
      );
      final gateway = SecondClassroomEnrollGateway();

      final result = await gateway.submit(_activity.copyWith(id: 0));

      expect(result, SecondClassroomEnrollResult.needsLogin);
    });

    test('persisted transient login failure does not lock out after re-login', () async {
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '20240001',
      );
      final prefs = await SharedPreferences.getInstance();
      final key =
          'second_classroom_enroll_v1_${base64Url.encode(utf8.encode('20240001'))}_${_activity.id}';
      await prefs.setString(
        key,
        '{"state":"failed","at":"2026-06-09T10:00:00.000","reason":"登录失效"}',
      );
      final gateway = SecondClassroomEnrollGateway();

      // Re-evaluates instead of returning cached terminal failed (falls back to
      // needsLogin here since no live second-classroom session is wired).
      final result = await gateway.submit(_activity);
      expect(result, SecondClassroomEnrollResult.needsLogin);
    });

    test('expired non-terminal failure retries while terminal failure stays failed', () async {
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '20240001',
      );
      final prefs = await SharedPreferences.getInstance();
      final key =
          'second_classroom_enroll_v1_${base64Url.encode(utf8.encode('20240001'))}_${_activity.id}';
      final expiredAt = DateTime.now()
          .subtract(const Duration(minutes: 20))
          .toIso8601String();
      await prefs.setString(
        key,
        '{"state":"failed","at":"$expiredAt","reason":"报名接口返回失败","terminal":false}',
      );
      final gateway = SecondClassroomEnrollGateway(
        sessionEnsurer: ({bool force = false}) async =>
            SecondClassroomAuthState.authenticated,
      );
      // Expired non-terminal record proceeds past cached failed (and fails
      // downstream on network -> unavailable rather than cached failed).
      expect(
        await gateway.submit(_activity),
        SecondClassroomEnrollResult.unavailable,
      );

      await prefs.setString(
        key,
        '{"state":"failed","at":"$expiredAt","reason":"活动已截止","terminal":true}',
      );
      expect(
        await gateway.submit(_activity),
        SecondClassroomEnrollResult.failed,
      );
      expect(gateway.lastFailureReason, '活动已截止');
    });
  });
}

final _activity = SecondClassroomActivity(
  id: 2485,
  title: '经院学子 开跑啦',
  coverId: 'cover-id',
  iconId: 'icon-id',
  registrationStartAt: DateTime(2026, 6, 9, 10),
  registrationEndAt: DateTime(2026, 6, 9, 14),
  activityStartAt: DateTime(2026, 6, 9, 16),
  activityEndAt: DateTime(2026, 6, 9, 17),
  creditHours: 0,
  location: '兴德楼北楼201',
  summary: '',
  contactName: '',
  contactPhone: '',
  categoryName: '思想成长',
  organizerName: '经济学院团委',
  capacity: 90,
  enrolledCount: 10,
  isRegistered: false,
  hasCheckedIn: false,
  hasRetaken: false,
);
