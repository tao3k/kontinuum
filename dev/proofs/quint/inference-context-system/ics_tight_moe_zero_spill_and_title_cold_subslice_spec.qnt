// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsTightMoeZeroSpillAndTitleColdSubsliceSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_tight_moe_zero_spill_and_title_cold_subslice_base {
  var liveEpoch: int
  var stageCap: int
  var activeVerifyUnion: int
  var coldSubsliceCap: int
  var coldSubsliceCount: int
  var activeTreeNodeCap: int
  var zeroUlpBreachErr: int
  var prefixMutatedErr: int
  var verifyFloorBreachErr: int
  var gdnCoalesceErr: int
  var seqOverflowErr: int
  var subsliceOverflowErr: int
  var eagerWarmup1WaveErr: int
  var treeCapBreachErr: int

  action init = all {
    liveEpoch' = 1,
    stageCap' = 48,
    activeVerifyUnion' = 0,
    coldSubsliceCap' = 8,
    coldSubsliceCount' = 0,
    activeTreeNodeCap' = 64,
    zeroUlpBreachErr' = 0,
    prefixMutatedErr' = 0,
    verifyFloorBreachErr' = 0,
    gdnCoalesceErr' = 0,
    seqOverflowErr' = 0,
    subsliceOverflowErr' = 0,
    eagerWarmup1WaveErr' = 0,
    treeCapBreachErr' = 0,
  }

  action compactVerifyTailUnion: bool = all {
    activeVerifyUnion' = stageCap,
    liveEpoch' = liveEpoch, stageCap' = stageCap, coldSubsliceCap' = coldSubsliceCap, coldSubsliceCount' = coldSubsliceCount, activeTreeNodeCap' = activeTreeNodeCap, zeroUlpBreachErr' = zeroUlpBreachErr,
    prefixMutatedErr' = prefixMutatedErr, verifyFloorBreachErr' = verifyFloorBreachErr, gdnCoalesceErr' = gdnCoalesceErr, seqOverflowErr' = seqOverflowErr, subsliceOverflowErr' = subsliceOverflowErr, eagerWarmup1WaveErr' = eagerWarmup1WaveErr,
    treeCapBreachErr' = treeCapBreachErr,
  }

  action compactTightPrefillCut: bool = all {
    activeVerifyUnion' = 29,
    liveEpoch' = liveEpoch, stageCap' = stageCap, coldSubsliceCap' = coldSubsliceCap, coldSubsliceCount' = coldSubsliceCount, activeTreeNodeCap' = activeTreeNodeCap, zeroUlpBreachErr' = zeroUlpBreachErr,
    prefixMutatedErr' = prefixMutatedErr, verifyFloorBreachErr' = verifyFloorBreachErr, gdnCoalesceErr' = gdnCoalesceErr, seqOverflowErr' = seqOverflowErr, subsliceOverflowErr' = subsliceOverflowErr, eagerWarmup1WaveErr' = eagerWarmup1WaveErr,
    treeCapBreachErr' = treeCapBreachErr,
  }

  action coalescePureAttnCut: bool = all {
    liveEpoch' = liveEpoch, stageCap' = stageCap, activeVerifyUnion' = activeVerifyUnion, coldSubsliceCap' = coldSubsliceCap, coldSubsliceCount' = coldSubsliceCount, activeTreeNodeCap' = activeTreeNodeCap,
    zeroUlpBreachErr' = zeroUlpBreachErr, prefixMutatedErr' = prefixMutatedErr, verifyFloorBreachErr' = verifyFloorBreachErr, gdnCoalesceErr' = gdnCoalesceErr, seqOverflowErr' = seqOverflowErr, subsliceOverflowErr' = subsliceOverflowErr,
    eagerWarmup1WaveErr' = eagerWarmup1WaveErr, treeCapBreachErr' = treeCapBreachErr,
  }

  action deriveTitleColdSubslices: bool = all {
    coldSubsliceCount' = coldSubsliceCap,
    liveEpoch' = liveEpoch, stageCap' = stageCap, activeVerifyUnion' = activeVerifyUnion, coldSubsliceCap' = coldSubsliceCap, activeTreeNodeCap' = activeTreeNodeCap, zeroUlpBreachErr' = zeroUlpBreachErr,
    prefixMutatedErr' = prefixMutatedErr, verifyFloorBreachErr' = verifyFloorBreachErr, gdnCoalesceErr' = gdnCoalesceErr, seqOverflowErr' = seqOverflowErr, subsliceOverflowErr' = subsliceOverflowErr, eagerWarmup1WaveErr' = eagerWarmup1WaveErr,
    treeCapBreachErr' = treeCapBreachErr,
  }

  action finishOneWaveSkipWarmup: bool = all {
    liveEpoch' = liveEpoch, stageCap' = stageCap, activeVerifyUnion' = activeVerifyUnion, coldSubsliceCap' = coldSubsliceCap, coldSubsliceCount' = coldSubsliceCount, activeTreeNodeCap' = activeTreeNodeCap,
    zeroUlpBreachErr' = zeroUlpBreachErr, prefixMutatedErr' = prefixMutatedErr, verifyFloorBreachErr' = verifyFloorBreachErr, gdnCoalesceErr' = gdnCoalesceErr, seqOverflowErr' = seqOverflowErr, subsliceOverflowErr' = subsliceOverflowErr,
    eagerWarmup1WaveErr' = eagerWarmup1WaveErr, treeCapBreachErr' = treeCapBreachErr,
  }

  action applyTightMoeTreeCap: bool = all {
    activeTreeNodeCap' = 60,
    liveEpoch' = liveEpoch, stageCap' = stageCap, activeVerifyUnion' = activeVerifyUnion, coldSubsliceCap' = coldSubsliceCap, coldSubsliceCount' = coldSubsliceCount, zeroUlpBreachErr' = zeroUlpBreachErr,
    prefixMutatedErr' = prefixMutatedErr, verifyFloorBreachErr' = verifyFloorBreachErr, gdnCoalesceErr' = gdnCoalesceErr, seqOverflowErr' = seqOverflowErr, subsliceOverflowErr' = subsliceOverflowErr, eagerWarmup1WaveErr' = eagerWarmup1WaveErr,
    treeCapBreachErr' = treeCapBreachErr,
  }

  action bumpEpochReset: bool = all {
    liveEpoch' = (liveEpoch + 1),
    activeVerifyUnion' = 0,
    coldSubsliceCount' = 0,
    stageCap' = stageCap, coldSubsliceCap' = coldSubsliceCap, activeTreeNodeCap' = activeTreeNodeCap, zeroUlpBreachErr' = zeroUlpBreachErr, prefixMutatedErr' = prefixMutatedErr, verifyFloorBreachErr' = verifyFloorBreachErr,
    gdnCoalesceErr' = gdnCoalesceErr, seqOverflowErr' = seqOverflowErr, subsliceOverflowErr' = subsliceOverflowErr, eagerWarmup1WaveErr' = eagerWarmup1WaveErr, treeCapBreachErr' = treeCapBreachErr,
  }

  action baseStep = any {
    compactVerifyTailUnion,
    compactTightPrefillCut,
    coalescePureAttnCut,
    deriveTitleColdSubslices,
    finishOneWaveSkipWarmup,
    applyTightMoeTreeCap,
    bumpEpochReset,
  }

  val nd8TightMoeZeroSpillBoundsInv = and {
    (activeVerifyUnion <= stageCap),
    (coldSubsliceCount <= coldSubsliceCap),
    (activeTreeNodeCap <= 64)
  }
  val zeroNd8FaultsInv = and {
    (zeroUlpBreachErr == 0),
    (prefixMutatedErr == 0),
    (verifyFloorBreachErr == 0),
    (gdnCoalesceErr == 0),
    (seqOverflowErr == 0),
    (subsliceOverflowErr == 0),
    (eagerWarmup1WaveErr == 0),
    (treeCapBreachErr == 0)
  }

  val invAll = all {
    nd8TightMoeZeroSpillBoundsInv,
    zeroNd8FaultsInv,
  }
}

