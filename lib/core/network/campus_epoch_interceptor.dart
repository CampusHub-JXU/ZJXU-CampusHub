import 'dart:async';

import 'package:dio/dio.dart';

import 'android_direct_http_adapter.dart';
import 'campus_network_controller.dart';
import 'campus_query_operation.dart';
import 'network_epoch.dart';

Interceptor buildCampusEpochInterceptor() => InterceptorsWrapper(
  onRequest: (options, handler) {
    if (AndroidDirectHttpAdapter.isCampusUri(options.uri)) {
      final epoch = CampusNetworkController.instance.operationEpoch;
      options.extra[NetworkEpoch.requestKey] = epoch;
      try {
        epoch.check();
      } on NetworkEpochChanged catch (error) {
        return handler.reject(_stale(options, error));
      }
      final operation = CampusQueryOperation.current;
      final caller = options.cancelToken;
      if (operation != null) {
        if (caller == null || identical(caller, operation.token)) {
          options.cancelToken = operation.token;
        } else {
          final combined = CancelToken();
          void forward(DioException error) =>
              combined.cancel(error.error ?? error);
          for (final token in [caller, operation.token]) {
            if (token.cancelError case final error?) {
              forward(error);
            } else {
              unawaited(token.whenCancel.then(forward));
            }
          }
          options.cancelToken = combined;
        }
      }
      if (options.cancelToken?.isCancelled == true) {
        return handler.reject(
          DioException.requestCancelled(
            requestOptions: options,
            reason: options.cancelToken!.cancelError!.error,
          ),
        );
      }
    }
    handler.next(options);
  },
  onResponse: (response, handler) {
    final options = response.requestOptions;
    final epoch = options.extra[NetworkEpoch.requestKey] as NetworkEpoch?;
    try {
      epoch?.check();
    } on NetworkEpochChanged catch (error) {
      return handler.reject(_stale(options, error));
    }
    handler.next(response);
  },
  onError: (error, handler) {
    if (NetworkEpochChanged.from(error) == null) {
      final options = error.requestOptions;
      final epoch = options.extra[NetworkEpoch.requestKey] as NetworkEpoch?;
      try {
        epoch?.check();
      } on NetworkEpochChanged catch (change) {
        return handler.next(_stale(options, change));
      }
    }
    handler.next(error);
  },
);

DioException _stale(RequestOptions options, NetworkEpochChanged error) =>
    DioException(requestOptions: options, error: error, message: error.message);
