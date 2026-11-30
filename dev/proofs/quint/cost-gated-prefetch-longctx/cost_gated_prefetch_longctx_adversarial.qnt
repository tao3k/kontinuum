// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Adversarial fault-injection negative-control suite for Quint Spec #19
// (`cost_gated_prefetch_longctx.qnt`). Proves 1 clean multi-regime trace
// (streaming victim protection + fast batch bypass + 12K heavy overlap + zero-leak
// drain) AND 7 independent single-fault mutants each breaking a distinct invariant.

module cost_gated_prefetch_longctx_adversarial {
  import cost_gated_prefetch_longctx.* from "./cost_gated_prefetch_longctx"

  // Mutant 1: Synchronous restore while an active streaming SSE victim is running.
  action buggySyncRestoreStallsStreamingVictim(s: int): bool = all {
    s.in(SESS),
    sessTier.get(s) == "dram",
    hasStreamingVictim(activeStreaming),
    estCopyMs(sessSlabs.get(s), copyRateEwma) >= VICTIM_COPY_FLOOR,
    hbmLive + sessSlabs.get(s) <= HBM_CAP,
    sessTier' = sessTier.set(s, "hbm"),
    hbmLive' = hbmLive + sessSlabs.get(s),
    dramLive' = dramLive - sessSlabs.get(s),
    victimSyncStalls' = victimSyncStalls + 1,
    sessSlabs' = sessSlabs,
    sessPfState' = sessPfState,
    sessReserved' = sessReserved,
    activeGpu' = activeGpu.union(Set(s)),
    activeStreaming' = activeStreaming,
    copyRateEwma' = copyRateEwma,
    wastefulBatchDefers' = wastefulBatchDefers,
    heavySyncStalls' = heavySyncStalls,
    idleGpuDefers' = idleGpuDefers,
    costDeferVictimCount' = costDeferVictimCount,
    costDeferHeavyCount' = costDeferHeavyCount,
    costBypassFastCount' = costBypassFastCount,
  }

  // Mutant 2: Blind 1-wave defer on fast non-streaming batch copy (Phase N unified-memory regression!).
  action buggyBlindDeferFastBatchCopy(s: int): bool = all {
    s.in(SESS),
    sessTier.get(s) == "dram",
    sessPfState.get(s) == "idle",
    activeGpu.size() > 0,
    not(hasStreamingVictim(activeStreaming)),
    2 * estCopyMs(sessSlabs.get(s), copyRateEwma) < ACTIVE_WAVE_MS,
    hbmLive + sessSlabs.get(s) <= HBM_CAP,
    sessPfState' = sessPfState.set(s, "copying"),
    sessReserved' = sessReserved.set(s, sessSlabs.get(s)),
    hbmLive' = hbmLive + sessSlabs.get(s),
    wastefulBatchDefers' = wastefulBatchDefers + 1,
    sessTier' = sessTier,
    sessSlabs' = sessSlabs,
    activeGpu' = activeGpu,
    activeStreaming' = activeStreaming,
    copyRateEwma' = copyRateEwma,
    dramLive' = dramLive,
    victimSyncStalls' = victimSyncStalls,
    heavySyncStalls' = heavySyncStalls,
    idleGpuDefers' = idleGpuDefers,
    costDeferVictimCount' = costDeferVictimCount,
    costDeferHeavyCount' = costDeferHeavyCount,
    costBypassFastCount' = costBypassFastCount,
  }

  // Mutant 3: Synchronous restore of a heavy 12K session (2*T_copy >= T_wave) while GPU is active.
  action buggySyncRestoreHeavyLongCtx(s: int): bool = all {
    s.in(SESS),
    sessTier.get(s) == "dram",
    activeGpu.size() > 0,
    2 * estCopyMs(sessSlabs.get(s), copyRateEwma) >= ACTIVE_WAVE_MS,
    hbmLive + sessSlabs.get(s) <= HBM_CAP,
    sessTier' = sessTier.set(s, "hbm"),
    hbmLive' = hbmLive + sessSlabs.get(s),
    dramLive' = dramLive - sessSlabs.get(s),
    heavySyncStalls' = heavySyncStalls + 1,
    sessSlabs' = sessSlabs,
    sessPfState' = sessPfState,
    sessReserved' = sessReserved,
    activeGpu' = activeGpu.union(Set(s)),
    activeStreaming' = activeStreaming,
    copyRateEwma' = copyRateEwma,
    victimSyncStalls' = victimSyncStalls,
    wastefulBatchDefers' = wastefulBatchDefers,
    idleGpuDefers' = idleGpuDefers,
    costDeferVictimCount' = costDeferVictimCount,
    costDeferHeavyCount' = costDeferHeavyCount,
    costBypassFastCount' = costBypassFastCount,
  }