module ics_tight_moe_zero_spill_and_title_cold_subslice_spec {
  import ics_tight_moe_zero_spill_and_title_cold_subslice_base.*
  export ics_tight_moe_zero_spill_and_title_cold_subslice_base.*

  action step = baseStep

  run happyPathTightMoeZeroSpillAndTitleColdSubsliceRun =
    init
      .then(compactVerifyTailUnion)
      .then(compactTightPrefillCut)
      .then(coalescePureAttnCut)
      .then(deriveTitleColdSubslices)
      .then(finishOneWaveSkipWarmup)
      .then(applyTightMoeTreeCap)
      .then(bumpEpochReset)
      .expect(and {
    (activeVerifyUnion <= stageCap),
    (coldSubsliceCount <= coldSubsliceCap),
    (activeTreeNodeCap <= 64),
    (zeroUlpBreachErr == 0),
    (prefixMutatedErr == 0),
    (verifyFloorBreachErr == 0),
    (gdnCoalesceErr == 0),
    (seqOverflowErr == 0),
    (subsliceOverflowErr == 0),
    (eagerWarmup1WaveErr == 0),
    (treeCapBreachErr == 0)
  })
}

module neg1_nd8_zero_ulp_verify_prune {
  import ics_tight_moe_zero_spill_and_title_cold_subslice_base.*

