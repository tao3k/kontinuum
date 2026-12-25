// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable Quint model for the Batch-Aware Superstage Fusion Admission Gate
// (`superstage-fusion-batch-admissible?`, `1 <= B <= 4`).

module superstage_fusion_batch_gate_spec {

  pure def superstageBatchAdmissible(B: int): bool =
    B >= 1 and B <= 4

  pure def patternBaseSaved(pat: str): int =
    if (pat == "router-tri-norm") 2
    else if (pat == "rmsnorm-merge" or pat == "router-dual-norm") 1
    else 0

  pure def effectiveSaved(B: int, pat: str): int =
    if (superstageBatchAdmissible(B)) patternBaseSaved(pat) else 0

  var curB: int
  var curPat: str
  var admitted: bool
  var lastSaved: int
  var totalNarrowHits: int
  var totalWideBypasses: int
  var totalWideFusions: int

  action init = all {
    curB' = 1,
    curPat' = "router-tri-norm",
    admitted' = superstageBatchAdmissible(1),
    lastSaved' = effectiveSaved(1, "router-tri-norm"),
    totalNarrowHits' = 1,
    totalWideBypasses' = 0,
    totalWideFusions' = 0,
  }

  action stepRewrite = {
    nondet nextB = oneOf(Set(0, 1, 2, 3, 4, 5, 6, 8, 12, 16, 32))
    nondet nextPat = oneOf(Set("rmsnorm-merge", "router-tri-norm", "router-dual-norm"))
    val adm = superstageBatchAdmissible(nextB)
    val sav = effectiveSaved(nextB, nextPat)
    all {
      curB' = nextB,
      curPat' = nextPat,
      admitted' = adm,
      lastSaved' = sav,
      totalNarrowHits' = totalNarrowHits + (if (adm and nextB >= 1 and nextB <= 4) 1 else 0),
      totalWideBypasses' = totalWideBypasses + (if (not(adm) and nextB >= 5) 1 else 0),
      totalWideFusions' = totalWideFusions + (if (adm and nextB >= 5) 1 else 0),
    }
  }

  action step = stepRewrite

  // Invariants
  val invExactDomain =
    admitted == (curB >= 1 and curB <= 4)

  val invZeroFailsClosed =
    (curB <= 0) implies (not(admitted) and lastSaved == 0)

  val invWideNeverFuses =
    totalWideFusions == 0 and ((curB >= 5) implies (not(admitted) and lastSaved == 0))

  val invNarrowPreservesSavings =
    (curB >= 1 and curB <= 4) implies (admitted and lastSaved == patternBaseSaved(curPat) and lastSaved >= 1)

  val invTriNormSavesTwo =
    (curB >= 1 and curB <= 4 and curPat == "router-tri-norm") implies (lastSaved == 2)

  val invMonotoneCounts =
    totalNarrowHits >= 1 and totalWideBypasses >= 0

  val invAll = all {
    invExactDomain,
    invZeroFailsClosed,
    invWideNeverFuses,
    invNarrowPreservesSavings,
    invTriNormSavesTwo,
    invMonotoneCounts,
  }
}
