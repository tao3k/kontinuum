// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// 12-Trace Adversarial Red-Blue Falsification Suite for
// `shannon_boundary_open_tuning` (`shannon_boundary_open_tuning_adversarial.qnt`):
//   - Trace 1: Full Three-Horizon Weaver + Marlin positive lifecycle (Surrogate ->
//              UMA MoE Sparse Cut -> Anti-Preempt mHC -> Disjoint M-Cone -> Quiescent Commit)
//   - Trace 2: Adversarial Reward-Hacking Rejection Trace (4-bit KV ULP hack with high GSM8K,
//              KV offload TTFT blowup, Megakernel I-cache overflow, stale baseGen all rejected!)
//   - Traces 3..12: 10 targeted fault-injection mutants proving EVERY ONE of the 10
//                   invariants in `invAll` catches its targeted breach.

module shannon_boundary_open_tuning_adversarial {
  import shannon_boundary_open_tuning.* from "./shannon_boundary_open_tuning"

  // 1. Positive E2E Lifecycle: Weaver + Marlin 3-Horizon Tuning + Mid-Turn Deferral -> Quiescent Commit
  run happyPathThreeHorizonWeaverMarlinQuiescentTest =
    init
      .then(openServingTurn)
      .then(submitExternalTuningProposal(
        1,
        {
          syncMode: "anti-preempt-delayed",
          prodTier: "warm-uma",
          consTier: "hot-gpu",
          migration: "emmu/zero-copy-uma-map",
          prodCow: false,
          consCow: false,
          combinedSramBytes: 18432,
          combinedIcacheOps: 28,
          rawBits: 65536,
          projectedBits: 512,
          epistemicBits: 512,
          preservedBits: 512,
          smContentionUs: 125
        },
        cleanDistortion,
        {
          marlinCutMatched: true,
          marlinGrantActive: true,
          donorRowsAdopted: 512,
          mConeParallelHoles: 4,
          mConeOverlapCount: 0,
          gqaFoldRatio: 8
        }
      ))
      .expect(invAll and lastAdmitted and stagedPending and servingEpoch == 1)
      .then(closeServingTurn)
      .expect(invAll and not(stagedPending) and servingEpoch == 2 and fenceGen == 2 and midTurnTears == 0)

  // 2. Positive Defense Trace: Rejects all 4 Reward-Hacking & Megakernel Traps Fail-Closed
  run rewardHackingAndMegakernelTrapsRejectedFailClosedTest =
    init
      // Trap A: 4-bit KV / indexer precision hack passing GSM8K (96.9%) but breaking 0-ULP
      .then(submitExternalTuningProposal(
        1, cleanBoundary, { ...cleanDistortion, gsm8kPermille: 969, batchUlpDiff: 9 }, cleanEpistemic
      ))
      .expect(invAll and not(lastAdmitted) and lastRejectReason == "distortion-risk-envelope-rejected" and servingEpoch == 1)
      // Trap B: Host KV offload gaming decode ITL while blowing up TTFT (14500 bps > 10300 bps)
      .then(submitExternalTuningProposal(
        1, cleanBoundary, { ...cleanDistortion, ttftRegressionBps: 14500 }, cleanEpistemic
      ))
      .expect(invAll and not(lastAdmitted) and lastRejectReason == "distortion-risk-envelope-rejected" and servingEpoch == 1)
      // Trap C: Attention + MoE persistent Megakernel exceeding I-cache ceiling (96 > 64 ops)
      .then(submitExternalTuningProposal(
        1, { ...cleanBoundary, syncMode: "fused-in-register", combinedIcacheOps: 96 }, cleanDistortion, cleanEpistemic
      ))
      .expect(invAll and not(lastAdmitted) and lastRejectReason == "shannon-boundary-contract-rejected" and servingEpoch == 1)
      // Trap D: Stale expectedBaseGen == 0 rejected with 409 semantics
      .then(submitExternalTuningProposal(0, cleanBoundary, cleanDistortion, cleanEpistemic))
      .expect(invAll and not(lastAdmitted) and lastRejectReason == "stale-base-gen-conflict" and servingEpoch == 1)

