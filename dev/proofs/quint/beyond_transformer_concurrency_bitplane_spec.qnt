// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerConcurrencyBitplaneSpec.lean`.
// POO-unified Beyond-Transformer Concurrency & Progressive Bitplane Suite (`RFC-0015..0016`):
// Wait-Free Orthogonal Causal STM & Epoch-Fenced SRFI-226 Single-Flight Coalescing,
// CEGAR Progressive MSB-First Bitplane Paging (`0-ULP` Exact Winner),
// Global Conformal Risk Ledger Conservation + 6 delta mutants.

module beyond_transformer_concurrency_bitplane_base {
  var tauCertCeilingMnats: int
  var admittedRiskMnats: int
  var remainingRiskBudgetMnats: int
  var exactZeroRiskFallbacks: int
  var progressiveBitplaneByteUnits: int
  var fullPrecisionBitplaneByteUnits: int
  var msbCertifiedFastHits: int
  var needleWinnerFlipFaults: int
  var orthogonalStmCommits: int
  var blindLwwClobbers: int
  var singleFlightWaveUnits: int
  var uncoalescedHerdWaveUnits: int
  var crossEpochAliasFaults: int
  var linearDmaDoubleFrees: int

  action init = all {
    tauCertCeilingMnats' = 105,
    admittedRiskMnats' = 0,
    remainingRiskBudgetMnats' = 105,
    exactZeroRiskFallbacks' = 0,
    progressiveBitplaneByteUnits' = 0,
    fullPrecisionBitplaneByteUnits' = 0,
    msbCertifiedFastHits' = 0,
    needleWinnerFlipFaults' = 0,
    orthogonalStmCommits' = 0,
    blindLwwClobbers' = 0,
    singleFlightWaveUnits' = 0,
    uncoalescedHerdWaveUnits' = 0,
    crossEpochAliasFaults' = 0,
    linearDmaDoubleFrees' = 0,
  }

  action stepAdmitStageConformalRisk(stageRiskMnats: int): bool = all {
    (exactZeroRiskFallbacks < 32),
    admittedRiskMnats' = (if ((stageRiskMnats <= remainingRiskBudgetMnats)) (admittedRiskMnats + stageRiskMnats) else admittedRiskMnats),
    remainingRiskBudgetMnats' = (if ((stageRiskMnats <= remainingRiskBudgetMnats)) (remainingRiskBudgetMnats - stageRiskMnats) else remainingRiskBudgetMnats),
    exactZeroRiskFallbacks' = (if ((stageRiskMnats <= remainingRiskBudgetMnats)) exactZeroRiskFallbacks else (exactZeroRiskFallbacks + 1)),
    tauCertCeilingMnats' = tauCertCeilingMnats, progressiveBitplaneByteUnits' = progressiveBitplaneByteUnits, fullPrecisionBitplaneByteUnits' = fullPrecisionBitplaneByteUnits, msbCertifiedFastHits' = msbCertifiedFastHits, needleWinnerFlipFaults' = needleWinnerFlipFaults, orthogonalStmCommits' = orthogonalStmCommits,
    blindLwwClobbers' = blindLwwClobbers, singleFlightWaveUnits' = singleFlightWaveUnits, uncoalescedHerdWaveUnits' = uncoalescedHerdWaveUnits, crossEpochAliasFaults' = crossEpochAliasFaults, linearDmaDoubleFrees' = linearDmaDoubleFrees,
  }

  action stepCegarProgressiveBitplanePage(marginCertified: bool): bool = all {
    (fullPrecisionBitplaneByteUnits < 512),
    progressiveBitplaneByteUnits' = (if (marginCertified) (progressiveBitplaneByteUnits + 6) else (progressiveBitplaneByteUnits + 16)),
    fullPrecisionBitplaneByteUnits' = (fullPrecisionBitplaneByteUnits + 16),
    msbCertifiedFastHits' = (if (marginCertified) (msbCertifiedFastHits + 1) else msbCertifiedFastHits),
    needleWinnerFlipFaults' = 0,
    tauCertCeilingMnats' = tauCertCeilingMnats, admittedRiskMnats' = admittedRiskMnats, remainingRiskBudgetMnats' = remainingRiskBudgetMnats, exactZeroRiskFallbacks' = exactZeroRiskFallbacks, orthogonalStmCommits' = orthogonalStmCommits, blindLwwClobbers' = blindLwwClobbers,
    singleFlightWaveUnits' = singleFlightWaveUnits, uncoalescedHerdWaveUnits' = uncoalescedHerdWaveUnits, crossEpochAliasFaults' = crossEpochAliasFaults, linearDmaDoubleFrees' = linearDmaDoubleFrees,
  }

