/// Eligibility and transaction outcomes shared by the state store and coordinator.
enum AuthRecoveryDecision {
  proceed,
  committed,
  exchangeFailed,
  ticketRejected,
  aborted,
  disabled,
  revoked,
  cooldown,
  manualHoldActive,
  manualRequired,
  accountMismatch,
  busy,
}
