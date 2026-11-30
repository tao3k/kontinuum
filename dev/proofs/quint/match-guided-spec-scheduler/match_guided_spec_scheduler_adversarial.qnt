// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Fault-Injection Suite for Quint Spec #13 (7 Negative-Control Mutants + 1 Clean Trace).

module match_guided_spec_scheduler_adversarial {
  import match_guided_spec_scheduler.* from "./match_guided_spec_scheduler"

  // Mutant 1: Blindly assigns w=4 to a zero-match prose request -> caught by invZeroWasteOnZeroMatch.
  action buggyZeroMatchWastesGpuRows(r: int): bool = all {
    reqActive.get(r),
    stagedAvail.get(r) == 0,
    reqActive' = reqActive, reqLineage' = reqLineage, reqUrgent' = reqUrgent,
    reqBaseSlab' = reqBaseSlab, reqScratchSlab' = reqScratchSlab,
    stagedAvail' = stagedAvail, stagedMlen' = stagedMlen, stagedSrcLin' = stagedSrcLin,
    assignedW' = assignedW.set(r, 4),
    waveInFlight' = true, waveTotalRows' = 5, waveHasUrgent' = false,
    prefill0UlpSafe' = prefill0UlpSafe, slabRef' = slabRef,
  }

  // Mutant 2: Over-drafts w=15 on a noisy shallow mlen=2 bigram -> caught by invMatchConfidenceCapped.
  action buggyShallowBigramOverdraft(r: int): bool = all {
    reqActive.get(r),
    stagedMlen.get(r) == 2,
    stagedAvail.get(r) == 15,
    reqActive' = reqActive, reqLineage' = reqLineage, reqUrgent' = reqUrgent,
    reqBaseSlab' = reqBaseSlab, reqScratchSlab' = reqScratchSlab,
    stagedAvail' = stagedAvail, stagedMlen' = stagedMlen, stagedSrcLin' = stagedSrcLin,
    assignedW' = assignedW.set(r, 15),
    waveInFlight' = true, waveTotalRows' = 16, waveHasUrgent' = false,
    prefill0UlpSafe' = prefill0UlpSafe, slabRef' = slabRef,
  }

  // Mutant 3: Packs wave beyond WAVE_BUDGET -> caught by invWaveBudgetBounded.
  action buggyExceedWaveRowBudget = all {
    reqActive' = reqActive, reqLineage' = reqLineage, reqUrgent' = reqUrgent,
    reqBaseSlab' = reqBaseSlab, reqScratchSlab' = reqScratchSlab,
    stagedAvail' = stagedAvail, stagedMlen' = stagedMlen, stagedSrcLin' = stagedSrcLin,
    assignedW' = assignedW,
    waveInFlight' = true, waveTotalRows' = 72, waveHasUrgent' = false,
    prefill0UlpSafe' = prefill0UlpSafe, slabRef' = slabRef,
  }

  // Mutant 4: Expands wave containing SLA-urgent request past B_RIDGE -> caught by invSlaRooflineProtected.
  action buggySlaBlindExpansion(r: int): bool = all {
    reqActive.get(r),
    reqUrgent.get(r),
    reqActive' = reqActive, reqLineage' = reqLineage, reqUrgent' = reqUrgent,
    reqBaseSlab' = reqBaseSlab, reqScratchSlab' = reqScratchSlab,
    stagedAvail' = stagedAvail, stagedMlen' = stagedMlen, stagedSrcLin' = stagedSrcLin,
    assignedW' = assignedW,
    waveInFlight' = true, waveTotalRows' = 24, waveHasUrgent' = true,
    prefill0UlpSafe' = prefill0UlpSafe, slabRef' = slabRef,
  }

  // Mutant 5: Pre-stages draft from Tenant 2 into Tenant 1 -> caught by invPreStageTenantIsolated.
  action buggyCrossTenantPreStage(r: int): bool = all {
    reqActive.get(r),
    reqLineage.get(r) == 1,
    reqActive' = reqActive, reqLineage' = reqLineage, reqUrgent' = reqUrgent,
    reqBaseSlab' = reqBaseSlab, reqScratchSlab' = reqScratchSlab,
    stagedAvail' = stagedAvail.set(r, 6), stagedMlen' = stagedMlen.set(r, 5),
    stagedSrcLin' = stagedSrcLin.set(r, 2),
    assignedW' = assignedW, waveInFlight' = waveInFlight, waveTotalRows' = waveTotalRows,
    waveHasUrgent' = waveHasUrgent, prefill0UlpSafe' = prefill0UlpSafe, slabRef' = slabRef,
  }

