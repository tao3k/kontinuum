// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsSplitKCollectiveCertifiedSuper32Spec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_splitk_collective_certified_super32_base {
  pure val MAX_TOTAL_SPLITS = 16
  pure val MAX_MID_SPLITS = 15
  pure val MAX_BATCH = 16

  var certTier: int
  var lastWaveCert: int
  var batchWidth: int
  var cachedTapeBatch: int
  var tapeNonDyadic: bool
  var ooppCompacted: bool
  var seqLen: int
  var midSplitCount: int
  var totalPartials: int
  var lastSkippedBlocks: int
  var lastWaveMassUsed: int
  var lastWaveMassBudget: int
  var anchorOmissionViolations: int
  var budgetOverflowViolations: int
  var scratchSlotOverflows: int
  var ooppAliasViolations: int
  var dyadicTapeAliasViolations: int
  var collectiveDominanceViolations: int

  action init = all {
    certTier' = 0,
    lastWaveCert' = 0,
    batchWidth' = 8,
    cachedTapeBatch' = 8,
    tapeNonDyadic' = true,
    ooppCompacted' = false,
    seqLen' = 4096,
    midSplitCount' = 4,
    totalPartials' = 4,
    lastSkippedBlocks' = 0,
    lastWaveMassUsed' = 0,
    lastWaveMassBudget' = 0,
    anchorOmissionViolations' = 0,
    budgetOverflowViolations' = 0,
    scratchSlotOverflows' = 0,
    ooppAliasViolations' = 0,
    dyadicTapeAliasViolations' = 0,
    collectiveDominanceViolations' = 0,
  }

  action actSwitchCert(nextCert: int): bool = all {
    certTier' = nextCert,
    lastWaveCert' = lastWaveCert, batchWidth' = batchWidth, cachedTapeBatch' = cachedTapeBatch, tapeNonDyadic' = tapeNonDyadic, ooppCompacted' = ooppCompacted, seqLen' = seqLen,
    midSplitCount' = midSplitCount, totalPartials' = totalPartials, lastSkippedBlocks' = lastSkippedBlocks, lastWaveMassUsed' = lastWaveMassUsed, lastWaveMassBudget' = lastWaveMassBudget, anchorOmissionViolations' = anchorOmissionViolations,
    budgetOverflowViolations' = budgetOverflowViolations, scratchSlotOverflows' = scratchSlotOverflows, ooppAliasViolations' = ooppAliasViolations, dyadicTapeAliasViolations' = dyadicTapeAliasViolations, collectiveDominanceViolations' = collectiveDominanceViolations,
  }

  action actToggleOoppCompacted(comp: bool): bool = all {
    ooppCompacted' = comp,
    certTier' = certTier, lastWaveCert' = lastWaveCert, batchWidth' = batchWidth, cachedTapeBatch' = cachedTapeBatch, tapeNonDyadic' = tapeNonDyadic, seqLen' = seqLen,
    midSplitCount' = midSplitCount, totalPartials' = totalPartials, lastSkippedBlocks' = lastSkippedBlocks, lastWaveMassUsed' = lastWaveMassUsed, lastWaveMassBudget' = lastWaveMassBudget, anchorOmissionViolations' = anchorOmissionViolations,
    budgetOverflowViolations' = budgetOverflowViolations, scratchSlotOverflows' = scratchSlotOverflows, ooppAliasViolations' = ooppAliasViolations, dyadicTapeAliasViolations' = dyadicTapeAliasViolations, collectiveDominanceViolations' = collectiveDominanceViolations,
  }

  action actResizeBatch(nextB: int): bool = all {
    batchWidth' = nextB,
    cachedTapeBatch' = nextB,
    tapeNonDyadic' = (nextB > 1),
    certTier' = certTier, lastWaveCert' = lastWaveCert, ooppCompacted' = ooppCompacted, seqLen' = seqLen, midSplitCount' = midSplitCount, totalPartials' = totalPartials,
    lastSkippedBlocks' = lastSkippedBlocks, lastWaveMassUsed' = lastWaveMassUsed, lastWaveMassBudget' = lastWaveMassBudget, anchorOmissionViolations' = anchorOmissionViolations, budgetOverflowViolations' = budgetOverflowViolations, scratchSlotOverflows' = scratchSlotOverflows,
    ooppAliasViolations' = ooppAliasViolations, dyadicTapeAliasViolations' = dyadicTapeAliasViolations, collectiveDominanceViolations' = collectiveDominanceViolations,
  }

  action actExecSplitKWave(nextSeq: int, pMid: int, candSkip: int, needCnt: int): bool = all {
    val nMid = (if (((nextSeq / 32) > 4)) ((nextSeq / 32) - 4) else 0)
    val bud = (if ((certTier == 0)) 0 else (if ((certTier == 1)) 120 else 480))
    val perB = (bud / pMid)
    val skP = (if (or {
    (certTier == 0),
    (nMid == 0),
    (needCnt > 0)
  }) 0 else (if ((candSkip <= perB)) candSkip else perB))
    val totM = (pMid * skP)
    val pTot = (if (or {
    (certTier == 0),
    (nMid == 0)
  }) pMid else (pMid + 1))
    val coll = (if ((needCnt > 0)) 1 else 0)
    val domAdd = (if ((coll > needCnt)) 1 else 0)
    val budAdd = (if ((totM > bud)) 1 else 0)
    val scrAdd = (if ((pTot > MAX_TOTAL_SPLITS)) 1 else 0)
    val dyaAdd = (if ((not(tapeNonDyadic) and (cachedTapeBatch != batchWidth))) 1 else 0)
    all {
      seqLen' = nextSeq,
      lastWaveCert' = (if (ooppCompacted) lastWaveCert else certTier),
      midSplitCount' = (if (ooppCompacted) midSplitCount else pMid),
      totalPartials' = (if (ooppCompacted) totalPartials else pTot),
      lastSkippedBlocks' = (if (ooppCompacted) lastSkippedBlocks else (if ((skP > 0)) pMid else 0)),
      lastWaveMassUsed' = (if (ooppCompacted) lastWaveMassUsed else totM),
      lastWaveMassBudget' = (if (ooppCompacted) lastWaveMassBudget else bud),
      cachedTapeBatch' = (if (ooppCompacted) cachedTapeBatch else batchWidth),
      budgetOverflowViolations' = (if (ooppCompacted) budgetOverflowViolations else (budgetOverflowViolations + budAdd)),
      scratchSlotOverflows' = (if (ooppCompacted) scratchSlotOverflows else (scratchSlotOverflows + scrAdd)),
      dyadicTapeAliasViolations' = (if (ooppCompacted) dyadicTapeAliasViolations else (dyadicTapeAliasViolations + dyaAdd)),
      collectiveDominanceViolations' = (if (ooppCompacted) collectiveDominanceViolations else (collectiveDominanceViolations + domAdd)),
      certTier' = certTier, batchWidth' = batchWidth, tapeNonDyadic' = tapeNonDyadic, ooppCompacted' = ooppCompacted, anchorOmissionViolations' = anchorOmissionViolations, ooppAliasViolations' = ooppAliasViolations,
    },
  }

  action baseStep = any {
    {
      nondet nextCert = oneOf(Set(0, 1, 2))
      actSwitchCert(nextCert)
    },
    {
      nondet comp = oneOf(Set(false, true))
      actToggleOoppCompacted(comp)
    },
    {
      nondet nextB = oneOf(Set(1, 4, 5, 8))
      actResizeBatch(nextB)
    },
    {
      nondet nextSeq = oneOf(Set(128, 1024, 4096, 8192))
      nondet pMid = oneOf(Set(1, 4, 8, 15))
      nondet candSkip = oneOf(Set(0, 25, 120))
      nondet needCnt = oneOf(Set(0, 1, 4, 8))
      actExecSplitKWave(nextSeq, pMid, candSkip, needCnt)
    },
  }

  val invZeroSafetyViolations = and {
    (anchorOmissionViolations == 0),
    (budgetOverflowViolations == 0),
    (scratchSlotOverflows == 0),
    (ooppAliasViolations == 0),
    (dyadicTapeAliasViolations == 0),
    (collectiveDominanceViolations == 0)
  }
  val invGlobalSplitKMgfConservation = (lastWaveMassUsed <= lastWaveMassBudget)
  val invScratchSlotBound = (totalPartials <= MAX_TOTAL_SPLITS)
  val invZeroUlpExactNeverSkips = ((lastWaveCert == 0) implies (lastSkippedBlocks == 0))

  val invAll = all {
    invZeroSafetyViolations,
    invGlobalSplitKMgfConservation,
    invScratchSlotBound,
    invZeroUlpExactNeverSkips,
  }
}

