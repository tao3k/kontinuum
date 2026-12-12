// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Fault-Injection & Negative-Control Suite for Quint Spec #18
// (`async_prefetch_envelope_itl.qnt`). Proves 1 clean end-to-end overlapped
// prefetch + ITL self-healing trace satisfies `invAll` and 7 independent
// mutants are each caught by their exact invariant.

module async_prefetch_envelope_itl_adversarial {
  import async_prefetch_envelope_itl.* from "./async_prefetch_envelope_itl"

  // Clean trace: S1 offloads to DRAM -> S2 starts active GPU wave -> S1 reserves
  // disjoint slabs & completes async copy WHILE gpuInflight == 1 -> GPU wave retires
  // with clean obsT1=7 healing B_itl downward -> S1 commits in O(1) -> zero-leak drain!
  run cleanAsyncPrefetchAndSelfHealTraceTest =
    init
      .then(admitCold(1))
      .then(finishAndPin(1))
      .then(offloadToDram(1))
      .then(admitCold(2))
      .then(startGpuWave)
      .then(reserveForAsyncPrefetch(1))
      .then(completeAsyncCopy(1))
      .then(retireGpuWave(7))
      .then(commitAsyncPrefetch(1))
      .then(finishAndPin(2))
      .then(sweepSafe(1))
      .then(sweepSafe(2))
      .expect(invAll and hbmLive == 0 and dramLive == 0 and radixCount == 0
              and prefetchCommits == 1 and t1MinEnvMs < startupT1Ms)

  // Mutant 1: Reserve an HBM slab already owned by an active GPU session!
  action buggyReserveAliasesActiveGpuSlab(s: int): bool = all {
    s.in(SESS),
    sessState.get(s) == "dram_cached",
    gpuActiveSlabs.size() >= 1,
    nondet aliased = oneOf(gpuActiveSlabs)
    all {
      sessState' = sessState.set(s, "prefetching"),
      sessReservedSlabs' = sessReservedSlabs.set(s, Set(aliased)),
      hbmLive' = hbmLive + 1,
      sessHbmSlabs' = sessHbmSlabs,
      sessDramCount' = sessDramCount,
      sessRadixPinned' = sessRadixPinned,
      sessOrigDigest' = sessOrigDigest,
      sessCurDigest' = sessCurDigest,
      dramLive' = dramLive,
      radixCount' = radixCount,
      gpuInflight' = gpuInflight,
      uafDetected' = uafDetected,
      prefetchCommits' = prefetchCommits,
      startupT1Ms' = startupT1Ms,
      t1MinEnvMs' = t1MinEnvMs,
      operatorPinnedBudget' = operatorPinnedBudget,
      pinnedBudgetVal' = pinnedBudgetVal,
      itlBudgetMs' = itlBudgetMs,
    }
  }

  run mutant1_AliasPrefetchSlabWithGpuActiveTest =
    init
      .then(admitCold(1))
      .then(finishAndPin(1))
      .then(offloadToDram(1))
      .then(admitCold(2))
      .then(startGpuWave)
      .then(buggyReserveAliasesActiveGpuSlab(1))
      .expect(not(invDisjointPrefetchAndGpuSlabs))

  // Mutant 2: Sweep destroys DRAM buffer while fan-out copy worker is still `prefetching` (UAF!).
  action buggySweepFreesWhileCopying(s: int): bool = all {
    s.in(SESS),
    sessState.get(s) == "prefetching",
    uafDetected' = true,
    sessState' = sessState.set(s, "none"),
    sessHbmSlabs' = sessHbmSlabs,
    sessReservedSlabs' = sessReservedSlabs.set(s, Set()),
    sessDramCount' = sessDramCount.set(s, 0),
    sessRadixPinned' = sessRadixPinned,
    sessOrigDigest' = sessOrigDigest,
    sessCurDigest' = sessCurDigest,
    hbmLive' = hbmLive - sessReservedSlabs.get(s).size(),
    dramLive' = dramLive - sessDramCount.get(s),
    radixCount' = radixCount,
    gpuInflight' = gpuInflight,
    prefetchCommits' = prefetchCommits,
    startupT1Ms' = startupT1Ms,
    t1MinEnvMs' = t1MinEnvMs,
    operatorPinnedBudget' = operatorPinnedBudget,
    pinnedBudgetVal' = pinnedBudgetVal,
    itlBudgetMs' = itlBudgetMs,
  }

