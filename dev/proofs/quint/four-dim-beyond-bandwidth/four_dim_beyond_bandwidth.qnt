// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal Temporal State-Machine Specification for Kontinuum RFC-0005 (01.05):
// Four-Dimensional High-Dimensional Inference Leap & Gap-Free Red-Blue Closures
// (`dev/proofs/quint/four-dim-beyond-bandwidth/four_dim_beyond_bandwidth.qnt`).
//
// Verifies 10 end-to-end safety invariants (`invAll`) across all 4 dimensions:
//   1. `invSuper32FloorAndTieGuardZeroUlp`             — Dim I-A: directed affine + |O| floor + quarter-ULP + tie guard
//   2. `invIdempotentQuotientStateTranscriptCoherence` — Dim I-B: N(y_d)=y_d idempotent canonical draft + Byzantine hash parity
//   3. `invMegakernelOccupancyLockedNoWatchdogSpin`    — Dim II-A: launched TGs <= 19 * K_resident, zero unresident spin
//   4. `invRegisterEnvelopeAndSramZeroSpill`           — Dim II-B: Metal <= 56 regs/thread & <= 32 KiB SRAM (or PTX setmaxnreg)
//   5. `invAgxCoherentDeviceFenceAndTicketedEpochNoAba` — Dim II-C: MSL 3.1 coherent(device) + release/acquire + ticketed epoch
//   6. `invPhaseSplitMimoZeroExtraKvAndWeightDram`     — Dim III: 8x8 dark-slot phase-split masking (0 alien KV, 0 off-spine MoE)
//   7. `invOrderedSpineEGraphPreservesIeeeZeroUlp`     — Dim IV-B: non-associative FP32 reduction spine & exact FMA congruence
//   8. `invByzantineTraceCartridgePrivacyAndLocalZeroUlp` — Dim IV-A: <= 256 B k-anonymous cartridge + local 0-ULP verify gate
//   9. `invQuiescentPsoCalibrationZeroMidTurnTears`    — Turn-quiescent E-Graph/PSO hot swap with zero mid-turn tears
//  10. `invVsyncMicroquantumHeadroomPreserved`         — 120 Hz FrameQuantumBank <= 1500 us slice & >= 4333 us UI headroom

module four_dim_beyond_bandwidth {

  type AnnihilationDecision = {
    blockSkipped: bool,
    directedAffineBoundUsed: bool,
    runningAbsNumeratorMilli: int,
    runningFloorMinMilli: int,
    remCumulativeContribNano: int,
    quarterUlpBudgetNano: int,
    fp16TieMarginOk: bool
  }

  type QuotientCommit = {
    syscallMode: str,
    draftToken: int,
    targetGreedyToken: int,
    normalizerOfDraft: int,
    normalizerOfTarget: int,
    klMilliNats: int,
    deltaKlLimitMilli: int,
    kvStateToken: int,
    transcriptCommittedToken: int,
    byzantineHashDivergence: int
  }

  type MegakernelWave = {
    gpuCores: int,
    kResidentPerCore: int,
    launchedThreadgroups: int,
    unresidentBarrierSpin: bool,
    supportsDynamicSetMaxNreg: bool,
    maxRegsPerThread: int,
    stageSramBytes: int,
    coherentDeviceBuffer: bool,
    releaseAcquireDeviceFence: bool,
    stepEpoch: int,
    depsPerStage: int,
    depsDone: int,
    stageTicket: int,
    prevStageTicket: int,
    staleL1Reads: int,
    abaRingAliases: int,
    megakernelSliceUs: int,
    uiHeadroomUs: int
  }

  type MimoSchedule = {
    operatorPhase: str,
    primaryRows: int,
    sameParentTreeWyRows: int,
    dirtyKvScrubBlocks: int,
    alienSessionDenseRows: int,
    alienSessionKvRowsActive: int,
    offSpineExpertCount: int
  }

  type EGraphRewrite = {
    reassociatedFp32Reduction: bool,
    unguardedFmaContraction: bool,
    shadowCbmcUlpDiff: int,
    partitionedStageCount: int
  }

  type TraceCartridge = {
    admitted: bool,
    payloadBytes: int,
    rawPromptTokensLeaked: int,
    kAnonymitySupport: int,
    localTargetVerifyPassed: bool
  }

