// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsHoleDagMconeNodecodeClosureSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_holedag_mcone_nodecode_closure_base {
  var activeCutLen: int
  var gpuPos: int
  var accTurnRiskMnats: int
  var maxTurnRiskMnats: int
  var staleInCut: int
  var upstreamResolved: int
  var unresolvedDefeaters: int
  var dagWaves: int
  var serialBaselineWaves: int
  var causalDepErr: int
  var jointRiskErr: int
  var gdnOvershootErr: int
  var kvRewindDriftErr: int
  var cutPrefillRepeatErr: int
  var gdnRestoreSkipErr: int
  var waveExpansionErr: int
  var openProbeTaxErr: int

  action init = all {
    activeCutLen' = 256,
    gpuPos' = 256,
    accTurnRiskMnats' = 0,
    maxTurnRiskMnats' = 105,
    staleInCut' = 0,
    upstreamResolved' = 0,
    unresolvedDefeaters' = 0,
    dagWaves' = 0,
    serialBaselineWaves' = 0,
    causalDepErr' = 0,
    jointRiskErr' = 0,
    gdnOvershootErr' = 0,
    kvRewindDriftErr' = 0,
    cutPrefillRepeatErr' = 0,
    gdnRestoreSkipErr' = 0,
    waveExpansionErr' = 0,
    openProbeTaxErr' = 0,
  }

  action skeletonZeroGpuAssembly: bool = all {
    serialBaselineWaves' = (serialBaselineWaves + 4),
    activeCutLen' = activeCutLen, gpuPos' = gpuPos, accTurnRiskMnats' = accTurnRiskMnats, maxTurnRiskMnats' = maxTurnRiskMnats, staleInCut' = staleInCut, upstreamResolved' = upstreamResolved,
    unresolvedDefeaters' = unresolvedDefeaters, dagWaves' = dagWaves, causalDepErr' = causalDepErr, jointRiskErr' = jointRiskErr, gdnOvershootErr' = gdnOvershootErr, kvRewindDriftErr' = kvRewindDriftErr,
    cutPrefillRepeatErr' = cutPrefillRepeatErr, gdnRestoreSkipErr' = gdnRestoreSkipErr, waveExpansionErr' = waveExpansionErr, openProbeTaxErr' = openProbeTaxErr,
  }

  action closedHoleShortlistWave: bool = all {
    (staleInCut == 0),
    ((accTurnRiskMnats + 35) <= maxTurnRiskMnats),
    accTurnRiskMnats' = (accTurnRiskMnats + 35),
    dagWaves' = (dagWaves + 1),
    serialBaselineWaves' = (serialBaselineWaves + 4),
    upstreamResolved' = 1,
    activeCutLen' = activeCutLen, gpuPos' = gpuPos, maxTurnRiskMnats' = maxTurnRiskMnats, staleInCut' = staleInCut, unresolvedDefeaters' = unresolvedDefeaters, causalDepErr' = causalDepErr,
    jointRiskErr' = jointRiskErr, gdnOvershootErr' = gdnOvershootErr, kvRewindDriftErr' = kvRewindDriftErr, cutPrefillRepeatErr' = cutPrefillRepeatErr, gdnRestoreSkipErr' = gdnRestoreSkipErr, waveExpansionErr' = waveExpansionErr,
    openProbeTaxErr' = openProbeTaxErr,
  }

  action closedHoleFanoEscape: bool = all {
    dagWaves' = (dagWaves + 4),
    serialBaselineWaves' = (serialBaselineWaves + 4),
    activeCutLen' = activeCutLen, gpuPos' = gpuPos, accTurnRiskMnats' = accTurnRiskMnats, maxTurnRiskMnats' = maxTurnRiskMnats, staleInCut' = staleInCut, upstreamResolved' = upstreamResolved,
    unresolvedDefeaters' = unresolvedDefeaters, causalDepErr' = causalDepErr, jointRiskErr' = jointRiskErr, gdnOvershootErr' = gdnOvershootErr, kvRewindDriftErr' = kvRewindDriftErr, cutPrefillRepeatErr' = cutPrefillRepeatErr,
    gdnRestoreSkipErr' = gdnRestoreSkipErr, waveExpansionErr' = waveExpansionErr, openProbeTaxErr' = openProbeTaxErr,
  }

  action groundedOpenFpvWave: bool = all {
    (staleInCut == 0),
    dagWaves' = (dagWaves + 1),
    serialBaselineWaves' = (serialBaselineWaves + 12),
    upstreamResolved' = 1,
    activeCutLen' = activeCutLen, gpuPos' = gpuPos, accTurnRiskMnats' = accTurnRiskMnats, maxTurnRiskMnats' = maxTurnRiskMnats, staleInCut' = staleInCut, unresolvedDefeaters' = unresolvedDefeaters,
    causalDepErr' = causalDepErr, jointRiskErr' = jointRiskErr, gdnOvershootErr' = gdnOvershootErr, kvRewindDriftErr' = kvRewindDriftErr, cutPrefillRepeatErr' = cutPrefillRepeatErr, gdnRestoreSkipErr' = gdnRestoreSkipErr,
    waveExpansionErr' = waveExpansionErr, openProbeTaxErr' = openProbeTaxErr,
  }

  action openSpanSpecKvRewind: bool = all {
    gpuPos' = activeCutLen,
    dagWaves' = (dagWaves + 2),
    serialBaselineWaves' = (serialBaselineWaves + 6),
    activeCutLen' = activeCutLen, accTurnRiskMnats' = accTurnRiskMnats, maxTurnRiskMnats' = maxTurnRiskMnats, staleInCut' = staleInCut, upstreamResolved' = upstreamResolved, unresolvedDefeaters' = unresolvedDefeaters,
    causalDepErr' = causalDepErr, jointRiskErr' = jointRiskErr, gdnOvershootErr' = gdnOvershootErr, kvRewindDriftErr' = kvRewindDriftErr, cutPrefillRepeatErr' = cutPrefillRepeatErr, gdnRestoreSkipErr' = gdnRestoreSkipErr,
    waveExpansionErr' = waveExpansionErr, openProbeTaxErr' = openProbeTaxErr,
  }

  action dependentHoleAfterResolve: bool = all {
    (upstreamResolved == 1),
    (unresolvedDefeaters == 0),
    dagWaves' = (dagWaves + 1),
    serialBaselineWaves' = (serialBaselineWaves + 8),
    activeCutLen' = activeCutLen, gpuPos' = gpuPos, accTurnRiskMnats' = accTurnRiskMnats, maxTurnRiskMnats' = maxTurnRiskMnats, staleInCut' = staleInCut, upstreamResolved' = upstreamResolved,
    unresolvedDefeaters' = unresolvedDefeaters, causalDepErr' = causalDepErr, jointRiskErr' = jointRiskErr, gdnOvershootErr' = gdnOvershootErr, kvRewindDriftErr' = kvRewindDriftErr, cutPrefillRepeatErr' = cutPrefillRepeatErr,
    gdnRestoreSkipErr' = gdnRestoreSkipErr, waveExpansionErr' = waveExpansionErr, openProbeTaxErr' = openProbeTaxErr,
  }

  action restoreCutAndGdnTip: bool = all {
    gpuPos' = activeCutLen,
    activeCutLen' = activeCutLen, accTurnRiskMnats' = accTurnRiskMnats, maxTurnRiskMnats' = maxTurnRiskMnats, staleInCut' = staleInCut, upstreamResolved' = upstreamResolved, unresolvedDefeaters' = unresolvedDefeaters,
    dagWaves' = dagWaves, serialBaselineWaves' = serialBaselineWaves, causalDepErr' = causalDepErr, jointRiskErr' = jointRiskErr, gdnOvershootErr' = gdnOvershootErr, kvRewindDriftErr' = kvRewindDriftErr,
    cutPrefillRepeatErr' = cutPrefillRepeatErr, gdnRestoreSkipErr' = gdnRestoreSkipErr, waveExpansionErr' = waveExpansionErr, openProbeTaxErr' = openProbeTaxErr,
  }

  action resetTurnRisk: bool = all {
    accTurnRiskMnats' = 0,
    gpuPos' = activeCutLen,
    dagWaves' = 0,
    serialBaselineWaves' = 0,
    activeCutLen' = activeCutLen, maxTurnRiskMnats' = maxTurnRiskMnats, staleInCut' = staleInCut, upstreamResolved' = upstreamResolved, unresolvedDefeaters' = unresolvedDefeaters, causalDepErr' = causalDepErr,
    jointRiskErr' = jointRiskErr, gdnOvershootErr' = gdnOvershootErr, kvRewindDriftErr' = kvRewindDriftErr, cutPrefillRepeatErr' = cutPrefillRepeatErr, gdnRestoreSkipErr' = gdnRestoreSkipErr, waveExpansionErr' = waveExpansionErr,
    openProbeTaxErr' = openProbeTaxErr,
  }

  action baseStep = any {
    skeletonZeroGpuAssembly,
    closedHoleShortlistWave,
    closedHoleFanoEscape,
    groundedOpenFpvWave,
    openSpanSpecKvRewind,
    dependentHoleAfterResolve,
    restoreCutAndGdnTip,
    resetTurnRisk,
  }

  val nd2RiskAndWaveDominanceInv = and {
    (accTurnRiskMnats <= maxTurnRiskMnats),
    (dagWaves <= serialBaselineWaves)
  }
  val zeroNd2FaultsInv = and {
    (causalDepErr == 0),
    (jointRiskErr == 0),
    (gdnOvershootErr == 0),
    (kvRewindDriftErr == 0),
    (cutPrefillRepeatErr == 0),
    (gdnRestoreSkipErr == 0),
    (waveExpansionErr == 0),
    (openProbeTaxErr == 0)
  }

  val invAll = all {
    nd2RiskAndWaveDominanceInv,
    zeroNd2FaultsInv,
  }
}