  run mutant2_SweepFreesDramBufferWhileCopyingTest =
    init
      .then(admitCold(1))
      .then(finishAndPin(1))
      .then(offloadToDram(1))
      .then(reserveForAsyncPrefetch(1))
      .then(buggySweepFreesWhileCopying(1))
      .expect(not(invNoPrematureFreeWhileCopying))

  // Mutant 3: Commit async prefetch to HBM without calling `kont_offload_seq_destroy`.
  action buggyCommitLeaksDramBuffer(s: int): bool = all {
    s.in(SESS),
    sessState.get(s) == "prefetch_ready",
    sessState' = sessState.set(s, "hbm_cached"),
    sessHbmSlabs' = sessHbmSlabs.set(s, sessReservedSlabs.get(s)),
    sessReservedSlabs' = sessReservedSlabs.set(s, Set()),
    // BUG: leaves sessDramCount[s] > 0 and dramLive un-decremented!
    sessDramCount' = sessDramCount,
    dramLive' = dramLive,
    sessRadixPinned' = sessRadixPinned.set(s, true),
    radixCount' = radixCount + 1,
    prefetchCommits' = prefetchCommits + 1,
    hbmLive' = hbmLive,
    sessOrigDigest' = sessOrigDigest,
    sessCurDigest' = sessCurDigest,
    gpuInflight' = gpuInflight,
    uafDetected' = uafDetected,
    startupT1Ms' = startupT1Ms,
    t1MinEnvMs' = t1MinEnvMs,
    operatorPinnedBudget' = operatorPinnedBudget,
    pinnedBudgetVal' = pinnedBudgetVal,
    itlBudgetMs' = itlBudgetMs,
  }

  run mutant3_CommitPrefetchLeaksDramBufferTest =
    init
      .then(admitCold(1))
      .then(finishAndPin(1))
      .then(offloadToDram(1))
      .then(reserveForAsyncPrefetch(1))
      .then(completeAsyncCopy(1))
      .then(buggyCommitLeaksDramBuffer(1))
      .expect(not(invExactDualTierAndReservedConservation))

  // Mutant 4: Async copy corrupts KV payload digest in reserved slabs.
  action buggyCopyCorruptsDigest(s: int): bool = all {
    s.in(SESS),
    sessState.get(s) == "prefetching",
    sessState' = sessState.set(s, "prefetch_ready"),
    sessCurDigest' = sessCurDigest.set(s, sessOrigDigest.get(s) + 42),
    sessHbmSlabs' = sessHbmSlabs,
    sessReservedSlabs' = sessReservedSlabs,
    sessDramCount' = sessDramCount,
    sessRadixPinned' = sessRadixPinned,
    sessOrigDigest' = sessOrigDigest,
    hbmLive' = hbmLive,
    dramLive' = dramLive,
    radixCount' = radixCount,
    gpuInflight' = gpuInflight,
    uafDetected' = uafDetected,
    prefetchCommits' = prefetchCommits,
    startupT1Ms' = startupT1Ms,
    t1MinEnvMs' = t1MinEnvMs,
    operatorPinnedBudget' = operatorPinnedBudget,
    pinnedBudgetVal' = pinnedBudgetVal,
    itlBudgetMs' = itlBudgetMs,
  }

  run mutant4_CommitPrefetchCorruptsDigestTest =
    init
      .then(admitCold(1))
      .then(finishAndPin(1))
      .then(offloadToDram(1))
      .then(reserveForAsyncPrefetch(1))
      .then(buggyCopyCorruptsDigest(1))
      .expect(not(invPrefetchCommit0UlpExact))