  pure val METAL_GPU_CORES: int = 19
  pure val MAX_METAL_REGS_PER_THREAD: int = 56
  pure val MAX_STAGE_SRAM_BYTES: int = 32768
  pure val SIMDGROUP_MMA_ROWS: int = 8
  pure val MAX_CARTRIDGE_BYTES: int = 256
  pure val MIN_K_ANONYMITY: int = 8
  pure val MAX_VSYNC_SLICE_US: int = 1500
  pure val MIN_UI_HEADROOM_US: int = 4333

  var servingEpoch: int
  var prevServingEpoch: int
  var activeTurnOpen: bool
  var pinnedTurnEpoch: int
  var stagedPsoPending: bool
  var midTurnTears: int

  var lastAdmitted: bool
  var lastRejectReason: str

  var admittedAnnihilation: AnnihilationDecision
  var admittedQuotient: QuotientCommit
  var admittedMegakernel: MegakernelWave
  var admittedMimo: MimoSchedule
  var admittedEGraph: EGraphRewrite
  var admittedCartridge: TraceCartridge

  pure def annihilationGateOk(a: AnnihilationDecision): bool = {
    if (not(a.blockSkipped))
      true
    else
      a.directedAffineBoundUsed and
      a.runningFloorMinMilli > 0 and
      a.runningAbsNumeratorMilli >= a.runningFloorMinMilli and
      a.remCumulativeContribNano <= a.quarterUlpBudgetNano and
      a.fp16TieMarginOk
  }

  pure def quotientGateOk(q: QuotientCommit): bool = {
    if (q.syscallMode == "Strict-Bit-0-ULP")
      q.draftToken == q.targetGreedyToken and
      q.kvStateToken == q.targetGreedyToken and
      q.transcriptCommittedToken == q.targetGreedyToken and
      q.byzantineHashDivergence == 0
    else if (q.syscallMode == "Canonical-Quotient-0-ULP")
      q.draftToken == q.normalizerOfDraft and
      q.normalizerOfDraft == q.normalizerOfTarget and
      q.klMilliNats <= q.deltaKlLimitMilli and
      q.kvStateToken == q.normalizerOfTarget and
      q.transcriptCommittedToken == q.normalizerOfTarget and
      q.byzantineHashDivergence == 0
    else
      false
  }

  pure def megakernelGateOk(m: MegakernelWave): bool = {
    val occupancyOk =
      m.gpuCores == METAL_GPU_CORES and
      m.kResidentPerCore >= 1 and
      m.launchedThreadgroups > 0 and
      m.launchedThreadgroups <= m.gpuCores * m.kResidentPerCore and
      not(m.unresidentBarrierSpin)
    val regEnvelopeOk =
      m.stageSramBytes <= MAX_STAGE_SRAM_BYTES and
      (m.supportsDynamicSetMaxNreg or m.maxRegsPerThread <= MAX_METAL_REGS_PER_THREAD)
    val coherencyOk =
      m.coherentDeviceBuffer and
      m.releaseAcquireDeviceFence and
      m.depsPerStage >= 1 and
      m.depsDone >= 0 and
      m.depsDone <= m.depsPerStage and
      m.stageTicket == m.stepEpoch * m.depsPerStage + m.depsDone and
      m.stageTicket >= m.prevStageTicket and
      m.staleL1Reads == 0 and
      m.abaRingAliases == 0
    val vsyncOk =
      m.megakernelSliceUs <= MAX_VSYNC_SLICE_US and
      m.uiHeadroomUs >= MIN_UI_HEADROOM_US
    occupancyOk and regEnvelopeOk and coherencyOk and vsyncOk
  }

  pure def mimoGateOk(ms: MimoSchedule): bool = {
    val totalRows =
      ms.primaryRows + ms.sameParentTreeWyRows + ms.dirtyKvScrubBlocks +
      ms.alienSessionDenseRows + ms.alienSessionKvRowsActive
    val capacityOk =
      ms.primaryRows >= 1 and
      ms.sameParentTreeWyRows >= 0 and
      ms.dirtyKvScrubBlocks >= 0 and
      ms.dirtyKvScrubBlocks <= 1 and
      ms.alienSessionDenseRows >= 0 and
      ms.alienSessionKvRowsActive >= 0 and
      totalRows <= SIMDGROUP_MMA_ROWS
    val phaseMaskOk =
      if (ms.operatorPhase == "DenseProjection")
        ms.alienSessionKvRowsActive == 0 and ms.offSpineExpertCount == 0
      else if (ms.operatorPhase == "AttentionOrGdn")
        ms.alienSessionDenseRows == 0 and
        ms.alienSessionKvRowsActive == 0 and
        ms.offSpineExpertCount == 0
      else if (ms.operatorPhase == "RoutedMoE")
        ms.alienSessionKvRowsActive == 0 and
        ms.offSpineExpertCount == 0
      else
        false
    capacityOk and phaseMaskOk
  }