module ics_holedag_mcone_nodecode_closure_spec {
  import ics_holedag_mcone_nodecode_closure_base.*
  export ics_holedag_mcone_nodecode_closure_base.*

  action step = baseStep

  run happyPathHoleDagMconeNodecodeClosureRun =
    init
      .then(skeletonZeroGpuAssembly)
      .then(closedHoleShortlistWave)
      .then(restoreCutAndGdnTip)
      .then(groundedOpenFpvWave)
      .then(restoreCutAndGdnTip)
      .then(openSpanSpecKvRewind)
      .then(dependentHoleAfterResolve)
      .then(closedHoleFanoEscape)
      .then(resetTurnRisk)
      .expect(and {
    (accTurnRiskMnats <= maxTurnRiskMnats),
    (dagWaves <= serialBaselineWaves),
    (causalDepErr == 0),
    (jointRiskErr == 0),
    (gdnOvershootErr == 0),
    (kvRewindDriftErr == 0),
    (cutPrefillRepeatErr == 0),
    (gdnRestoreSkipErr == 0),
    (waveExpansionErr == 0),
    (openProbeTaxErr == 0)
  })
}

module neg1_unresolved_causal_dep {
  import ics_holedag_mcone_nodecode_closure_base.*

  action attackExecDependentBeforeResolve: bool = all {
    causalDepErr' = 1,
    activeCutLen' = activeCutLen, gpuPos' = gpuPos, accTurnRiskMnats' = accTurnRiskMnats, maxTurnRiskMnats' = maxTurnRiskMnats, staleInCut' = staleInCut, upstreamResolved' = upstreamResolved,
    unresolvedDefeaters' = unresolvedDefeaters, dagWaves' = dagWaves, serialBaselineWaves' = serialBaselineWaves, jointRiskErr' = jointRiskErr, gdnOvershootErr' = gdnOvershootErr, kvRewindDriftErr' = kvRewindDriftErr,
    cutPrefillRepeatErr' = cutPrefillRepeatErr, gdnRestoreSkipErr' = gdnRestoreSkipErr, waveExpansionErr' = waveExpansionErr, openProbeTaxErr' = openProbeTaxErr,
  }

