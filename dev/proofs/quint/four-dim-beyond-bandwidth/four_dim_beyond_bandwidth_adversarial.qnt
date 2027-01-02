// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// 12-Trace Adversarial Red-Blue Falsification Suite for RFC-0005 (01.05)
// `four_dim_beyond_bandwidth` (`four_dim_beyond_bandwidth_adversarial.qnt`):
//   - Trace 1: Full 4-Dim positive lifecycle (Dense -> Attention/GDN -> RoutedMoE -> Quiescent PSO Commit)
//   - Trace 2: All 5 Naive-Conjecture Gaps rejected fail-closed by Blue-Team gates
//   - Traces 3..12: 10 targeted fault-injection mutants proving EVERY ONE of the 10
//                   invariants in `invAll` catches its targeted breach.

module four_dim_beyond_bandwidth_adversarial {
  import four_dim_beyond_bandwidth.* from "./four_dim_beyond_bandwidth"

  // 1. Positive E2E Lifecycle: Multi-Phase 4-Dim Wave + Mid-Turn Quiescent PSO Promotion
  run happyPathFourDimLeapAndQuiescentPsoPromotionTest =
    init
      .then(openServingTurn)
      .then(submitFourDimWave(
        cleanAnnihilation,
        cleanQuotient,
        {
          ...cleanMegakernel,
          stepEpoch: 2,
          prevStageTicket: 128,
          stageTicket: 192
        },
        {
          ...cleanMimo,
          operatorPhase: "AttentionOrGdn",
          primaryRows: 2,
          sameParentTreeWyRows: 5,
          dirtyKvScrubBlocks: 1,
          alienSessionDenseRows: 0,
          alienSessionKvRowsActive: 0
        },
        cleanEGraph,
        cleanCartridge
      ))
      .expect(invAll and lastAdmitted and stagedPsoPending and servingEpoch == 1)
      .then(closeServingTurn)
      .expect(invAll and not(stagedPsoPending) and servingEpoch == 2 and midTurnTears == 0)

  // 2. Positive Defense Trace: All 5 Naive-Conjecture Gaps Rejected Fail-Closed
  run fiveNaiveGapsRejectedFailClosedByBlueTeamTest =
    init
      // Gap 1A: e^{-18} cancellation |O| == 0 skip attempt
      .then(submitFourDimWave(
        { ...cleanAnnihilation, runningAbsNumeratorMilli: 0 },
        cleanQuotient, cleanMegakernel, cleanMimo, cleanEGraph, cleanCartridge
      ))
      .expect(invAll and not(lastAdmitted) and lastRejectReason == "ieee754-annihilation-floor-or-tie-rejected")
      // Gap 1B: Non-idempotent raw draft token N(y_d) != y_d
      .then(submitFourDimWave(
        cleanAnnihilation,
        { ...cleanQuotient, draftToken: 999, normalizerOfDraft: 42 },
        cleanMegakernel, cleanMimo, cleanEGraph, cleanCartridge
      ))
      .expect(invAll and not(lastAdmitted) and lastRejectReason == "quotient-idempotence-or-byzantine-rejected")
      // Gap 2: Oversubscribed Metal threadgroups spinning on unresident barrier
      .then(submitFourDimWave(
        cleanAnnihilation, cleanQuotient,
        { ...cleanMegakernel, launchedThreadgroups: 64, unresidentBarrierSpin: true },
        cleanMimo, cleanEGraph, cleanCartridge
      ))
      .expect(invAll and not(lastAdmitted) and lastRejectReason == "megakernel-occupancy-regs-or-agx-fence-rejected")
      // Gap 3: Alien-session KV packed into Attention/GDN dark rows
      .then(submitFourDimWave(
        cleanAnnihilation, cleanQuotient, cleanMegakernel,
        { ...cleanMimo, operatorPhase: "AttentionOrGdn", alienSessionKvRowsActive: 3 },
        cleanEGraph, cleanCartridge
      ))
      .expect(invAll and not(lastAdmitted) and lastRejectReason == "mimo-alien-kv-or-off-spine-expert-rejected")
      // Gap 4: Associative FP32 reduction rewrite in POO E-Graph
      .then(submitFourDimWave(
        cleanAnnihilation, cleanQuotient, cleanMegakernel, cleanMimo,
        { ...cleanEGraph, reassociatedFp32Reduction: true, shadowCbmcUlpDiff: 2 },
        cleanCartridge
      ))
      .expect(invAll and not(lastAdmitted) and lastRejectReason == "egraph-ieee754-spine-reassociation-rejected")

