import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/auth/background_session_gate.dart';

void main() {
  late Directory dir;
  late DateTime now;
  late BackgroundSessionGate gate;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('bg_gate_test');
    now = DateTime(2026, 9, 30, 10);
    gate = BackgroundSessionGate.debugNew(
      directoryProvider: () async => dir,
      now: () => now,
    );
  });

  tearDown(() async {
    gate.debugReset();
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  void advance(Duration d) => now = now.add(d);

  Future<void> enterColdStart() =>
      gate.enterForeground(coldStart: true, waitForClaim: Duration.zero);

  test('claim granted when no foreground heartbeat', () async {
    final claim = await gate.tryClaim();
    expect(claim, isNotNull);
    expect(await gate.shouldYield(claim!), isFalse);
  });

  test('claim refused while foreground heartbeat is fresh', () async {
    await enterColdStart();
    expect(await gate.isForegroundActive(), isTrue);
    expect(await gate.tryClaim(), isNull);
  });

  test('stale foreground heartbeat no longer blocks claim', () async {
    await enterColdStart();
    gate.stopHeartbeat();
    advance(
      BackgroundSessionGate.foregroundFreshFor + const Duration(seconds: 1),
    );
    expect(await gate.tryClaim(), isNotNull);
  });

  test('leaveForeground lets background claim immediately', () async {
    await enterColdStart();
    await gate.leaveForeground();
    expect(await gate.tryClaim(), isNotNull);
  });

  test('second claim refused until first released or expired', () async {
    final first = await gate.tryClaim();
    expect(await gate.tryClaim(), isNull);
    await gate.release(first!);
    expect(await gate.tryClaim(), isNotNull);
  });

  test('claim expires after TTL', () async {
    final first = await gate.tryClaim();
    advance(BackgroundSessionGate.claimTtl + const Duration(seconds: 1));
    expect(await gate.shouldYield(first!), isTrue);
    expect(await gate.tryClaim(), isNotNull);
  });

  test('superseded claim cannot overwrite the current handoff', () async {
    final first = (await gate.tryClaim())!;
    advance(BackgroundSessionGate.claimTtl);
    final second = (await gate.tryClaim())!;
    await gate.release(second, change: BackgroundSessionChangeKind.refreshed);
    advance(const Duration(seconds: 1));
    await gate.release(first, change: BackgroundSessionChangeKind.revoked);
    final change = await gate.enterForeground(waitForClaim: Duration.zero);
    expect(change?.kind, BackgroundSessionChangeKind.refreshed);
  });

  test('holder yields when foreground returns', () async {
    final claim = await gate.tryClaim();
    expect(await gate.shouldYield(claim!), isFalse);
    await enterColdStart();
    expect(await gate.shouldYield(claim), isTrue);
  });

  test(
    'released change is reported once; cold start only sets the baseline',
    () async {
      final claim = await gate.tryClaim();
      advance(const Duration(seconds: 5));
      await gate.release(claim!, change: BackgroundSessionChangeKind.committed);

      expect(
        await gate.enterForeground(
          coldStart: true,
          waitForClaim: Duration.zero,
        ),
        isNull,
      );
      expect(await gate.enterForeground(waitForClaim: Duration.zero), isNull);

      await gate.leaveForeground();
      advance(const Duration(minutes: 5));
      final second = await gate.tryClaim();
      advance(const Duration(seconds: 5));
      await gate.release(second!, change: BackgroundSessionChangeKind.revoked);

      final change = await gate.enterForeground(waitForClaim: Duration.zero);
      expect(change?.kind, BackgroundSessionChangeKind.revoked);
      expect(await gate.enterForeground(waitForClaim: Duration.zero), isNull);
    },
  );

  test('enterForeground waits for an active claim to be released', () async {
    final claim = await gate.tryClaim();
    final entering = gate.enterForeground(
      waitForClaim: const Duration(seconds: 3),
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await gate.release(claim!);
    await entering;
    expect(await gate.isForegroundActive(), isTrue);
  });

  test('cold start does not wait for an active claim', () async {
    final claim = await gate.tryClaim();
    final started = DateTime.now();
    await gate.enterForeground(
      coldStart: true,
      waitForClaim: const Duration(seconds: 5),
    );
    expect(DateTime.now().difference(started).inMilliseconds, lessThan(1000));
    // 心跳已写入，后台据此让位。
    expect(await gate.isForegroundActive(), isTrue);
    expect(await gate.shouldYield(claim!), isTrue);
  });

  test(
    'expired-prompt is rate limited; rollback resets it, foreground does not',
    () async {
      expect(await gate.claimExpiredPrompt(), isTrue);
      expect(await gate.claimExpiredPrompt(), isFalse);

      await gate.rollbackExpiredPrompt();
      expect(await gate.claimExpiredPrompt(), isTrue);

      advance(
        BackgroundSessionGate.promptMinInterval + const Duration(minutes: 1),
      );
      expect(await gate.claimExpiredPrompt(), isTrue);

      expect(await gate.claimExpiredPrompt(), isFalse);
      // 进入前台（冷启动 / 回前台）不得重置限频，否则常开应用的用户每轮都被提醒。
      await enterColdStart();
      expect(await gate.claimExpiredPrompt(), isFalse);
      await gate.enterForeground(waitForClaim: Duration.zero);
      expect(await gate.claimExpiredPrompt(), isFalse);
    },
  );

  test('foreground recovery can clear the expired-prompt record', () async {
    expect(await gate.claimExpiredPrompt(), isTrue);
    expect(await gate.claimExpiredPrompt(), isFalse);
    expect(await gate.clearExpiredPrompt(), isTrue);
    expect(await gate.clearExpiredPrompt(), isFalse);
    expect(await gate.claimExpiredPrompt(), isTrue);
  });

  test(
    'expired-prompt record is scoped to the domain that raised it',
    () async {
      expect(await gate.claimExpiredPrompt(domain: 'unified'), isTrue);
      expect(await gate.clearExpiredPrompt(domain: 'academic'), isFalse);
      expect(await gate.claimExpiredPrompt(domain: 'academic'), isFalse);
      expect(await gate.clearExpiredPrompt(domain: 'unified'), isTrue);
      expect(await gate.claimExpiredPrompt(domain: 'academic'), isTrue);
      expect(await gate.clearExpiredPrompt(), isTrue);
    },
  );

  test('committed recovery clears the expired-prompt record', () async {
    expect(await gate.claimExpiredPrompt(), isTrue);
    final claim = await gate.tryClaim();
    await gate.release(claim!, change: BackgroundSessionChangeKind.committed);
    expect(await gate.claimExpiredPrompt(), isTrue);
  });

  File stateFile() => File(
    '${dir.path}${Platform.pathSeparator}'
    '${BackgroundSessionGate.stateFileName}',
  );

  test('missing state file is an empty state and can be claimed', () async {
    expect(await stateFile().exists(), isFalse);
    expect(await gate.tryClaim(), isNotNull);
  });

  test('corrupt state file fails closed for the background', () async {
    await stateFile().writeAsString('not json');
    expect(await gate.tryClaim(), isNull);
    expect(await gate.isForegroundActive(), isTrue);
    expect(await gate.claimExpiredPrompt(), isFalse);
    // 后台不得改写损坏文件。
    expect(await stateFile().readAsString(), 'not json');
  });

  test('wrong-schema state file fails closed for the background', () async {
    await stateFile().writeAsString('{"v":999}');
    expect(await gate.tryClaim(), isNull);
  });

  test('foreground heals a corrupt state file', () async {
    await stateFile().writeAsString('not json');
    await enterColdStart();
    gate.stopHeartbeat();
    await gate.leaveForeground();
    expect(await gate.tryClaim(), isNotNull);
  });

  test('revoked change carries owner and epoch through the gate', () async {
    await enterColdStart();
    await gate.leaveForeground();
    advance(const Duration(minutes: 5));
    final claim = await gate.tryClaim();
    advance(const Duration(seconds: 5));
    await gate.release(
      claim!,
      change: BackgroundSessionChangeKind.revoked,
      changeAccount: '2020001',
      changeEpoch: 7,
    );

    final change = await gate.enterForeground(waitForClaim: Duration.zero);
    gate.stopHeartbeat();
    expect(change?.kind, BackgroundSessionChangeKind.revoked);
    expect(change?.account, '2020001');
    expect(change?.epoch, 7);
  });

  test('revokedStillApplies only for the same account and epoch', () {
    final change = BackgroundSessionChange(
      BackgroundSessionChangeKind.revoked,
      now,
      account: '2020001',
      epoch: 7,
    );
    expect(
      change.revokedStillApplies(currentAccount: '2020001', currentEpoch: 7),
      isTrue,
    );
    expect(
      change.revokedStillApplies(currentAccount: '2020001', currentEpoch: 8),
      isFalse,
    );
    expect(
      change.revokedStillApplies(currentAccount: '2020002', currentEpoch: 7),
      isFalse,
    );
    expect(
      change.revokedStillApplies(currentAccount: '2020001', currentEpoch: null),
      isFalse,
    );
    expect(
      BackgroundSessionChange(
        BackgroundSessionChangeKind.revoked,
        now,
      ).revokedStillApplies(currentAccount: '2020001', currentEpoch: 7),
      isFalse,
    );
    expect(
      BackgroundSessionChange(
        BackgroundSessionChangeKind.committed,
        now,
        account: '2020001',
        epoch: 7,
      ).revokedStillApplies(currentAccount: '2020001', currentEpoch: 7),
      isFalse,
    );
  });
}
