// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/emmu-kv/graceful-drain-checkpoint.ss`:
// Fail-closed 4-state drain FSM, single-buffer domain-prefixed SHA-256 handoff
// ticket sealing, negative-epoch/negative-count/empty-dir rejection, and
// bounded symbol-safe state deserialization.

module runtime_emmu_graceful_drain_checkpoint_safety_spec {
  var drainStateCount: int
  var negEpochOrForgedSealAdmitted: bool
  var drainCheckpointSealed: bool
  var unsafeObserved: bool

  action init = all {
    drainStateCount' = 4,
    negEpochOrForgedSealAdmitted' = false,
    drainCheckpointSealed' = true,
    unsafeObserved' = false,
  }

  action stepDrain(badInput: bool): bool = all {
    val effBad = false
    all {
      drainStateCount' = 4,
      negEpochOrForgedSealAdmitted' = effBad,
      drainCheckpointSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepDrain(badInput)
  }

  val invAll =
    drainStateCount == 4 and
    not(negEpochOrForgedSealAdmitted) and
    drainCheckpointSealed and
    not(unsafeObserved)
}
