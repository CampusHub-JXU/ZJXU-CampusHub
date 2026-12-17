import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jxu_campus_hub/core/auth/unified_auth.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_auth.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_enroll_gateway.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_model.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_route.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_service.dart';

import '../../helpers/mock_http_client_adapter.dart';
import '../../helpers/test_setup.dart';

class _Session extends SecondClassroomAuth {
  _Session() : super(bindAuthListener: false);
  int forcedValidations = 0;
  @override
  bool get isAuthenticated => true;
  @override
  SecondClassroomRoute? get authenticatedRoute => SecondClassroomRoute.direct;
  @override
  Future<SecondClassroomAuthState> ensureSession({
    bool force = false,
    bool forceWebVpn = false,
  }) async {
    if (force) forcedValidations++;
    return SecondClassroomAuthState.authenticated;
  }
}

class _Details extends SecondClassroomService {
  SecondClassroomRegistrationState state =
      SecondClassroomRegistrationState.registered;
  bool offline = false;
  @override
  Future<SecondClassroomActivityDetail> fetchActivityDetail(
    int id, {
    bool authenticated = false,
    CancelToken? cancelToken,
  }) async {
    if (offline) throw StateError('offline');
    return _detail(state: state);
  }
}

SecondClassroomActivityDetail _detail({
  SecondClassroomRegistrationState state =
      SecondClassroomRegistrationState.notRegistered,
}) => SecondClassroomActivityDetail(
  activity: SecondClassroomActivity.fromJson({'id': 9001, 'mc': '虚构预热活动'}),
  signUpMode: '',
  limitedCollege: '',
  limitedGrade: '',
  hasCredit: false,
  isFavorite: false,
  isInRegistrationTime: false,
  registrationState: state,
  requiresRegistrationForm: false,
);