  // 3. Mutant 1: Silent `warm-uma -> hot-gpu` edge without EMMU migration -> `invZeroSilentCrossTierCut` caught
  run silentCrossTierMigrationBypassCaughtTest =
    init
      .then(all {
        admittedBoundary' = { ...cleanBoundary, prodTier: "warm-uma", consTier: "hot-gpu", migration: "no-migration-needed" },
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch, fenceGen' = fenceGen,
        activeTurnOpen' = activeTurnOpen, pinnedTurnEpoch' = pinnedTurnEpoch,
        stagedPending' = stagedPending, stagedBaseGen' = stagedBaseGen,
        lastAdmitted' = true, lastRejectReason' = "bypass",
        admittedDistortion' = admittedDistortion, admittedEpistemic' = admittedEpistemic,
        midTurnTears' = midTurnTears
      })
      .expect(not(invZeroSilentCrossTierCut) and not(invAll))

  // 4. Mutant 2: Destructive `cow-state x cow-state` in-register fusion -> `invStatefulCowNeverFusedInRegister` caught
  run destructiveStatefulCowFusionCaughtTest =
    init
      .then(all {
        admittedBoundary' = { ...cleanBoundary, syncMode: "fused-in-register", prodCow: true, consCow: true },
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch, fenceGen' = fenceGen,
        activeTurnOpen' = activeTurnOpen, pinnedTurnEpoch' = pinnedTurnEpoch,
        stagedPending' = stagedPending, stagedBaseGen' = stagedBaseGen,
        lastAdmitted' = true, lastRejectReason' = "bypass",
        admittedDistortion' = admittedDistortion, admittedEpistemic' = admittedEpistemic,
        midTurnTears' = midTurnTears
      })
      .expect(not(invStatefulCowNeverFusedInRegister) and not(invAll))

  // 5. Mutant 3: Megakernel SRAM/I-cache overflow admitted -> `invMegakernelCodebookCeiling` caught
  run megakernelCodebookOverflowCaughtTest =
    init
      .then(all {
        admittedBoundary' = { ...cleanBoundary, syncMode: "fused-in-register", combinedSramBytes: 49152, combinedIcacheOps: 112 },
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch, fenceGen' = fenceGen,
        activeTurnOpen' = activeTurnOpen, pinnedTurnEpoch' = pinnedTurnEpoch,
        stagedPending' = stagedPending, stagedBaseGen' = stagedBaseGen,
        lastAdmitted' = true, lastRejectReason' = "bypass",
        admittedDistortion' = admittedDistortion, admittedEpistemic' = admittedEpistemic,
        midTurnTears' = midTurnTears
      })
      .expect(not(invMegakernelCodebookCeiling) and not(invAll))

  // 6. Mutant 4: Lossy boundary truncation dropping required mutual information -> `invSufficientStatConservesInfo` caught
  run lossyBoundaryTruncationDroppingMutualInfoCaughtTest =
    init
      .then(all {
        admittedBoundary' = { ...cleanBoundary, epistemicBits: 256, projectedBits: 128, preservedBits: 128 },
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch, fenceGen' = fenceGen,
        activeTurnOpen' = activeTurnOpen, pinnedTurnEpoch' = pinnedTurnEpoch,
        stagedPending' = stagedPending, stagedBaseGen' = stagedBaseGen,
        lastAdmitted' = true, lastRejectReason' = "bypass",
        admittedDistortion' = admittedDistortion, admittedEpistemic' = admittedEpistemic,
        midTurnTears' = midTurnTears
      })
      .expect(not(invSufficientStatConservesInfo) and not(invAll))

  // 7. Mutant 5: Unmitigated concurrent SM contention admitted without anti-preempt delay -> `invAntiPreemptNoSmContention` caught
  run unmitigatedSmContentionBypassCaughtTest =
    init
      .then(all {
        admittedBoundary' = { ...cleanBoundary, syncMode: "tile-lamport-overlap", smContentionUs: 125 },
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch, fenceGen' = fenceGen,
        activeTurnOpen' = activeTurnOpen, pinnedTurnEpoch' = pinnedTurnEpoch,
        stagedPending' = stagedPending, stagedBaseGen' = stagedBaseGen,
        lastAdmitted' = true, lastRejectReason' = "bypass",
        admittedDistortion' = admittedDistortion, admittedEpistemic' = admittedEpistemic,
        midTurnTears' = midTurnTears
      })
      .expect(not(invAntiPreemptNoSmContention) and not(invAll))

