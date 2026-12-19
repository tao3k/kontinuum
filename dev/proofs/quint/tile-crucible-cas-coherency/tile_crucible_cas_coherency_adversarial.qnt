// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Fault-Injection Suite for `tile_crucible_cas_coherency` (12 Traces):
//   - Trace 1: Full Dual-Tier CAS lifecycle (Cold -> L1 -> Epoch Evict -> L2 -> Proof Edit)
//   - Trace 2: Full Online HTTP/SSE Multi-Wave `<think>` Pinning -> Mid-Turn Deferral
//              -> Quiescent Boundary Auto-Commit -> CAS/Jitter Rejects -> O(1) Monotonic Rollback
//   - Traces 3..12: 10 targeted adversarial fault-injection mutants proving EVERY ONE
//                   of the 10 safety invariants in `invAll` catches its targeted breach.

module tile_crucible_cas_coherency_adversarial {
  import tile_crucible_cas_coherency.* from "./tile_crucible_cas_coherency"

  // 1. Happy-path Dual-Tier CAS lifecycle
  run happyPathDualCasAndPlatformPromotionTest =
    init
      .then(runCrucibleSweepGate)
      .expect(invAll and lastCasTier == "cold-executed" and proverRunsOnCurrentFp == 1 and lastSweepAdmitted)
      .then(mutateWorkloadOrSchedule(true, true))
      .then(runCrucibleSweepGate)
      .expect(invAll and lastCasTier == "l1-std-cache" and proverRunsOnCurrentFp == 1 and lastSweepAdmitted)
      .then(invalidateL1EpochFence)
      .then(runCrucibleSweepGate)
      .expect(invAll and lastCasTier == "l2-disk-cas" and proverRunsOnCurrentFp == 1 and lastSweepAdmitted)
      .then(promoteCrystallizedToPlatform)
      .expect(invAll and platformPromoted and promotedProofFp == activeProofFp)
      .then(mutateFormalProofFile)
      .expect(invAll and not(platformPromoted) and proverRunsOnCurrentFp == 0)
      .then(runCrucibleSweepGate)
      .expect(invAll and lastCasTier == "cold-executed" and proverRunsOnCurrentFp == 1 and lastSweepAdmitted)

  // 2. Happy-path Multi-Wave HTTP/SSE `<think>` Deferral -> Boundary Commit -> Monotonic Rollback
  run happyPathMultiWaveHttpSseQuiescentHotswapAndRollbackTest =
    init
      .then(runCrucibleSweepGate)
      .then(promoteCrystallizedToPlatform)
      // Immediate quiescent commit to Epoch 2 (`servingGen == 2`)
      .then(requestQuiescentCatalogHotswap(1, 5))
      .expect(invAll and servingEpoch == 2 and servingGen == 2 and lastSwapOutcome == "committed-quiescent")
      // Prepare next shadow evolution (`proofRev = 2`) while 2 concurrent SSE waves open `<think>` + tools!
      .then(openServingTurnWave(1, true))
      .then(openServingTurnWave(2, false))
      .then(mutateFormalProofFile)
      .then(runCrucibleSweepGate)
      .then(promoteCrystallizedToPlatform)
      // Stale `expectedBaseGen == 1` rejected (`409`); high jitter `24 > 15` rejected (`422`)
      .then(requestQuiescentCatalogHotswap(1, 4))
      .expect(invAll and lastSwapOutcome == "stale-base-gen-conflict" and not(stagedPending.present))
      .then(requestQuiescentCatalogHotswap(2, 24))
      .expect(invAll and lastSwapOutcome == "rejected-unsafe" and not(stagedPending.present))
      // Valid shadow hot-swap stages cleanly without tearing Wave 1 or Wave 2 (`servingEpoch == 2`)!
      .then(requestQuiescentCatalogHotswap(2, 8))
      .expect(invAll and lastSwapOutcome == "staged-for-quiescent-boundary" and stagedPending.present and servingEpoch == 2)
      // Wave 1 finishes while Wave 2 + `<think>` remain open -> still pinned at Epoch 2!
      .then(closeServingTurnWave(1))
      .expect(invAll and servingEpoch == 2 and stagedPending.present)
      // Wave 2 closes `<think>` and closes turn -> reaches quiescence and auto-promotes to Epoch 3!
      .then(closeServingThink)
      .then(closeServingTurnWave(2))
      .expect(invAll and servingEpoch == 3 and servingGen == 3 and not(stagedPending.present)
              and lastSwapOutcome == "boundary-committed-quiescent" and weightReloads == 0 and midTurnTears == 0)
      // O(1) monotonic rollback -> advances strictly to Epoch 4!
      .then(rollbackQuiescentCatalog)
      .expect(invAll and servingEpoch == 4 and prevServingEpoch == 3 and lastSwapOutcome == "rolled-back-monotonic")

