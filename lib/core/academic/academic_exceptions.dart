/// 教务业务（成绩 / 考试 / 课表）共用的异常基类与语义。
///
/// 各 feature 保留各自的具体子类型（页面按具体类型 catch），且
/// 「登录过期」仍是该 feature 的「请求异常」子类型（既有调用方 / 测试依赖）。
class AcademicRequestException implements Exception {
  const AcademicRequestException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 教务登录状态过期异常的共用 message。
const academicSessionExpiredMessage = '登录失效，请重新登录';

/// 明确由服务端判定会话失效的业务异常。
///
/// UI 可据此显示统一登录失效提示；网络、超时和路由错误不得实现此接口。
abstract interface class SessionExpiredFailure {}

/// 业务层能够安全展示给用户的刷新失败原因。
abstract interface class RefreshFailureMessageProvider {
  String get refreshFailureMessage;
}

/// 标记「教务登录状态已过期」的异常（由各 feature 的 AuthExpired 异常实现）。
abstract interface class AcademicSessionExpired
    implements SessionExpiredFailure {
  /// 自动登录是否因连续身份失败被暂停。为 true 时页面应提示用户手动登录
  /// 一次（登录成功后会由登录控件重新武装自动登录）。
  bool get automaticLoginPaused;
}
