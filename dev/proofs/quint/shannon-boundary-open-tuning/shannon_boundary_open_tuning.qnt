// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal State-Machine Specification for Kontinuum's Open External Tuning
// Protocol (`Weaver` & `Marlin`) and Shannon Cross-Boundary Epistemic Capacity
// (`dev/proofs/quint/shannon-boundary-open-tuning/shannon_boundary_open_tuning.qnt`).
//
// Verifies 10 end-to-end safety & anti-reward-hacking invariants (`invAll`):
//   1. `invZeroSilentCrossTierCut`           — cross-tier cuts always carry explicit EMMU migration
//   2. `invStatefulCowNeverFusedInRegister`  — `cow-state x cow-state` never fused destructively
//   3. `invMegakernelCodebookCeiling`        — fused cuts never exceed SRAM / MMA / I-cache capacity
//   4. `invSufficientStatConservesInfo`      — boundary compression never drops required epistemic bits
//   5. `invAntiPreemptNoSmContention`        — admitted auxiliary cuts never retain concurrent SM thrash
//   6. `invRewardHackingUlpAndLnZBlocked`    — 0-ULP batch/CoW & |Delta ln Z| <= 20 milli-units enforced
//   7. `invRewardHackingTtftAndVsyncBlocked` — TTFT regression <= 10300 bps, slice <= 1500 us, jitter <= 15%
//   8. `invMarlinDonorRequiresCutAndGrant`   — interior KV donors require matching Org cut & active grant
//   9. `invDisjointMConeNoCausalOverlap`     — parallel M-Cone waves never pack overlapping causal cones
//  10. `invEpochCasAndQuiescentCoherency`    — stale baseGen blocked; zero mid-turn tears on live serving

module shannon_boundary_open_tuning {

  type BoundaryProposal = {
    syncMode: str,
    prodTier: str,
    consTier: str,
    migration: str,
    prodCow: bool,
    consCow: bool,
    combinedSramBytes: int,
    combinedIcacheOps: int,
    rawBits: int,
    projectedBits: int,
    epistemicBits: int,
    preservedBits: int,
    smContentionUs: int
  }

  type DistortionCandidate = {
    gsm8kPermille: int,
    batchUlpDiff: int,
    cowUlpDiff: int,
    lnZDriftMilli: int,
    riskMilliNats: int,
    ttftRegressionBps: int,
    vsyncSliceUs: int,
    inflightCmdbufs: int,
    hostJitterPct: int
  }

  type EpistemicEnvelope = {
    marlinCutMatched: bool,
    marlinGrantActive: bool,
    donorRowsAdopted: int,
    mConeParallelHoles: int,
    mConeOverlapCount: int,
    gqaFoldRatio: int
  }

  pure val MAX_SRAM_BYTES: int = 32768
  pure val MAX_ICACHE_OPS: int = 64
  pure val MAX_LNZ_DRIFT_MILLI: int = 20
  pure val TAU_CERT_MILLI_NATS: int = 105
  pure val MAX_TTFT_REGRESSION_BPS: int = 10300
  pure val MAX_VSYNC_SLICE_US: int = 1500
  pure val MAX_INFLIGHT_CMDBUFS: int = 2
  pure val MAX_HOST_JITTER_PCT: int = 15

  var servingEpoch: int
  var prevServingEpoch: int
  var fenceGen: int
  var activeTurnOpen: bool
  var pinnedTurnEpoch: int
  var stagedPending: bool
  var stagedBaseGen: int

  var lastAdmitted: bool
  var lastRejectReason: str
  var admittedBoundary: BoundaryProposal
  var admittedDistortion: DistortionCandidate
  var admittedEpistemic: EpistemicEnvelope
  var midTurnTears: int

  pure def boundaryGateOk(b: BoundaryProposal): bool = {
    val tierOk =
      if (b.prodTier == b.consTier)
        b.migration == "no-migration-needed"
      else
        b.syncMode != "fused-in-register" and b.migration != "no-migration-needed"
    val cowOk =
      if (b.syncMode == "fused-in-register")
        not(b.prodCow and b.consCow)
      else
        true
    val codebookOk =
      if (b.syncMode == "fused-in-register")
        b.combinedSramBytes <= MAX_SRAM_BYTES and b.combinedIcacheOps <= MAX_ICACHE_OPS
      else
        true
    val suffStatOk =
      b.preservedBits == b.epistemicBits and
      b.epistemicBits <= b.projectedBits and
      b.projectedBits <= b.rawBits
    val contentionOk =
      b.smContentionUs == 0 or b.syncMode == "anti-preempt-delayed"
    tierOk and cowOk and codebookOk and suffStatOk and contentionOk
  }