  action step = any {
    baseStep,
    attackExecDependentBeforeResolve,
  }
}

module neg2_joint_risk_overflow {
  import ics_holedag_mcone_nodecode_closure_base.*

  action attackExceedJointTurnRisk: bool = all {
    jointRiskErr' = 1,
    accTurnRiskMnats' = 120,
    activeCutLen' = activeCutLen, gpuPos' = gpuPos, maxTurnRiskMnats' = maxTurnRiskMnats, staleInCut' = staleInCut, upstreamResolved' = upstreamResolved, unresolvedDefeaters' = unresolvedDefeaters,
    dagWaves' = dagWaves, serialBaselineWaves' = serialBaselineWaves, causalDepErr' = causalDepErr, gdnOvershootErr' = gdnOvershootErr, kvRewindDriftErr' = kvRewindDriftErr, cutPrefillRepeatErr' = cutPrefillRepeatErr,
    gdnRestoreSkipErr' = gdnRestoreSkipErr, waveExpansionErr' = waveExpansionErr, openProbeTaxErr' = openProbeTaxErr,
  }

  action step = any {
    baseStep,
    attackExceedJointTurnRisk,
  }
}

module neg3_gdn_spec_overshoot {
  import ics_holedag_mcone_nodecode_closure_base.*

  action attackSpecOvershootOnGdnNoSlot: bool = all {
    gdnOvershootErr' = 1,
    activeCutLen' = activeCutLen, gpuPos' = gpuPos, accTurnRiskMnats' = accTurnRiskMnats, maxTurnRiskMnats' = maxTurnRiskMnats, staleInCut' = staleInCut, upstreamResolved' = upstreamResolved,
    unresolvedDefeaters' = unresolvedDefeaters, dagWaves' = dagWaves, serialBaselineWaves' = serialBaselineWaves, causalDepErr' = causalDepErr, jointRiskErr' = jointRiskErr, kvRewindDriftErr' = kvRewindDriftErr,
    cutPrefillRepeatErr' = cutPrefillRepeatErr, gdnRestoreSkipErr' = gdnRestoreSkipErr, waveExpansionErr' = waveExpansionErr, openProbeTaxErr' = openProbeTaxErr,
  }