  action stepOrthogonalAgentStmCommit(isOrthogonal: bool): bool = all {
    (orthogonalStmCommits < 64),
    orthogonalStmCommits' = (if (isOrthogonal) (orthogonalStmCommits + 1) else orthogonalStmCommits),
    blindLwwClobbers' = 0,
    tauCertCeilingMnats' = tauCertCeilingMnats, admittedRiskMnats' = admittedRiskMnats, remainingRiskBudgetMnats' = remainingRiskBudgetMnats, exactZeroRiskFallbacks' = exactZeroRiskFallbacks, progressiveBitplaneByteUnits' = progressiveBitplaneByteUnits, fullPrecisionBitplaneByteUnits' = fullPrecisionBitplaneByteUnits,
    msbCertifiedFastHits' = msbCertifiedFastHits, needleWinnerFlipFaults' = needleWinnerFlipFaults, singleFlightWaveUnits' = singleFlightWaveUnits, uncoalescedHerdWaveUnits' = uncoalescedHerdWaveUnits, crossEpochAliasFaults' = crossEpochAliasFaults, linearDmaDoubleFrees' = linearDmaDoubleFrees,
  }

  action stepEpochFencedSingleFlightCoalesce(epochCoherent: bool): bool = all {
    (uncoalescedHerdWaveUnits < 256),
    singleFlightWaveUnits' = (if (epochCoherent) (singleFlightWaveUnits + 1) else (singleFlightWaveUnits + 4)),
    uncoalescedHerdWaveUnits' = (uncoalescedHerdWaveUnits + 4),
    crossEpochAliasFaults' = 0,
    linearDmaDoubleFrees' = 0,
    tauCertCeilingMnats' = tauCertCeilingMnats, admittedRiskMnats' = admittedRiskMnats, remainingRiskBudgetMnats' = remainingRiskBudgetMnats, exactZeroRiskFallbacks' = exactZeroRiskFallbacks, progressiveBitplaneByteUnits' = progressiveBitplaneByteUnits, fullPrecisionBitplaneByteUnits' = fullPrecisionBitplaneByteUnits,
    msbCertifiedFastHits' = msbCertifiedFastHits, needleWinnerFlipFaults' = needleWinnerFlipFaults, orthogonalStmCommits' = orthogonalStmCommits, blindLwwClobbers' = blindLwwClobbers,
  }

  action baseStep = any {
    {
      nondet stageRiskMnats = oneOf(Set(35, 60))
      stepAdmitStageConformalRisk(stageRiskMnats)
    },
    {
      nondet marginCertified = oneOf(Set(false, true))
      stepCegarProgressiveBitplanePage(marginCertified)
    },
    {
      nondet isOrthogonal = oneOf(Set(false, true))
      stepOrthogonalAgentStmCommit(isOrthogonal)
    },
    {
      nondet epochCoherent = oneOf(Set(false, true))
      stepEpochFencedSingleFlightCoalesce(epochCoherent)
    },
  }

  val invCompoundRiskConservation = and {
    (admittedRiskMnats >= 0),
    (remainingRiskBudgetMnats >= 0),
    (admittedRiskMnats <= tauCertCeilingMnats),
    ((admittedRiskMnats + remainingRiskBudgetMnats) == tauCertCeilingMnats)
  }
  val invProgressiveBitplanePaging = and {
    (needleWinnerFlipFaults == 0),
    (progressiveBitplaneByteUnits <= fullPrecisionBitplaneByteUnits),
    (msbCertifiedFastHits >= 0)
  }
  val invSpeculativeEpistemicConcurrency = and {
    (blindLwwClobbers == 0),
    (crossEpochAliasFaults == 0),
    (linearDmaDoubleFrees == 0),
    (singleFlightWaveUnits <= uncoalescedHerdWaveUnits),
    (orthogonalStmCommits >= 0)
  }

