// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsTightMoeSharedCutNodecodeSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_tight_moe_shared_cut_nodecode_base {
  var wiredBudgetMiB: int
  var fpBaselineBudgetMiB: int
  var hostUmaCapMiB: int
  var coalescedWaves: int
  var seqWaves: int
  var intraTurnCutSwitches: int
  var spineExactErr: int
  var zeroUlpPruneErr: int
  var verifyFidelityErr: int
  var silentFoldOmitErr: int
  var gdnTreeCoalesceErr: int
  var crossHoleLeakErr: int
  var compressorOvershootErr: int
  var waveExpansionErr: int

  action init = all {
    wiredBudgetMiB' = 4901,
    fpBaselineBudgetMiB' = 7449,
    hostUmaCapMiB' = 21300,
    coalescedWaves' = 0,
    seqWaves' = 0,
    intraTurnCutSwitches' = 0,
    spineExactErr' = 0,
    zeroUlpPruneErr' = 0,
    verifyFidelityErr' = 0,
    silentFoldOmitErr' = 0,
    gdnTreeCoalesceErr' = 0,
    crossHoleLeakErr' = 0,
    compressorOvershootErr' = 0,
    waveExpansionErr' = 0,
  }

  action tightMoePrefixPrune: bool = all {
    coalescedWaves' = (coalescedWaves + 1),
    seqWaves' = (seqWaves + 1),
    wiredBudgetMiB' = wiredBudgetMiB, fpBaselineBudgetMiB' = fpBaselineBudgetMiB, hostUmaCapMiB' = hostUmaCapMiB, intraTurnCutSwitches' = intraTurnCutSwitches, spineExactErr' = spineExactErr, zeroUlpPruneErr' = zeroUlpPruneErr,
    verifyFidelityErr' = verifyFidelityErr, silentFoldOmitErr' = silentFoldOmitErr, gdnTreeCoalesceErr' = gdnTreeCoalesceErr, crossHoleLeakErr' = crossHoleLeakErr, compressorOvershootErr' = compressorOvershootErr, waveExpansionErr' = waveExpansionErr,
  }

  action zeroUlpExactWave: bool = all {
    coalescedWaves' = (coalescedWaves + 1),
    seqWaves' = (seqWaves + 1),
    wiredBudgetMiB' = wiredBudgetMiB, fpBaselineBudgetMiB' = fpBaselineBudgetMiB, hostUmaCapMiB' = hostUmaCapMiB, intraTurnCutSwitches' = intraTurnCutSwitches, spineExactErr' = spineExactErr, zeroUlpPruneErr' = zeroUlpPruneErr,
    verifyFidelityErr' = verifyFidelityErr, silentFoldOmitErr' = silentFoldOmitErr, gdnTreeCoalesceErr' = gdnTreeCoalesceErr, crossHoleLeakErr' = crossHoleLeakErr, compressorOvershootErr' = compressorOvershootErr, waveExpansionErr' = waveExpansionErr,
  }

  action unionFoldMountOnce: bool = all {
    intraTurnCutSwitches' = 0,
    wiredBudgetMiB' = wiredBudgetMiB, fpBaselineBudgetMiB' = fpBaselineBudgetMiB, hostUmaCapMiB' = hostUmaCapMiB, coalescedWaves' = coalescedWaves, seqWaves' = seqWaves, spineExactErr' = spineExactErr,
    zeroUlpPruneErr' = zeroUlpPruneErr, verifyFidelityErr' = verifyFidelityErr, silentFoldOmitErr' = silentFoldOmitErr, gdnTreeCoalesceErr' = gdnTreeCoalesceErr, crossHoleLeakErr' = crossHoleLeakErr, compressorOvershootErr' = compressorOvershootErr,
    waveExpansionErr' = waveExpansionErr,
  }

  action coalescedClosedSetTreeWave: bool = all {
    coalescedWaves' = (coalescedWaves + 1),
    seqWaves' = (seqWaves + 2),
    wiredBudgetMiB' = wiredBudgetMiB, fpBaselineBudgetMiB' = fpBaselineBudgetMiB, hostUmaCapMiB' = hostUmaCapMiB, intraTurnCutSwitches' = intraTurnCutSwitches, spineExactErr' = spineExactErr, zeroUlpPruneErr' = zeroUlpPruneErr,
    verifyFidelityErr' = verifyFidelityErr, silentFoldOmitErr' = silentFoldOmitErr, gdnTreeCoalesceErr' = gdnTreeCoalesceErr, crossHoleLeakErr' = crossHoleLeakErr, compressorOvershootErr' = compressorOvershootErr, waveExpansionErr' = waveExpansionErr,
  }

  action gdnLinearClosedSetFallback: bool = all {
    coalescedWaves' = (coalescedWaves + 2),
    seqWaves' = (seqWaves + 2),
    wiredBudgetMiB' = wiredBudgetMiB, fpBaselineBudgetMiB' = fpBaselineBudgetMiB, hostUmaCapMiB' = hostUmaCapMiB, intraTurnCutSwitches' = intraTurnCutSwitches, spineExactErr' = spineExactErr, zeroUlpPruneErr' = zeroUlpPruneErr,
    verifyFidelityErr' = verifyFidelityErr, silentFoldOmitErr' = silentFoldOmitErr, gdnTreeCoalesceErr' = gdnTreeCoalesceErr, crossHoleLeakErr' = crossHoleLeakErr, compressorOvershootErr' = compressorOvershootErr, waveExpansionErr' = waveExpansionErr,
  }

  action compressorAwareBudgetContract: bool = all {
    (wiredBudgetMiB <= fpBaselineBudgetMiB),
    wiredBudgetMiB' = 4901,
    fpBaselineBudgetMiB' = fpBaselineBudgetMiB, hostUmaCapMiB' = hostUmaCapMiB, coalescedWaves' = coalescedWaves, seqWaves' = seqWaves, intraTurnCutSwitches' = intraTurnCutSwitches, spineExactErr' = spineExactErr,
    zeroUlpPruneErr' = zeroUlpPruneErr, verifyFidelityErr' = verifyFidelityErr, silentFoldOmitErr' = silentFoldOmitErr, gdnTreeCoalesceErr' = gdnTreeCoalesceErr, crossHoleLeakErr' = crossHoleLeakErr, compressorOvershootErr' = compressorOvershootErr,
    waveExpansionErr' = waveExpansionErr,
  }

  action resetTurnCounters: bool = all {
    coalescedWaves' = 0,
    seqWaves' = 0,
    intraTurnCutSwitches' = 0,
    wiredBudgetMiB' = wiredBudgetMiB, fpBaselineBudgetMiB' = fpBaselineBudgetMiB, hostUmaCapMiB' = hostUmaCapMiB, spineExactErr' = spineExactErr, zeroUlpPruneErr' = zeroUlpPruneErr, verifyFidelityErr' = verifyFidelityErr,
    silentFoldOmitErr' = silentFoldOmitErr, gdnTreeCoalesceErr' = gdnTreeCoalesceErr, crossHoleLeakErr' = crossHoleLeakErr, compressorOvershootErr' = compressorOvershootErr, waveExpansionErr' = waveExpansionErr,
  }

  action baseStep = any {
    tightMoePrefixPrune,
    zeroUlpExactWave,
    unionFoldMountOnce,
    coalescedClosedSetTreeWave,
    gdnLinearClosedSetFallback,
    compressorAwareBudgetContract,
    resetTurnCounters,
  }

  val nd3BudgetAndWaveDominanceInv = and {
    (wiredBudgetMiB <= fpBaselineBudgetMiB),
    (wiredBudgetMiB <= hostUmaCapMiB),
    (coalescedWaves <= seqWaves),
    (intraTurnCutSwitches == 0)
  }
  val zeroNd3FaultsInv = and {
    (spineExactErr == 0),
    (zeroUlpPruneErr == 0),
    (verifyFidelityErr == 0),
    (silentFoldOmitErr == 0),
    (gdnTreeCoalesceErr == 0),
    (crossHoleLeakErr == 0),
    (compressorOvershootErr == 0),
    (waveExpansionErr == 0)
  }

  val invAll = all {
    nd3BudgetAndWaveDominanceInv,
    zeroNd3FaultsInv,
  }
}