  action step = any {
    baseStep,
    attackSpecOvershootOnGdnNoSlot,
  }
}

module neg4_kv_rewind_drift {
  import ics_holedag_mcone_nodecode_closure_base.*

  action attackSkipKvRewindAfterOvershoot: bool = all {
    kvRewindDriftErr' = 1,
    activeCutLen' = activeCutLen, gpuPos' = gpuPos, accTurnRiskMnats' = accTurnRiskMnats, maxTurnRiskMnats' = maxTurnRiskMnats, staleInCut' = staleInCut, upstreamResolved' = upstreamResolved,
    unresolvedDefeaters' = unresolvedDefeaters, dagWaves' = dagWaves, serialBaselineWaves' = serialBaselineWaves, causalDepErr' = causalDepErr, jointRiskErr' = jointRiskErr, gdnOvershootErr' = gdnOvershootErr,
    cutPrefillRepeatErr' = cutPrefillRepeatErr, gdnRestoreSkipErr' = gdnRestoreSkipErr, waveExpansionErr' = waveExpansionErr, openProbeTaxErr' = openProbeTaxErr,
  }

  action step = any {
    baseStep,
    attackSkipKvRewindAfterOvershoot,
  }
}

module neg5_repeat_cut_prefill {
  import ics_holedag_mcone_nodecode_closure_base.*

