// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsHotCoreInvariantPrefixAndColdFpvSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_hotcore_invariant_prefix_and_cold_fpv_base {
  var liveEpoch: int
  var hotCoreGen: int
  var prefixDigestPass1: int
  var prefixDigestPass2: int
  var prefixUniqueExperts: int
  var prefixUnionCap: int
  var nd5Waves: int
  var nd4DriftedWaves: int
  var zeroUlpPruneErr: int
  var spineAdjDropErr: int
  var verifyDriftErr: int
  var poolCouplingErr: int
  var hardFloorUnderErr: int
  var staleSeedErr: int
  var tailCorruptErr: int
  var thinkingPleSeedErr: int

  action init = all {
    liveEpoch' = 1,
    hotCoreGen' = 1,
    prefixDigestPass1' = 1,
    prefixDigestPass2' = 1,
    prefixUniqueExperts' = 36,
    prefixUnionCap' = 36,
    nd5Waves' = 0,
    nd4DriftedWaves' = 0,
    zeroUlpPruneErr' = 0,
    spineAdjDropErr' = 0,
    verifyDriftErr' = 0,
    poolCouplingErr' = 0,
    hardFloorUnderErr' = 0,
    staleSeedErr' = 0,
    tailCorruptErr' = 0,
    thinkingPleSeedErr' = 0,
  }

  action coldFpvCausalPrefixWave: bool = all {
    nd5Waves' = (nd5Waves + 2),
    nd4DriftedWaves' = (nd4DriftedWaves + 13),
    liveEpoch' = liveEpoch, hotCoreGen' = hotCoreGen, prefixDigestPass1' = prefixDigestPass1, prefixDigestPass2' = prefixDigestPass2, prefixUniqueExperts' = prefixUniqueExperts, prefixUnionCap' = prefixUnionCap,
    zeroUlpPruneErr' = zeroUlpPruneErr, spineAdjDropErr' = spineAdjDropErr, verifyDriftErr' = verifyDriftErr, poolCouplingErr' = poolCouplingErr, hardFloorUnderErr' = hardFloorUnderErr, staleSeedErr' = staleSeedErr,
    tailCorruptErr' = tailCorruptErr, thinkingPleSeedErr' = thinkingPleSeedErr,
  }

  action hotCoreChurnBetweenPasses: bool = all {
    hotCoreGen' = (hotCoreGen + 1),
    liveEpoch' = liveEpoch, prefixDigestPass1' = prefixDigestPass1, prefixDigestPass2' = prefixDigestPass2, prefixUniqueExperts' = prefixUniqueExperts, prefixUnionCap' = prefixUnionCap, nd5Waves' = nd5Waves,
    nd4DriftedWaves' = nd4DriftedWaves, zeroUlpPruneErr' = zeroUlpPruneErr, spineAdjDropErr' = spineAdjDropErr, verifyDriftErr' = verifyDriftErr, poolCouplingErr' = poolCouplingErr, hardFloorUnderErr' = hardFloorUnderErr,
    staleSeedErr' = staleSeedErr, tailCorruptErr' = tailCorruptErr, thinkingPleSeedErr' = thinkingPleSeedErr,
  }

  action warmFpvExactClosureWave: bool = all {
    nd5Waves' = (nd5Waves + 1),
    nd4DriftedWaves' = (nd4DriftedWaves + 6),
    prefixDigestPass2' = prefixDigestPass1,
    liveEpoch' = liveEpoch, hotCoreGen' = hotCoreGen, prefixDigestPass1' = prefixDigestPass1, prefixUniqueExperts' = prefixUniqueExperts, prefixUnionCap' = prefixUnionCap, zeroUlpPruneErr' = zeroUlpPruneErr,
    spineAdjDropErr' = spineAdjDropErr, verifyDriftErr' = verifyDriftErr, poolCouplingErr' = poolCouplingErr, hardFloorUnderErr' = hardFloorUnderErr, staleSeedErr' = staleSeedErr, tailCorruptErr' = tailCorruptErr,
    thinkingPleSeedErr' = thinkingPleSeedErr,
  }

  action causalPrefixUnionCompact: bool = all {
    prefixUniqueExperts' = prefixUnionCap,
    liveEpoch' = liveEpoch, hotCoreGen' = hotCoreGen, prefixDigestPass1' = prefixDigestPass1, prefixDigestPass2' = prefixDigestPass2, prefixUnionCap' = prefixUnionCap, nd5Waves' = nd5Waves,
    nd4DriftedWaves' = nd4DriftedWaves, zeroUlpPruneErr' = zeroUlpPruneErr, spineAdjDropErr' = spineAdjDropErr, verifyDriftErr' = verifyDriftErr, poolCouplingErr' = poolCouplingErr, hardFloorUnderErr' = hardFloorUnderErr,
    staleSeedErr' = staleSeedErr, tailCorruptErr' = tailCorruptErr, thinkingPleSeedErr' = thinkingPleSeedErr,
  }

  action coldTailGroundedSeed: bool = all {
    nd5Waves' = (nd5Waves + 1),
    nd4DriftedWaves' = (nd4DriftedWaves + 4),
    liveEpoch' = liveEpoch, hotCoreGen' = hotCoreGen, prefixDigestPass1' = prefixDigestPass1, prefixDigestPass2' = prefixDigestPass2, prefixUniqueExperts' = prefixUniqueExperts, prefixUnionCap' = prefixUnionCap,
    zeroUlpPruneErr' = zeroUlpPruneErr, spineAdjDropErr' = spineAdjDropErr, verifyDriftErr' = verifyDriftErr, poolCouplingErr' = poolCouplingErr, hardFloorUnderErr' = hardFloorUnderErr, staleSeedErr' = staleSeedErr,
    tailCorruptErr' = tailCorruptErr, thinkingPleSeedErr' = thinkingPleSeedErr,
  }

  action zeroUlpExactWave: bool = all {
    nd5Waves' = (nd5Waves + 1),
    nd4DriftedWaves' = (nd4DriftedWaves + 1),
    liveEpoch' = liveEpoch, hotCoreGen' = hotCoreGen, prefixDigestPass1' = prefixDigestPass1, prefixDigestPass2' = prefixDigestPass2, prefixUniqueExperts' = prefixUniqueExperts, prefixUnionCap' = prefixUnionCap,
    zeroUlpPruneErr' = zeroUlpPruneErr, spineAdjDropErr' = spineAdjDropErr, verifyDriftErr' = verifyDriftErr, poolCouplingErr' = poolCouplingErr, hardFloorUnderErr' = hardFloorUnderErr, staleSeedErr' = staleSeedErr,
    tailCorruptErr' = tailCorruptErr, thinkingPleSeedErr' = thinkingPleSeedErr,
  }

  action bumpEpochReset: bool = all {
    liveEpoch' = (liveEpoch + 1),
    prefixDigestPass1' = (liveEpoch + 1),
    prefixDigestPass2' = (liveEpoch + 1),
    hotCoreGen' = hotCoreGen, prefixUniqueExperts' = prefixUniqueExperts, prefixUnionCap' = prefixUnionCap, nd5Waves' = nd5Waves, nd4DriftedWaves' = nd4DriftedWaves, zeroUlpPruneErr' = zeroUlpPruneErr,
    spineAdjDropErr' = spineAdjDropErr, verifyDriftErr' = verifyDriftErr, poolCouplingErr' = poolCouplingErr, hardFloorUnderErr' = hardFloorUnderErr, staleSeedErr' = staleSeedErr, tailCorruptErr' = tailCorruptErr,
    thinkingPleSeedErr' = thinkingPleSeedErr,
  }

  action resetTurnWaves: bool = all {
    nd5Waves' = 0,
    nd4DriftedWaves' = 0,
    liveEpoch' = liveEpoch, hotCoreGen' = hotCoreGen, prefixDigestPass1' = prefixDigestPass1, prefixDigestPass2' = prefixDigestPass2, prefixUniqueExperts' = prefixUniqueExperts, prefixUnionCap' = prefixUnionCap,
    zeroUlpPruneErr' = zeroUlpPruneErr, spineAdjDropErr' = spineAdjDropErr, verifyDriftErr' = verifyDriftErr, poolCouplingErr' = poolCouplingErr, hardFloorUnderErr' = hardFloorUnderErr, staleSeedErr' = staleSeedErr,
    tailCorruptErr' = tailCorruptErr, thinkingPleSeedErr' = thinkingPleSeedErr,
  }

  action baseStep = any {
    coldFpvCausalPrefixWave,
    hotCoreChurnBetweenPasses,
    warmFpvExactClosureWave,
    causalPrefixUnionCompact,
    coldTailGroundedSeed,
    zeroUlpExactWave,
    bumpEpochReset,
    resetTurnWaves,
  }

  val nd5CausalPrefixDeterminismAndWaveClosureInv = and {
    (prefixDigestPass1 == prefixDigestPass2),
    (prefixUniqueExperts <= prefixUnionCap),
    (nd5Waves <= nd4DriftedWaves)
  }
  val zeroNd5FaultsInv = and {
    (zeroUlpPruneErr == 0),
    (spineAdjDropErr == 0),
    (verifyDriftErr == 0),
    (poolCouplingErr == 0),
    (hardFloorUnderErr == 0),
    (staleSeedErr == 0),
    (tailCorruptErr == 0),
    (thinkingPleSeedErr == 0)
  }

  val invAll = all {
    nd5CausalPrefixDeterminismAndWaveClosureInv,
    zeroNd5FaultsInv,
  }
}

