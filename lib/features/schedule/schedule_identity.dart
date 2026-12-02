import '../../core/auth/zhengfang_auth.dart';

/// 当前已登录教务身份（active + 非空账号）；未登录 / 空白账号返回 null。
({String owner, int revision})? currentScheduleIdentity() {
  final auth = ZhengfangAuth.instance;
  final owner = auth.verifiedStudentId;
  if (owner == null) return null;
  return (owner: owner, revision: auth.sessionRevision);
}

bool isScheduleIdentityCurrent(String owner, int revision) {
  final current = currentScheduleIdentity();
  return current != null &&
      current.owner == owner &&
      current.revision == revision;
}