  pure def egraphGateOk(eg: EGraphRewrite): bool = {
    not(eg.reassociatedFp32Reduction) and
    not(eg.unguardedFmaContraction) and
    eg.shadowCbmcUlpDiff == 0 and
    eg.partitionedStageCount >= 1 and
    eg.partitionedStageCount <= 3
  }

  pure def cartridgeGateOk(tc: TraceCartridge): bool = {
    if (not(tc.admitted))
      true
    else
      tc.payloadBytes > 0 and
      tc.payloadBytes <= MAX_CARTRIDGE_BYTES and
      tc.rawPromptTokensLeaked == 0 and
      tc.kAnonymitySupport >= MIN_K_ANONYMITY and
      tc.localTargetVerifyPassed
  }

  pure val cleanAnnihilation: AnnihilationDecision = {
    blockSkipped: true,
    directedAffineBoundUsed: true,
    runningAbsNumeratorMilli: 1250,
    runningFloorMinMilli: 64,
    remCumulativeContribNano: 12,
    quarterUlpBudgetNano: 186,
    fp16TieMarginOk: true
  }

  pure val cleanQuotient: QuotientCommit = {
    syscallMode: "Canonical-Quotient-0-ULP",
    draftToken: 42,
    targetGreedyToken: 1042,
    normalizerOfDraft: 42,
    normalizerOfTarget: 42,
    klMilliNats: 18,
    deltaKlLimitMilli: 50,
    kvStateToken: 42,
    transcriptCommittedToken: 42,
    byzantineHashDivergence: 0
  }

  pure val cleanMegakernel: MegakernelWave = {
    gpuCores: 19,
    kResidentPerCore: 2,
    launchedThreadgroups: 38,
    unresidentBarrierSpin: false,
    supportsDynamicSetMaxNreg: false,
    maxRegsPerThread: 52,
    stageSramBytes: 24576,
    coherentDeviceBuffer: true,
    releaseAcquireDeviceFence: true,
    stepEpoch: 1,
    depsPerStage: 64,
    depsDone: 64,
    stageTicket: 128,
    prevStageTicket: 64,
    staleL1Reads: 0,
    abaRingAliases: 0,
    megakernelSliceUs: 1280,
    uiHeadroomUs: 4800
  }

  pure val cleanMimo: MimoSchedule = {
    operatorPhase: "DenseProjection",
    primaryRows: 2,
    sameParentTreeWyRows: 3,
    dirtyKvScrubBlocks: 1,
    alienSessionDenseRows: 2,
    alienSessionKvRowsActive: 0,
    offSpineExpertCount: 0
  }

  pure val cleanEGraph: EGraphRewrite = {
    reassociatedFp32Reduction: false,
    unguardedFmaContraction: false,
    shadowCbmcUlpDiff: 0,
    partitionedStageCount: 2
  }

  pure val cleanCartridge: TraceCartridge = {
    admitted: true,
    payloadBytes: 192,
    rawPromptTokensLeaked: 0,
    kAnonymitySupport: 16,
    localTargetVerifyPassed: true
  }

  action init = all {
    servingEpoch' = 1,
    prevServingEpoch' = 0,
    activeTurnOpen' = false,
    pinnedTurnEpoch' = 1,
    stagedPsoPending' = false,
    midTurnTears' = 0,
    lastAdmitted' = true,
    lastRejectReason' = "none",
    admittedAnnihilation' = cleanAnnihilation,
    admittedQuotient' = cleanQuotient,
    admittedMegakernel' = cleanMegakernel,
    admittedMimo' = cleanMimo,
    admittedEGraph' = cleanEGraph,
    admittedCartridge' = cleanCartridge
  }

