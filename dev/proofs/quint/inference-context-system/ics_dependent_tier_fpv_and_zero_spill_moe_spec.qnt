// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsDependentTierFpvAndZeroSpillMoeSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_dependent_tier_fpv_and_zero_spill_moe_base {
  var liveEpoch: int
  var seededEpoch: int
  var activeCutLen: int
  var posAfterRestore: int
  var nd4Waves: int
  var nd3SerialWaves: int
  var layerUniqueCold: int
  var stageCap: int
  var multiHoleFpvErr: int
  var stalePromoteErr: int
  var emptyTailFoldErr: int
  var zeroUlpShedErr: int
  var protectedDropErr: int
  var hardFloorUnderErr: int
  var staleDrafterHitErr: int
  var cutRewindDriftErr: int

  action init = all {
    liveEpoch' = 1,
    seededEpoch' = 1,
    activeCutLen' = 512,
    posAfterRestore' = 512,
    nd4Waves' = 0,
    nd3SerialWaves' = 0,
    layerUniqueCold' = 48,
    stageCap' = 48,
    multiHoleFpvErr' = 0,
    stalePromoteErr' = 0,
    emptyTailFoldErr' = 0,
    zeroUlpShedErr' = 0,
    protectedDropErr' = 0,
    hardFloorUnderErr' = 0,
    staleDrafterHitErr' = 0,
    cutRewindDriftErr' = 0,
  }

  action promoteSingleHoleWarmFpv: bool = all {
    nd4Waves' = (nd4Waves + 1),
    nd3SerialWaves' = (nd3SerialWaves + 9),
    posAfterRestore' = activeCutLen,
    liveEpoch' = liveEpoch, seededEpoch' = seededEpoch, activeCutLen' = activeCutLen, layerUniqueCold' = layerUniqueCold, stageCap' = stageCap, multiHoleFpvErr' = multiHoleFpvErr,
    stalePromoteErr' = stalePromoteErr, emptyTailFoldErr' = emptyTailFoldErr, zeroUlpShedErr' = zeroUlpShedErr, protectedDropErr' = protectedDropErr, hardFloorUnderErr' = hardFloorUnderErr, staleDrafterHitErr' = staleDrafterHitErr,
    cutRewindDriftErr' = cutRewindDriftErr,
  }

  action promoteSingleHoleColdFpv: bool = all {
    nd4Waves' = (nd4Waves + 3),
    nd3SerialWaves' = (nd3SerialWaves + 9),
    posAfterRestore' = activeCutLen,
    liveEpoch' = liveEpoch, seededEpoch' = seededEpoch, activeCutLen' = activeCutLen, layerUniqueCold' = layerUniqueCold, stageCap' = stageCap, multiHoleFpvErr' = multiHoleFpvErr,
    stalePromoteErr' = stalePromoteErr, emptyTailFoldErr' = emptyTailFoldErr, zeroUlpShedErr' = zeroUlpShedErr, protectedDropErr' = protectedDropErr, hardFloorUnderErr' = hardFloorUnderErr, staleDrafterHitErr' = staleDrafterHitErr,
    cutRewindDriftErr' = cutRewindDriftErr,
  }

  action mconeFoldSharedStemBatch: bool = all {
    nd4Waves' = (nd4Waves + 4),
    nd3SerialWaves' = (nd3SerialWaves + 10),
    posAfterRestore' = activeCutLen,
    liveEpoch' = liveEpoch, seededEpoch' = seededEpoch, activeCutLen' = activeCutLen, layerUniqueCold' = layerUniqueCold, stageCap' = stageCap, multiHoleFpvErr' = multiHoleFpvErr,
    stalePromoteErr' = stalePromoteErr, emptyTailFoldErr' = emptyTailFoldErr, zeroUlpShedErr' = zeroUlpShedErr, protectedDropErr' = protectedDropErr, hardFloorUnderErr' = hardFloorUnderErr, staleDrafterHitErr' = staleDrafterHitErr,
    cutRewindDriftErr' = cutRewindDriftErr,
  }

  action layerUnionStagingFit: bool = all {
    layerUniqueCold' = stageCap,
    liveEpoch' = liveEpoch, seededEpoch' = seededEpoch, activeCutLen' = activeCutLen, posAfterRestore' = posAfterRestore, nd4Waves' = nd4Waves, nd3SerialWaves' = nd3SerialWaves,
    stageCap' = stageCap, multiHoleFpvErr' = multiHoleFpvErr, stalePromoteErr' = stalePromoteErr, emptyTailFoldErr' = emptyTailFoldErr, zeroUlpShedErr' = zeroUlpShedErr, protectedDropErr' = protectedDropErr,
    hardFloorUnderErr' = hardFloorUnderErr, staleDrafterHitErr' = staleDrafterHitErr, cutRewindDriftErr' = cutRewindDriftErr,
  }

  action zeroUlpExactFusedWave: bool = all {
    nd4Waves' = (nd4Waves + 1),
    nd3SerialWaves' = (nd3SerialWaves + 1),
    liveEpoch' = liveEpoch, seededEpoch' = seededEpoch, activeCutLen' = activeCutLen, posAfterRestore' = posAfterRestore, layerUniqueCold' = layerUniqueCold, stageCap' = stageCap,
    multiHoleFpvErr' = multiHoleFpvErr, stalePromoteErr' = stalePromoteErr, emptyTailFoldErr' = emptyTailFoldErr, zeroUlpShedErr' = zeroUlpShedErr, protectedDropErr' = protectedDropErr, hardFloorUnderErr' = hardFloorUnderErr,
    staleDrafterHitErr' = staleDrafterHitErr, cutRewindDriftErr' = cutRewindDriftErr,
  }

  action reuseCutDrafterMemo: bool = all {
    (seededEpoch == liveEpoch),
    seededEpoch' = liveEpoch,
    liveEpoch' = liveEpoch, activeCutLen' = activeCutLen, posAfterRestore' = posAfterRestore, nd4Waves' = nd4Waves, nd3SerialWaves' = nd3SerialWaves, layerUniqueCold' = layerUniqueCold,
    stageCap' = stageCap, multiHoleFpvErr' = multiHoleFpvErr, stalePromoteErr' = stalePromoteErr, emptyTailFoldErr' = emptyTailFoldErr, zeroUlpShedErr' = zeroUlpShedErr, protectedDropErr' = protectedDropErr,
    hardFloorUnderErr' = hardFloorUnderErr, staleDrafterHitErr' = staleDrafterHitErr, cutRewindDriftErr' = cutRewindDriftErr,
  }

  action bumpEpochAndFlushDrafter: bool = all {
    liveEpoch' = (liveEpoch + 1),
    seededEpoch' = (liveEpoch + 1),
    activeCutLen' = activeCutLen, posAfterRestore' = posAfterRestore, nd4Waves' = nd4Waves, nd3SerialWaves' = nd3SerialWaves, layerUniqueCold' = layerUniqueCold, stageCap' = stageCap,
    multiHoleFpvErr' = multiHoleFpvErr, stalePromoteErr' = stalePromoteErr, emptyTailFoldErr' = emptyTailFoldErr, zeroUlpShedErr' = zeroUlpShedErr, protectedDropErr' = protectedDropErr, hardFloorUnderErr' = hardFloorUnderErr,
    staleDrafterHitErr' = staleDrafterHitErr, cutRewindDriftErr' = cutRewindDriftErr,
  }

  action resetTurnCounters: bool = all {
    nd4Waves' = 0,
    nd3SerialWaves' = 0,
    posAfterRestore' = activeCutLen,
    liveEpoch' = liveEpoch, seededEpoch' = seededEpoch, activeCutLen' = activeCutLen, layerUniqueCold' = layerUniqueCold, stageCap' = stageCap, multiHoleFpvErr' = multiHoleFpvErr,
    stalePromoteErr' = stalePromoteErr, emptyTailFoldErr' = emptyTailFoldErr, zeroUlpShedErr' = zeroUlpShedErr, protectedDropErr' = protectedDropErr, hardFloorUnderErr' = hardFloorUnderErr, staleDrafterHitErr' = staleDrafterHitErr,
    cutRewindDriftErr' = cutRewindDriftErr,
  }

  action baseStep = any {
    promoteSingleHoleWarmFpv,
    promoteSingleHoleColdFpv,
    mconeFoldSharedStemBatch,
    layerUnionStagingFit,
    zeroUlpExactFusedWave,
    reuseCutDrafterMemo,
    bumpEpochAndFlushDrafter,
    resetTurnCounters,
  }

  val nd4WaveCollapseAndStagingFitInv = and {
    (seededEpoch <= liveEpoch),
    (posAfterRestore == activeCutLen),
    (nd4Waves <= nd3SerialWaves),
    (layerUniqueCold <= stageCap)
  }
  val zeroNd4FaultsInv = and {
    (multiHoleFpvErr == 0),
    (stalePromoteErr == 0),
    (emptyTailFoldErr == 0),
    (zeroUlpShedErr == 0),
    (protectedDropErr == 0),
    (hardFloorUnderErr == 0),
    (staleDrafterHitErr == 0),
    (cutRewindDriftErr == 0)
  }

  val invAll = all {
    nd4WaveCollapseAndStagingFitInv,
    zeroNd4FaultsInv,
  }
}