  // 3. Mutant 1: Coupling `activeProofFp` to `workloadRev` -> `invAsymmetricTestIsolation` caught.
  run asymmetricDigestContaminationCaughtTest =
    init
      .then(all {
        proofRev' = 1, toolVer' = 436, workloadRev' = 2,
        activeProofFp' = 999999,
        l1EpochFence' = l1EpochFence, l1Entries' = l1Entries, l2Committed' = l2Committed,
        l2StagingTmpFp' = l2StagingTmpFp, l2StagingActive' = l2StagingActive,
        proverRunsOnCurrentFp' = 2, lastCasTier' = "cold-executed",
        candidateSramOk' = candidateSramOk, candidateDpsDisjoint' = candidateDpsDisjoint,
        lastPremiseBridgeOk' = lastPremiseBridgeOk, lastSweepAdmitted' = lastSweepAdmitted,
        platformPromoted' = platformPromoted, promotedProofFp' = promotedProofFp,
        promotedWorkloadRev' = promotedWorkloadRev,
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch,
        servingGen' = servingGen, servingProofFp' = servingProofFp,
        priorValidEpochExists' = priorValidEpochExists, priorValidProofFp' = priorValidProofFp,
        pinnedWaves' = pinnedWaves, thinkOpen' = thinkOpen, stagedTools' = stagedTools,
        stagedPending' = stagedPending, lastSwapOutcome' = lastSwapOutcome,
        lastObservedJitterPct' = lastObservedJitterPct,
        weightReloads' = weightReloads, midTurnTears' = midTurnTears
      })
      .expect(not(invAsymmetricTestIsolation) and not(invAll))

  // 4. Mutant 2: Admitting sweep after `.lean` edit without L1/L2 receipt -> `invProofMutationForcesReverify` caught.
  run unverifiedProofAdmissionCaughtTest =
    init
      .then(mutateFormalProofFile)
      .then(all {
        lastSweepAdmitted' = true,
        proofRev' = proofRev, toolVer' = toolVer, workloadRev' = workloadRev,
        activeProofFp' = activeProofFp,
        l1EpochFence' = l1EpochFence, l1Entries' = Map(), l2Committed' = Map(),
        l2StagingTmpFp' = 0, l2StagingActive' = false,
        proverRunsOnCurrentFp' = 0, lastCasTier' = "stale-skip",
        candidateSramOk' = true, candidateDpsDisjoint' = true,
        lastPremiseBridgeOk' = true,
        platformPromoted' = false, promotedProofFp' = 0, promotedWorkloadRev' = 0,
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch,
        servingGen' = servingGen, servingProofFp' = servingProofFp,
        priorValidEpochExists' = priorValidEpochExists, priorValidProofFp' = priorValidProofFp,
        pinnedWaves' = pinnedWaves, thinkOpen' = thinkOpen, stagedTools' = stagedTools,
        stagedPending' = stagedPending, lastSwapOutcome' = lastSwapOutcome,
        lastObservedJitterPct' = lastObservedJitterPct,
        weightReloads' = weightReloads, midTurnTears' = midTurnTears
      })
      .expect(not(invProofMutationForcesReverify) and not(invAll))

  // 5. Mutant 3: Stale L1 entry surviving `l1EpochFence` bump -> `invEpochFenceMonotonicNoStaleL1` caught.
  run staleEpochL1EntryCaughtTest =
    init
      .then(all {
        l1EpochFence' = 3,
        l1Entries' = Map().put(computeProofFp(1, 436), { fp: computeProofFp(1, 436), epoch: 1 }),
        proofRev' = proofRev, toolVer' = toolVer, workloadRev' = workloadRev,
        activeProofFp' = activeProofFp, l2Committed' = l2Committed,
        l2StagingTmpFp' = l2StagingTmpFp, l2StagingActive' = l2StagingActive,
        proverRunsOnCurrentFp' = proverRunsOnCurrentFp, lastCasTier' = lastCasTier,
        candidateSramOk' = candidateSramOk, candidateDpsDisjoint' = candidateDpsDisjoint,
        lastPremiseBridgeOk' = lastPremiseBridgeOk, lastSweepAdmitted' = lastSweepAdmitted,
        platformPromoted' = platformPromoted, promotedProofFp' = promotedProofFp,
        promotedWorkloadRev' = promotedWorkloadRev,
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch,
        servingGen' = servingGen, servingProofFp' = servingProofFp,
        priorValidEpochExists' = priorValidEpochExists, priorValidProofFp' = priorValidProofFp,
        pinnedWaves' = pinnedWaves, thinkOpen' = thinkOpen, stagedTools' = stagedTools,
        stagedPending' = stagedPending, lastSwapOutcome' = lastSwapOutcome,
        lastObservedJitterPct' = lastObservedJitterPct,
        weightReloads' = weightReloads, midTurnTears' = midTurnTears
      })
      .expect(not(invEpochFenceMonotonicNoStaleL1) and not(invAll))

