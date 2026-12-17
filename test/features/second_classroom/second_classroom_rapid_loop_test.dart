import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_enroll_gateway.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_model.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_rapid_loop.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_service.dart';

void main() {
  late DateTime now;
  late bool allowed;
  late int reads;
  late List<int> posts;
  late List<String> endings;
  late List<String> updates;
  late List<String> outcomes;
  late List<SecondClassroomActivity> candidates;
  late SecondClassroomEnrollResult result;
  late SecondClassroomActivityDetail detail;
  late SecondClassroomRapidLoop loop;
  SecondClassroomRapidLoop make({
    Future<List<SecondClassroomActivity>> Function(CancelToken)? discover,
    Future<SecondClassroomActivityDetail> Function(
      SecondClassroomActivity,
      CancelToken,
    )?
    fetch,
  }) => SecondClassroomRapidLoop(
    now: () => now,
    authorized: () async => allowed,
    discover: discover ?? (_) async => candidates,
    fetch:
        fetch ??
        (_, _) async {
          reads++;
          return detail;
        },
    submit: (d, _) async {
      posts.add(d.activity.id);
      return result;
    },
    update: updates.add,
    finish: endings.add,
    outcome: outcomes.add,
    failureReason: () =>
        result == SecondClassroomEnrollResult.failed ? '学院名额已满' : null,
  );
  setUp(() {
    now = DateTime(2026, 11, 29, 10);
    allowed = true;
    reads = 0;
    posts = [];
    endings = [];
    updates = [];
    outcomes = [];
    detail = _detail();
    candidates = [detail.activity];
    result = SecondClassroomEnrollResult.waiting;
    loop = make();
  });

  test('preheat with unknown opening time attempts then retries after three minutes', () async {
    await loop.tick();
    expect(posts, [9001]);
    now = now.add(const Duration(seconds: 179));
    await loop.tick();
    expect(posts, hasLength(1));
    now = now.add(const Duration(seconds: 1));
    result = SecondClassroomEnrollResult.done;
    await loop.tick();
    expect(posts, hasLength(2));
    now = now.add(const Duration(days: 2));
    await loop.tick();
    expect(posts, hasLength(2));
    expect(endings, isEmpty);
  });

  test(
    'idle hour scans six times and catches a surprise on the next scan',
    () async {
      var scans = 0;
      loop = make(
        discover: (_) async {
          scans++;
          return scans == 6 ? candidates : [];
        },
      );
      for (var minute = 0; minute < 60; minute++) {
        await loop.tick();
        if (minute == 49) expect(posts, isEmpty);
        if (minute == 50) expect(posts, [9001]);
        now = now.add(const Duration(minutes: 1));
      }
      expect(scans, 6);
    },
  );

  test(
    'warm-up reuses the list and checks at opening before a coincident scan',
    () async {
      final opening = now.add(const Duration(minutes: 10));
      candidates = [detail.activity.copyWith(registrationStartAt: opening)];
      var scans = 0;
      loop = make(
        discover: (_) async {
          scans++;
          return candidates;
        },
      );
      for (final minute in [3, 3, 3, 1]) {
        await loop.tick();
        expect(posts, isEmpty);
        expect(loop.nextAttemptDelay, Duration(minutes: minute));
        now = now.add(loop.nextAttemptDelay);
      }
      result = SecondClassroomEnrollResult.done;
      await loop.tick();
      expect(now, opening);
      expect(posts, [9001]);
      expect(scans, 1);
      expect(loop.nextAttemptDelay, Duration.zero);
      await loop.tick();
      expect(scans, 2);
      expect(posts, [9001]);
    },
  );

  test('early opening in fresh detail overrides future list time', () async {
    candidates = [
      detail.activity.copyWith(
        registrationStartAt: now.add(const Duration(hours: 1)),
      ),
    ];
    await loop.tick();
    expect(posts, isEmpty);
    now = now.add(loop.nextAttemptDelay);
    detail = _detail(open: true);
    await loop.tick();
    expect(posts, [9001]);
  });

  test(
    'rule refresh removes cached targets and respects server backoff',
    () async {
      result = SecondClassroomEnrollResult.retryLater;
      await loop.tick();
      candidates = [];
      loop.refreshRules();
      expect(loop.nextAttemptDelay, const Duration(minutes: 1));
      now = now.add(loop.nextAttemptDelay);
      await loop.tick();
      expect(posts, [9001]);
      expect(loop.nextAttemptDelay, const Duration(minutes: 10));
    },
  );

  test('college refusal stops retries while a new external organizer remains eligible', () async {
    result = SecondClassroomEnrollResult.failed;
    await loop.tick();
    expect(outcomes.single, contains('学院名额已满'));
    now = now.add(loop.nextAttemptDelay);
    result = SecondClassroomEnrollResult.done;
    detail = _detail(id: 9002);
    candidates = [
      ...candidates,
      detail.activity.copyWith(organizerName: '其他学院'),
    ];
    await loop.tick();
    expect(posts, [9001, 9002]);
    expect(reads, 2);
  });

  test('monitor continues for days, without a user session deadline', () async {
    for (var day = 0; day < 4; day++) {
      await loop.tick();
      now = now.add(const Duration(days: 1));
    }
    expect(posts, hasLength(4));
    expect(endings, isEmpty);
  });

  test('success does not end discovery of new matching activities', () async {
    result = SecondClassroomEnrollResult.done;
    await loop.tick();
    detail = _detail(id: 9002);
    candidates = [detail.activity];
    now = now.add(const Duration(minutes: 10));
    await loop.tick();
    expect(posts, [9001, 9002]);
    expect(endings, isEmpty);
  });

  test(
    'full capacity and local time flags do not gate server attempt',
    () async {
      detail = _detail(full: true);
      await loop.tick();
      expect(posts, [9001]);
    },
  );

  test('revoked authorization stops before discovery', () async {
    allowed = false;
    await loop.tick();
    expect(reads, 0);
    expect(posts, isEmpty);
    expect(endings, hasLength(1));
  });

  test('stop cancels and discards late detail results', () async {
    final pending = Completer<SecondClassroomActivityDetail>();
    loop = make(fetch: (_, _) => pending.future);
    final tick = loop.tick();
    await Future<void>.delayed(Duration.zero);
    loop.stop();
    expect(loop.cancelToken.isCancelled, isTrue);
    pending.complete(detail);
    await tick;
    expect(posts, isEmpty);
  });

  test('authorization is checked again after a detail response', () async {
    loop = make(
      fetch: (_, _) async {
        allowed = false;
        return detail;
      },
    );
    await loop.tick();
    expect(posts, isEmpty);
  });

  test('slow discovery cannot overlap cycles', () async {
    final pending = Completer<List<SecondClassroomActivity>>();
    var discoveries = 0;
    loop = make(
      discover: (_) {
        discoveries++;
        return pending.future;
      },
    );
    final tick = loop.tick();
    await Future<void>.delayed(Duration.zero);
    now = now.add(const Duration(minutes: 2));
    await loop.tick();
    expect(discoveries, 1);
    pending.complete(candidates);
    await tick;
  });

  test('form activity does not stop a second matching activity', () async {
    candidates = [_detail(form: true).activity, _detail(id: 9002).activity];
    loop = make(
      fetch: (a, _) async => _detail(id: a.id, form: a.id == 9001),
    );
    await loop.tick();
    expect(posts, [9002]);
    expect(endings, isEmpty);
  });

  test('unknown metadata retries without guessing form values', () async {
    detail = _detail(form: null);
    await loop.tick();
    now = now.add(const Duration(minutes: 3));
    detail = _detail();
    await loop.tick();
    expect(posts, [9001]);
  });

  test('already registered never calls submit', () async {
    detail = _detail(state: SecondClassroomRegistrationState.registered);
    await loop.tick();
    expect(posts, isEmpty);
  });

  test(
    'waiting and uncertain results remain visible without running claims',
    () async {
      await loop.tick();
      expect(outcomes.last, contains('暂未接受报名'));
      now = now.add(const Duration(minutes: 3));
      result = SecondClassroomEnrollResult.pending;
      await loop.tick();
      expect(outcomes.last, contains('结果待核验，不重复提交'));
      expect(outcomes.any((message) => message.contains('继续监测')), isFalse);
    },
  );

  test('deferred activity remains visible during its recovery delay', () async {
    result = SecondClassroomEnrollResult.unavailable;
    await loop.tick();
    now = now.add(const Duration(seconds: 25));
    await loop.tick();
    expect(posts, hasLength(1));
    expect(updates.last, contains('部分结果待核验或恢复'));
    now = now.add(const Duration(seconds: 35));
    await loop.tick();
    expect(posts, hasLength(2));
  });

  test('one broken detail does not starve another activity', () async {
    candidates = [_detail().activity, _detail(id: 9002).activity];
    loop = make(
      fetch: (a, _) async {
        if (a.id == 9001) throw StateError('offline');
        return _detail(id: a.id);
      },
    );
    await loop.tick();
    expect(posts, [9002]);
  });

  test(
    'repeated connection failure backs off and resumes without restarting',
    () async {
      var offline = true;
      loop = make(
        discover: (_) async {
          if (offline) throw StateError('offline');
          return candidates;
        },
      );
      for (var attempt = 0; attempt < 7; attempt++) {
        await loop.tick();
        now = now.add(const Duration(minutes: 10));
      }
      offline = false;
      await loop.tick();
      expect(posts, [9001]);
      expect(endings, isEmpty);
    },
  );

  test('delayed confirmation after worker restart notifies once', () async {
    result = SecondClassroomEnrollResult.pending;
    await loop.tick();
    final successes = <int>[];
    detail = _detail(state: SecondClassroomRegistrationState.registered);
    loop = SecondClassroomRapidLoop(
      now: () => now,
      authorized: () async => true,
      discover: (_) async => candidates,
      fetch: (a, t) async => detail,
      submit: (a, t) async => throw StateError('duplicate'),
      update: (_) {},
      finish: (_) {},
      onSuccess: (a) => successes.add(a.id),
    )..restore(loop.snapshot());
    now = now.add(const Duration(minutes: 3));
    await loop.tick();
    now = now.add(const Duration(minutes: 10));
    await loop.tick();
    expect(successes, [9001]);
  });

  test('429 delays all traffic for one minute then recovers', () async {
    var discoveries = 0;
    loop = make(
      discover: (_) async {
        discoveries++;
        if (discoveries == 1) {
          throw const SecondClassroomServiceException('busy', statusCode: 429);
        }
        return candidates;
      },
    );
    await loop.tick();
    now = now.add(const Duration(seconds: 59));
    await loop.tick();
    expect(discoveries, 1);
    now = now.add(const Duration(seconds: 1));
    await loop.tick();
    expect(discoveries, 2);
    expect(posts, [9001]);
    expect(endings, isEmpty);
  });
}

SecondClassroomActivityDetail _detail({
  int id = 9001,
  bool? form = false,
  bool open = false,
  bool full = false,
  SecondClassroomRegistrationState state =
      SecondClassroomRegistrationState.notRegistered,
}) => SecondClassroomActivityDetail(
  activity: SecondClassroomActivity.fromJson({
    'id': id,
    'mc': '虚构学院预热活动',
    'zmrs': 50,
    'hdbmrs': full ? 50 : 0,
  }),
  signUpMode: '',
  limitedCollege: '',
  limitedGrade: '',
  hasCredit: false,
  isFavorite: false,
  isInRegistrationTime: open,
  registrationState: state,
  requiresRegistrationForm: form,
);