  // Mutant 4: Unclamped outlier copy-rate update breaks [COPY_RATE_MIN, COPY_RATE_MAX].
  action buggyUnclampedCopyRateSpike: bool = all {
    copyRateEwma' = 999,
    sessTier' = sessTier,
    sessSlabs' = sessSlabs,
    sessPfState' = sessPfState,
    sessReserved' = sessReserved,
    activeGpu' = activeGpu,
    activeStreaming' = activeStreaming,
    hbmLive' = hbmLive,
    dramLive' = dramLive,
    victimSyncStalls' = victimSyncStalls,
    wastefulBatchDefers' = wastefulBatchDefers,
    heavySyncStalls' = heavySyncStalls,
    idleGpuDefers' = idleGpuDefers,
    costDeferVictimCount' = costDeferVictimCount,
    costDeferHeavyCount' = costDeferHeavyCount,
    costBypassFastCount' = costBypassFastCount,
  }

  // Mutant 5: Deferring a resuming request even when GPU is completely idle (deadlock bug).
  action buggyDeferWhenGpuIdleDeadlock(s: int): bool = all {
    s.in(SESS),
    sessTier.get(s) == "dram",
    activeGpu.size() == 0,
    idleGpuDefers' = idleGpuDefers + 1,
    sessTier' = sessTier,
    sessSlabs' = sessSlabs,
    sessPfState' = sessPfState,
    sessReserved' = sessReserved,
    activeGpu' = activeGpu,
    activeStreaming' = activeStreaming,
    copyRateEwma' = copyRateEwma,
    hbmLive' = hbmLive,
    dramLive' = dramLive,
    victimSyncStalls' = victimSyncStalls,
    wastefulBatchDefers' = wastefulBatchDefers,
    heavySyncStalls' = heavySyncStalls,
    costDeferVictimCount' = costDeferVictimCount,
    costDeferHeavyCount' = costDeferHeavyCount,
    costBypassFastCount' = costBypassFastCount,
  }

  // Mutant 6: Admitting a 12K session past HBM_CAP without offloading cold sessions first.
  action buggyLongCtxBypassHbmCap(s: int): bool = all {
    s.in(SESS),
    sessTier.get(s) == "none",
    hbmLive + LONG_SLABS > HBM_CAP,
    sessTier' = sessTier.set(s, "hbm"),
    sessSlabs' = sessSlabs.set(s, LONG_SLABS),
    hbmLive' = hbmLive + LONG_SLABS,
    activeGpu' = activeGpu.union(Set(s)),
    activeStreaming' = activeStreaming,
    sessPfState' = sessPfState,
    sessReserved' = sessReserved,
    copyRateEwma' = copyRateEwma,
    dramLive' = dramLive,
    victimSyncStalls' = victimSyncStalls,
    wastefulBatchDefers' = wastefulBatchDefers,
    heavySyncStalls' = heavySyncStalls,
    idleGpuDefers' = idleGpuDefers,
    costDeferVictimCount' = costDeferVictimCount,
    costDeferHeavyCount' = costDeferHeavyCount,
    costBypassFastCount' = costBypassFastCount,
  }

  // Mutant 7: Expiring a DRAM-offloaded 12K session forgets to free dramLive (leak on drain).
  action buggyDrainLeaksLongCtxDram(s: int): bool = all {
    s.in(SESS),
    sessTier.get(s) == "dram",
    not(s.in(activeGpu)),
    sessPfState.get(s) == "idle",
    sessTier' = sessTier.set(s, "none"),
    sessSlabs' = sessSlabs.set(s, 0),
    dramLive' = dramLive,
    sessPfState' = sessPfState,
    sessReserved' = sessReserved,
    activeGpu' = activeGpu,
    activeStreaming' = activeStreaming,
    copyRateEwma' = copyRateEwma,
    hbmLive' = hbmLive,
    victimSyncStalls' = victimSyncStalls,
    wastefulBatchDefers' = wastefulBatchDefers,
    heavySyncStalls' = heavySyncStalls,
    idleGpuDefers' = idleGpuDefers,
    costDeferVictimCount' = costDeferVictimCount,
    costDeferHeavyCount' = costDeferHeavyCount,
    costBypassFastCount' = costBypassFastCount,
  }

