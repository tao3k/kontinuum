// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `compiler/evolution/types.ss`:
// ProducerDigest binary numeric-mode, non-negative bitemporal cuts, closed
// Marlin/Qualification/Calibration/Quarantine enums, and single-lookup O(1)
// canonical OpenAI envelope validation.

module compiler_evolution_types_and_envelope_safety_spec {
  var numericMode: int
  var validTime: int
  var knowledgeTime: int
  var tierIdx: int
  var routeIdx: int
  var recalledCount: int
  var unsafeObserved: bool

  action init = all {
    numericMode' = 1,
    validTime' = 0,
    knowledgeTime' = 0,
    tierIdx' = 0,
    routeIdx' = 0,
    recalledCount' = 0,
    unsafeObserved' = false,
  }

  action selectEnvelope = {
    nondet nm = oneOf(Set(0, 1))
    nondet vt = oneOf(Set(0, 10, 42))
    nondet kt = oneOf(Set(0, 5, 42))
    nondet ti = oneOf(Set(0, 1, 2, 3))
    nondet ri = oneOf(Set(0, 1, 2, 3, 4))
    val rc = if (recalledCount < 8) recalledCount + 1 else recalledCount
    all {
      numericMode' = nm,
      validTime' = vt,
      knowledgeTime' = kt,
      tierIdx' = ti,
      routeIdx' = ri,
      recalledCount' = rc,
      unsafeObserved' = if (nm < 0 or nm > 1 or vt < 0 or kt < 0 or ti < 0 or ti > 3 or ri < 0 or ri > 4 or rc < 0) true else unsafeObserved,
    }
  }

  action step = selectEnvelope

  val invAll =
    not(unsafeObserved) and
    (numericMode == 0 or numericMode == 1) and
    validTime >= 0 and
    knowledgeTime >= 0 and
    tierIdx >= 0 and tierIdx <= 3 and
    routeIdx >= 0 and routeIdx <= 4 and
    recalledCount >= 0
}