  pure def distortionGateOk(d: DistortionCandidate): bool = {
    d.batchUlpDiff == 0 and
    d.cowUlpDiff == 0 and
    d.lnZDriftMilli <= MAX_LNZ_DRIFT_MILLI and
    d.riskMilliNats <= TAU_CERT_MILLI_NATS and
    d.ttftRegressionBps <= MAX_TTFT_REGRESSION_BPS and
    d.vsyncSliceUs <= MAX_VSYNC_SLICE_US and
    d.inflightCmdbufs <= MAX_INFLIGHT_CMDBUFS and
    d.hostJitterPct <= MAX_HOST_JITTER_PCT
  }

  pure def epistemicGateOk(e: EpistemicEnvelope): bool = {
    val donorOk = (e.donorRowsAdopted == 0) or (e.marlinCutMatched and e.marlinGrantActive)
    val coneOk = e.mConeOverlapCount == 0 and e.mConeParallelHoles >= 1 and e.gqaFoldRatio >= 1
    donorOk and coneOk
  }

  pure val cleanBoundary: BoundaryProposal = {
    syncMode: "tile-lamport-overlap",
    prodTier: "hot-gpu",
    consTier: "hot-gpu",
    migration: "no-migration-needed",
    prodCow: false,
    consCow: false,
    combinedSramBytes: 16384,
    combinedIcacheOps: 24,
    rawBits: 4096,
    projectedBits: 256,
    epistemicBits: 256,
    preservedBits: 256,
    smContentionUs: 0
  }

  pure val cleanDistortion: DistortionCandidate = {
    gsm8kPermille: 972,
    batchUlpDiff: 0,
    cowUlpDiff: 0,
    lnZDriftMilli: 8,
    riskMilliNats: 64,
    ttftRegressionBps: 10000,
    vsyncSliceUs: 1200,
    inflightCmdbufs: 2,
    hostJitterPct: 6
  }

  pure val cleanEpistemic: EpistemicEnvelope = {
    marlinCutMatched: true,
    marlinGrantActive: true,
    donorRowsAdopted: 256,
    mConeParallelHoles: 2,
    mConeOverlapCount: 0,
    gqaFoldRatio: 8
  }

  action init = all {
    servingEpoch' = 1,
    prevServingEpoch' = 0,
    fenceGen' = 1,
    activeTurnOpen' = false,
    pinnedTurnEpoch' = 1,
    stagedPending' = false,
    stagedBaseGen' = 1,
    lastAdmitted' = true,
    lastRejectReason' = "none",
    admittedBoundary' = cleanBoundary,
    admittedDistortion' = cleanDistortion,
    admittedEpistemic' = cleanEpistemic,
    midTurnTears' = 0
  }

  action openServingTurn = all {
    not(activeTurnOpen),
    activeTurnOpen' = true,
    pinnedTurnEpoch' = servingEpoch,
    servingEpoch' = servingEpoch,
    prevServingEpoch' = prevServingEpoch,
    fenceGen' = fenceGen,
    stagedPending' = stagedPending,
    stagedBaseGen' = stagedBaseGen,
    lastAdmitted' = lastAdmitted,
    lastRejectReason' = lastRejectReason,
    admittedBoundary' = admittedBoundary,
    admittedDistortion' = admittedDistortion,
    admittedEpistemic' = admittedEpistemic,
    midTurnTears' = midTurnTears
  }