module ics_tight_moe_shared_cut_nodecode_spec {
  import ics_tight_moe_shared_cut_nodecode_base.*
  export ics_tight_moe_shared_cut_nodecode_base.*

  action step = baseStep

  run happyPathTightMoeSharedCutNodecodeRun =
    init
      .then(unionFoldMountOnce)
      .then(compressorAwareBudgetContract)
      .then(coalescedClosedSetTreeWave)
      .then(tightMoePrefixPrune)
      .then(zeroUlpExactWave)
      .then(gdnLinearClosedSetFallback)
      .then(resetTurnCounters)
      .expect(and {
    (wiredBudgetMiB <= fpBaselineBudgetMiB),
    (wiredBudgetMiB <= hostUmaCapMiB),
    (coalescedWaves <= seqWaves),
    (intraTurnCutSwitches == 0),
    (spineExactErr == 0),
    (zeroUlpPruneErr == 0),
    (verifyFidelityErr == 0),
    (silentFoldOmitErr == 0),
    (gdnTreeCoalesceErr == 0),
    (crossHoleLeakErr == 0),
    (compressorOvershootErr == 0),
    (waveExpansionErr == 0)
  })
}

module neg1_nd3_spine_exact_drop {
  import ics_tight_moe_shared_cut_nodecode_base.*