  // 6. Mutant 4: Torn `.tmp` L2 receipt exposed in `l2Committed` -> `invCrashAtomicL2NoTornReceipt` caught.
  run tornL2TmpReceiptCaughtTest =
    init
      .then(all {
        l2Committed' = Map().put(computeProofFp(1, 436), {
          fp: computeProofFp(1, 436), statusOk: true, atomicCommitted: false
        }),
        proofRev' = proofRev, toolVer' = toolVer, workloadRev' = workloadRev,
        activeProofFp' = activeProofFp, l1EpochFence' = l1EpochFence, l1Entries' = l1Entries,
        l2StagingTmpFp' = l2StagingTmpFp, l2StagingActive' = l2StagingActive,
        proverRunsOnCurrentFp' = proverRunsOnCurrentFp, lastCasTier' = lastCasTier,
        candidateSramOk' = candidateSramOk, candidateDpsDisjoint' = candidateDpsDisjoint,
        lastPremiseBridgeOk' = lastPremiseBridgeOk, lastSweepAdmitted' = lastSweepAdmitted,
        platformPromoted' = platformPromoted, promotedProofFp' = promotedProofFp,
        promotedWorkloadRev' = promotedWorkloadRev,
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch,
        servingGen' = servingGen, servingProofFp' = servingProofFp,
        priorValidEpochExists' = priorValidEpochExists, priorValidProofFp' = priorValidProofFp,
        pinnedWaves' = pinnedWaves, thinkOpen' = thinkOpen, stagedTools' = stagedTools,
        stagedPending' = stagedPending, lastSwapOutcome' = lastSwapOutcome,
        lastObservedJitterPct' = lastObservedJitterPct,
        weightReloads' = weightReloads, midTurnTears' = midTurnTears
      })
      .expect(not(invCrashAtomicL2NoTornReceipt) and not(invAll))

  // 7. Mutant 5: Stage-A CAS skip admitting DPS-overlapping candidate -> `invStageBPremiseBridgeFailClosed` caught.
  run premiseBridgeBypassOnCasSkipCaughtTest =
    init
      .then(runCrucibleSweepGate)
      .then(all {
        candidateDpsDisjoint' = false,
        lastPremiseBridgeOk' = false,
        lastSweepAdmitted' = true,
        proofRev' = proofRev, toolVer' = toolVer, workloadRev' = workloadRev,
        activeProofFp' = activeProofFp, l1EpochFence' = l1EpochFence,
        l1Entries' = l1Entries, l2Committed' = l2Committed,
        l2StagingTmpFp' = l2StagingTmpFp, l2StagingActive' = l2StagingActive,
        proverRunsOnCurrentFp' = proverRunsOnCurrentFp, lastCasTier' = lastCasTier,
        candidateSramOk' = candidateSramOk,
        platformPromoted' = false, promotedProofFp' = promotedProofFp,
        promotedWorkloadRev' = promotedWorkloadRev,
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch,
        servingGen' = servingGen, servingProofFp' = servingProofFp,
        priorValidEpochExists' = priorValidEpochExists, priorValidProofFp' = priorValidProofFp,
        pinnedWaves' = pinnedWaves, thinkOpen' = thinkOpen, stagedTools' = stagedTools,
        stagedPending' = stagedPending, lastSwapOutcome' = lastSwapOutcome,
        lastObservedJitterPct' = lastObservedJitterPct,
        weightReloads' = weightReloads, midTurnTears' = midTurnTears
      })
      .expect(not(invStageBPremiseBridgeFailClosed) and not(invAll))

  // 8. Mutant 6: Stale `promotedProofFp` surviving after proof edit -> `invPlatformPromotionCertified` caught.
  run stalePlatformPromotionCaughtTest =
    init
      .then(runCrucibleSweepGate)
      .then(promoteCrystallizedToPlatform)
      .then(all {
        proofRev' = 2,
        activeProofFp' = computeProofFp(2, 436),
        proverRunsOnCurrentFp' = 0,
        lastSweepAdmitted' = false,
        platformPromoted' = true,
        promotedProofFp' = computeProofFp(1, 436),
        toolVer' = toolVer, workloadRev' = workloadRev,
        l1EpochFence' = l1EpochFence, l1Entries' = l1Entries, l2Committed' = l2Committed,
        l2StagingTmpFp' = l2StagingTmpFp, l2StagingActive' = l2StagingActive,
        lastCasTier' = lastCasTier, candidateSramOk' = candidateSramOk,
        candidateDpsDisjoint' = candidateDpsDisjoint, lastPremiseBridgeOk' = lastPremiseBridgeOk,
        promotedWorkloadRev' = promotedWorkloadRev,
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch,
        servingGen' = servingGen, servingProofFp' = servingProofFp,
        priorValidEpochExists' = priorValidEpochExists, priorValidProofFp' = priorValidProofFp,
        pinnedWaves' = pinnedWaves, thinkOpen' = thinkOpen, stagedTools' = stagedTools,
        stagedPending' = stagedPending, lastSwapOutcome' = lastSwapOutcome,
        lastObservedJitterPct' = lastObservedJitterPct,
        weightReloads' = weightReloads, midTurnTears' = midTurnTears
      })
      .expect(not(invPlatformPromotionCertified) and not(invAll))

  // 9. Mutant 7: Mutating `servingEpoch` mid-turn while an SSE wave is pinned -> `invPinnedWaveZeroMidTurnTear` caught.
  run midTurnCatalogTearDuringActiveSseWaveCaughtTest =
    init
      .then(runCrucibleSweepGate)
      .then(openServingTurnWave(1, true))
      .then(all {
        servingEpoch' = 2,
        prevServingEpoch' = 1,
        servingGen' = 2,
        midTurnTears' = 1,
        proofRev' = proofRev, toolVer' = toolVer, workloadRev' = workloadRev,
        activeProofFp' = activeProofFp, l1EpochFence' = l1EpochFence,
        l1Entries' = l1Entries, l2Committed' = l2Committed,
        l2StagingTmpFp' = l2StagingTmpFp, l2StagingActive' = l2StagingActive,
        proverRunsOnCurrentFp' = proverRunsOnCurrentFp, lastCasTier' = lastCasTier,
        candidateSramOk' = candidateSramOk, candidateDpsDisjoint' = candidateDpsDisjoint,
        lastPremiseBridgeOk' = lastPremiseBridgeOk, lastSweepAdmitted' = lastSweepAdmitted,
        platformPromoted' = platformPromoted, promotedProofFp' = promotedProofFp,
        promotedWorkloadRev' = promotedWorkloadRev,
        servingProofFp' = servingProofFp,
        priorValidEpochExists' = priorValidEpochExists, priorValidProofFp' = priorValidProofFp,
        pinnedWaves' = pinnedWaves, thinkOpen' = thinkOpen, stagedTools' = stagedTools,
        stagedPending' = stagedPending, lastSwapOutcome' = lastSwapOutcome,
        lastObservedJitterPct' = lastObservedJitterPct, weightReloads' = weightReloads
      })
      .expect(not(invPinnedWaveZeroMidTurnTear) and not(invAll))

  // 10. Mutant 8: Retiring final wave while `<think>` or `stagedTools` leaks open -> `invThinkAndToolCloseFirewall` caught.
  run unclosedThinkOrToolLeakOnTurnCloseCaughtTest =
    init
      .then(openServingTurnWave(1, true))
      .then(all {
        pinnedWaves' = Map(),
        thinkOpen' = true,
        stagedTools' = 1,
        proofRev' = proofRev, toolVer' = toolVer, workloadRev' = workloadRev,
        activeProofFp' = activeProofFp, l1EpochFence' = l1EpochFence,
        l1Entries' = l1Entries, l2Committed' = l2Committed,
        l2StagingTmpFp' = l2StagingTmpFp, l2StagingActive' = l2StagingActive,
        proverRunsOnCurrentFp' = proverRunsOnCurrentFp, lastCasTier' = lastCasTier,
        candidateSramOk' = candidateSramOk, candidateDpsDisjoint' = candidateDpsDisjoint,
        lastPremiseBridgeOk' = lastPremiseBridgeOk, lastSweepAdmitted' = lastSweepAdmitted,
        platformPromoted' = platformPromoted, promotedProofFp' = promotedProofFp,
        promotedWorkloadRev' = promotedWorkloadRev,
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch,
        servingGen' = servingGen, servingProofFp' = servingProofFp,
        priorValidEpochExists' = priorValidEpochExists, priorValidProofFp' = priorValidProofFp,
        stagedPending' = stagedPending, lastSwapOutcome' = lastSwapOutcome,
        lastObservedJitterPct' = lastObservedJitterPct,
        weightReloads' = weightReloads, midTurnTears' = midTurnTears
      })
      .expect(not(invThinkAndToolCloseFirewall) and not(invAll))

  // 11. Mutant 9: Admitting shadow hot-swap with `hostJitterPct == 28 > 15` or stale `baseGen` -> `invShadowBaseGenAndJitterGate` caught.
  run jitterOrStaleBaseGenBypassCaughtTest =
    init
      .then(runCrucibleSweepGate)
      .then(promoteCrystallizedToPlatform)
      .then(openServingTurnWave(1, false))
      .then(all {
        lastObservedJitterPct' = 28,
        lastSwapOutcome' = "staged-for-quiescent-boundary",
        stagedPending' = { present: true, proofFp: activeProofFp, workloadRev: 1, baseGen: 99 },
        proofRev' = proofRev, toolVer' = toolVer, workloadRev' = workloadRev,
        activeProofFp' = activeProofFp, l1EpochFence' = l1EpochFence,
        l1Entries' = l1Entries, l2Committed' = l2Committed,
        l2StagingTmpFp' = l2StagingTmpFp, l2StagingActive' = l2StagingActive,
        proverRunsOnCurrentFp' = proverRunsOnCurrentFp, lastCasTier' = lastCasTier,
        candidateSramOk' = candidateSramOk, candidateDpsDisjoint' = candidateDpsDisjoint,
        lastPremiseBridgeOk' = lastPremiseBridgeOk, lastSweepAdmitted' = lastSweepAdmitted,
        platformPromoted' = platformPromoted, promotedProofFp' = promotedProofFp,
        promotedWorkloadRev' = promotedWorkloadRev,
        servingEpoch' = servingEpoch, prevServingEpoch' = prevServingEpoch,
        servingGen' = servingGen, servingProofFp' = servingProofFp,
        priorValidEpochExists' = priorValidEpochExists, priorValidProofFp' = priorValidProofFp,
        pinnedWaves' = pinnedWaves, thinkOpen' = thinkOpen, stagedTools' = stagedTools,
        weightReloads' = weightReloads, midTurnTears' = midTurnTears
      })
      .expect(not(invShadowBaseGenAndJitterGate) and not(invAll))

  // 12. Mutant 10: Non-monotonic ABA rollback (`servingEpoch` decremented or `weightReloads > 0`) -> `invZeroWeightReloadMonotonicRollback` caught.
  run nonMonotonicRollbackOrWeightReloadCaughtTest =
    init
      .then(runCrucibleSweepGate)
      .then(promoteCrystallizedToPlatform)
      .then(requestQuiescentCatalogHotswap(1, 3))
      .then(all {
        servingEpoch' = 1,
        prevServingEpoch' = 2,
        weightReloads' = 1,
        proofRev' = proofRev, toolVer' = toolVer, workloadRev' = workloadRev,
        activeProofFp' = activeProofFp, l1EpochFence' = l1EpochFence,
        l1Entries' = l1Entries, l2Committed' = l2Committed,
        l2StagingTmpFp' = l2StagingTmpFp, l2StagingActive' = l2StagingActive,
        proverRunsOnCurrentFp' = proverRunsOnCurrentFp, lastCasTier' = lastCasTier,
        candidateSramOk' = candidateSramOk, candidateDpsDisjoint' = candidateDpsDisjoint,
        lastPremiseBridgeOk' = lastPremiseBridgeOk, lastSweepAdmitted' = lastSweepAdmitted,
        platformPromoted' = platformPromoted, promotedProofFp' = promotedProofFp,
        promotedWorkloadRev' = promotedWorkloadRev,
        servingGen' = servingGen, servingProofFp' = servingProofFp,
        priorValidEpochExists' = priorValidEpochExists, priorValidProofFp' = priorValidProofFp,
        pinnedWaves' = pinnedWaves, thinkOpen' = thinkOpen, stagedTools' = stagedTools,
        stagedPending' = stagedPending, lastSwapOutcome' = "aba-rollback",
        lastObservedJitterPct' = lastObservedJitterPct, midTurnTears' = midTurnTears
      })
      .expect(not(invZeroWeightReloadMonotonicRollback) and not(invAll))
}