module ics_hotcore_invariant_prefix_and_cold_fpv_spec {
  import ics_hotcore_invariant_prefix_and_cold_fpv_base.*
  export ics_hotcore_invariant_prefix_and_cold_fpv_base.*

  action step = baseStep

  run happyPathHotCoreInvariantPrefixAndColdFpvRun =
    init
      .then(coldFpvCausalPrefixWave)
      .then(coldTailGroundedSeed)
      .then(causalPrefixUnionCompact)
      .then(hotCoreChurnBetweenPasses)
      .then(warmFpvExactClosureWave)
      .then(zeroUlpExactWave)
      .then(bumpEpochReset)
      .then(resetTurnWaves)
      .expect(and {
    (prefixDigestPass1 == prefixDigestPass2),
    (prefixUniqueExperts <= prefixUnionCap),
    (nd5Waves <= nd4DriftedWaves),
    (zeroUlpPruneErr == 0),
    (spineAdjDropErr == 0),
    (verifyDriftErr == 0),
    (poolCouplingErr == 0),
    (hardFloorUnderErr == 0),
    (staleSeedErr == 0),
    (tailCorruptErr == 0),
    (thinkingPleSeedErr == 0)
  })
}

module neg1_nd5_zero_ulp_prefix_prune {
  import ics_hotcore_invariant_prefix_and_cold_fpv_base.*