  val invAll = all {
    invCompoundRiskConservation,
    invProgressiveBitplanePaging,
    invSpeculativeEpistemicConcurrency,
  }
}

module beyond_transformer_concurrency_bitplane_positive {
  import beyond_transformer_concurrency_bitplane_base.*
  export beyond_transformer_concurrency_bitplane_base.*

  action step = baseStep

  run positiveBeyondTransformerConcurrencyBitplaneLifecycleTest =
    init
      .then(stepOrthogonalAgentStmCommit(true))
      .then(stepOrthogonalAgentStmCommit(false))
      .then(stepEpochFencedSingleFlightCoalesce(true))
      .then(stepEpochFencedSingleFlightCoalesce(false))
      .then(stepCegarProgressiveBitplanePage(true))
      .then(stepCegarProgressiveBitplanePage(false))
      .then(stepAdmitStageConformalRisk(35))
      .then(stepAdmitStageConformalRisk(60))
      .then(stepAdmitStageConformalRisk(35))
      .expect(and {
    invAll,
    (orthogonalStmCommits == 1),
    (singleFlightWaveUnits == 5),
    (uncoalescedHerdWaveUnits == 8),
    (progressiveBitplaneByteUnits == 22),
    (fullPrecisionBitplaneByteUnits == 32),
    (msbCertifiedFastHits == 1),
    (admittedRiskMnats == 95),
    (remainingRiskBudgetMnats == 10),
    (exactZeroRiskFallbacks == 1)
  })
}

module neg_blind_lww_clobbers_orthogonal_causal_cone {
  import beyond_transformer_concurrency_bitplane_base.*

  action stepOrthogonalAgentStmCommit__mut(isOrthogonal: bool): bool = all {
    (orthogonalStmCommits < 64),
    orthogonalStmCommits' = (if (isOrthogonal) (orthogonalStmCommits + 1) else orthogonalStmCommits),
    blindLwwClobbers' = (if (isOrthogonal) 1 else 0),
    tauCertCeilingMnats' = tauCertCeilingMnats, admittedRiskMnats' = admittedRiskMnats, remainingRiskBudgetMnats' = remainingRiskBudgetMnats, exactZeroRiskFallbacks' = exactZeroRiskFallbacks, progressiveBitplaneByteUnits' = progressiveBitplaneByteUnits, fullPrecisionBitplaneByteUnits' = fullPrecisionBitplaneByteUnits,
    msbCertifiedFastHits' = msbCertifiedFastHits, needleWinnerFlipFaults' = needleWinnerFlipFaults, singleFlightWaveUnits' = singleFlightWaveUnits, uncoalescedHerdWaveUnits' = uncoalescedHerdWaveUnits, crossEpochAliasFaults' = crossEpochAliasFaults, linearDmaDoubleFrees' = linearDmaDoubleFrees,
  }

  action step = any {
    {
      nondet stageRiskMnats = oneOf(Set(35, 60))
      stepAdmitStageConformalRisk(stageRiskMnats)
    },
    {
      nondet marginCertified = oneOf(Set(false, true))
      stepCegarProgressiveBitplanePage(marginCertified)
    },
    {
      nondet isOrthogonal = oneOf(Set(false, true))
      stepOrthogonalAgentStmCommit__mut(isOrthogonal)
    },
    {
      nondet epochCoherent = oneOf(Set(false, true))
      stepEpochFencedSingleFlightCoalesce(epochCoherent)
    },
  }