module ics_splitk_collective_certified_super32_spec {
  import ics_splitk_collective_certified_super32_base.*
  export ics_splitk_collective_certified_super32_base.*

  action step = baseStep

  run blueSplitKCollectiveAndFreeRideTest =
    init
      .then(actSwitchCert(2))
      .then(actExecSplitKWave(4096, 4, 120, 0))
      .expect(and {
    (totalPartials == 5),
    (lastSkippedBlocks == 4),
    (lastWaveMassUsed <= lastWaveMassBudget),
    invAll
  })
      .then(actExecSplitKWave(4096, 4, 120, 4))
      .expect(and {
    (lastSkippedBlocks == 0),
    (lastWaveMassUsed == 0),
    invAll
  })

  run blueMconeTrailingCompactionAndOoppGuardTest =
    init
      .then(actSwitchCert(1))
      .then(actResizeBatch(5))
      .then(actExecSplitKWave(4096, 4, 30, 0))
      .expect(and {
    (cachedTapeBatch == 5),
    tapeNonDyadic,
    (dyadicTapeAliasViolations == 0),
    invAll
  })
      .then(actToggleOoppCompacted(true))
      .then(actExecSplitKWave(4096, 4, 30, 0))
      .expect(and {
    ooppCompacted,
    (ooppAliasViolations == 0),
    invAll
  })
      .then(actToggleOoppCompacted(false))
      .then(actSwitchCert(0))
      .then(actExecSplitKWave(8192, 8, 120, 0))
      .expect(and {
    (lastWaveCert == 0),
    (lastSkippedBlocks == 0),
    (totalPartials == 8),
    invAll
  })
}