  action attackZeroUlpPrefixPrune: bool = all {
    zeroUlpPruneErr' = 1,
    liveEpoch' = liveEpoch, hotCoreGen' = hotCoreGen, prefixDigestPass1' = prefixDigestPass1, prefixDigestPass2' = prefixDigestPass2, prefixUniqueExperts' = prefixUniqueExperts, prefixUnionCap' = prefixUnionCap,
    nd5Waves' = nd5Waves, nd4DriftedWaves' = nd4DriftedWaves, spineAdjDropErr' = spineAdjDropErr, verifyDriftErr' = verifyDriftErr, poolCouplingErr' = poolCouplingErr, hardFloorUnderErr' = hardFloorUnderErr,
    staleSeedErr' = staleSeedErr, tailCorruptErr' = tailCorruptErr, thinkingPleSeedErr' = thinkingPleSeedErr,
  }

  action step = any {
    baseStep,
    attackZeroUlpPrefixPrune,
  }
}

module neg2_nd5_spine_adj_window_drop {
  import ics_hotcore_invariant_prefix_and_cold_fpv_base.*

  action attackSpineAdjWindowDrop: bool = all {
    spineAdjDropErr' = 1,
    liveEpoch' = liveEpoch, hotCoreGen' = hotCoreGen, prefixDigestPass1' = prefixDigestPass1, prefixDigestPass2' = prefixDigestPass2, prefixUniqueExperts' = prefixUniqueExperts, prefixUnionCap' = prefixUnionCap,
    nd5Waves' = nd5Waves, nd4DriftedWaves' = nd4DriftedWaves, zeroUlpPruneErr' = zeroUlpPruneErr, verifyDriftErr' = verifyDriftErr, poolCouplingErr' = poolCouplingErr, hardFloorUnderErr' = hardFloorUnderErr,
    staleSeedErr' = staleSeedErr, tailCorruptErr' = tailCorruptErr, thinkingPleSeedErr' = thinkingPleSeedErr,
  }