  run positiveBeyondTransformerConcurrencyBitplaneLifecycleTest =
    init
      .then(stepOrthogonalAgentStmCommit(true))
      .then(stepOrthogonalAgentStmCommit(false))
      .then(stepEpochFencedSingleFlightCoalesce(true))
      .then(stepEpochFencedSingleFlightCoalesce(false))
      .then(stepCegarProgressiveBitplanePage(true))
      .then(stepCegarProgressiveBitplanePage(false))
      .then(stepAdmitStageConformalRisk(35))
      .then(stepAdmitStageConformalRisk(60))
      .then(stepAdmitStageConformalRisk(35))
      .expect(and {
    invAll,
    (orthogonalStmCommits == 1),
    (singleFlightWaveUnits == 5),
    (uncoalescedHerdWaveUnits == 8),
    (progressiveBitplaneByteUnits == 22),
    (fullPrecisionBitplaneByteUnits == 32),
    (msbCertifiedFastHits == 1),
    (admittedRiskMnats == 95),
    (remainingRiskBudgetMnats == 10),
    (exactZeroRiskFallbacks == 1)
  })
}

module neg_unfenced_promise_aliases_across_plasticity_epoch {
  import beyond_transformer_concurrency_bitplane_base.*

  action stepEpochFencedSingleFlightCoalesce__mut(epochCoherent: bool): bool = all {
    (uncoalescedHerdWaveUnits < 256),
    singleFlightWaveUnits' = (if (epochCoherent) (singleFlightWaveUnits + 1) else (singleFlightWaveUnits + 4)),
    uncoalescedHerdWaveUnits' = (uncoalescedHerdWaveUnits + 4),
    crossEpochAliasFaults' = (if (epochCoherent) 0 else 1),
    linearDmaDoubleFrees' = 0,
    tauCertCeilingMnats' = tauCertCeilingMnats, admittedRiskMnats' = admittedRiskMnats, remainingRiskBudgetMnats' = remainingRiskBudgetMnats, exactZeroRiskFallbacks' = exactZeroRiskFallbacks, progressiveBitplaneByteUnits' = progressiveBitplaneByteUnits, fullPrecisionBitplaneByteUnits' = fullPrecisionBitplaneByteUnits,
    msbCertifiedFastHits' = msbCertifiedFastHits, needleWinnerFlipFaults' = needleWinnerFlipFaults, orthogonalStmCommits' = orthogonalStmCommits, blindLwwClobbers' = blindLwwClobbers,
  }

  action step = any {
    {
      nondet stageRiskMnats = oneOf(Set(35, 60))
      stepAdmitStageConformalRisk(stageRiskMnats)
    },
    {
      nondet marginCertified = oneOf(Set(false, true))
      stepCegarProgressiveBitplanePage(marginCertified)
    },
    {
      nondet isOrthogonal = oneOf(Set(false, true))
      stepOrthogonalAgentStmCommit(isOrthogonal)
    },
    {
      nondet epochCoherent = oneOf(Set(false, true))
      stepEpochFencedSingleFlightCoalesce__mut(epochCoherent)
    },
  }

  run positiveBeyondTransformerConcurrencyBitplaneLifecycleTest =
    init
      .then(stepOrthogonalAgentStmCommit(true))
      .then(stepOrthogonalAgentStmCommit(false))
      .then(stepEpochFencedSingleFlightCoalesce(true))
      .then(stepEpochFencedSingleFlightCoalesce(false))
      .then(stepCegarProgressiveBitplanePage(true))
      .then(stepCegarProgressiveBitplanePage(false))
      .then(stepAdmitStageConformalRisk(35))
      .then(stepAdmitStageConformalRisk(60))
      .then(stepAdmitStageConformalRisk(35))
      .expect(and {
    invAll,
    (orthogonalStmCommits == 1),
    (singleFlightWaveUnits == 5),
    (uncoalescedHerdWaveUnits == 8),
    (progressiveBitplaneByteUnits == 22),
    (fullPrecisionBitplaneByteUnits == 32),
    (msbCertifiedFastHits == 1),
    (admittedRiskMnats == 95),
    (remainingRiskBudgetMnats == 10),
    (exactZeroRiskFallbacks == 1)
  })
}

module neg_multishot_clone_double_frees_linear_dma_slot {
  import beyond_transformer_concurrency_bitplane_base.*