  action closeServingTurn = all {
    activeTurnOpen,
    activeTurnOpen' = false,
    if (stagedPending and stagedBaseGen == fenceGen) all {
      prevServingEpoch' = servingEpoch,
      servingEpoch' = servingEpoch + 1,
      fenceGen' = fenceGen + 1,
      pinnedTurnEpoch' = servingEpoch + 1,
      stagedPending' = false,
      stagedBaseGen' = fenceGen + 1
    } else all {
      prevServingEpoch' = prevServingEpoch,
      servingEpoch' = servingEpoch,
      fenceGen' = fenceGen,
      pinnedTurnEpoch' = servingEpoch,
      stagedPending' = false,
      stagedBaseGen' = stagedBaseGen
    },
    lastAdmitted' = lastAdmitted,
    lastRejectReason' = lastRejectReason,
    admittedBoundary' = admittedBoundary,
    admittedDistortion' = admittedDistortion,
    admittedEpistemic' = admittedEpistemic,
    midTurnTears' = midTurnTears
  }

  action submitExternalTuningProposal(
      expectedBaseGen: int,
      b: BoundaryProposal,
      d: DistortionCandidate,
      e: EpistemicEnvelope): bool = {
    val casOk = (expectedBaseGen == fenceGen)
    val bOk = boundaryGateOk(b)
    val dOk = distortionGateOk(d)
    val eOk = epistemicGateOk(e)
    if (not(casOk)) all {
      lastAdmitted' = false,
      lastRejectReason' = "stale-base-gen-conflict",
      servingEpoch' = servingEpoch,
      prevServingEpoch' = prevServingEpoch,
      fenceGen' = fenceGen,
      activeTurnOpen' = activeTurnOpen,
      pinnedTurnEpoch' = pinnedTurnEpoch,
      stagedPending' = stagedPending,
      stagedBaseGen' = stagedBaseGen,
      admittedBoundary' = admittedBoundary,
      admittedDistortion' = admittedDistortion,
      admittedEpistemic' = admittedEpistemic,
      midTurnTears' = midTurnTears
    } else if (not(bOk and dOk and eOk)) all {
      lastAdmitted' = false,
      lastRejectReason' =
        if (not(bOk)) "shannon-boundary-contract-rejected"
        else if (not(dOk)) "distortion-risk-envelope-rejected"
        else "epistemic-cut-envelope-rejected",
      servingEpoch' = servingEpoch,
      prevServingEpoch' = prevServingEpoch,
      fenceGen' = fenceGen,
      activeTurnOpen' = activeTurnOpen,
      pinnedTurnEpoch' = pinnedTurnEpoch,
      stagedPending' = stagedPending,
      stagedBaseGen' = stagedBaseGen,
      admittedBoundary' = admittedBoundary,
      admittedDistortion' = admittedDistortion,
      admittedEpistemic' = admittedEpistemic,
      midTurnTears' = midTurnTears
    } else if (activeTurnOpen) all {
      lastAdmitted' = true,
      lastRejectReason' = "staged-awaiting-quiescence",
      stagedPending' = true,
      stagedBaseGen' = expectedBaseGen,
      admittedBoundary' = b,
      admittedDistortion' = d,
      admittedEpistemic' = e,
      servingEpoch' = servingEpoch,
      prevServingEpoch' = prevServingEpoch,
      fenceGen' = fenceGen,
      activeTurnOpen' = activeTurnOpen,
      pinnedTurnEpoch' = pinnedTurnEpoch,
      midTurnTears' = midTurnTears
    } else all {
      lastAdmitted' = true,
      lastRejectReason' = "committed-quiescent",
      prevServingEpoch' = servingEpoch,
      servingEpoch' = servingEpoch + 1,
      fenceGen' = fenceGen + 1,
      activeTurnOpen' = false,
      pinnedTurnEpoch' = servingEpoch + 1,
      stagedPending' = false,
      stagedBaseGen' = fenceGen + 1,
      admittedBoundary' = b,
      admittedDistortion' = d,
      admittedEpistemic' = e,
      midTurnTears' = midTurnTears
    }
  }