  action openServingTurn = all {
    not(activeTurnOpen),
    activeTurnOpen' = true,
    pinnedTurnEpoch' = servingEpoch,
    servingEpoch' = servingEpoch,
    prevServingEpoch' = prevServingEpoch,
    stagedPsoPending' = stagedPsoPending,
    midTurnTears' = midTurnTears,
    lastAdmitted' = lastAdmitted,
    lastRejectReason' = lastRejectReason,
    admittedAnnihilation' = admittedAnnihilation,
    admittedQuotient' = admittedQuotient,
    admittedMegakernel' = admittedMegakernel,
    admittedMimo' = admittedMimo,
    admittedEGraph' = admittedEGraph,
    admittedCartridge' = admittedCartridge
  }

  action closeServingTurn = all {
    activeTurnOpen,
    activeTurnOpen' = false,
    if (stagedPsoPending) all {
      prevServingEpoch' = servingEpoch,
      servingEpoch' = servingEpoch + 1,
      pinnedTurnEpoch' = servingEpoch + 1,
      stagedPsoPending' = false
    } else all {
      prevServingEpoch' = prevServingEpoch,
      servingEpoch' = servingEpoch,
      pinnedTurnEpoch' = servingEpoch,
      stagedPsoPending' = false
    },
    midTurnTears' = midTurnTears,
    lastAdmitted' = lastAdmitted,
    lastRejectReason' = lastRejectReason,
    admittedAnnihilation' = admittedAnnihilation,
    admittedQuotient' = admittedQuotient,
    admittedMegakernel' = admittedMegakernel,
    admittedMimo' = admittedMimo,
    admittedEGraph' = admittedEGraph,
    admittedCartridge' = admittedCartridge
  }

  action submitFourDimWave(
      a: AnnihilationDecision,
      q: QuotientCommit,
      m: MegakernelWave,
      ms: MimoSchedule,
      eg: EGraphRewrite,
      tc: TraceCartridge): bool = {
    val aOk = annihilationGateOk(a)
    val qOk = quotientGateOk(q)
    val mOk = megakernelGateOk(m)
    val msOk = mimoGateOk(ms)
    val egOk = egraphGateOk(eg)
    val tcOk = cartridgeGateOk(tc)
    if (not(aOk and qOk and mOk and msOk and egOk and tcOk)) all {
      lastAdmitted' = false,
      lastRejectReason' =
        if (not(aOk)) "ieee754-annihilation-floor-or-tie-rejected"
        else if (not(qOk)) "quotient-idempotence-or-byzantine-rejected"
        else if (not(mOk)) "megakernel-occupancy-regs-or-agx-fence-rejected"
        else if (not(msOk)) "mimo-alien-kv-or-off-spine-expert-rejected"
        else if (not(egOk)) "egraph-ieee754-spine-reassociation-rejected"
        else "trace-cartridge-privacy-or-verify-rejected",
      servingEpoch' = servingEpoch,
      prevServingEpoch' = prevServingEpoch,
      activeTurnOpen' = activeTurnOpen,
      pinnedTurnEpoch' = pinnedTurnEpoch,
      stagedPsoPending' = stagedPsoPending,
      midTurnTears' = midTurnTears,
      admittedAnnihilation' = admittedAnnihilation,
      admittedQuotient' = admittedQuotient,
      admittedMegakernel' = admittedMegakernel,
      admittedMimo' = admittedMimo,
      admittedEGraph' = admittedEGraph,
      admittedCartridge' = admittedCartridge
    } else if (activeTurnOpen) all {
      lastAdmitted' = true,
      lastRejectReason' = "admitted-wave-pso-staged-quiescent",
      stagedPsoPending' = true,
      servingEpoch' = servingEpoch,
      prevServingEpoch' = prevServingEpoch,
      activeTurnOpen' = activeTurnOpen,
      pinnedTurnEpoch' = pinnedTurnEpoch,
      midTurnTears' = midTurnTears,
      admittedAnnihilation' = a,
      admittedQuotient' = q,
      admittedMegakernel' = m,
      admittedMimo' = ms,
      admittedEGraph' = eg,
      admittedCartridge' = tc
    } else all {
      lastAdmitted' = true,
      lastRejectReason' = "committed-four-dim-epoch",
      prevServingEpoch' = servingEpoch,
      servingEpoch' = servingEpoch + 1,
      activeTurnOpen' = false,
      pinnedTurnEpoch' = servingEpoch + 1,
      stagedPsoPending' = false,
      midTurnTears' = midTurnTears,
      admittedAnnihilation' = a,
      admittedQuotient' = q,
      admittedMegakernel' = m,
      admittedMimo' = ms,
      admittedEGraph' = eg,
      admittedCartridge' = tc
    }
  }