  action stepEpochFencedSingleFlightCoalesce__mut(epochCoherent: bool): bool = all {
    (uncoalescedHerdWaveUnits < 256),
    singleFlightWaveUnits' = (if (epochCoherent) (singleFlightWaveUnits + 1) else (singleFlightWaveUnits + 4)),
    uncoalescedHerdWaveUnits' = (uncoalescedHerdWaveUnits + 4),
    crossEpochAliasFaults' = 0,
    linearDmaDoubleFrees' = 1,
    tauCertCeilingMnats' = tauCertCeilingMnats, admittedRiskMnats' = admittedRiskMnats, remainingRiskBudgetMnats' = remainingRiskBudgetMnats, exactZeroRiskFallbacks' = exactZeroRiskFallbacks, progressiveBitplaneByteUnits' = progressiveBitplaneByteUnits, fullPrecisionBitplaneByteUnits' = fullPrecisionBitplaneByteUnits,
    msbCertifiedFastHits' = msbCertifiedFastHits, needleWinnerFlipFaults' = needleWinnerFlipFaults, orthogonalStmCommits' = orthogonalStmCommits, blindLwwClobbers' = blindLwwClobbers,
  }

  action step = any {
    {
      nondet stageRiskMnats = oneOf(Set(35, 60))
      stepAdmitStageConformalRisk(stageRiskMnats)
    },
    {
      nondet marginCertified = oneOf(Set(false, true))
      stepCegarProgressiveBitplanePage(marginCertified)
    },
    {
      nondet isOrthogonal = oneOf(Set(false, true))
      stepOrthogonalAgentStmCommit(isOrthogonal)
    },
    {
      nondet epochCoherent = oneOf(Set(false, true))
      stepEpochFencedSingleFlightCoalesce__mut(epochCoherent)
    },
  }

  run positiveBeyondTransformerConcurrencyBitplaneLifecycleTest =
    init
      .then(stepOrthogonalAgentStmCommit(true))
      .then(stepOrthogonalAgentStmCommit(false))
      .then(stepEpochFencedSingleFlightCoalesce(true))
      .then(stepEpochFencedSingleFlightCoalesce(false))
      .then(stepCegarProgressiveBitplanePage(true))
      .then(stepCegarProgressiveBitplanePage(false))
      .then(stepAdmitStageConformalRisk(35))
      .then(stepAdmitStageConformalRisk(60))
      .then(stepAdmitStageConformalRisk(35))
      .expect(and {
    invAll,
    (orthogonalStmCommits == 1),
    (singleFlightWaveUnits == 5),
    (uncoalescedHerdWaveUnits == 8),
    (progressiveBitplaneByteUnits == 22),
    (fullPrecisionBitplaneByteUnits == 32),
    (msbCertifiedFastHits == 1),
    (admittedRiskMnats == 95),
    (remainingRiskBudgetMnats == 10),
    (exactZeroRiskFallbacks == 1)
  })
}

module neg_uncoalesced_stampede_exceeds_single_flight_bound {
  import beyond_transformer_concurrency_bitplane_base.*

  action stepEpochFencedSingleFlightCoalesce__mut(epochCoherent: bool): bool = all {
    (uncoalescedHerdWaveUnits < 256),
    singleFlightWaveUnits' = (uncoalescedHerdWaveUnits + 8),
    uncoalescedHerdWaveUnits' = (uncoalescedHerdWaveUnits + 4),
    crossEpochAliasFaults' = 0,
    linearDmaDoubleFrees' = 0,
    tauCertCeilingMnats' = tauCertCeilingMnats, admittedRiskMnats' = admittedRiskMnats, remainingRiskBudgetMnats' = remainingRiskBudgetMnats, exactZeroRiskFallbacks' = exactZeroRiskFallbacks, progressiveBitplaneByteUnits' = progressiveBitplaneByteUnits, fullPrecisionBitplaneByteUnits' = fullPrecisionBitplaneByteUnits,
    msbCertifiedFastHits' = msbCertifiedFastHits, needleWinnerFlipFaults' = needleWinnerFlipFaults, orthogonalStmCommits' = orthogonalStmCommits, blindLwwClobbers' = blindLwwClobbers,
  }