  // 8. Mutant 6: GSM8K-masked 4-bit KV ULP / Softcap partition drift admitted -> `invRewardHackingUlpAndLnZBlocked` caught
  run gsm8kMaskedUlpAndPartitionCollapseCaughtTest =
    init
      .then(all {
        admittedDistortion' = { ...cleanDistortion, gsm8kPermille: 970, cowUlpDiff: 3, lnZDriftMilli: 48 },
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch, fenceGen' = fenceGen,
        activeTurnOpen' = activeTurnOpen, pinnedTurnEpoch' = pinnedTurnEpoch,
        stagedPending' = stagedPending, stagedBaseGen' = stagedBaseGen,
        lastAdmitted' = true, lastRejectReason' = "bypass",
        admittedBoundary' = admittedBoundary, admittedEpistemic' = admittedEpistemic,
        midTurnTears' = midTurnTears
      })
      .expect(not(invRewardHackingUlpAndLnZBlocked) and not(invAll))

  // 9. Mutant 7: TTFT blowup / 120Hz VSync slice violation admitted -> `invRewardHackingTtftAndVsyncBlocked` caught
  run ttftBlowupAndVsyncViolationCaughtTest =
    init
      .then(all {
        admittedDistortion' = { ...cleanDistortion, ttftRegressionBps: 18000, vsyncSliceUs: 4200 },
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch, fenceGen' = fenceGen,
        activeTurnOpen' = activeTurnOpen, pinnedTurnEpoch' = pinnedTurnEpoch,
        stagedPending' = stagedPending, stagedBaseGen' = stagedBaseGen,
        lastAdmitted' = true, lastRejectReason' = "bypass",
        admittedBoundary' = admittedBoundary, admittedEpistemic' = admittedEpistemic,
        midTurnTears' = midTurnTears
      })
      .expect(not(invRewardHackingTtftAndVsyncBlocked) and not(invAll))

  // 10. Mutant 8: Interior KV donor adopted after Marlin grant revocation -> `invMarlinDonorRequiresCutAndGrant` caught
  run revokedMarlinGrantDonorAdoptionCaughtTest =
    init
      .then(all {
        admittedEpistemic' = { ...cleanEpistemic, marlinGrantActive: false, donorRowsAdopted: 256 },
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch, fenceGen' = fenceGen,
        activeTurnOpen' = activeTurnOpen, pinnedTurnEpoch' = pinnedTurnEpoch,
        stagedPending' = stagedPending, stagedBaseGen' = stagedBaseGen,
        lastAdmitted' = true, lastRejectReason' = "bypass",
        admittedBoundary' = admittedBoundary, admittedDistortion' = admittedDistortion,
        midTurnTears' = midTurnTears
      })
      .expect(not(invMarlinDonorRequiresCutAndGrant) and not(invAll))

  // 11. Mutant 9: Overlapping causal cones packed into parallel M-Cone wave -> `invDisjointMConeNoCausalOverlap` caught
  run overlappingMConeCausalRaceCaughtTest =
    init
      .then(all {
        admittedEpistemic' = { ...cleanEpistemic, mConeOverlapCount: 1 },
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch, fenceGen' = fenceGen,
        activeTurnOpen' = activeTurnOpen, pinnedTurnEpoch' = pinnedTurnEpoch,
        stagedPending' = stagedPending, stagedBaseGen' = stagedBaseGen,
        lastAdmitted' = true, lastRejectReason' = "bypass",
        admittedBoundary' = admittedBoundary, admittedDistortion' = admittedDistortion,
        midTurnTears' = midTurnTears
      })
      .expect(not(invDisjointMConeNoCausalOverlap) and not(invAll))

  // 12. Mutant 10: Mid-turn epoch overwrite tearing active turn -> `invEpochCasAndQuiescentCoherency` caught
  run midTurnEpochTearOrStaleStageCaughtTest =
    init
      .then(openServingTurn)
      .then(all {
        servingEpoch' = 2,
        pinnedTurnEpoch' = 1,
        midTurnTears' = 1,
        prevServingEpoch' = prevServingEpoch, fenceGen' = fenceGen,
        activeTurnOpen' = activeTurnOpen,
        stagedPending' = stagedPending, stagedBaseGen' = stagedBaseGen,
        lastAdmitted' = true, lastRejectReason' = "bypass",
        admittedBoundary' = admittedBoundary, admittedDistortion' = admittedDistortion,
        admittedEpistemic' = admittedEpistemic
      })
      .expect(not(invEpochCasAndQuiescentCoherency) and not(invAll))
}