module ics_dependent_tier_fpv_and_zero_spill_moe_spec {
  import ics_dependent_tier_fpv_and_zero_spill_moe_base.*
  export ics_dependent_tier_fpv_and_zero_spill_moe_base.*

  action step = baseStep

  run happyPathDependentTierFpvZeroSpillRun =
    init
      .then(reuseCutDrafterMemo)
      .then(promoteSingleHoleColdFpv)
      .then(layerUnionStagingFit)
      .then(promoteSingleHoleWarmFpv)
      .then(mconeFoldSharedStemBatch)
      .then(zeroUlpExactFusedWave)
      .then(bumpEpochAndFlushDrafter)
      .then(resetTurnCounters)
      .expect(and {
    (seededEpoch <= liveEpoch),
    (posAfterRestore == activeCutLen),
    (nd4Waves <= nd3SerialWaves),
    (layerUniqueCold <= stageCap),
    (multiHoleFpvErr == 0),
    (stalePromoteErr == 0),
    (emptyTailFoldErr == 0),
    (zeroUlpShedErr == 0),
    (protectedDropErr == 0),
    (hardFloorUnderErr == 0),
    (staleDrafterHitErr == 0),
    (cutRewindDriftErr == 0)
  })
}

module neg1_nd4_multi_hole_fpv_promote {
  import ics_dependent_tier_fpv_and_zero_spill_moe_base.*

