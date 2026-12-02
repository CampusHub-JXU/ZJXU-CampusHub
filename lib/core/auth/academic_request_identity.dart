import 'auth_session_persistence.dart';
import 'credential_store.dart';
import 'zhengfang_auth.dart';

typedef AcademicRequestIdentity = ({String? owner, int revision});

/// A verified academic subject and the versions that authorize an in-flight result.
typedef AcademicSession = ({String owner, int revision, int epoch});

AcademicRequestIdentity get currentAcademicIdentity {
  final auth = ZhengfangAuth.instance;
  return (owner: auth.verifiedStudentId, revision: auth.sessionRevision);
}

Future<AcademicSession?> captureAcademicSession(
  AcademicRequestIdentity identity,
) async {
  final owner = identity.owner;
  if (owner == null || identity != currentAcademicIdentity) return null;
  final session = await AuthSessionPersistence.instance.read(
    CredentialSessionDomain.academic,
  );
  if (!session.active ||
      session.account != owner ||
      identity != currentAcademicIdentity) {
    return null;
  }
  return (owner: owner, revision: identity.revision, epoch: session.epoch);
}

bool isAcademicIdentityCurrent(AcademicSession session) =>
    currentAcademicIdentity ==
    (owner: session.owner, revision: session.revision);

/// Linearizes local result acceptance with durable logout and session commits.
/// The callback may only do local work and must never reacquire the auth lock.
Future<T?> withCurrentAcademicSession<T extends Object>(
  AcademicSession session,
  Future<T?> Function() action,
) async {
  if (!isAcademicIdentityCurrent(session)) return null;
  final result = await AuthSessionPersistence.instance.withCurrentSession<T?>(
    CredentialSessionDomain.academic,
    account: session.owner,
    expectedEpoch: session.epoch,
    action: () async {
      if (!isAcademicIdentityCurrent(session)) return null;
      return action();
    },
  );
  return isAcademicIdentityCurrent(session) ? result : null;
}

bool acceptsAcademicPageResult({
  required bool mounted,
  required int requestGeneration,
  required int currentGeneration,
  required AcademicRequestIdentity requestIdentity,
  required AcademicRequestIdentity pageIdentity,
}) =>
    mounted &&
    requestGeneration == currentGeneration &&
    requestIdentity.owner != null &&
    pageIdentity == requestIdentity &&
    currentAcademicIdentity == requestIdentity;

/// The request may report its own expiry immediately after auth revoked it.
bool acceptsAcademicPageAuthFailure({
  required bool mounted,
  required int requestGeneration,
  required int currentGeneration,
  required AcademicRequestIdentity requestIdentity,
  required AcademicRequestIdentity pageIdentity,
}) {
  if (!mounted || requestGeneration != currentGeneration) return false;
  final live = currentAcademicIdentity;
  if (pageIdentity != live) return false;
  return live == requestIdentity ||
      (live.owner == null && live.revision == requestIdentity.revision + 1);
}