  action attackZeroUlpVerifyPrune: bool = all {
    zeroUlpBreachErr' = 1,
    liveEpoch' = liveEpoch, stageCap' = stageCap, activeVerifyUnion' = activeVerifyUnion, coldSubsliceCap' = coldSubsliceCap, coldSubsliceCount' = coldSubsliceCount, activeTreeNodeCap' = activeTreeNodeCap,
    prefixMutatedErr' = prefixMutatedErr, verifyFloorBreachErr' = verifyFloorBreachErr, gdnCoalesceErr' = gdnCoalesceErr, seqOverflowErr' = seqOverflowErr, subsliceOverflowErr' = subsliceOverflowErr, eagerWarmup1WaveErr' = eagerWarmup1WaveErr,
    treeCapBreachErr' = treeCapBreachErr,
  }

  action step = any {
    baseStep,
    attackZeroUlpVerifyPrune,
  }
}

module neg2_nd8_prefix_mutated_in_stage2 {
  import ics_tight_moe_zero_spill_and_title_cold_subslice_base.*

  action attackPrefixMutatedInStage2: bool = all {
    prefixMutatedErr' = 1,
    liveEpoch' = liveEpoch, stageCap' = stageCap, activeVerifyUnion' = activeVerifyUnion, coldSubsliceCap' = coldSubsliceCap, coldSubsliceCount' = coldSubsliceCount, activeTreeNodeCap' = activeTreeNodeCap,
    zeroUlpBreachErr' = zeroUlpBreachErr, verifyFloorBreachErr' = verifyFloorBreachErr, gdnCoalesceErr' = gdnCoalesceErr, seqOverflowErr' = seqOverflowErr, subsliceOverflowErr' = subsliceOverflowErr, eagerWarmup1WaveErr' = eagerWarmup1WaveErr,
    treeCapBreachErr' = treeCapBreachErr,
  }

  action step = any {
    baseStep,
    attackPrefixMutatedInStage2,
  }
}

module neg3_nd8_verify_floor_or_top1_breach {
  import ics_tight_moe_zero_spill_and_title_cold_subslice_base.*

  action attackVerifyFloorOrTop1Breach: bool = all {
    verifyFloorBreachErr' = 1,
    activeVerifyUnion' = (stageCap + 12),
    liveEpoch' = liveEpoch, stageCap' = stageCap, coldSubsliceCap' = coldSubsliceCap, coldSubsliceCount' = coldSubsliceCount, activeTreeNodeCap' = activeTreeNodeCap, zeroUlpBreachErr' = zeroUlpBreachErr,
    prefixMutatedErr' = prefixMutatedErr, gdnCoalesceErr' = gdnCoalesceErr, seqOverflowErr' = seqOverflowErr, subsliceOverflowErr' = subsliceOverflowErr, eagerWarmup1WaveErr' = eagerWarmup1WaveErr, treeCapBreachErr' = treeCapBreachErr,
  }

  action step = any {
    baseStep,
    attackVerifyFloorOrTop1Breach,
  }
}

module neg4_nd8_gdn_cut_coalesce {
  import ics_tight_moe_zero_spill_and_title_cold_subslice_base.*

  action attackGdnCutCoalesce: bool = all {
    gdnCoalesceErr' = 1,
    liveEpoch' = liveEpoch, stageCap' = stageCap, activeVerifyUnion' = activeVerifyUnion, coldSubsliceCap' = coldSubsliceCap, coldSubsliceCount' = coldSubsliceCount, activeTreeNodeCap' = activeTreeNodeCap,
    zeroUlpBreachErr' = zeroUlpBreachErr, prefixMutatedErr' = prefixMutatedErr, verifyFloorBreachErr' = verifyFloorBreachErr, seqOverflowErr' = seqOverflowErr, subsliceOverflowErr' = subsliceOverflowErr, eagerWarmup1WaveErr' = eagerWarmup1WaveErr,
    treeCapBreachErr' = treeCapBreachErr,
  }