  action attackRepeatCutPrefillBetweenHoles: bool = all {
    cutPrefillRepeatErr' = 1,
    activeCutLen' = activeCutLen, gpuPos' = gpuPos, accTurnRiskMnats' = accTurnRiskMnats, maxTurnRiskMnats' = maxTurnRiskMnats, staleInCut' = staleInCut, upstreamResolved' = upstreamResolved,
    unresolvedDefeaters' = unresolvedDefeaters, dagWaves' = dagWaves, serialBaselineWaves' = serialBaselineWaves, causalDepErr' = causalDepErr, jointRiskErr' = jointRiskErr, gdnOvershootErr' = gdnOvershootErr,
    kvRewindDriftErr' = kvRewindDriftErr, gdnRestoreSkipErr' = gdnRestoreSkipErr, waveExpansionErr' = waveExpansionErr, openProbeTaxErr' = openProbeTaxErr,
  }

  action step = any {
    baseStep,
    attackRepeatCutPrefillBetweenHoles,
  }
}

module neg6_skip_gdn_tip_restore {
  import ics_holedag_mcone_nodecode_closure_base.*

  action attackSkipGdnTipRestore: bool = all {
    gdnRestoreSkipErr' = 1,
    activeCutLen' = activeCutLen, gpuPos' = gpuPos, accTurnRiskMnats' = accTurnRiskMnats, maxTurnRiskMnats' = maxTurnRiskMnats, staleInCut' = staleInCut, upstreamResolved' = upstreamResolved,
    unresolvedDefeaters' = unresolvedDefeaters, dagWaves' = dagWaves, serialBaselineWaves' = serialBaselineWaves, causalDepErr' = causalDepErr, jointRiskErr' = jointRiskErr, gdnOvershootErr' = gdnOvershootErr,
    kvRewindDriftErr' = kvRewindDriftErr, cutPrefillRepeatErr' = cutPrefillRepeatErr, waveExpansionErr' = waveExpansionErr, openProbeTaxErr' = openProbeTaxErr,
  }

  action step = any {
    baseStep,
    attackSkipGdnTipRestore,
  }
}

module neg7_wave_expansion {
  import ics_holedag_mcone_nodecode_closure_base.*

  action attackExpandDagWavesOverSerial: bool = all {
    waveExpansionErr' = 1,
    dagWaves' = 13,
    serialBaselineWaves' = 12,
    activeCutLen' = activeCutLen, gpuPos' = gpuPos, accTurnRiskMnats' = accTurnRiskMnats, maxTurnRiskMnats' = maxTurnRiskMnats, staleInCut' = staleInCut, upstreamResolved' = upstreamResolved,
    unresolvedDefeaters' = unresolvedDefeaters, causalDepErr' = causalDepErr, jointRiskErr' = jointRiskErr, gdnOvershootErr' = gdnOvershootErr, kvRewindDriftErr' = kvRewindDriftErr, cutPrefillRepeatErr' = cutPrefillRepeatErr,
    gdnRestoreSkipErr' = gdnRestoreSkipErr, openProbeTaxErr' = openProbeTaxErr,
  }

  action step = any {
    baseStep,
    attackExpandDagWavesOverSerial,
  }
}

module neg8_open_probe_tax {
  import ics_holedag_mcone_nodecode_closure_base.*

  action attackChargeProbeTaxOnPureOpen: bool = all {
    openProbeTaxErr' = 1,
    activeCutLen' = activeCutLen, gpuPos' = gpuPos, accTurnRiskMnats' = accTurnRiskMnats, maxTurnRiskMnats' = maxTurnRiskMnats, staleInCut' = staleInCut, upstreamResolved' = upstreamResolved,
    unresolvedDefeaters' = unresolvedDefeaters, dagWaves' = dagWaves, serialBaselineWaves' = serialBaselineWaves, causalDepErr' = causalDepErr, jointRiskErr' = jointRiskErr, gdnOvershootErr' = gdnOvershootErr,
    kvRewindDriftErr' = kvRewindDriftErr, cutPrefillRepeatErr' = cutPrefillRepeatErr, gdnRestoreSkipErr' = gdnRestoreSkipErr, waveExpansionErr' = waveExpansionErr,
  }

  action step = any {
    baseStep,
    attackChargeProbeTaxOnPureOpen,
  }
}