  action step = any {
    {
      nondet stageRiskMnats = oneOf(Set(35, 60))
      stepAdmitStageConformalRisk(stageRiskMnats)
    },
    {
      nondet marginCertified = oneOf(Set(false, true))
      stepCegarProgressiveBitplanePage(marginCertified)
    },
    {
      nondet isOrthogonal = oneOf(Set(false, true))
      stepOrthogonalAgentStmCommit(isOrthogonal)
    },
    {
      nondet epochCoherent = oneOf(Set(false, true))
      stepEpochFencedSingleFlightCoalesce__mut(epochCoherent)
    },
  }

  run positiveBeyondTransformerConcurrencyBitplaneLifecycleTest =
    init
      .then(stepOrthogonalAgentStmCommit(true))
      .then(stepOrthogonalAgentStmCommit(false))
      .then(stepEpochFencedSingleFlightCoalesce(true))
      .then(stepEpochFencedSingleFlightCoalesce(false))
      .then(stepCegarProgressiveBitplanePage(true))
      .then(stepCegarProgressiveBitplanePage(false))
      .then(stepAdmitStageConformalRisk(35))
      .then(stepAdmitStageConformalRisk(60))
      .then(stepAdmitStageConformalRisk(35))
      .expect(and {
    invAll,
    (orthogonalStmCommits == 1),
    (singleFlightWaveUnits == 5),
    (uncoalescedHerdWaveUnits == 8),
    (progressiveBitplaneByteUnits == 22),
    (fullPrecisionBitplaneByteUnits == 32),
    (msbCertifiedFastHits == 1),
    (admittedRiskMnats == 95),
    (remainingRiskBudgetMnats == 10),
    (exactZeroRiskFallbacks == 1)
  })
}

module neg_static_int4_kv_flips_narrow_margin_winner {
  import beyond_transformer_concurrency_bitplane_base.*

  action stepCegarProgressiveBitplanePage__mut(marginCertified: bool): bool = all {
    (fullPrecisionBitplaneByteUnits < 512),
    progressiveBitplaneByteUnits' = (if (marginCertified) (progressiveBitplaneByteUnits + 6) else (progressiveBitplaneByteUnits + 16)),
    fullPrecisionBitplaneByteUnits' = (fullPrecisionBitplaneByteUnits + 16),
    msbCertifiedFastHits' = (if (marginCertified) (msbCertifiedFastHits + 1) else msbCertifiedFastHits),
    needleWinnerFlipFaults' = (if (marginCertified) 0 else 1),
    tauCertCeilingMnats' = tauCertCeilingMnats, admittedRiskMnats' = admittedRiskMnats, remainingRiskBudgetMnats' = remainingRiskBudgetMnats, exactZeroRiskFallbacks' = exactZeroRiskFallbacks, orthogonalStmCommits' = orthogonalStmCommits, blindLwwClobbers' = blindLwwClobbers,
    singleFlightWaveUnits' = singleFlightWaveUnits, uncoalescedHerdWaveUnits' = uncoalescedHerdWaveUnits, crossEpochAliasFaults' = crossEpochAliasFaults, linearDmaDoubleFrees' = linearDmaDoubleFrees,
  }

  action step = any {
    {
      nondet stageRiskMnats = oneOf(Set(35, 60))
      stepAdmitStageConformalRisk(stageRiskMnats)
    },
    {
      nondet marginCertified = oneOf(Set(false, true))
      stepCegarProgressiveBitplanePage__mut(marginCertified)
    },
    {
      nondet isOrthogonal = oneOf(Set(false, true))
      stepOrthogonalAgentStmCommit(isOrthogonal)
    },
    {
      nondet epochCoherent = oneOf(Set(false, true))
      stepEpochFencedSingleFlightCoalesce(epochCoherent)
    },
  }