  // 3. Mutant 1 (Gap 1A): Near-zero |O| cancellation or FP16 midpoint tie skipped -> `invSuper32FloorAndTieGuardZeroUlp`
  run mutantGap1ACancellationAndMidpointTieLeakCaughtTest =
    init
      .then(all {
        admittedAnnihilation' = { ...cleanAnnihilation, runningAbsNumeratorMilli: 0, fp16TieMarginOk: false },
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch,
        activeTurnOpen' = activeTurnOpen, pinnedTurnEpoch' = pinnedTurnEpoch,
        stagedPsoPending' = stagedPsoPending, midTurnTears' = midTurnTears,
        lastAdmitted' = true, lastRejectReason' = "bypass",
        admittedQuotient' = admittedQuotient, admittedMegakernel' = admittedMegakernel,
        admittedMimo' = admittedMimo, admittedEGraph' = admittedEGraph, admittedCartridge' = admittedCartridge
      })
      .expect(not(invSuper32FloorAndTieGuardZeroUlp) and not(invAll))

  // 4. Mutant 2 (Gap 1B): Non-idempotent raw draft KV state vs canonical transcript -> `invIdempotentQuotientStateTranscriptCoherence`
  run mutantGap1BNonIdempotentQuotientStateTranscriptSplitCaughtTest =
    init
      .then(all {
        admittedQuotient' = { ...cleanQuotient, draftToken: 701, kvStateToken: 701, transcriptCommittedToken: 42 },
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch,
        activeTurnOpen' = activeTurnOpen, pinnedTurnEpoch' = pinnedTurnEpoch,
        stagedPsoPending' = stagedPsoPending, midTurnTears' = midTurnTears,
        lastAdmitted' = true, lastRejectReason' = "bypass",
        admittedAnnihilation' = admittedAnnihilation, admittedMegakernel' = admittedMegakernel,
        admittedMimo' = admittedMimo, admittedEGraph' = admittedEGraph, admittedCartridge' = admittedCartridge
      })
      .expect(not(invIdempotentQuotientStateTranscriptCoherence) and not(invAll))

  // 5. Mutant 3 (Gap 2A): Metal Watchdog > 19*K_resident spin deadlock -> `invMegakernelOccupancyLockedNoWatchdogSpin`
  run mutantGap2AMetalWatchdogOversubscribedSpinCaughtTest =
    init
      .then(all {
        admittedMegakernel' = { ...cleanMegakernel, launchedThreadgroups: 76, unresidentBarrierSpin: true },
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch,
        activeTurnOpen' = activeTurnOpen, pinnedTurnEpoch' = pinnedTurnEpoch,
        stagedPsoPending' = stagedPsoPending, midTurnTears' = midTurnTears,
        lastAdmitted' = true, lastRejectReason' = "bypass",
        admittedAnnihilation' = admittedAnnihilation, admittedQuotient' = admittedQuotient,
        admittedMimo' = admittedMimo, admittedEGraph' = admittedEGraph, admittedCartridge' = admittedCartridge
      })
      .expect(not(invMegakernelOccupancyLockedNoWatchdogSpin) and not(invAll))

  // 6. Mutant 4 (Gap 2B): Monolithic Metal switch > 56 regs/thread spill -> `invRegisterEnvelopeAndSramZeroSpill`
  run mutantGap2BMegakernelRegisterSpillOverflowCaughtTest =
    init
      .then(all {
        admittedMegakernel' = { ...cleanMegakernel, supportsDynamicSetMaxNreg: false, maxRegsPerThread: 92 },
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch,
        activeTurnOpen' = activeTurnOpen, pinnedTurnEpoch' = pinnedTurnEpoch,
        stagedPsoPending' = stagedPsoPending, midTurnTears' = midTurnTears,
        lastAdmitted' = true, lastRejectReason' = "bypass",
        admittedAnnihilation' = admittedAnnihilation, admittedQuotient' = admittedQuotient,
        admittedMimo' = admittedMimo, admittedEGraph' = admittedEGraph, admittedCartridge' = admittedCartridge
      })
      .expect(not(invRegisterEnvelopeAndSramZeroSpill) and not(invAll))

  // 7. Mutant 5 (Gap 2C): Missing AGX coherent(device) fence & modulo ring ABA -> `invAgxCoherentDeviceFenceAndTicketedEpochNoAba`
  run mutantGap2CAgxWeakMemoryStaleL1AndTicketAbaCaughtTest =
    init
      .then(all {
        admittedMegakernel' = { ...cleanMegakernel, coherentDeviceBuffer: false, staleL1Reads: 1, abaRingAliases: 1 },
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch,
        activeTurnOpen' = activeTurnOpen, pinnedTurnEpoch' = pinnedTurnEpoch,
        stagedPsoPending' = stagedPsoPending, midTurnTears' = midTurnTears,
        lastAdmitted' = true, lastRejectReason' = "bypass",
        admittedAnnihilation' = admittedAnnihilation, admittedQuotient' = admittedQuotient,
        admittedMimo' = admittedMimo, admittedEGraph' = admittedEGraph, admittedCartridge' = admittedCartridge
      })
      .expect(not(invAgxCoherentDeviceFenceAndTicketedEpochNoAba) and not(invAll))

