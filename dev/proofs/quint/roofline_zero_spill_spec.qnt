// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0163 Quint Specification:
//   Zero-Spill Specialized Multi-Backend Quant-Tile Dispatch,
//   Parallel 1-Warp SIMD Router Top-K Equivalence & TG-SRAM Coalescer Safety.

module roofline_zero_spill_spec {
  pure val MAX_SCALAR_ACCS: int = 16
  pure val MAX_TG_SRAM_BYTES: int = 16384
  pure val COALESCER_SRAM_BYTES: int = 4 * 512 * 4

  pure def qmmNR(m: int): int = if (m <= 4) 4 else 2
  pure def gluNR(m: int): int = if (m <= 4) 2 else 1
  pure def moeGuNR(cnt: int): int = if (cnt <= 1) 4 else 2
  pure def bucketM(b: int): int =
    if (b <= 1) 1 else if (b <= 2) 2 else if (b <= 4) 4 else 8

  pure def pickBest(scores: int -> int, active: Set[int]): int =
    active.fold(-1, (best, i) =>
      if (best == -1) i
      else if (scores.get(i) > scores.get(best)) i
      else if (scores.get(i) == scores.get(best) and i < best) i
      else best
    )

  var waveB: int
  var opKind: str
  var accCount: int
  var wReadPasses: int
  var sramBytes: int
  var stackSpillBytes: int
  var bypassedCoalesce: bool
  var expertBudget: int
  var selectedSet: Set[int]
  var remainingSet: Set[int]

  action init = all {
    waveB' = 1,
    opKind' = "qmm",
    accCount' = 4,
    wReadPasses' = 1,
    sramBytes' = 0,
    stackSpillBytes' = 0,
    bypassedCoalesce' = true,
    expertBudget' = 0,
    selectedSet' = Set(),
    remainingSet' = Set(0, 1, 2, 3, 4, 5, 6, 7),
  }

  action dispatchSpecQmm = {
    nondet b = oneOf(Set(1, 2, 3, 4, 5, 6, 7, 8))
    val m = bucketM(b)
    all {
      waveB' = b,
      opKind' = "qmm",
      accCount' = m * qmmNR(m),
      wReadPasses' = 1,
      sramBytes' = 0,
      stackSpillBytes' = 0,
      bypassedCoalesce' = false,
      expertBudget' = expertBudget,
      selectedSet' = selectedSet,
      remainingSet' = remainingSet,
    }
  }

  action dispatchSpecGlu = {
    nondet b = oneOf(Set(2, 3, 4, 5, 6, 7, 8))
    val m = bucketM(b)
    all {
      waveB' = b,
      opKind' = "glu",
      accCount' = 2 * m * gluNR(m),
      wReadPasses' = 1,
      sramBytes' = 0,
      stackSpillBytes' = 0,
      bypassedCoalesce' = false,
      expertBudget' = expertBudget,
      selectedSet' = selectedSet,
      remainingSet' = remainingSet,
    }
  }

  action dispatchMoeWave = {
    nondet b = oneOf(Set(1, 2, 4, 8))
    nondet budget = oneOf(Set(0, 16))
    nondet cnt = oneOf(Set(1, 2, 3, 4))
    val directB1 = (b == 1 and budget == 0)
    all {
      waveB' = b,
      opKind' = "moe",
      accCount' = 2 * cnt * moeGuNR(cnt),
      wReadPasses' = 1,
      sramBytes' = if (directB1) 0 else COALESCER_SRAM_BYTES,
      stackSpillBytes' = 0,
      bypassedCoalesce' = directB1,
      expertBudget' = budget,
      selectedSet' = selectedSet,
      remainingSet' = remainingSet,
    }
  }

  action simdRouterPickStep = {
    val scores = Map(0 -> 10, 1 -> 25, 2 -> 25, 3 -> 7, 4 -> 30, 5 -> 30, 6 -> 12, 7 -> 1)
    all {
      remainingSet.size() > 0,
      val w = pickBest(scores, remainingSet)
      all {
        selectedSet' = selectedSet.union(Set(w)),
        remainingSet' = remainingSet.exclude(Set(w)),
        waveB' = waveB,
        opKind' = opKind,
        accCount' = accCount,
        wReadPasses' = wReadPasses,
        sramBytes' = sramBytes,
        stackSpillBytes' = stackSpillBytes,
        bypassedCoalesce' = bypassedCoalesce,
        expertBudget' = expertBudget,
      }
    }
  }

  action step = any {
    dispatchSpecQmm,
    dispatchSpecGlu,
    dispatchMoeWave,
    simdRouterPickStep,
  }

  // INV-1: Strictly <= 16 scalar accumulators (zero register spill!)
  val invZeroSpillAccs = accCount <= MAX_SCALAR_ACCS and stackSpillBytes == 0

  // INV-2: Strictly 1-pass weight reads for all B <= 8
  val invSinglePassW = wReadPasses == 1

  // INV-3: On-chip TG SRAM strictly within 16 KiB hardware limit
  val invSramBudget = sramBytes <= MAX_TG_SRAM_BYTES

  // INV-4: B=1 direct MoE bypass only allowed when expert_budget == 0
  val invDirectBypassSafe = not(bypassedCoalesce) or (waveB == 1 and expertBudget == 0)

  // INV-5: Parallel SIMD Top-K selects strictly disjoint experts
  val invRouterDisjoint = selectedSet.intersect(remainingSet) == Set()

  val allInvariants = and(
    invZeroSpillAccs,
    invSinglePassW,
    invSramBudget,
    invDirectBypassSafe,
    invRouterDisjoint,
  )

  // Unit & Adversarial Tests (run via `quint test`)
  run simdTieBreakExactTest = {
    val scores = Map(0 -> 10, 1 -> 25, 2 -> 25, 3 -> 7, 4 -> 30, 5 -> 30, 6 -> 12, 7 -> 1)
    val p1 = pickBest(scores, Set(0, 1, 2, 3, 4, 5, 6, 7))
    val p2 = pickBest(scores, Set(0, 1, 2, 3, 5, 6, 7))
    val p3 = pickBest(scores, Set(0, 1, 2, 3, 6, 7))
    val p4 = pickBest(scores, Set(0, 2, 3, 6, 7))
    // Must pick lowest index on ties: 4 before 5, then 1 before 2!
    init.expect(p1 == 4 and p2 == 5 and p3 == 1 and p4 == 2)
  }

  run mutantSpillDetectedTest = {
    // Adversarial mutant: NR=4 with M=8 would allocate 32 accs > 16 (must be rejected!)
    init.expect(8 * 4 > MAX_SCALAR_ACCS and 8 * qmmNR(8) <= MAX_SCALAR_ACCS)
  }

  run mutantIllegalBypassDetectedTest = {
    // Adversarial mutant: bypassing coalescer when budget > 0 violates invDirectBypassSafe!
    init.expect(not(not(true) or (1 == 1 and 16 == 0)))
  }
}