  action step = any {
    if (not(activeTurnOpen)) openServingTurn else closeServingTurn,
    submitFourDimWave(
      cleanAnnihilation,
      cleanQuotient,
      {
        ...cleanMegakernel,
        stepEpoch: admittedMegakernel.stepEpoch + 1,
        prevStageTicket: admittedMegakernel.stageTicket,
        stageTicket: (admittedMegakernel.stepEpoch + 1) * 64 + 64
      },
      {
        ...cleanMimo,
        operatorPhase: "AttentionOrGdn",
        alienSessionDenseRows: 0,
        sameParentTreeWyRows: 5
      },
      cleanEGraph,
      cleanCartridge
    ),
    submitFourDimWave(
      cleanAnnihilation,
      {
        ...cleanQuotient,
        syscallMode: "Strict-Bit-0-ULP",
        draftToken: 77,
        targetGreedyToken: 77,
        kvStateToken: 77,
        transcriptCommittedToken: 77
      },
      {
        ...cleanMegakernel,
        stepEpoch: admittedMegakernel.stepEpoch + 1,
        prevStageTicket: admittedMegakernel.stageTicket,
        stageTicket: (admittedMegakernel.stepEpoch + 1) * 64 + 64
      },
      {
        ...cleanMimo,
        operatorPhase: "RoutedMoE",
        primaryRows: 3,
        sameParentTreeWyRows: 3,
        dirtyKvScrubBlocks: 0,
        alienSessionDenseRows: 2,
        offSpineExpertCount: 0
      },
      cleanEGraph,
      cleanCartridge
    ),
    submitFourDimWave(
      { ...cleanAnnihilation, runningAbsNumeratorMilli: 0 },
      cleanQuotient,
      cleanMegakernel,
      cleanMimo,
      cleanEGraph,
      cleanCartridge
    ),
    submitFourDimWave(
      cleanAnnihilation,
      { ...cleanQuotient, draftToken: 999, normalizerOfDraft: 42 },
      cleanMegakernel,
      cleanMimo,
      cleanEGraph,
      cleanCartridge
    ),
    submitFourDimWave(
      cleanAnnihilation,
      cleanQuotient,
      { ...cleanMegakernel, launchedThreadgroups: 64, unresidentBarrierSpin: true },
      cleanMimo,
      cleanEGraph,
      cleanCartridge
    ),
    submitFourDimWave(
      cleanAnnihilation,
      cleanQuotient,
      cleanMegakernel,
      { ...cleanMimo, operatorPhase: "AttentionOrGdn", alienSessionKvRowsActive: 3 },
      cleanEGraph,
      cleanCartridge
    ),
    submitFourDimWave(
      cleanAnnihilation,
      cleanQuotient,
      cleanMegakernel,
      cleanMimo,
      { ...cleanEGraph, reassociatedFp32Reduction: true, shadowCbmcUlpDiff: 2 },
      cleanCartridge
    )
  }

  val invSuper32FloorAndTieGuardZeroUlp: bool =
    admittedAnnihilation.blockSkipped implies (
      admittedAnnihilation.directedAffineBoundUsed and
      admittedAnnihilation.runningFloorMinMilli > 0 and
      admittedAnnihilation.runningAbsNumeratorMilli >= admittedAnnihilation.runningFloorMinMilli and
      admittedAnnihilation.remCumulativeContribNano <= admittedAnnihilation.quarterUlpBudgetNano and
      admittedAnnihilation.fp16TieMarginOk
    )

  val invIdempotentQuotientStateTranscriptCoherence: bool =
    admittedQuotient.byzantineHashDivergence == 0 and
    admittedQuotient.kvStateToken == admittedQuotient.transcriptCommittedToken and
    (if (admittedQuotient.syscallMode == "Strict-Bit-0-ULP")
      (admittedQuotient.draftToken == admittedQuotient.targetGreedyToken and
       admittedQuotient.transcriptCommittedToken == admittedQuotient.targetGreedyToken)
    else
      (admittedQuotient.syscallMode == "Canonical-Quotient-0-ULP" and
       admittedQuotient.draftToken == admittedQuotient.normalizerOfDraft and
       admittedQuotient.normalizerOfDraft == admittedQuotient.normalizerOfTarget and
       admittedQuotient.klMilliNats <= admittedQuotient.deltaKlLimitMilli and
       admittedQuotient.transcriptCommittedToken == admittedQuotient.normalizerOfTarget))