  // Mutant 6: Dispatches uncertified non-0-ULP prefill kernel -> caught by invPrefill0UlpOptimal.
  action buggyPrefillUnsafeFusedDispatch = all {
    reqActive' = reqActive, reqLineage' = reqLineage, reqUrgent' = reqUrgent,
    reqBaseSlab' = reqBaseSlab, reqScratchSlab' = reqScratchSlab,
    stagedAvail' = stagedAvail, stagedMlen' = stagedMlen, stagedSrcLin' = stagedSrcLin,
    assignedW' = assignedW, waveInFlight' = waveInFlight, waveTotalRows' = waveTotalRows,
    waveHasUrgent' = waveHasUrgent, prefill0UlpSafe' = false, slabRef' = slabRef,
  }

  // Mutant 7: Retires wave while leaking COW scratch tail slab refcount -> caught by invExactSlabConservation.
  action buggyStagedForkLeak = all {
    waveInFlight,
    reqActive' = reqActive, reqLineage' = reqLineage, reqUrgent' = reqUrgent,
    reqBaseSlab' = reqBaseSlab, reqScratchSlab' = REQS.mapBy(_ => 0),
    stagedAvail' = REQS.mapBy(_ => 0), stagedMlen' = REQS.mapBy(_ => 0),
    stagedSrcLin' = REQS.mapBy(_ => 0), assignedW' = REQS.mapBy(_ => 0),
    waveInFlight' = false, waveTotalRows' = 0, waveHasUrgent' = false,
    prefill0UlpSafe' = prefill0UlpSafe,
    slabRef' = slabRef, // BUG: fails to decrement scratch slab refcount!
  }

  run cleanMatchGuidedTraceTest =
    init
      .then(admitReq(1, 1, false, 1))
      .then(admitReq(2, 1, true, 2))
      .then(stageProposal(1, 15, 6, true))
      .then(stageProposal(2, 0, 0, false))
      .then(launchWave(1, 15, 3))
      .expect(invAll and assignedW.get(1) == 14 and assignedW.get(2) == 0 and waveTotalRows == 16)
      .then(retireWave)
      .then(dispatchPrefill0Ulp(64))
      .then(finishReq(1))
      .then(finishReq(2))
      .expect(invAll and invZeroLeakWhenDrained)

  run mutant1ZeroMatchWasteTest =
    init
      .then(admitReq(1, 1, false, 1))
      .then(stageProposal(1, 0, 0, false))
      .then(buggyZeroMatchWastesGpuRows(1))
      .expect(not(invZeroWasteOnZeroMatch))

  run mutant2ShallowBigramOverdraftTest =
    init
      .then(admitReq(1, 1, false, 1))
      .then(stageProposal(1, 15, 2, true))
      .then(buggyShallowBigramOverdraft(1))
      .expect(not(invMatchConfidenceCapped))

  run mutant3ExceedBudgetTest =
    init
      .then(admitReq(1, 1, false, 1))
      .then(buggyExceedWaveRowBudget)
      .expect(not(invWaveBudgetBounded))

  run mutant4SlaBlindExpansionTest =
    init
      .then(admitReq(1, 1, true, 1))
      .then(buggySlaBlindExpansion(1))
      .expect(not(invSlaRooflineProtected))

  run mutant5CrossTenantPreStageTest =
    init
      .then(admitReq(1, 1, false, 1))
      .then(buggyCrossTenantPreStage(1))
      .expect(not(invPreStageTenantIsolated))

  run mutant6UnsafePrefillTest =
    init
      .then(buggyPrefillUnsafeFusedDispatch)
      .expect(not(invPrefill0UlpOptimal))

  run mutant7StagedForkLeakTest =
    init
      .then(admitReq(1, 1, false, 1))
      .then(stageProposal(1, 15, 6, true))
      .then(launchWave(1, 12, 3))
      .then(buggyStagedForkLeak)
      .expect(not(invExactSlabConservation))
}