  action attackMultiHoleFpvPromote: bool = all {
    multiHoleFpvErr' = 1,
    liveEpoch' = liveEpoch, seededEpoch' = seededEpoch, activeCutLen' = activeCutLen, posAfterRestore' = posAfterRestore, nd4Waves' = nd4Waves, nd3SerialWaves' = nd3SerialWaves,
    layerUniqueCold' = layerUniqueCold, stageCap' = stageCap, stalePromoteErr' = stalePromoteErr, emptyTailFoldErr' = emptyTailFoldErr, zeroUlpShedErr' = zeroUlpShedErr, protectedDropErr' = protectedDropErr,
    hardFloorUnderErr' = hardFloorUnderErr, staleDrafterHitErr' = staleDrafterHitErr, cutRewindDriftErr' = cutRewindDriftErr,
  }

  action step = any {
    baseStep,
    attackMultiHoleFpvPromote,
  }
}

module neg2_nd4_stale_cut_fpv_promote {
  import ics_dependent_tier_fpv_and_zero_spill_moe_base.*

  action attackStaleCutFpvPromote: bool = all {
    stalePromoteErr' = 1,
    liveEpoch' = liveEpoch, seededEpoch' = seededEpoch, activeCutLen' = activeCutLen, posAfterRestore' = posAfterRestore, nd4Waves' = nd4Waves, nd3SerialWaves' = nd3SerialWaves,
    layerUniqueCold' = layerUniqueCold, stageCap' = stageCap, multiHoleFpvErr' = multiHoleFpvErr, emptyTailFoldErr' = emptyTailFoldErr, zeroUlpShedErr' = zeroUlpShedErr, protectedDropErr' = protectedDropErr,
    hardFloorUnderErr' = hardFloorUnderErr, staleDrafterHitErr' = staleDrafterHitErr, cutRewindDriftErr' = cutRewindDriftErr,
  }

  action step = any {
    baseStep,
    attackStaleCutFpvPromote,
  }
}

module neg3_nd4_empty_tail_stem_fold {
  import ics_dependent_tier_fpv_and_zero_spill_moe_base.*

  action attackEmptyTailStemFold: bool = all {
    emptyTailFoldErr' = 1,
    liveEpoch' = liveEpoch, seededEpoch' = seededEpoch, activeCutLen' = activeCutLen, posAfterRestore' = posAfterRestore, nd4Waves' = nd4Waves, nd3SerialWaves' = nd3SerialWaves,
    layerUniqueCold' = layerUniqueCold, stageCap' = stageCap, multiHoleFpvErr' = multiHoleFpvErr, stalePromoteErr' = stalePromoteErr, zeroUlpShedErr' = zeroUlpShedErr, protectedDropErr' = protectedDropErr,
    hardFloorUnderErr' = hardFloorUnderErr, staleDrafterHitErr' = staleDrafterHitErr, cutRewindDriftErr' = cutRewindDriftErr,
  }

  action step = any {
    baseStep,
    attackEmptyTailStemFold,
  }
}

module neg4_nd4_zero_ulp_union_shed {
  import ics_dependent_tier_fpv_and_zero_spill_moe_base.*