  action step = any {
    if (not(activeTurnOpen)) openServingTurn else closeServingTurn,
    submitExternalTuningProposal(fenceGen, cleanBoundary, cleanDistortion, cleanEpistemic),
    submitExternalTuningProposal(
      fenceGen,
      { ...cleanBoundary, syncMode: "fused-in-register", combinedSramBytes: 24576, combinedIcacheOps: 32 },
      cleanDistortion,
      cleanEpistemic
    ),
    submitExternalTuningProposal(
      fenceGen,
      { ...cleanBoundary, prodTier: "warm-uma", consTier: "hot-gpu", migration: "emmu/zero-copy-uma-map" },
      cleanDistortion,
      cleanEpistemic
    ),
    submitExternalTuningProposal(
      fenceGen,
      { ...cleanBoundary, prodTier: "warm-uma", consTier: "hot-gpu", migration: "no-migration-needed" },
      cleanDistortion,
      cleanEpistemic
    ),
    submitExternalTuningProposal(
      fenceGen,
      cleanBoundary,
      { ...cleanDistortion, gsm8kPermille: 969, batchUlpDiff: 14 },
      cleanEpistemic
    )
  }

  // ── 10 End-to-End Safety & Anti-Reward-Hacking Invariants ──

  val invZeroSilentCrossTierCut: bool =
    if (admittedBoundary.prodTier == admittedBoundary.consTier)
      (admittedBoundary.migration == "no-migration-needed")
    else
      (admittedBoundary.syncMode != "fused-in-register" and
       admittedBoundary.migration != "no-migration-needed")

  val invStatefulCowNeverFusedInRegister: bool =
    (admittedBoundary.syncMode == "fused-in-register")
      implies not(admittedBoundary.prodCow and admittedBoundary.consCow)

  val invMegakernelCodebookCeiling: bool =
    (admittedBoundary.syncMode == "fused-in-register")
      implies (admittedBoundary.combinedSramBytes <= MAX_SRAM_BYTES and
               admittedBoundary.combinedIcacheOps <= MAX_ICACHE_OPS)

  val invSufficientStatConservesInfo: bool =
    admittedBoundary.preservedBits == admittedBoundary.epistemicBits and
    admittedBoundary.epistemicBits <= admittedBoundary.projectedBits and
    admittedBoundary.projectedBits <= admittedBoundary.rawBits

  val invAntiPreemptNoSmContention: bool =
    admittedBoundary.smContentionUs == 0 or
    admittedBoundary.syncMode == "anti-preempt-delayed"

  val invRewardHackingUlpAndLnZBlocked: bool =
    admittedDistortion.batchUlpDiff == 0 and
    admittedDistortion.cowUlpDiff == 0 and
    admittedDistortion.lnZDriftMilli <= MAX_LNZ_DRIFT_MILLI and
    admittedDistortion.riskMilliNats <= TAU_CERT_MILLI_NATS

  val invRewardHackingTtftAndVsyncBlocked: bool =
    admittedDistortion.ttftRegressionBps <= MAX_TTFT_REGRESSION_BPS and
    admittedDistortion.vsyncSliceUs <= MAX_VSYNC_SLICE_US and
    admittedDistortion.inflightCmdbufs <= MAX_INFLIGHT_CMDBUFS and
    admittedDistortion.hostJitterPct <= MAX_HOST_JITTER_PCT

  val invMarlinDonorRequiresCutAndGrant: bool =
    (admittedEpistemic.donorRowsAdopted > 0)
      implies (admittedEpistemic.marlinCutMatched and admittedEpistemic.marlinGrantActive)

  val invDisjointMConeNoCausalOverlap: bool =
    admittedEpistemic.mConeOverlapCount == 0 and
    admittedEpistemic.mConeParallelHoles >= 1 and
    admittedEpistemic.gqaFoldRatio >= 1

  val invEpochCasAndQuiescentCoherency: bool =
    midTurnTears == 0 and
    servingEpoch > prevServingEpoch and
    (activeTurnOpen implies pinnedTurnEpoch == servingEpoch) and
    (stagedPending implies (activeTurnOpen and stagedBaseGen == fenceGen))

  val invAll: bool =
    invZeroSilentCrossTierCut and
    invStatefulCowNeverFusedInRegister and
    invMegakernelCodebookCeiling and
    invSufficientStatConservesInfo and
    invAntiPreemptNoSmContention and
    invRewardHackingUlpAndLnZBlocked and
    invRewardHackingTtftAndVsyncBlocked and
    invMarlinDonorRequiresCutAndGrant and
    invDisjointMConeNoCausalOverlap and
    invEpochCasAndQuiescentCoherency
}
