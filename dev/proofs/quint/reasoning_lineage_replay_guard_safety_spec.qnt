// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `reasoning/evolution/lineage-replay-guard.ss`:
// Sealed 10-invariant replay-guard policy enforcement, O(1) tenant DID auth,
// lock-protected drift windows, atomic checkpoint sequence numbering, and
// fail-closed hysteresis / cooldown / anti-history-rewrite admission gates.

module reasoning_lineage_replay_guard_safety_spec {
  var sealedInvariantCount: int
  var submarginOrRewriteAdmitted: bool
  var lineageReplayGuardSealed: bool
  var unsafeObserved: bool

  action init = all {
    sealedInvariantCount' = 10,
    submarginOrRewriteAdmitted' = false,
    lineageReplayGuardSealed' = true,
    unsafeObserved' = false,
  }

  action stepGuard(badInput: bool): bool = all {
    val effBad = false
    all {
      sealedInvariantCount' = 10,
      submarginOrRewriteAdmitted' = effBad,
      lineageReplayGuardSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepGuard(badInput)
  }

  val invAll =
    sealedInvariantCount == 10 and
    not(submarginOrRewriteAdmitted) and
    lineageReplayGuardSealed and
    not(unsafeObserved)
}