  // 8. Mutant 6 (Gap 3): Alien-session KV thrash or off-spine MoE expert -> `invPhaseSplitMimoZeroExtraKvAndWeightDram`
  run mutantGap3MimoAlienKvAndOffSpineExpertBlowupCaughtTest =
    init
      .then(all {
        admittedMimo' = { ...cleanMimo, operatorPhase: "RoutedMoE", alienSessionKvRowsActive: 2, offSpineExpertCount: 1 },
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch,
        activeTurnOpen' = activeTurnOpen, pinnedTurnEpoch' = pinnedTurnEpoch,
        stagedPsoPending' = stagedPsoPending, midTurnTears' = midTurnTears,
        lastAdmitted' = true, lastRejectReason' = "bypass",
        admittedAnnihilation' = admittedAnnihilation, admittedQuotient' = admittedQuotient,
        admittedMegakernel' = admittedMegakernel, admittedEGraph' = admittedEGraph, admittedCartridge' = admittedCartridge
      })
      .expect(not(invPhaseSplitMimoZeroExtraKvAndWeightDram) and not(invAll))

  // 9. Mutant 7 (Gap 4B): E-Graph associative FP32 or FMA drift -> `invOrderedSpineEGraphPreservesIeeeZeroUlp`
  run mutantGap4BEGraphAssociativeFp32AndFmaDriftCaughtTest =
    init
      .then(all {
        admittedEGraph' = { ...cleanEGraph, unguardedFmaContraction: true, shadowCbmcUlpDiff: 1 },
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch,
        activeTurnOpen' = activeTurnOpen, pinnedTurnEpoch' = pinnedTurnEpoch,
        stagedPsoPending' = stagedPsoPending, midTurnTears' = midTurnTears,
        lastAdmitted' = true, lastRejectReason' = "bypass",
        admittedAnnihilation' = admittedAnnihilation, admittedQuotient' = admittedQuotient,
        admittedMegakernel' = admittedMegakernel, admittedMimo' = admittedMimo, admittedCartridge' = admittedCartridge
      })
      .expect(not(invOrderedSpineEGraphPreservesIeeeZeroUlp) and not(invAll))

  // 10. Mutant 8 (Gap 4A): Oversized / prompt-leaking / unverified Trace-JIT cartridge -> `invByzantineTraceCartridgePrivacyAndLocalZeroUlp`
  run mutantGap4AByzantineTraceCartridgePromptLeakOrPoisonCaughtTest =
    init
      .then(all {
        admittedCartridge' = { ...cleanCartridge, payloadBytes: 512, rawPromptTokensLeaked: 3, localTargetVerifyPassed: false },
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch,
        activeTurnOpen' = activeTurnOpen, pinnedTurnEpoch' = pinnedTurnEpoch,
        stagedPsoPending' = stagedPsoPending, midTurnTears' = midTurnTears,
        lastAdmitted' = true, lastRejectReason' = "bypass",
        admittedAnnihilation' = admittedAnnihilation, admittedQuotient' = admittedQuotient,
        admittedMegakernel' = admittedMegakernel, admittedMimo' = admittedMimo, admittedEGraph' = admittedEGraph
      })
      .expect(not(invByzantineTraceCartridgePrivacyAndLocalZeroUlp) and not(invAll))

  // 11. Mutant 9: Mid-turn hot PSO overwrite tearing active turn -> `invQuiescentPsoCalibrationZeroMidTurnTears`
  run mutantMidTurnPsoHotSwapTearCaughtTest =
    init
      .then(openServingTurn)
      .then(all {
        servingEpoch' = 2,
        pinnedTurnEpoch' = 1,
        midTurnTears' = 1,
        prevServingEpoch' = prevServingEpoch,
        activeTurnOpen' = activeTurnOpen,
        stagedPsoPending' = stagedPsoPending,
        lastAdmitted' = true, lastRejectReason' = "bypass",
        admittedAnnihilation' = admittedAnnihilation, admittedQuotient' = admittedQuotient,
        admittedMegakernel' = admittedMegakernel, admittedMimo' = admittedMimo,
        admittedEGraph' = admittedEGraph, admittedCartridge' = admittedCartridge
      })
      .expect(not(invQuiescentPsoCalibrationZeroMidTurnTears) and not(invAll))

  // 12. Mutant 10: 120Hz VSync slice overrun starving UI compositor -> `invVsyncMicroquantumHeadroomPreserved`
  run mutantVsyncMicroquantumOverrunCaughtTest =
    init
      .then(all {
        admittedMegakernel' = { ...cleanMegakernel, megakernelSliceUs: 3200, uiHeadroomUs: 2900 },
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch,
        activeTurnOpen' = activeTurnOpen, pinnedTurnEpoch' = pinnedTurnEpoch,
        stagedPsoPending' = stagedPsoPending, midTurnTears' = midTurnTears,
        lastAdmitted' = true, lastRejectReason' = "bypass",
        admittedAnnihilation' = admittedAnnihilation, admittedQuotient' = admittedQuotient,
        admittedMimo' = admittedMimo, admittedEGraph' = admittedEGraph, admittedCartridge' = admittedCartridge
      })
      .expect(not(invVsyncMicroquantumHeadroomPreserved) and not(invAll))
}
