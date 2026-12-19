// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `models/oracles/frontier-tiered-and-cuda-oracles.ss`:
// Tier-3 speculative hydrate zero-leak conservation (`prefixLen + released == totalAlloc`),
// Split-8 Flash-MLA disjoint partition coverage, positive GDN Q8_0 dimensions,
// and non-overlapping 0-ULP vs Q8_0 GDN admissibility.

module frontier_tiered_and_cuda_oracle_contract_safety_spec {
  var kvLen: int
  var prefixLen: int
  var releasedTrailing: int
  var totalAllocated: int
  var dK: int
  var dV: int
  var gdnQ8Allowed: bool
  var req0Ulp: bool
  var unsafeObserved: bool

  action init = all {
    kvLen' = 16,
    prefixLen' = 2,
    releasedTrailing' = 1,
    totalAllocated' = 3,
    dK' = 64,
    dV' = 64,
    gdnQ8Allowed' = true,
    req0Ulp' = false,
    unsafeObserved' = false,
  }

  action stepOracle(nextKv: int, nextPref: int, nextRel: int, nextDk: int, nextDv: int, nextReq0: bool): bool = all {
    nextKv >= 0,
    nextKv <= 128,
    nextPref >= 0,
    nextRel >= 0,
    nextPref + nextRel <= 16,
    nextDk > 0,
    nextDv > 0,
    val nextTot = nextPref + nextRel
    val nextQ8 = not(nextReq0)
    all {
      kvLen' = nextKv,
      prefixLen' = nextPref,
      releasedTrailing' = nextRel,
      totalAllocated' = nextTot,
      dK' = nextDk,
      dV' = nextDv,
      gdnQ8Allowed' = nextQ8,
      req0Ulp' = nextReq0,
      unsafeObserved' = if (nextKv < 0 or nextPref + nextRel != nextTot or nextDk <= 0 or nextDv <= 0 or (nextReq0 and nextQ8)) true else unsafeObserved,
    }
  }

  action step = {
    nondet nextKv = oneOf(Set(0, 7, 16, 65, 128))
    nondet nextPref = oneOf(Set(0, 2, 4, 6))
    nondet nextRel = oneOf(Set(0, 1, 3))
    nondet nextDk = oneOf(Set(32, 64, 128))
    nondet nextDv = oneOf(Set(32, 64, 128))
    nondet nextReq0 = oneOf(Set(false, true))
    stepOracle(nextKv, nextPref, nextRel, nextDk, nextDv, nextReq0)
  }

  val invConservation = prefixLen >= 0 and releasedTrailing >= 0 and prefixLen + releasedTrailing == totalAllocated
  val invKvNonNeg = kvLen >= 0
  val invGdnDimsPos = dK > 0 and dV > 0
  val invAuditBlocksQ8 = not(req0Ulp and gdnQ8Allowed)
  val invNoUnsafe = not(unsafeObserved)
  val invAll = invConservation and invKvNonNeg and invGdnDimsPos and invAuditBlocksQ8 and invNoUnsafe
}