  // Mutant 5: Online self-healer illegally overwrites an explicit operator-pinned SLA budget.
  action buggySelfHealOverridesOperatorPin: bool = all {
    operatorPinnedBudget,
    // BUG: overwrites pinnedBudgetVal = 90 with 55!
    itlBudgetMs' = 55,
    sessState' = sessState,
    sessHbmSlabs' = sessHbmSlabs,
    sessReservedSlabs' = sessReservedSlabs,
    sessDramCount' = sessDramCount,
    sessRadixPinned' = sessRadixPinned,
    sessOrigDigest' = sessOrigDigest,
    sessCurDigest' = sessCurDigest,
    hbmLive' = hbmLive,
    dramLive' = dramLive,
    radixCount' = radixCount,
    gpuInflight' = gpuInflight,
    uafDetected' = uafDetected,
    prefetchCommits' = prefetchCommits,
    startupT1Ms' = startupT1Ms,
    t1MinEnvMs' = t1MinEnvMs,
    operatorPinnedBudget' = operatorPinnedBudget,
    pinnedBudgetVal' = pinnedBudgetVal,
  }

  run mutant5_SelfHealOverridesOperatorSlaPinTest =
    init
      .then(setOperatorPin(true))
      .then(buggySelfHealOverridesOperatorPin)
      .expect(not(invOperatorPinnedBudgetImmutable))

  // Mutant 6: Noisy runtime spike pushes `t1MinEnvMs` upward past `startupT1Ms`.
  action buggyNoisySpikeInflatesEnvelope: bool = all {
    t1MinEnvMs' = startupT1Ms + 15,
    itlBudgetMs' = itlBudgetMs,
    sessState' = sessState,
    sessHbmSlabs' = sessHbmSlabs,
    sessReservedSlabs' = sessReservedSlabs,
    sessDramCount' = sessDramCount,
    sessRadixPinned' = sessRadixPinned,
    sessOrigDigest' = sessOrigDigest,
    sessCurDigest' = sessCurDigest,
    hbmLive' = hbmLive,
    dramLive' = dramLive,
    radixCount' = radixCount,
    gpuInflight' = gpuInflight,
    uafDetected' = uafDetected,
    prefetchCommits' = prefetchCommits,
    startupT1Ms' = startupT1Ms,
    operatorPinnedBudget' = operatorPinnedBudget,
    pinnedBudgetVal' = pinnedBudgetVal,
  }

  run mutant6_NoisySpikeInflatesMinEnvelopeTest =
    init
      .then(buggyNoisySpikeInflatesEnvelope)
      .expect(not(invItlBudgetBoundsAndMonotoneHeal))

  // Mutant 7: Zero/truncated sample poisons `t1MinEnvMs` to 0.
  action buggyZeroSamplePoisonsEnvelope: bool = all {
    t1MinEnvMs' = 0,
    itlBudgetMs' = ITL_LO,
    sessState' = sessState,
    sessHbmSlabs' = sessHbmSlabs,
    sessReservedSlabs' = sessReservedSlabs,
    sessDramCount' = sessDramCount,
    sessRadixPinned' = sessRadixPinned,
    sessOrigDigest' = sessOrigDigest,
    sessCurDigest' = sessCurDigest,
    hbmLive' = hbmLive,
    dramLive' = dramLive,
    radixCount' = radixCount,
    gpuInflight' = gpuInflight,
    uafDetected' = uafDetected,
    prefetchCommits' = prefetchCommits,
    startupT1Ms' = startupT1Ms,
    operatorPinnedBudget' = operatorPinnedBudget,
    pinnedBudgetVal' = pinnedBudgetVal,
  }

  run mutant7_ZeroSamplePoisonsMinEnvelopeTest =
    init
      .then(buggyZeroSamplePoisonsEnvelope)
      .expect(not(invCorruptZeroSampleRejected))
}
