import 'package:dio/dio.dart';

import '../auth/academic_auth_guard.dart';
import '../auth/academic_request_identity.dart';
import '../auth/zhengfang_auth.dart';
import '../network/campus_query_operation.dart';
import '../network/network_epoch.dart';

/// [postZhengfangQuery] 的结果：身份版本 receipt + 已通过校验的 `items` 列表。
class ZhengfangQueryResult {
  const ZhengfangQueryResult({
    required this.session,
    required this.items,
    required this.networkEpoch,
  });

  final AcademicSession session;
  final NetworkEpoch networkEpoch;
  final List<dynamic> items;
}

/// 正方「只读查询」POST 的共用流程（成绩 / 考试）。
///
/// 经 [AcademicAuthGuard.guardRoutedQuery] 发送，保留有界再查询与身份 receipt
/// 语义；`su` 取 [session] 的 owner。返回前校验响应的会话 receipt
/// （否则抛 [authExpiredException]）以及响应 200 且含 `items` 列表（否则抛
/// [unexpectedResponseException]）。
Future<ZhengfangQueryResult> postZhengfangQuery({
  required String path,
  required String gnmkdm,
  required AcademicSession session,
  required String formBody,
  required Object authExpiredException,
  required Object unexpectedResponseException,
}) async {
  // 用 Object? 接收：302 改道 / 登录页等 HTML 响应体若按 Map 强转，会在
  // Dio 内部抛 TypeError（DioException.unknown），guard 就看不到状态码。
  final auth = ZhengfangAuth.instance;
  final owner = session.owner;
  final guarded = await AcademicAuthGuard.guardRoutedQuery<Object?>(
    owner: owner,
    replayOnNetworkChange: true,
    expectedSession: session,
    authExpiredException: authExpiredException,
    request: (mode) => auth
        .academicDioForMode(mode)
        .post<Object?>(
          auth.buildPortalUrl(path, mode: mode),
          queryParameters: {'doType': 'query', 'gnmkdm': gnmkdm, 'su': owner},
          data: formBody,
          cancelToken: CampusQueryOperation.current?.token,
          options: Options(
            contentType: 'application/x-www-form-urlencoded',
            followRedirects: false,
            validateStatus: (status) => status != null && status < 1000,
            headers: {
              'Referer': auth.buildPortalUrl(
                '/xtgl/index_initMenu.html',
                mode: mode,
                queryParameters: {'jsdm': 'xs'},
              ),
              'X-Requested-With': 'XMLHttpRequest',
            },
          ),
        ),
  );
  final settledSession = guarded.session;
  if (settledSession == null || settledSession.owner != owner) {
    throw authExpiredException;
  }
  if (AcademicAuthGuard.responseRouteFailure(guarded.response)
      case final failure?) {
    throw failure;
  }
  final data = guarded.response.data;
  final items = data is Map ? data['items'] : null;
  if (guarded.response.statusCode != 200 || items is! List) {
    throw unexpectedResponseException;
  }
  guarded.networkEpoch.check();
  return ZhengfangQueryResult(
    session: settledSession,
    items: items,
    networkEpoch: guarded.networkEpoch,
  );
}