  action attackDropSpineExact: bool = all {
    spineExactErr' = 1,
    wiredBudgetMiB' = wiredBudgetMiB, fpBaselineBudgetMiB' = fpBaselineBudgetMiB, hostUmaCapMiB' = hostUmaCapMiB, coalescedWaves' = coalescedWaves, seqWaves' = seqWaves, intraTurnCutSwitches' = intraTurnCutSwitches,
    zeroUlpPruneErr' = zeroUlpPruneErr, verifyFidelityErr' = verifyFidelityErr, silentFoldOmitErr' = silentFoldOmitErr, gdnTreeCoalesceErr' = gdnTreeCoalesceErr, crossHoleLeakErr' = crossHoleLeakErr, compressorOvershootErr' = compressorOvershootErr,
    waveExpansionErr' = waveExpansionErr,
  }

  action step = any {
    baseStep,
    attackDropSpineExact,
  }
}

module neg2_nd3_zero_ulp_prune {
  import ics_tight_moe_shared_cut_nodecode_base.*

  action attackZeroUlpPrune: bool = all {
    zeroUlpPruneErr' = 1,
    wiredBudgetMiB' = wiredBudgetMiB, fpBaselineBudgetMiB' = fpBaselineBudgetMiB, hostUmaCapMiB' = hostUmaCapMiB, coalescedWaves' = coalescedWaves, seqWaves' = seqWaves, intraTurnCutSwitches' = intraTurnCutSwitches,
    spineExactErr' = spineExactErr, verifyFidelityErr' = verifyFidelityErr, silentFoldOmitErr' = silentFoldOmitErr, gdnTreeCoalesceErr' = gdnTreeCoalesceErr, crossHoleLeakErr' = crossHoleLeakErr, compressorOvershootErr' = compressorOvershootErr,
    waveExpansionErr' = waveExpansionErr,
  }

  action step = any {
    baseStep,
    attackZeroUlpPrune,
  }
}

module neg3_nd3_verify_fidelity_drop {
  import ics_tight_moe_shared_cut_nodecode_base.*

  action attackVerifyFidelityDrop: bool = all {
    verifyFidelityErr' = 1,
    wiredBudgetMiB' = wiredBudgetMiB, fpBaselineBudgetMiB' = fpBaselineBudgetMiB, hostUmaCapMiB' = hostUmaCapMiB, coalescedWaves' = coalescedWaves, seqWaves' = seqWaves, intraTurnCutSwitches' = intraTurnCutSwitches,
    spineExactErr' = spineExactErr, zeroUlpPruneErr' = zeroUlpPruneErr, silentFoldOmitErr' = silentFoldOmitErr, gdnTreeCoalesceErr' = gdnTreeCoalesceErr, crossHoleLeakErr' = crossHoleLeakErr, compressorOvershootErr' = compressorOvershootErr,
    waveExpansionErr' = waveExpansionErr,
  }

  action step = any {
    baseStep,
    attackVerifyFidelityDrop,
  }
}

module neg4_nd3_silent_fold_omission {
  import ics_tight_moe_shared_cut_nodecode_base.*

  action attackSilentFoldOmit: bool = all {
    silentFoldOmitErr' = 1,
    intraTurnCutSwitches' = 2,
    wiredBudgetMiB' = wiredBudgetMiB, fpBaselineBudgetMiB' = fpBaselineBudgetMiB, hostUmaCapMiB' = hostUmaCapMiB, coalescedWaves' = coalescedWaves, seqWaves' = seqWaves, spineExactErr' = spineExactErr,
    zeroUlpPruneErr' = zeroUlpPruneErr, verifyFidelityErr' = verifyFidelityErr, gdnTreeCoalesceErr' = gdnTreeCoalesceErr, crossHoleLeakErr' = crossHoleLeakErr, compressorOvershootErr' = compressorOvershootErr, waveExpansionErr' = waveExpansionErr,
  }