  run positiveBeyondTransformerConcurrencyBitplaneLifecycleTest =
    init
      .then(stepOrthogonalAgentStmCommit(true))
      .then(stepOrthogonalAgentStmCommit(false))
      .then(stepEpochFencedSingleFlightCoalesce(true))
      .then(stepEpochFencedSingleFlightCoalesce(false))
      .then(stepCegarProgressiveBitplanePage(true))
      .then(stepCegarProgressiveBitplanePage(false))
      .then(stepAdmitStageConformalRisk(35))
      .then(stepAdmitStageConformalRisk(60))
      .then(stepAdmitStageConformalRisk(35))
      .expect(and {
    invAll,
    (orthogonalStmCommits == 1),
    (singleFlightWaveUnits == 5),
    (uncoalescedHerdWaveUnits == 8),
    (progressiveBitplaneByteUnits == 22),
    (fullPrecisionBitplaneByteUnits == 32),
    (msbCertifiedFastHits == 1),
    (admittedRiskMnats == 95),
    (remainingRiskBudgetMnats == 10),
    (exactZeroRiskFallbacks == 1)
  })
}

module neg_unbudgeted_multi_stage_risk_breaches_conformal_cap {
  import beyond_transformer_concurrency_bitplane_base.*

  action stepAdmitStageConformalRisk__mut(stageRiskMnats: int): bool = all {
    (exactZeroRiskFallbacks < 32),
    admittedRiskMnats' = (admittedRiskMnats + stageRiskMnats),
    remainingRiskBudgetMnats' = (if ((stageRiskMnats <= remainingRiskBudgetMnats)) (remainingRiskBudgetMnats - stageRiskMnats) else remainingRiskBudgetMnats),
    exactZeroRiskFallbacks' = (if ((stageRiskMnats <= remainingRiskBudgetMnats)) exactZeroRiskFallbacks else (exactZeroRiskFallbacks + 1)),
    tauCertCeilingMnats' = tauCertCeilingMnats, progressiveBitplaneByteUnits' = progressiveBitplaneByteUnits, fullPrecisionBitplaneByteUnits' = fullPrecisionBitplaneByteUnits, msbCertifiedFastHits' = msbCertifiedFastHits, needleWinnerFlipFaults' = needleWinnerFlipFaults, orthogonalStmCommits' = orthogonalStmCommits,
    blindLwwClobbers' = blindLwwClobbers, singleFlightWaveUnits' = singleFlightWaveUnits, uncoalescedHerdWaveUnits' = uncoalescedHerdWaveUnits, crossEpochAliasFaults' = crossEpochAliasFaults, linearDmaDoubleFrees' = linearDmaDoubleFrees,
  }

  action step = any {
    {
      nondet stageRiskMnats = oneOf(Set(35, 60))
      stepAdmitStageConformalRisk__mut(stageRiskMnats)
    },
    {
      nondet marginCertified = oneOf(Set(false, true))
      stepCegarProgressiveBitplanePage(marginCertified)
    },
    {
      nondet isOrthogonal = oneOf(Set(false, true))
      stepOrthogonalAgentStmCommit(isOrthogonal)
    },
    {
      nondet epochCoherent = oneOf(Set(false, true))
      stepEpochFencedSingleFlightCoalesce(epochCoherent)
    },
  }

  run positiveBeyondTransformerConcurrencyBitplaneLifecycleTest =
    init
      .then(stepOrthogonalAgentStmCommit(true))
      .then(stepOrthogonalAgentStmCommit(false))
      .then(stepEpochFencedSingleFlightCoalesce(true))
      .then(stepEpochFencedSingleFlightCoalesce(false))
      .then(stepCegarProgressiveBitplanePage(true))
      .then(stepCegarProgressiveBitplanePage(false))
      .then(stepAdmitStageConformalRisk(35))
      .then(stepAdmitStageConformalRisk(60))
      .then(stepAdmitStageConformalRisk(35))
      .expect(and {
    invAll,
    (orthogonalStmCommits == 1),
    (singleFlightWaveUnits == 5),
    (uncoalescedHerdWaveUnits == 8),
    (progressiveBitplaneByteUnits == 22),
    (fullPrecisionBitplaneByteUnits == 32),
    (msbCertifiedFastHits == 1),
    (admittedRiskMnats == 95),
    (remainingRiskBudgetMnats == 10),
    (exactZeroRiskFallbacks == 1)
  })
}
