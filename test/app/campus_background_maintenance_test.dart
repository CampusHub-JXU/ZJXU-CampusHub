import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jxu_campus_hub/app/campus_background_maintenance.dart';
import 'package:jxu_campus_hub/core/async/refresh_backoff.dart';

void main() {
  late DateTime now;
  late bool online;
  late bool host;
  late List<String> calls;
  late CampusBackgroundMaintenance maintenance;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    now = DateTime(2026, 12, 1, 10);
    online = true;
    host = false;
    calls = [];
    Future<bool> action(String name) async {
      calls.add(name);
      return true;
    }

    maintenance = CampusBackgroundMaintenance(
      now: () => now,
      online: () async => online,
      hostActive: () async => host,
      secondClassroom: () => action('second'),
      sessionContinuity: () => action('session'),
      usage: () => action('usage'),
      electricity: () => action('electricity'),
      notice: () => action('notice'),
      grades: () => action('grades'),
      widget: () => action('widget'),
    );
  });

  test(
    'one wakeup preserves hourly, two-hour and three-hour deadlines',
    () async {
      expect((await maintenance.run()).retry, isFalse);
      expect(calls, [
        'second',
        'session',
        'usage',
        'grades',
        'electricity',
        'notice',
        'widget',
      ]);
      calls.clear();
      now = now.add(const Duration(hours: 1));
      await maintenance.run();
      expect(calls, ['second', 'usage', 'grades', 'electricity']);
      calls.clear();
      now = now.add(const Duration(hours: 1));
      await maintenance.run();
      expect(calls, ['second', 'usage', 'grades', 'electricity', 'notice']);
      calls.clear();
      now = now.add(const Duration(hours: 1));
      await maintenance.run();
      expect(calls, ['second', 'usage', 'grades', 'electricity', 'widget']);
      calls.clear();
      now = now.add(const Duration(hours: 1));
      await maintenance.run();
      expect(calls, [
        'second',
        'session',
        'usage',
        'grades',
        'electricity',
        'notice',
      ]);
    },
  );

  test(
    'partial wakeup reports degraded and leaves missing network work due',
    () async {
      online = false;
      final partial = await maintenance.run();
      expect(partial.status, BackgroundWorkStatus.degraded);
      expect(partial.retry, isTrue);
      expect(calls, ['electricity']);
      expect((await maintenance.run()).status, BackgroundWorkStatus.retry);
      host = true;
      expect((await maintenance.run()).status, BackgroundWorkStatus.skipped);
      online = true;
      host = false;
      expect((await maintenance.run()).status, BackgroundWorkStatus.success);
      expect(calls.where((name) => name == 'electricity'), hasLength(1));
    },
  );

  test(
    'offline cache alerts do not defer online jobs until another hour',
    () async {
      online = false;
      expect((await maintenance.run()).retry, isTrue);
      expect(calls, ['electricity']);
      calls.clear();
      online = true;
      await maintenance.run();
      expect(calls, [
        'second',
        'session',
        'usage',
        'grades',
        'notice',
        'widget',
      ]);
    },
  );

  test(
    'active host owns network; yielding does not consume deadlines',
    () async {
      host = true;
      await maintenance.run();
      expect(calls, ['electricity']);
      calls.clear();
      host = false;
      await maintenance.run();
      expect(calls, [
        'second',
        'session',
        'usage',
        'grades',
        'notice',
        'widget',
      ]);
    },
  );

  test('failed sibling retries without repeating successful jobs', () async {
    var failures = 1;
    maintenance = CampusBackgroundMaintenance(
      now: () => now,
      online: () async => true,
      hostActive: () async => false,
      secondClassroom: () async {
        calls.add('second');
        if (failures-- > 0) throw StateError('offline');
        return true;
      },
      sessionContinuity: () async => true,
      usage: () async {
        calls.add('usage');
        return true;
      },
      electricity: () async {
        calls.add('electricity');
        return true;
      },
      notice: () async {
        calls.add('notice');
        return true;
      },
      grades: () async => true,
      widget: () async {
        calls.add('widget');
        return true;
      },
    );
    expect((await maintenance.run()).retry, isTrue);
    expect(calls, ['second', 'usage', 'electricity', 'notice', 'widget']);
    calls.clear();
    expect((await maintenance.run()).retry, isTrue);
    expect(calls, isEmpty);
    now = now.add(automaticRefreshCooldown);
    expect((await maintenance.run()).retry, isFalse);
    expect(calls, ['second']);
  });

  test('host resume mid-wakeup leaves remaining network jobs due', () async {
    maintenance = CampusBackgroundMaintenance(
      now: () => now,
      online: () async => true,
      hostActive: () async => host,
      secondClassroom: () async {
        if (!calls.contains('second')) {
          calls.add('second');
          host = true;
        }
        return true;
      },
      sessionContinuity: () async {
        calls.add('session');
        return true;
      },
      usage: () async {
        calls.add('usage');
        return true;
      },
      electricity: () async {
        calls.add('electricity');
        return true;
      },
      notice: () async {
        calls.add('notice');
        return true;
      },
      grades: () async => true,
      widget: () async {
        calls.add('widget');
        return true;
      },
    );
    expect((await maintenance.run()).retry, isFalse);
    expect(calls, ['second', 'electricity']);
    host = false;
    expect((await maintenance.run()).retry, isFalse);
    expect(calls, [
      'second',
      'electricity',
      'session',
      'usage',
      'notice',
      'widget',
    ]);
  });

  test('slow siblings do not defer the following hourly wakeup', () async {
    final start = now;
    var runs = 0;
    maintenance = CampusBackgroundMaintenance(
      now: () => now,
      online: () async => true,
      hostActive: () async => false,
      secondClassroom: () async {
        runs++;
        now = now.add(const Duration(minutes: 2));
        return true;
      },
      sessionContinuity: () async => true,
      usage: () async => true,
      electricity: () async => true,
      notice: () async => true,
      grades: () async => true,
      widget: () async => true,
    );
    await maintenance.run();
    now = start.add(const Duration(hours: 1));
    await maintenance.run();
    expect(runs, 2);
  });

  test('simultaneous triggers share a single maintenance run', () async {
    final gate = Completer<bool>();
    maintenance = CampusBackgroundMaintenance(
      online: () => gate.future,
      hostActive: () async => false,
      secondClassroom: () async => true,
      sessionContinuity: () async => true,
      usage: () async => true,
      electricity: () async => true,
      notice: () async => true,
      grades: () async => true,
      widget: () async => true,
    );
    final first = maintenance.run();
    final second = maintenance.run();
    expect(identical(first, second), isTrue);
    gate.complete(true);
    await first;
  });
}
