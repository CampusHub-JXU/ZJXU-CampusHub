/// A failed automatic refresh may be retried after this cooldown. Services
/// can use a longer interval where the existing resource policy requires it.
const automaticRefreshCooldown = Duration(minutes: 5);

/// Retains a failed attempt only for the resource identity that produced it.
/// Callers check fresh cache and in-flight requests before consulting it.
class RefreshBackoff<T> {
  ({Object scope, DateTime at, T failure})? _last;

  ({T failure})? recentFailure(Object scope, [DateTime? now]) {
    final last = _last;
    if (last == null || last.scope != scope) return null;
    final age = (now ?? DateTime.now()).difference(last.at);
    return !age.isNegative && age < automaticRefreshCooldown
        ? (failure: last.failure)
        : null;
  }

  void failed(Object scope, T failure, [DateTime? now]) {
    _last = (scope: scope, at: now ?? DateTime.now(), failure: failure);
  }

  void succeeded(Object scope) {
    if (_last?.scope == scope) _last = null;
  }

  void clear() => _last = null;
}
