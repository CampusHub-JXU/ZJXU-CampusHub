import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';

import 'cancel_token_x.dart';
import 'campus_query_operation.dart';
import 'network_epoch.dart';
import 'shared_persist_cookie_jar.dart';

Interceptor buildCookieInterceptor(
  CookieJar cookieJar, {
  bool responseOriginOnly = false,
}) {
  if (cookieJar is SharedPersistCookieJar) {
    return _SharedCookieManager(cookieJar);
  }
  return responseOriginOnly
      ? _ResponseOriginCookieManager(cookieJar)
      : CookieManager(cookieJar);
}

class _SharedCookieManager extends _ResponseOriginCookieManager {
  _SharedCookieManager(this.jar) : super(jar);

  final SharedPersistCookieJar jar;
  final _versions = Expando<CookieRequestVersion>();

  @override
  Future<String> loadCookies(RequestOptions options) => jar.withLock(() async {
    _versions[options] = await jar.requestVersion();
    return super.loadCookies(options);
  });

  @override
  Future<void> saveCookies(Response<dynamic> response) async {
    if (response.headers['set-cookie']?.isNotEmpty != true) return;
    final version = _versions[response.requestOptions];
    if (version == null) return;
    await jar.withLock(() async {
      if (version != await jar.requestVersion()) return;
      final options = response.requestOptions;
      final epoch = options.extra[NetworkEpoch.requestKey] as NetworkEpoch?;
      if (CampusQueryOperation.current case final operation?) {
        jar.requirePublication(operation.check);
        jar.cancelPublication(operation.token);
        jar.limitPublication(() => operation.remaining);
      }
      if (options.cancelToken case final token?) {
        jar.requirePublication(token.throwIfCancelled);
        jar.cancelPublication(token);
      }
      if (epoch == null) {
        await super.saveCookies(response);
      } else {
        await epoch.run(() => super.saveCookies(response));
      }
    });
  }
}

class _ResponseOriginCookieManager extends CookieManager {
  _ResponseOriginCookieManager(super.cookieJar);

  @override
  Future<void> saveCookies(Response<dynamic> response) async {
    final network =
        response.requestOptions.extra[NetworkEpoch.requestKey] as NetworkEpoch?;
    if (network?.isCurrent == false) return;
    // 复用 CookieManager 的解析，但禁止它把 3xx 的 Cookie 再写入 Location。
    return super.saveCookies(
      Response<dynamic>(
        requestOptions: response.requestOptions,
        headers: response.headers,
        redirects: response.redirects,
      ),
    );
  }
}