  action attackZeroUlpUnionShed: bool = all {
    zeroUlpShedErr' = 1,
    liveEpoch' = liveEpoch, seededEpoch' = seededEpoch, activeCutLen' = activeCutLen, posAfterRestore' = posAfterRestore, nd4Waves' = nd4Waves, nd3SerialWaves' = nd3SerialWaves,
    layerUniqueCold' = layerUniqueCold, stageCap' = stageCap, multiHoleFpvErr' = multiHoleFpvErr, stalePromoteErr' = stalePromoteErr, emptyTailFoldErr' = emptyTailFoldErr, protectedDropErr' = protectedDropErr,
    hardFloorUnderErr' = hardFloorUnderErr, staleDrafterHitErr' = staleDrafterHitErr, cutRewindDriftErr' = cutRewindDriftErr,
  }

  action step = any {
    baseStep,
    attackZeroUlpUnionShed,
  }
}

module neg5_nd4_protected_role_drop {
  import ics_dependent_tier_fpv_and_zero_spill_moe_base.*

  action attackProtectedRoleDrop: bool = all {
    protectedDropErr' = 1,
    liveEpoch' = liveEpoch, seededEpoch' = seededEpoch, activeCutLen' = activeCutLen, posAfterRestore' = posAfterRestore, nd4Waves' = nd4Waves, nd3SerialWaves' = nd3SerialWaves,
    layerUniqueCold' = layerUniqueCold, stageCap' = stageCap, multiHoleFpvErr' = multiHoleFpvErr, stalePromoteErr' = stalePromoteErr, emptyTailFoldErr' = emptyTailFoldErr, zeroUlpShedErr' = zeroUlpShedErr,
    hardFloorUnderErr' = hardFloorUnderErr, staleDrafterHitErr' = staleDrafterHitErr, cutRewindDriftErr' = cutRewindDriftErr,
  }

  action step = any {
    baseStep,
    attackProtectedRoleDrop,
  }
}

module neg6_nd4_hard_floor_underflow {
  import ics_dependent_tier_fpv_and_zero_spill_moe_base.*

  action attackHardFloorUnderflow: bool = all {
    hardFloorUnderErr' = 1,
    layerUniqueCold' = 60,
    liveEpoch' = liveEpoch, seededEpoch' = seededEpoch, activeCutLen' = activeCutLen, posAfterRestore' = posAfterRestore, nd4Waves' = nd4Waves, nd3SerialWaves' = nd3SerialWaves,
    stageCap' = stageCap, multiHoleFpvErr' = multiHoleFpvErr, stalePromoteErr' = stalePromoteErr, emptyTailFoldErr' = emptyTailFoldErr, zeroUlpShedErr' = zeroUlpShedErr, protectedDropErr' = protectedDropErr,
    staleDrafterHitErr' = staleDrafterHitErr, cutRewindDriftErr' = cutRewindDriftErr,
  }

  action step = any {
    baseStep,
    attackHardFloorUnderflow,
  }
}

module neg7_nd4_stale_drafter_reuse {
  import ics_dependent_tier_fpv_and_zero_spill_moe_base.*

  action attackStaleDrafterReuse: bool = all {
    staleDrafterHitErr' = 1,
    seededEpoch' = 99,
    liveEpoch' = liveEpoch, activeCutLen' = activeCutLen, posAfterRestore' = posAfterRestore, nd4Waves' = nd4Waves, nd3SerialWaves' = nd3SerialWaves, layerUniqueCold' = layerUniqueCold,
    stageCap' = stageCap, multiHoleFpvErr' = multiHoleFpvErr, stalePromoteErr' = stalePromoteErr, emptyTailFoldErr' = emptyTailFoldErr, zeroUlpShedErr' = zeroUlpShedErr, protectedDropErr' = protectedDropErr,
    hardFloorUnderErr' = hardFloorUnderErr, cutRewindDriftErr' = cutRewindDriftErr,
  }

  action step = any {
    baseStep,
    attackStaleDrafterReuse,
  }
}

module neg8_nd4_cut_rewind_drift {
  import ics_dependent_tier_fpv_and_zero_spill_moe_base.*

  action attackCutRewindDrift: bool = all {
    cutRewindDriftErr' = 1,
    posAfterRestore' = 528,
    liveEpoch' = liveEpoch, seededEpoch' = seededEpoch, activeCutLen' = activeCutLen, nd4Waves' = nd4Waves, nd3SerialWaves' = nd3SerialWaves, layerUniqueCold' = layerUniqueCold,
    stageCap' = stageCap, multiHoleFpvErr' = multiHoleFpvErr, stalePromoteErr' = stalePromoteErr, emptyTailFoldErr' = emptyTailFoldErr, zeroUlpShedErr' = zeroUlpShedErr, protectedDropErr' = protectedDropErr,
    hardFloorUnderErr' = hardFloorUnderErr, staleDrafterHitErr' = staleDrafterHitErr,
  }

  action step = any {
    baseStep,
    attackCutRewindDrift,
  }
}