  // Clean Test: Exercises ALL 3 O1 regimes (streaming victim defer, fast batch bypass, 12K heavy defer) + zero-leak drain.
  run cleanCostGatedMultiRegimeTest = {
    init
      // 1) Populate short session 1 (4K) & long session 2 (12K), finish & offload both to DRAM
      .then(admitFreshSession(1, SHORT_SLABS, false))
      .then(finishActiveTurn(1))
      .then(offloadColdToDram(1))
      .then(admitFreshSession(2, LONG_SLABS, false))
      .then(finishActiveTurn(2))
      .then(offloadColdToDram(2))
      // 2) Active NON-STREAMING batch session 3 -> short session 1 (2*4 < 15) takes fast bypass!
      .then(admitFreshSession(3, SHORT_SLABS, false))
      .then(resumeDramSessionCostGated(1, false))
      .expect(invAll and costBypassFastCount == 1)
      // 3) Re-offload session 1, now start STREAMING victim 3 -> short session 1 takes victim-protect async defer!
      .then(finishActiveTurn(1))
      .then(offloadColdToDram(1))
      .then(finishActiveTurn(3))
      .then(expireSession(3))
      .then(admitFreshSession(3, SHORT_SLABS, true))
      .then(resumeDramSessionCostGated(1, false))
      .expect(invAll and costDeferVictimCount == 1 and sessPfState.get(1) == "copying")
      .then(completeBgCopy(1, 2))
      .then(resumeDramSessionCostGated(1, false))
      .expect(invAll and sessTier.get(1) == "hbm")
      // 4) Non-streaming active session 1 -> heavy 12K session 2 (2*12=24 >= 15) takes heavy-copy async defer!
      .then(finishActiveTurn(3))
      .then(expireSession(3))
      .then(resumeDramSessionCostGated(2, false))
      .expect(invAll and costDeferHeavyCount == 1 and sessPfState.get(2) == "copying")
      .then(completeBgCopy(2, 2))
      .then(resumeDramSessionCostGated(2, false))
      // 5) Drain all sessions -> exact 0 HBM & 0 DRAM leaks!
      .then(finishActiveTurn(1))
      .then(finishActiveTurn(2))
      .then(expireSession(1))
      .then(expireSession(2))
      .expect(invAll and hbmLive == 0 and dramLive == 0)
  }

  run mutant1SyncStallsVictimTest = {
    init
      .then(admitFreshSession(1, SHORT_SLABS, false))
      .then(finishActiveTurn(1))
      .then(offloadColdToDram(1))
      .then(admitFreshSession(2, SHORT_SLABS, true))
      .then(buggySyncRestoreStallsStreamingVictim(1))
      .expect(not(invStreamingVictimProtected))
  }

  run mutant2BlindDeferFastBatchTest = {
    init
      .then(admitFreshSession(1, SHORT_SLABS, false))
      .then(finishActiveTurn(1))
      .then(offloadColdToDram(1))
      .then(admitFreshSession(2, SHORT_SLABS, false))
      .then(buggyBlindDeferFastBatchCopy(1))
      .expect(not(invNoWastefulBatchDefer))
  }

  run mutant3SyncHeavyLongCtxTest = {
    init
      .then(admitFreshSession(1, LONG_SLABS, false))
      .then(finishActiveTurn(1))
      .then(offloadColdToDram(1))
      .then(admitFreshSession(2, SHORT_SLABS, false))
      .then(buggySyncRestoreHeavyLongCtx(1))
      .expect(not(invHeavyCopyOverlapped))
  }

  run mutant4UnclampedCopyRateTest = {
    init
      .then(buggyUnclampedCopyRateSpike)
      .expect(not(invCopyRateEwmaBounded))
  }

  run mutant5IdleGpuDeferDeadlockTest = {
    init
      .then(admitFreshSession(1, SHORT_SLABS, false))
      .then(finishActiveTurn(1))
      .then(offloadColdToDram(1))
      .then(buggyDeferWhenGpuIdleDeadlock(1))
      .expect(not(invIdleGpuNeverDefers))
  }

  run mutant6LongCtxHbmOverflowTest = {
    init
      .then(admitFreshSession(1, LONG_SLABS, false))
      .then(admitFreshSession(2, LONG_SLABS, false))
      .then(buggyLongCtxBypassHbmCap(3))
      .expect(not(invLongCtxHbmBounded))
  }

  run mutant7DrainLeaksLongCtxDramTest = {
    init
      .then(admitFreshSession(1, LONG_SLABS, false))
      .then(finishActiveTurn(1))
      .then(offloadColdToDram(1))
      .then(buggyDrainLeaksLongCtxDram(1))
      .expect(not(invExactO1DualTierConservation) and not(invZeroLeakOnDrain))
  }
}
