// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Over-RAM Shannon Demand-Only Prefill Compaction, Sunk-Read Tier-1 Absorption,
// & Bounded B=1..4 Multi-Batch 1-CB Fused ExactBitplaneLmHeadPruner (`OS-1`..`OS-3`).

module overram_shannon_demand_absorption_and_multibatch_pruner_spec {
  pure val CAP_PER_LAYER = 111
  pure val RESERVE_SLOTS = 4
  pure val STAGE_CAP = 48
  pure val BASE_FILL_CAP = 16
  pure val FLOOR_Q16 = 45430
  pure val K_MIN = 3
  pure val MAX_PRUNER_B = 4

  var liveHot: int
  var evictions: int
  var totalStageCopies: int
  var totalBlindStageCopies: int
  var lastAdmittedCold: int
  var lastSpineExact: bool
  var lastPrunerB: int
  var lastPrunerUsed: bool
  var lastPrunerBoundedKl: bool
  var lastPrunerQ6k: bool
  var lastPrunerHardEsc: bool
  var lastPrunerShortlist: bool
  var cbfViolations: int

  pure def min2(a: int, b: int): int = if (a <= b) a else b
  pure def max2(a: int, b: int): int = if (a >= b) a else b

  pure def bulkRowHasDeficit(hotCnt: int, hotMass: int, totMass: int): bool =
    (hotCnt < K_MIN) or (hotMass * 65536 < FLOOR_Q16 * totMass)

  pure def shannonDemandColdAdmitted(spCold: int, deficitCold: int, ccap: int): int = {
    val spEff = min2(spCold, ccap)
    val rem = ccap - spEff
    spEff + min2(deficitCold, rem)
  }

  pure def safePrefillBindCap(curLive: int, cap: int, res: int, baseCap: int): int = {
    val target = cap - res
    if (curLive < target) min2(target - curLive, baseCap)
    else 0
  }

  pure def lmheadPrunerFusedAdmissible(
    isQ6k: bool, isBkl: bool, b1CertOk: bool, hardEsc: bool, shortlist: bool, roiOk: bool, b: int
  ): bool =
    isQ6k and not(hardEsc) and not(shortlist) and roiOk and
    (b >= 1) and (b <= MAX_PRUNER_B) and
    ((b == 1 and b1CertOk) or (b >= 2 and isBkl))

  action init = all {
    liveHot' = 0,
    evictions' = 0,
    totalStageCopies' = 0,
    totalBlindStageCopies' = 0,
    lastAdmittedCold' = 0,
    lastSpineExact' = true,
    lastPrunerB' = 1,
    lastPrunerUsed' = false,
    lastPrunerBoundedKl' = true,
    lastPrunerQ6k' = true,
    lastPrunerHardEsc' = false,
    lastPrunerShortlist' = false,
    cbfViolations' = 0,
  }

  action stepOverRamPrefillWave = {
    nondet spCold = 0.to(8).oneOf()
    nondet deficitCold = 0.to(48).oneOf()
    nondet extraSufficientCold = 0.to(32).oneOf()
    nondet ccap = Set(16, 32, 48).oneOf()
    val admitted = shannonDemandColdAdmitted(spCold, deficitCold, ccap)
    val blindAdmitted = shannonDemandColdAdmitted(spCold, deficitCold + extraSufficientCold, ccap)
    val fillCap = safePrefillBindCap(liveHot, CAP_PER_LAYER, RESERVE_SLOTS, BASE_FILL_CAP)
    val absorbed = min2(admitted, fillCap)
    val staged = admitted - absorbed
    val nextLive = liveHot + absorbed
    all {
      liveHot' = nextLive,
      evictions' = evictions,
      totalStageCopies' = totalStageCopies + staged,
      totalBlindStageCopies' = totalBlindStageCopies + blindAdmitted,
      lastAdmittedCold' = admitted,
      lastSpineExact' = true,
      lastPrunerB' = lastPrunerB,
      lastPrunerUsed' = lastPrunerUsed,
      lastPrunerBoundedKl' = lastPrunerBoundedKl,
      lastPrunerQ6k' = lastPrunerQ6k,
      lastPrunerHardEsc' = lastPrunerHardEsc,
      lastPrunerShortlist' = lastPrunerShortlist,
      cbfViolations' = if (nextLive > CAP_PER_LAYER - RESERVE_SLOTS) cbfViolations + 1 else cbfViolations,
    }
  }

  action stepDecodePrunerWave = {
    nondet b = Set(1, 2, 3, 4, 6, 8).oneOf()
    nondet isQ6k = Bool.oneOf()
    nondet isBkl = Bool.oneOf()
    nondet b1Ok = Bool.oneOf()
    nondet hardEsc = Bool.oneOf()
    nondet shortlist = Bool.oneOf()
    nondet roiOk = Bool.oneOf()
    val usePrn = lmheadPrunerFusedAdmissible(isQ6k, isBkl, b1Ok, hardEsc, shortlist, roiOk, b)
    all {
      liveHot' = liveHot,
      evictions' = evictions,
      totalStageCopies' = totalStageCopies,
      totalBlindStageCopies' = totalBlindStageCopies,
      lastAdmittedCold' = lastAdmittedCold,
      lastSpineExact' = lastSpineExact,
      lastPrunerB' = b,
      lastPrunerUsed' = usePrn,
      lastPrunerBoundedKl' = isBkl,
      lastPrunerQ6k' = isQ6k,
      lastPrunerHardEsc' = hardEsc,
      lastPrunerShortlist' = shortlist,
      cbfViolations' = cbfViolations,
    }
  }

  action step = any {
    stepOverRamPrefillWave,
    stepDecodePrunerWave,
  }

  // OS-1: Single micro-wave bound & strict savings vs blind Roofline staging
  val invOs1DemandBounded =
    (lastAdmittedCold <= STAGE_CAP) and
    lastSpineExact and
    (totalStageCopies <= totalBlindStageCopies)

  // OS-2: CBF Tier-1 zero-eviction & certified budget preservation
  val invOs2CbfZeroEviction =
    (liveHot <= CAP_PER_LAYER - RESERVE_SLOTS) and
    (liveHot <= CAP_PER_LAYER) and
    (evictions == 0) and
    (cbfViolations == 0)

  // OS-3: Multi-batch LM-Head pruner strictly bounded to 1 <= B <= 4, Q6_K, no hardEsc/shortlist, B>=2 requires BKL
  val invOs3PrunerSafe =
    not(lastPrunerUsed) or (
      (lastPrunerB >= 1) and
      (lastPrunerB <= MAX_PRUNER_B) and
      lastPrunerQ6k and
      not(lastPrunerHardEsc) and
      not(lastPrunerShortlist) and
      ((lastPrunerB == 1) or lastPrunerBoundedKl)
    )

  val invAll = invOs1DemandBounded and invOs2CbfZeroEviction and invOs3PrunerSafe
}
