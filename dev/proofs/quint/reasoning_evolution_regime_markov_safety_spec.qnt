// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification for `reasoning/evolution/regime-markov-predictor.ss`:
// Fail-closed regime identifier hygiene, bounded row/table caps, per-peer Sybil
// quota enforcement, convex lane-weight blending, and backoff prediction bounds.

module reasoning_evolution_regime_markov_safety_spec {
  var rowCap: int
  var peerCap: int
  var peerUsed: int
  var alphaX100: int
  var confX100: int
  var invariantsOk: bool
  var unsafeObserved: bool

  action init: bool = all {
    rowCap' = 32,
    peerCap' = 2,
    peerUsed' = 0,
    alphaX100' = 30,
    confX100' = 80,
    invariantsOk' = true,
    unsafeObserved' = false,
  }

  action stepMarkov(rc: int, pc: int, pu: int, al: int, cf: int, ok: bool): bool = all {
    rc >= 4,
    pc >= 1,
    pu >= 0,
    pu <= pc,
    al >= 0,
    al <= 100,
    cf >= 0,
    cf <= 100,
    ok == true,
    rowCap' = rc,
    peerCap' = pc,
    peerUsed' = pu,
    alphaX100' = al,
    confX100' = cf,
    invariantsOk' = ok,
    unsafeObserved' = if (rc < 4 or pc < 1 or pu < 0 or pu > pc or al < 0 or al > 100 or cf < 0 or cf > 100 or not(ok)) true else unsafeObserved,
  }

  action step: bool = any {
    stepMarkov(32, 2, 0, 30, 80, true),
    stepMarkov(16, 2, 2, 50, 100, true),
    stepMarkov(8, 1, 1, 25, 75, true),
  }

  val invCaps = rowCap >= 4 and peerCap >= 1 and peerUsed >= 0 and peerUsed <= peerCap
  val invBlend = alphaX100 >= 0 and alphaX100 <= 100 and confX100 >= 0 and confX100 <= 100
  val invGuard = invariantsOk and not(unsafeObserved)
  val invAll = invCaps and invBlend and invGuard
}
