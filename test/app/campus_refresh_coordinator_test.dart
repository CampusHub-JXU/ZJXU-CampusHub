import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/app/campus_refresh_coordinator.dart';
import 'package:jxu_campus_hub/core/auth/connect_mode_resolver.dart';
import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/core/network/route_gate.dart';
import 'package:jxu_campus_hub/core/network/campus_network_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'foreground reacts once per usable epoch on a non-Android host',
    () async {
      final network = CampusNetworkController.instance;
      network.debugIsAndroidOverride = false;
      addTearDown(network.debugReset);
      var rounds = 0;
      final coordinator = CampusRefreshCoordinator(
        ready: () => true,
        refresh: () async {
          rounds++;
        },
      );
      addTearDown(coordinator.dispose);
      coordinator.start();
      await coordinator.refreshNow();
      await Future<void>.delayed(Duration.zero);
      final initialRounds = rounds;
      network.debugApplySnapshot(
        CampusNetworkSnapshot.fromMap({
          'generation': 9,
          'hasPhysicalNetwork': true,
        }),
        notifyRateLimiter: false,
      );
      await coordinator.refreshNow();
      expect(rounds, initialRounds + 1);
      network.observeNativeGeneration(10);
      expect(network.usableEpoch.value, isNull);
    },
  );

  test(
    'resume invalidates both the resolver cache and the active route lease',
    () async {
      final resolver = ConnectModeResolver.instance;
      addTearDown(resolver.debugReset);
      final gate = RouteGate();
      final target = Uri.parse(ZhengfangAuth.directAcademicServiceUrl);
      var verdict = RouteVerdict.webVpnRedirected;
      var probes = 0;
      resolver.directVerdictChecker = (_) async {
        probes++;
        return verdict;
      };
      final selected = <ZhengfangMode>[];
      final coordinator = CampusRefreshCoordinator(
        ready: () => true,
        refresh: () async {
          selected.add((await gate.acquire(target)).mode);
        },
      );
      addTearDown(coordinator.dispose);
      await coordinator.refreshNow();
      coordinator.setForeground(true);
      await coordinator.refreshNow();
      expect(probes, 1);
      coordinator.setForeground(false);
      verdict = RouteVerdict.direct;
      coordinator.setForeground(true);
      await coordinator.refreshNow();

      expect(selected, [
        ZhengfangMode.webVpn,
        ZhengfangMode.webVpn,
        ZhengfangMode.direct,
      ]);
      expect(probes, 2);
    },
  );

  test(
    'bootstrap readiness and foreground gate refresh; resume catches up',
    () async {
      var ready = false;
      var calls = 0;
      final coordinator = CampusRefreshCoordinator(
        ready: () => ready,
        refresh: () async {
          calls++;
        },
      );
      addTearDown(coordinator.dispose);
      await coordinator.refreshNow();
      expect(calls, 0);
      ready = true;
      await coordinator.refreshNow();
      expect(calls, 1);
      coordinator.setForeground(false);
      await coordinator.refreshNow();
      expect(calls, 1);
      coordinator.setForeground(true);
      await coordinator.refreshNow();
      expect(calls, 2);
    },
  );

  test(
    'concurrent triggers join; a login completion queues one follow-up',
    () async {
      var calls = 0;
      final gate = Completer<void>();
      final coordinator = CampusRefreshCoordinator(
        ready: () => true,
        refresh: () async {
          calls++;
          if (calls == 1) await gate.future;
        },
      );
      addTearDown(coordinator.dispose);
      final first = coordinator.refreshNow();
      final joined = coordinator.refreshNow();
      expect(joined, same(first));
      coordinator.requestRefresh();
      coordinator.requestRefresh();
      expect(calls, 1);
      gate.complete();
      await Future.wait([first, joined]);
      await coordinator.refreshNow();
      expect(calls, 2);
    },
  );

  test('going inactive drops a queued follow-up until next resume', () async {
    final gate = Completer<void>();
    var calls = 0;
    final coordinator = CampusRefreshCoordinator(
      ready: () => true,
      refresh: () async {
        if (++calls == 1) await gate.future;
      },
    );
    addTearDown(coordinator.dispose);

    final first = coordinator.refreshNow();
    coordinator.requestRefresh();
    coordinator.setForeground(false);
    gate.complete();
    await first;
    expect(calls, 1);

    coordinator.setForeground(true);
    await coordinator.refreshNow();
    expect(calls, 2);
  });

  test('periodic triggers coalesce into the in-flight round', () async {
    var calls = 0;
    final gate = Completer<void>();
    final coordinator = CampusRefreshCoordinator(
      ready: () => true,
      refresh: () async {
        if (++calls == 1) await gate.future;
      },
    );
    addTearDown(coordinator.dispose);

    final first = coordinator.refreshNow();
    coordinator.requestRefresh();
    coordinator.requestRefresh();
    expect(calls, 1);
    gate.complete();
    await first;
    await Future<void>.delayed(Duration.zero);
    expect(calls, 1, reason: '周期触发不得排追加轮次');
  });

  test(
    'manual request during an in-flight round queues exactly one follow-up',
    () async {
      var calls = 0;
      final gate = Completer<void>();
      final coordinator = CampusRefreshCoordinator(
        ready: () => true,
        refresh: () async {
          if (++calls == 1) await gate.future;
        },
      );
      addTearDown(coordinator.dispose);

      final first = coordinator.refreshNow();
      coordinator.requestRefresh(trigger: RefreshTrigger.manual);
      coordinator.requestRefresh(trigger: RefreshTrigger.manual);
      coordinator.requestRefresh();
      expect(calls, 1);

      gate.complete();
      await first;
      await coordinator.refreshNow();
      expect(calls, 2, reason: '并发页面刷新与周期触发合并为一次追加轮次');
    },
  );

  test(
    'a failed round keeps the scheduler usable for the next round',
    () async {
      var calls = 0;
      final coordinator = CampusRefreshCoordinator(
        ready: () => true,
        refresh: () async {
          if (++calls == 1) throw StateError('refresh failed');
        },
      );
      addTearDown(coordinator.dispose);

      await expectLater(coordinator.refreshNow(), throwsStateError);
      await coordinator.refreshNow();
      expect(calls, 2);
    },
  );
}