  action step = any {
    baseStep,
    attackGdnCutCoalesce,
  }
}

module neg5_nd8_coalesce_seq_overflow {
  import ics_tight_moe_zero_spill_and_title_cold_subslice_base.*

  action attackCoalesceSeqOverflow: bool = all {
    seqOverflowErr' = 1,
    liveEpoch' = liveEpoch, stageCap' = stageCap, activeVerifyUnion' = activeVerifyUnion, coldSubsliceCap' = coldSubsliceCap, coldSubsliceCount' = coldSubsliceCount, activeTreeNodeCap' = activeTreeNodeCap,
    zeroUlpBreachErr' = zeroUlpBreachErr, prefixMutatedErr' = prefixMutatedErr, verifyFloorBreachErr' = verifyFloorBreachErr, gdnCoalesceErr' = gdnCoalesceErr, subsliceOverflowErr' = subsliceOverflowErr, eagerWarmup1WaveErr' = eagerWarmup1WaveErr,
    treeCapBreachErr' = treeCapBreachErr,
  }

  action step = any {
    baseStep,
    attackCoalesceSeqOverflow,
  }
}

module neg6_nd8_title_subslice_overflow {
  import ics_tight_moe_zero_spill_and_title_cold_subslice_base.*

  action attackTitleSubsliceOverflow: bool = all {
    subsliceOverflowErr' = 1,
    coldSubsliceCount' = (coldSubsliceCap + 4),
    liveEpoch' = liveEpoch, stageCap' = stageCap, activeVerifyUnion' = activeVerifyUnion, coldSubsliceCap' = coldSubsliceCap, activeTreeNodeCap' = activeTreeNodeCap, zeroUlpBreachErr' = zeroUlpBreachErr,
    prefixMutatedErr' = prefixMutatedErr, verifyFloorBreachErr' = verifyFloorBreachErr, gdnCoalesceErr' = gdnCoalesceErr, seqOverflowErr' = seqOverflowErr, eagerWarmup1WaveErr' = eagerWarmup1WaveErr, treeCapBreachErr' = treeCapBreachErr,
  }

  action step = any {
    baseStep,
    attackTitleSubsliceOverflow,
  }
}

module neg7_nd8_eager_warmup_on_1wave {
  import ics_tight_moe_zero_spill_and_title_cold_subslice_base.*

  action attackEagerWarmupOnOneWave: bool = all {
    eagerWarmup1WaveErr' = 1,
    liveEpoch' = liveEpoch, stageCap' = stageCap, activeVerifyUnion' = activeVerifyUnion, coldSubsliceCap' = coldSubsliceCap, coldSubsliceCount' = coldSubsliceCount, activeTreeNodeCap' = activeTreeNodeCap,
    zeroUlpBreachErr' = zeroUlpBreachErr, prefixMutatedErr' = prefixMutatedErr, verifyFloorBreachErr' = verifyFloorBreachErr, gdnCoalesceErr' = gdnCoalesceErr, seqOverflowErr' = seqOverflowErr, subsliceOverflowErr' = subsliceOverflowErr,
    treeCapBreachErr' = treeCapBreachErr,
  }

  action step = any {
    baseStep,
    attackEagerWarmupOnOneWave,
  }
}

module neg8_nd8_tight_tree_cap_breach {
  import ics_tight_moe_zero_spill_and_title_cold_subslice_base.*

  action attackTightTreeCapBreach: bool = all {
    treeCapBreachErr' = 1,
    activeTreeNodeCap' = 72,
    liveEpoch' = liveEpoch, stageCap' = stageCap, activeVerifyUnion' = activeVerifyUnion, coldSubsliceCap' = coldSubsliceCap, coldSubsliceCount' = coldSubsliceCount, zeroUlpBreachErr' = zeroUlpBreachErr,
    prefixMutatedErr' = prefixMutatedErr, verifyFloorBreachErr' = verifyFloorBreachErr, gdnCoalesceErr' = gdnCoalesceErr, seqOverflowErr' = seqOverflowErr, subsliceOverflowErr' = subsliceOverflowErr, eagerWarmup1WaveErr' = eagerWarmup1WaveErr,
  }

  action step = any {
    baseStep,
    attackTightTreeCapBreach,
  }
}