  val invMegakernelOccupancyLockedNoWatchdogSpin: bool =
    admittedMegakernel.gpuCores == METAL_GPU_CORES and
    admittedMegakernel.launchedThreadgroups > 0 and
    admittedMegakernel.launchedThreadgroups <= admittedMegakernel.gpuCores * admittedMegakernel.kResidentPerCore and
    not(admittedMegakernel.unresidentBarrierSpin)

  val invRegisterEnvelopeAndSramZeroSpill: bool =
    admittedMegakernel.stageSramBytes <= MAX_STAGE_SRAM_BYTES and
    (admittedMegakernel.supportsDynamicSetMaxNreg or
     admittedMegakernel.maxRegsPerThread <= MAX_METAL_REGS_PER_THREAD)

  val invAgxCoherentDeviceFenceAndTicketedEpochNoAba: bool =
    admittedMegakernel.coherentDeviceBuffer and
    admittedMegakernel.releaseAcquireDeviceFence and
    admittedMegakernel.stageTicket ==
      admittedMegakernel.stepEpoch * admittedMegakernel.depsPerStage + admittedMegakernel.depsDone and
    admittedMegakernel.stageTicket >= admittedMegakernel.prevStageTicket and
    admittedMegakernel.staleL1Reads == 0 and
    admittedMegakernel.abaRingAliases == 0

  val invPhaseSplitMimoZeroExtraKvAndWeightDram: bool =
    (admittedMimo.primaryRows + admittedMimo.sameParentTreeWyRows +
     admittedMimo.dirtyKvScrubBlocks + admittedMimo.alienSessionDenseRows +
     admittedMimo.alienSessionKvRowsActive <= SIMDGROUP_MMA_ROWS) and
    admittedMimo.dirtyKvScrubBlocks <= 1 and
    admittedMimo.alienSessionKvRowsActive == 0 and
    admittedMimo.offSpineExpertCount == 0 and
    ((admittedMimo.operatorPhase == "AttentionOrGdn") implies (admittedMimo.alienSessionDenseRows == 0))

  val invOrderedSpineEGraphPreservesIeeeZeroUlp: bool =
    not(admittedEGraph.reassociatedFp32Reduction) and
    not(admittedEGraph.unguardedFmaContraction) and
    admittedEGraph.shadowCbmcUlpDiff == 0

  val invByzantineTraceCartridgePrivacyAndLocalZeroUlp: bool =
    admittedCartridge.admitted implies (
      admittedCartridge.payloadBytes <= MAX_CARTRIDGE_BYTES and
      admittedCartridge.rawPromptTokensLeaked == 0 and
      admittedCartridge.kAnonymitySupport >= MIN_K_ANONYMITY and
      admittedCartridge.localTargetVerifyPassed
    )

  val invQuiescentPsoCalibrationZeroMidTurnTears: bool =
    midTurnTears == 0 and
    servingEpoch > prevServingEpoch and
    (activeTurnOpen implies pinnedTurnEpoch == servingEpoch) and
    (stagedPsoPending implies activeTurnOpen)

  val invVsyncMicroquantumHeadroomPreserved: bool =
    admittedMegakernel.megakernelSliceUs <= MAX_VSYNC_SLICE_US and
    admittedMegakernel.uiHeadroomUs >= MIN_UI_HEADROOM_US

  val invAll: bool =
    invSuper32FloorAndTieGuardZeroUlp and
    invIdempotentQuotientStateTranscriptCoherence and
    invMegakernelOccupancyLockedNoWatchdogSpin and
    invRegisterEnvelopeAndSramZeroSpill and
    invAgxCoherentDeviceFenceAndTicketedEpochNoAba and
    invPhaseSplitMimoZeroExtraKvAndWeightDram and
    invOrderedSpineEGraphPreservesIeeeZeroUlp and
    invByzantineTraceCartridgePrivacyAndLocalZeroUlp and
    invQuiescentPsoCalibrationZeroMidTurnTears and
    invVsyncMicroquantumHeadroomPreserved
}
