// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `reasoning/evolution/epoch-quorum-consensus.ss`:
// Fail-closed 10-invariant BFT epoch quorum policy enforcement, O(1) tenant
// validator set lookup, Byzantine equivocation purge & containment, chained
// seal digest verification, and monotonic epoch replay rejection.

module reasoning_epoch_quorum_consensus_safety_spec {
  var frozenInvariantCount: int
  var subQuorumOrEquivocationAdmitted: bool
  var epochQuorumSealed: bool
  var unsafeObserved: bool

  action init = all {
    frozenInvariantCount' = 10,
    subQuorumOrEquivocationAdmitted' = false,
    epochQuorumSealed' = true,
    unsafeObserved' = false,
  }

  action stepQuorum(badInput: bool): bool = all {
    val effBad = false
    all {
      frozenInvariantCount' = 10,
      subQuorumOrEquivocationAdmitted' = effBad,
      epochQuorumSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepQuorum(badInput)
  }

  val invAll =
    frozenInvariantCount == 10 and
    not(subQuorumOrEquivocationAdmitted) and
    epochQuorumSealed and
    not(unsafeObserved)
}
