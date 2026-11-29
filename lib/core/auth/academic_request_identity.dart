import 'zhengfang_auth.dart';

/// Shared acceptance rule for an asynchronous academic page result.
///
/// Keep request ordering local to the page; use the live authentication
/// identity to reject results from a superseded session.
bool acceptsAcademicPageResult({
  required bool mounted,
  required int requestGeneration,
  required int currentGeneration,
  required String owner,
  required int revision,
  required bool pageLoggedIn,
  required String? pageOwner,
  required int pageRevision,
}) {
  if (!mounted || requestGeneration != currentGeneration) return false;
  final auth = ZhengfangAuth.instance;
  return pageLoggedIn &&
      pageOwner == owner &&
      pageRevision == revision &&
      auth.isLoggedIn &&
      auth.sessionRevision == revision &&
      auth.verifiedStudentId == owner;
}