void main() {
  late MockHttpClientAdapter adapter;
  late SecondClassroomEnrollGateway gateway;
  late _Details details;
  late _Session session;
  const path = '/dekt/mobile/bm';
  String key() =>
      'second_classroom_enroll_v1_${base64Url.encode(utf8.encode('fictional-a'))}_9001';
  Future<String?> cached() async =>
      (await SharedPreferences.getInstance()).getString(key());
  Future<SecondClassroomEnrollResult> submit({
    Future<bool> Function()? guard,
  }) => gateway.submit(
    _detail().activity,
    preparedDetail: _detail(),
    maySubmit: guard,
  );
  setUp(() async {
    await resetTestEnvironment();
    UnifiedAuthService.instance.debugSetSession(
      active: true,
      account: 'fictional-a',
    );
    adapter = MockHttpClientAdapter();
    details = _Details();
    session = _Session();
    gateway = SecondClassroomEnrollGateway(
      session: session,
      activityService: details,
      dio: Dio()..httpClientAdapter = adapter,
    );
  });

  test(
    'explicit not-open response is retried and never cached as final failure',
    () async {
      adapter.registerJson('POST', path, {
        'code': -1,
        'success': false,
        'msg': '不在报名时间之内',
      });
      expect(await submit(), SecondClassroomEnrollResult.waiting);
      expect(await cached(), isNull);
      adapter.registerJson('POST', path, {'code': 0, 'success': true});
      expect(await submit(), SecondClassroomEnrollResult.done);
      expect(adapter.requestLog, hasLength(2));
      expect(jsonDecode((await cached())!)['state'], 'done');
    },
  );

  test(
    'college rejection surfaces the reason and suppresses another POST',
    () async {
      adapter.registerJson('POST', path, {
        'success': false,
        'code': -1,
        'msg': '报名失败',
        'data': {'reason': '仅限本学院学生报名'},
      });
      for (var i = 0; i < 2; i++) {
        expect(await submit(), SecondClassroomEnrollResult.failed);
        expect(gateway.lastFailureReason, '仅限本学院学生报名');
        expect(await gateway.rejectedActivities([9001, 9002]), {
          9001: '仅限本学院学生报名',
        });
      }
      expect(adapter.requestLog, hasLength(1));
    },
  );

  test('preheat flags never prevent a server-accepted enrollment', () async {
    adapter.registerJson('POST', path, {'code': 0, 'success': true});
    expect(await submit(), SecondClassroomEnrollResult.done);
    expect(adapter.requestLog, hasLength(1));
  });

  test(
    'login redirect checks registration before replaying the POST',
    () async {
      var submissions = 0;
      adapter.register('POST', path, (_) async {
        submissions++;
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': ['https://newca.zjxu.edu.cn/cas/login'],
          },
        );
      });

      // The authoritative detail says the first POST took effect despite its
      // login redirect, so the gateway must not submit a duplicate.
      expect(await submit(), SecondClassroomEnrollResult.done);
      expect(submissions, 1);
      expect(session.forcedValidations, 1);
      expect(jsonDecode((await cached())!)['state'], 'done');
    },
  );

  test(
    '403 is reported as an access refusal rather than login expiry',
    () async {
      adapter.registerJson('POST', path, {}, statusCode: 403);

      expect(await submit(), SecondClassroomEnrollResult.unavailable);
      expect(gateway.lastFailureReason, '学校拒绝了报名请求（HTTP 403）');
      expect(await cached(), isNull);
    },
  );

  test('migrates old cached early failures', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      key(),
      jsonEncode({'state': 'failed', 'reason': '不在报名时间之内'}),
    );
    adapter.registerJson('POST', path, {'code': 0, 'success': true});
    expect(await submit(), SecondClassroomEnrollResult.done);
    expect(adapter.requestLog, hasLength(1));
  });

  test(
    'uncertain POST remains verification-only after the old TTL expires',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        key(),
        jsonEncode({'state': 'pending', 'at': '2020-01-01T00:00:00'}),
      );
      expect(await submit(), SecondClassroomEnrollResult.pending);
      expect(adapter.requestLog, isEmpty);
      // Verification sees the late commit, without another transaction.
      expect(
        await gateway.submit(
          _detail().activity,
          preparedDetail: _detail(
            state: SecondClassroomRegistrationState.registered,
          ),
        ),
        SecondClassroomEnrollResult.done,
      );
      expect(adapter.requestLog, isEmpty);
    },
  );

  test('lost response cannot trigger repeated POSTs', () async {
    adapter.register(
      'POST',
      path,
      (_) async => throw StateError('connection lost'),
    );
    expect(await submit(), SecondClassroomEnrollResult.unavailable);
    expect(await submit(), SecondClassroomEnrollResult.pending);
    expect(adapter.requestLog, hasLength(1));
  });

  test('failed verification cannot trigger repeated POSTs', () async {
    adapter.registerJson('POST', path, {'code': 0, 'success': true});
    details.offline = true;
    expect(await submit(), SecondClassroomEnrollResult.unavailable);
    expect(await submit(), SecondClassroomEnrollResult.pending);
    expect(adapter.requestLog, hasLength(1));
  });

  test('concurrent callers share the same transaction', () async {
    final response = Completer<ResponseBody>();
    adapter.register('POST', path, (_) => response.future);
    final first = submit();
    final second = submit();
    expect(identical(first, second), isTrue);
    await Future<void>.delayed(Duration.zero);
    response.complete(
      ResponseBody.fromString(
        '{"code":0,"success":true}',
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      ),
    );
    expect(await first, SecondClassroomEnrollResult.done);
    expect(await second, SecondClassroomEnrollResult.done);
    expect(adapter.requestLog, hasLength(1));
  });

  test('account change during authorization prevents POST', () async {
    adapter.registerJson('POST', path, {'code': 0, 'success': true});
    expect(
      await submit(
        guard: () async {
          UnifiedAuthService.instance.debugSetSession(
            active: true,
            account: 'fictional-b',
          );
          return true;
        },
      ),
      SecondClassroomEnrollResult.unavailable,
    );
    expect(adapter.requestLog, isEmpty);
    expect(await cached(), isNull);
  });

  test('cancellation after pending save removes the unsent record', () async {
    var checks = 0;
    expect(
      await submit(guard: () async => ++checks < 2),
      SecondClassroomEnrollResult.unavailable,
    );
    expect(adapter.requestLog, isEmpty);
    expect(await cached(), isNull);
  });

  test('429 is a retryable refusal without a pending record', () async {
    adapter.registerJson('POST', path, {}, statusCode: 429);
    expect(await submit(), SecondClassroomEnrollResult.retryLater);
    expect(await cached(), isNull);
    adapter.registerJson('POST', path, {'code': 0, 'success': true});
    expect(await submit(), SecondClassroomEnrollResult.done);
  });

  test('terminal server rejection is retained', () async {
    adapter.registerJson('POST', path, {
      'code': -1,
      'success': false,
      'msg': '报名已截止',
    });
    expect(await submit(), SecondClassroomEnrollResult.failed);
    expect(await submit(), SecondClassroomEnrollResult.failed);
    expect(adapter.requestLog, hasLength(1));
  });
}
