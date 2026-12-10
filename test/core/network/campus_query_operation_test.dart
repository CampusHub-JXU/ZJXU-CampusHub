import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/network/campus_query_operation.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('嵌套 read 在内层 cancelToken 取消后立即终止，且不污染外层操作', () async {
    final outer = CampusQueryOperation.read(() async {
      final inner = CancelToken();
      final nested = CampusQueryOperation.read(
        () => Completer<int>().future,
        cancelToken: inner,
      );
      inner.cancel('inner-cancel');
      Object? caught;
      try {
        await nested;
      } catch (error) {
        caught = error;
      }
      expect(caught, 'inner-cancel', reason: '内层取消原因必须原样透出');
      // 外层操作仍然可用：后续嵌套查询正常完成。
      return CampusQueryOperation.read(
        () async => 7,
        cancelToken: CancelToken(),
      );
    });
    expect(await outer, 7);
  });

  test('嵌套 read 在外层总时限到期时同步终止', () {
    fakeAsync((fake) {
      Object? outerError;
      Object? nestedError;
      final nestedStarted = Completer<void>();
      CampusQueryOperation.read(() async {
        final nested = CampusQueryOperation.read(
          () => Completer<int>().future,
          cancelToken: CancelToken(),
        );
        nested.then(
          (_) {},
          onError: (Object error) {
            nestedError = error;
          },
        );
        nestedStarted.complete();
        return nested;
      }).then(
        (_) {},
        onError: (Object error) {
          outerError = error;
        },
      );
      fake.flushMicrotasks();
      expect(nestedStarted.isCompleted, isTrue);

      fake.elapse(const Duration(seconds: 26));
      fake.flushMicrotasks();

      expect(outerError, isA<TimeoutException>());
      expect(nestedError, isA<TimeoutException>());
    });
  });

  test('嵌套 read 的内层失败不消耗外层重放预算', () async {
    final attempt = await CampusQueryOperation.read(() async {
      try {
        await CampusQueryOperation.read(
          () async => throw StateError('inner-boom'),
          cancelToken: CancelToken(),
        );
      } on StateError {
        // 预期内层失败已在此收敛。
      }
      return CampusQueryOperation.current!.attempt;
    });
    expect(attempt, 0);
  });

  test('已取消的内层令牌让嵌套 read 立即失败', () async {
    final token = CancelToken()..cancel('pre-cancelled');
    Object? caught;
    try {
      await CampusQueryOperation.read(() async => 1, cancelToken: token);
    } catch (error) {
      caught = error;
    }
    expect(caught, isA<DioException>());
    expect((caught as DioException).error, 'pre-cancelled');
  });
}
