import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jxu_campus_hub/app/campus_background_maintenance.dart';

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
      usage: () => action('usage'),
      electricity: () => action('electricity'),
      notice: () => action('notice'),
      widget: () => action('widget'),
    );
  });

  test(
    'one wakeup preserves hourly, two-hour and three-hour deadlines',
    () async {
      expect(await maintenance.run(), isTrue);
      expect(calls, ['second', 'usage', 'electricity', 'notice', 'widget']);
      calls.clear();
      now = now.add(const Duration(hours: 1));
      await maintenance.run();
      expect(calls, ['second', 'usage', 'electricity']);
      calls.clear();
      now = now.add(const Duration(hours: 1));
      await maintenance.run();
      expect(calls, ['second', 'usage', 'electricity', 'notice']);
      calls.clear();
      now = now.add(const Duration(hours: 1));
      await maintenance.run();
      expect(calls, ['second', 'usage', 'electricity', 'widget']);
    },
  );

  test(
    'offline cache alerts do not defer online jobs until another hour',
    () async {
      online = false;
      expect(await maintenance.run(), isFalse);
      expect(calls, ['electricity']);
      calls.clear();
      online = true;
      await maintenance.run();
      expect(calls, ['second', 'usage', 'notice', 'widget']);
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
      expect(calls, ['second', 'usage', 'notice', 'widget']);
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
      widget: () async {
        calls.add('widget');
        return true;
      },
    );
    expect(await maintenance.run(), isFalse);
    expect(calls, ['second', 'usage', 'electricity', 'notice', 'widget']);
    calls.clear();
    expect(await maintenance.run(), isTrue);
    expect(calls, ['second']);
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
      usage: () async => true,
      electricity: () async => true,
      notice: () async => true,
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
      usage: () async => true,
      electricity: () async => true,
      notice: () async => true,
      widget: () async => true,
    );
    final first = maintenance.run();
    final second = maintenance.run();
    expect(identical(first, second), isTrue);
    gate.complete(true);
    await first;
  });
}