  action step = any {
    baseStep,
    attackSilentFoldOmit,
  }
}

module neg5_nd3_gdn_tree_coalesce {
  import ics_tight_moe_shared_cut_nodecode_base.*

  action attackGdnTreeCoalesce: bool = all {
    gdnTreeCoalesceErr' = 1,
    wiredBudgetMiB' = wiredBudgetMiB, fpBaselineBudgetMiB' = fpBaselineBudgetMiB, hostUmaCapMiB' = hostUmaCapMiB, coalescedWaves' = coalescedWaves, seqWaves' = seqWaves, intraTurnCutSwitches' = intraTurnCutSwitches,
    spineExactErr' = spineExactErr, zeroUlpPruneErr' = zeroUlpPruneErr, verifyFidelityErr' = verifyFidelityErr, silentFoldOmitErr' = silentFoldOmitErr, crossHoleLeakErr' = crossHoleLeakErr, compressorOvershootErr' = compressorOvershootErr,
    waveExpansionErr' = waveExpansionErr,
  }

  action step = any {
    baseStep,
    attackGdnTreeCoalesce,
  }
}

module neg6_nd3_cross_hole_leak {
  import ics_tight_moe_shared_cut_nodecode_base.*

  action attackCrossHoleLeak: bool = all {
    crossHoleLeakErr' = 1,
    wiredBudgetMiB' = wiredBudgetMiB, fpBaselineBudgetMiB' = fpBaselineBudgetMiB, hostUmaCapMiB' = hostUmaCapMiB, coalescedWaves' = coalescedWaves, seqWaves' = seqWaves, intraTurnCutSwitches' = intraTurnCutSwitches,
    spineExactErr' = spineExactErr, zeroUlpPruneErr' = zeroUlpPruneErr, verifyFidelityErr' = verifyFidelityErr, silentFoldOmitErr' = silentFoldOmitErr, gdnTreeCoalesceErr' = gdnTreeCoalesceErr, compressorOvershootErr' = compressorOvershootErr,
    waveExpansionErr' = waveExpansionErr,
  }

  action step = any {
    baseStep,
    attackCrossHoleLeak,
  }
}

module neg7_nd3_compressor_overshoot {
  import ics_tight_moe_shared_cut_nodecode_base.*

  action attackCompressorOvershoot: bool = all {
    compressorOvershootErr' = 1,
    wiredBudgetMiB' = 8200,
    fpBaselineBudgetMiB' = fpBaselineBudgetMiB, hostUmaCapMiB' = hostUmaCapMiB, coalescedWaves' = coalescedWaves, seqWaves' = seqWaves, intraTurnCutSwitches' = intraTurnCutSwitches, spineExactErr' = spineExactErr,
    zeroUlpPruneErr' = zeroUlpPruneErr, verifyFidelityErr' = verifyFidelityErr, silentFoldOmitErr' = silentFoldOmitErr, gdnTreeCoalesceErr' = gdnTreeCoalesceErr, crossHoleLeakErr' = crossHoleLeakErr, waveExpansionErr' = waveExpansionErr,
  }

  action step = any {
    baseStep,
    attackCompressorOvershoot,
  }
}

module neg8_nd3_wave_expansion {
  import ics_tight_moe_shared_cut_nodecode_base.*

  action attackWaveExpansion: bool = all {
    waveExpansionErr' = 1,
    coalescedWaves' = 3,
    seqWaves' = 2,
    wiredBudgetMiB' = wiredBudgetMiB, fpBaselineBudgetMiB' = fpBaselineBudgetMiB, hostUmaCapMiB' = hostUmaCapMiB, intraTurnCutSwitches' = intraTurnCutSwitches, spineExactErr' = spineExactErr, zeroUlpPruneErr' = zeroUlpPruneErr,
    verifyFidelityErr' = verifyFidelityErr, silentFoldOmitErr' = silentFoldOmitErr, gdnTreeCoalesceErr' = gdnTreeCoalesceErr, crossHoleLeakErr' = crossHoleLeakErr, compressorOvershootErr' = compressorOvershootErr,
  }

  action step = any {
    baseStep,
    attackWaveExpansion,
  }
}
