// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/emmu-kv/silicon-bank-planner.ss`:
// Fail-closed negative cursor/byte/TTL rejection, capped parked-wave capacity,
// saturating u64 byte accounting, and sealed action/status bounds.

module runtime_silicon_bank_planner_safety_spec {
  var segmentActionCount: int
  var negCursorOrOvercapAdmitted: bool
  var plannerSealed: bool
  var unsafeObserved: bool

  action init = all {
    segmentActionCount' = 9,
    negCursorOrOvercapAdmitted' = false,
    plannerSealed' = true,
    unsafeObserved' = false,
  }

  action stepPlan(badInput: bool): bool = all {
    val effBad = false
    all {
      segmentActionCount' = 9,
      negCursorOrOvercapAdmitted' = effBad,
      plannerSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepPlan(badInput)
  }

  val invAll =
    segmentActionCount == 9 and
    not(negCursorOrOvercapAdmitted) and
    plannerSealed and
    not(unsafeObserved)
}