module neg1_undivided_splitk_budget {
  import ics_splitk_collective_certified_super32_base.*

  action buggyUndividedSplitKBudget: bool = all {
    (certTier > 0),
    (midSplitCount >= 2),
    lastWaveMassBudget' = 120,
    lastWaveMassUsed' = (midSplitCount * 120),
    budgetOverflowViolations' = (budgetOverflowViolations + 1),
    certTier' = certTier, lastWaveCert' = lastWaveCert, batchWidth' = batchWidth, cachedTapeBatch' = cachedTapeBatch, tapeNonDyadic' = tapeNonDyadic, ooppCompacted' = ooppCompacted,
    seqLen' = seqLen, midSplitCount' = midSplitCount, totalPartials' = totalPartials, lastSkippedBlocks' = lastSkippedBlocks, anchorOmissionViolations' = anchorOmissionViolations, scratchSlotOverflows' = scratchSlotOverflows,
    ooppAliasViolations' = ooppAliasViolations, dyadicTapeAliasViolations' = dyadicTapeAliasViolations, collectiveDominanceViolations' = collectiveDominanceViolations,
  }

  action step = any {
    baseStep,
    buggyUndividedSplitKBudget,
  }
}

module neg2_omit_anchor_slot_in_reduce {
  import ics_splitk_collective_certified_super32_base.*

  action buggyOmitAnchorSlot: bool = all {
    (certTier > 0),
    totalPartials' = midSplitCount,
    anchorOmissionViolations' = (anchorOmissionViolations + 1),
    certTier' = certTier, lastWaveCert' = lastWaveCert, batchWidth' = batchWidth, cachedTapeBatch' = cachedTapeBatch, tapeNonDyadic' = tapeNonDyadic, ooppCompacted' = ooppCompacted,
    seqLen' = seqLen, midSplitCount' = midSplitCount, lastSkippedBlocks' = lastSkippedBlocks, lastWaveMassUsed' = lastWaveMassUsed, lastWaveMassBudget' = lastWaveMassBudget, budgetOverflowViolations' = budgetOverflowViolations,
    scratchSlotOverflows' = scratchSlotOverflows, ooppAliasViolations' = ooppAliasViolations, dyadicTapeAliasViolations' = dyadicTapeAliasViolations, collectiveDominanceViolations' = collectiveDominanceViolations,
  }

  action step = any {
    baseStep,
    buggyOmitAnchorSlot,
  }
}

module neg3_bypass_oopp_compaction_guard {
  import ics_splitk_collective_certified_super32_base.*

  action buggyRunOnCompactedKv: bool = all {
    ooppCompacted,
    ooppAliasViolations' = (ooppAliasViolations + 1),
    certTier' = certTier, lastWaveCert' = lastWaveCert, batchWidth' = batchWidth, cachedTapeBatch' = cachedTapeBatch, tapeNonDyadic' = tapeNonDyadic, ooppCompacted' = ooppCompacted,
    seqLen' = seqLen, midSplitCount' = midSplitCount, totalPartials' = totalPartials, lastSkippedBlocks' = lastSkippedBlocks, lastWaveMassUsed' = lastWaveMassUsed, lastWaveMassBudget' = lastWaveMassBudget,
    anchorOmissionViolations' = anchorOmissionViolations, budgetOverflowViolations' = budgetOverflowViolations, scratchSlotOverflows' = scratchSlotOverflows, dyadicTapeAliasViolations' = dyadicTapeAliasViolations, collectiveDominanceViolations' = collectiveDominanceViolations,
  }

  action step = any {
    baseStep,
    buggyRunOnCompactedKv,
  }
}

module neg4_dyadic_tape_stale_batch {
  import ics_splitk_collective_certified_super32_base.*

  action buggyReplayStaleDyadicTape: bool = all {
    (batchWidth > 1),
    tapeNonDyadic' = false,
    cachedTapeBatch' = 8,
    batchWidth' = 5,
    dyadicTapeAliasViolations' = (dyadicTapeAliasViolations + 1),
    certTier' = certTier, lastWaveCert' = lastWaveCert, ooppCompacted' = ooppCompacted, seqLen' = seqLen, midSplitCount' = midSplitCount, totalPartials' = totalPartials,
    lastSkippedBlocks' = lastSkippedBlocks, lastWaveMassUsed' = lastWaveMassUsed, lastWaveMassBudget' = lastWaveMassBudget, anchorOmissionViolations' = anchorOmissionViolations, budgetOverflowViolations' = budgetOverflowViolations, scratchSlotOverflows' = scratchSlotOverflows,
    ooppAliasViolations' = ooppAliasViolations, collectiveDominanceViolations' = collectiveDominanceViolations,
  }

  action step = any {
    baseStep,
    buggyReplayStaleDyadicTape,
  }
}