  action step = any {
    baseStep,
    attackSpineAdjWindowDrop,
  }
}

module neg3_nd5_verify_row_drift_prune {
  import ics_hotcore_invariant_prefix_and_cold_fpv_base.*

  action attackVerifyRowDriftPrune: bool = all {
    verifyDriftErr' = 1,
    liveEpoch' = liveEpoch, hotCoreGen' = hotCoreGen, prefixDigestPass1' = prefixDigestPass1, prefixDigestPass2' = prefixDigestPass2, prefixUniqueExperts' = prefixUniqueExperts, prefixUnionCap' = prefixUnionCap,
    nd5Waves' = nd5Waves, nd4DriftedWaves' = nd4DriftedWaves, zeroUlpPruneErr' = zeroUlpPruneErr, spineAdjDropErr' = spineAdjDropErr, poolCouplingErr' = poolCouplingErr, hardFloorUnderErr' = hardFloorUnderErr,
    staleSeedErr' = staleSeedErr, tailCorruptErr' = tailCorruptErr, thinkingPleSeedErr' = thinkingPleSeedErr,
  }

  action step = any {
    baseStep,
    attackVerifyRowDriftPrune,
  }
}

module neg4_nd5_pool_churn_prefix_coupling {
  import ics_hotcore_invariant_prefix_and_cold_fpv_base.*

  action attackPoolChurnPrefixCoupling: bool = all {
    poolCouplingErr' = 1,
    prefixDigestPass2' = 99,
    liveEpoch' = liveEpoch, hotCoreGen' = hotCoreGen, prefixDigestPass1' = prefixDigestPass1, prefixUniqueExperts' = prefixUniqueExperts, prefixUnionCap' = prefixUnionCap, nd5Waves' = nd5Waves,
    nd4DriftedWaves' = nd4DriftedWaves, zeroUlpPruneErr' = zeroUlpPruneErr, spineAdjDropErr' = spineAdjDropErr, verifyDriftErr' = verifyDriftErr, hardFloorUnderErr' = hardFloorUnderErr, staleSeedErr' = staleSeedErr,
    tailCorruptErr' = tailCorruptErr, thinkingPleSeedErr' = thinkingPleSeedErr,
  }

  action step = any {
    baseStep,
    attackPoolChurnPrefixCoupling,
  }
}

module neg5_nd5_prefix_union_hard_floor_underflow {
  import ics_hotcore_invariant_prefix_and_cold_fpv_base.*

  action attackPrefixUnionHardFloorUnderflow: bool = all {
    hardFloorUnderErr' = 1,
    prefixUniqueExperts' = 60,
    liveEpoch' = liveEpoch, hotCoreGen' = hotCoreGen, prefixDigestPass1' = prefixDigestPass1, prefixDigestPass2' = prefixDigestPass2, prefixUnionCap' = prefixUnionCap, nd5Waves' = nd5Waves,
    nd4DriftedWaves' = nd4DriftedWaves, zeroUlpPruneErr' = zeroUlpPruneErr, spineAdjDropErr' = spineAdjDropErr, verifyDriftErr' = verifyDriftErr, poolCouplingErr' = poolCouplingErr, staleSeedErr' = staleSeedErr,
    tailCorruptErr' = tailCorruptErr, thinkingPleSeedErr' = thinkingPleSeedErr,
  }

  action step = any {
    baseStep,
    attackPrefixUnionHardFloorUnderflow,
  }
}

module neg6_nd5_stale_cut_cold_drafter_seed {
  import ics_hotcore_invariant_prefix_and_cold_fpv_base.*

  action attackStaleCutColdDrafterSeed: bool = all {
    staleSeedErr' = 1,
    liveEpoch' = liveEpoch, hotCoreGen' = hotCoreGen, prefixDigestPass1' = prefixDigestPass1, prefixDigestPass2' = prefixDigestPass2, prefixUniqueExperts' = prefixUniqueExperts, prefixUnionCap' = prefixUnionCap,
    nd5Waves' = nd5Waves, nd4DriftedWaves' = nd4DriftedWaves, zeroUlpPruneErr' = zeroUlpPruneErr, spineAdjDropErr' = spineAdjDropErr, verifyDriftErr' = verifyDriftErr, poolCouplingErr' = poolCouplingErr,
    hardFloorUnderErr' = hardFloorUnderErr, tailCorruptErr' = tailCorruptErr, thinkingPleSeedErr' = thinkingPleSeedErr,
  }

  action step = any {
    baseStep,
    attackStaleCutColdDrafterSeed,
  }
}

module neg7_nd5_cross_tenant_or_tail_corrupt_seed {
  import ics_hotcore_invariant_prefix_and_cold_fpv_base.*

  action attackCrossTenantOrTailCorruptSeed: bool = all {
    tailCorruptErr' = 1,
    liveEpoch' = liveEpoch, hotCoreGen' = hotCoreGen, prefixDigestPass1' = prefixDigestPass1, prefixDigestPass2' = prefixDigestPass2, prefixUniqueExperts' = prefixUniqueExperts, prefixUnionCap' = prefixUnionCap,
    nd5Waves' = nd5Waves, nd4DriftedWaves' = nd4DriftedWaves, zeroUlpPruneErr' = zeroUlpPruneErr, spineAdjDropErr' = spineAdjDropErr, verifyDriftErr' = verifyDriftErr, poolCouplingErr' = poolCouplingErr,
    hardFloorUnderErr' = hardFloorUnderErr, staleSeedErr' = staleSeedErr, thinkingPleSeedErr' = thinkingPleSeedErr,
  }

  action step = any {
    baseStep,
    attackCrossTenantOrTailCorruptSeed,
  }
}

module neg8_nd5_thinking_or_ple_cold_drafter_seed {
  import ics_hotcore_invariant_prefix_and_cold_fpv_base.*

  action attackThinkingOrPleColdDrafterSeed: bool = all {
    thinkingPleSeedErr' = 1,
    liveEpoch' = liveEpoch, hotCoreGen' = hotCoreGen, prefixDigestPass1' = prefixDigestPass1, prefixDigestPass2' = prefixDigestPass2, prefixUniqueExperts' = prefixUniqueExperts, prefixUnionCap' = prefixUnionCap,
    nd5Waves' = nd5Waves, nd4DriftedWaves' = nd4DriftedWaves, zeroUlpPruneErr' = zeroUlpPruneErr, spineAdjDropErr' = spineAdjDropErr, verifyDriftErr' = verifyDriftErr, poolCouplingErr' = poolCouplingErr,
    hardFloorUnderErr' = hardFloorUnderErr, staleSeedErr' = staleSeedErr, tailCorruptErr' = tailCorruptErr,
  }

  action step = any {
    baseStep,
    attackThinkingOrPleColdDrafterSeed,
  }
}
