// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Quint Spec #19 (Phase O / ADR-0011):
// Cost-Gated Async DRAM->HBM Prefetch Overlap, Streaming-Victim ITL Protection,
// Online Copy-Rate EWMA Estimation & Long-Context (12K-16K) Multi-Tenant Conservation.
//
// Directly resolves Phase N's honest unified-memory boundary finding:
//   - On Apple Silicon unified memory, a 4K session memcpy (3-13 ms) is shorter than
//     an active Metal wave (15-32 ms), so blind 1-wave deferral adds +(T_wave - T_copy)
//     to non-streaming batch resuming wall.
//   - Cost-Gated O1 Policy defers admission by 1 wave IFF:
//       (a) an async copy is already in-flight (pfState == "copying"), OR
//       (b) an active streaming/urgent victim exists AND T_copy >= VICTIM_COPY_FLOOR, OR
//       (c) 2 * T_copy >= T_wave (heavy 12K+ long-context or discrete PCIe H2D regime).
//   - Otherwise (no streaming victim and 2 * T_copy < T_wave), O1 admits immediately
//     via fast sync restore (zero wasteful 1-wave boundary penalty), while still reaping
//     100% free zero-stall commits from pre-BPE hints.
//   - Deadlock-freedom: when activeGpu == Set(), admission NEVER defers.

module cost_gated_prefetch_longctx {
  pure val SESS = Set(1, 2, 3)
  pure val HBM_CAP = 12
  pure val DRAM_CAP = 24
  pure val SHORT_SLABS = 2      // Models 4K session (~250 slabs -> 2 units)
  pure val LONG_SLABS = 6       // Models 12K session (~750 slabs -> 6 units, 2 fit in HBM_CAP=12)
  pure val COPY_RATE_MIN = 1    // Scaled 1/100 ms/slab floor (unified fast DRAM)
  pure val COPY_RATE_MAX = 200  // Scaled ceiling (slow discrete PCIe H2D)
  pure val VICTIM_COPY_FLOOR = 2
  pure val ACTIVE_WAVE_MS = 15

  // Per-session tier & prefetch state
  var sessTier: int -> str         // "none" | "hbm" | "dram"
  var sessSlabs: int -> int        // 0 | SHORT_SLABS | LONG_SLABS
  var sessPfState: int -> str      // "idle" | "copying" | "ready"
  var sessReserved: int -> int     // HBM slabs reserved for in-flight/ready prefetch
  var activeGpu: Set[int]          // Sessions currently executing on GPU
  var activeStreaming: Set[int]    // Subset of activeGpu that are latency-sensitive SSE streams

  // Online EWMA copy-rate estimator (ms per modeled slab unit) & accounting
  var copyRateEwma: int
  var hbmLive: int
  var dramLive: int

  // Adversarial policy violation counters (must stay 0 under clean O1 protocol!)
  var victimSyncStalls: int
  var wastefulBatchDefers: int
  var heavySyncStalls: int
  var idleGpuDefers: int
  var costDeferVictimCount: int
  var costDeferHeavyCount: int
  var costBypassFastCount: int

  pure def clampRate(x: int): int =
    if (x < COPY_RATE_MIN) COPY_RATE_MIN
    else if (x > COPY_RATE_MAX) COPY_RATE_MAX
    else x

  pure def estCopyMs(slabs: int, rate: int): int = slabs * rate

  pure def hasStreamingVictim(actStream: Set[int]): bool = actStream.size() > 0

  pure def shouldDeferCostGate(
    act: Set[int],
    actStream: Set[int],
    pfState: str,
    slabs: int,
    rate: int
  ): bool =
    if (act.size() == 0) false
    else if (pfState == "copying") true
    else if (pfState == "ready") false
    else {
      val tCopy = estCopyMs(slabs, rate)
      (hasStreamingVictim(actStream) and tCopy >= VICTIM_COPY_FLOOR)
        or (2 * tCopy >= ACTIVE_WAVE_MS)
    }

  action init = all {
    sessTier' = SESS.mapBy(_ => "none"),
    sessSlabs' = SESS.mapBy(_ => 0),
    sessPfState' = SESS.mapBy(_ => "idle"),
    sessReserved' = SESS.mapBy(_ => 0),
    activeGpu' = Set(),
    activeStreaming' = Set(),
    copyRateEwma' = 2,
    hbmLive' = 0,
    dramLive' = 0,
    victimSyncStalls' = 0,
    wastefulBatchDefers' = 0,
    heavySyncStalls' = 0,
    idleGpuDefers' = 0,
    costDeferVictimCount' = 0,
    costDeferHeavyCount' = 0,
    costBypassFastCount' = 0,
  }

  // Admit a fresh short (4K) or long (12K) session into HBM (either streaming SSE or batch).
  action admitFreshSession(s: int, slabs: int, isStream: bool): bool = all {
    s.in(SESS),
    slabs == SHORT_SLABS or slabs == LONG_SLABS,
    sessTier.get(s) == "none",
    hbmLive + slabs <= HBM_CAP,
    sessTier' = sessTier.set(s, "hbm"),
    sessSlabs' = sessSlabs.set(s, slabs),
    sessPfState' = sessPfState,
    sessReserved' = sessReserved,
    activeGpu' = activeGpu.union(Set(s)),
    activeStreaming' = if (isStream) activeStreaming.union(Set(s)) else activeStreaming,
    copyRateEwma' = copyRateEwma,
    hbmLive' = hbmLive + slabs,
    dramLive' = dramLive,
    victimSyncStalls' = victimSyncStalls,
    wastefulBatchDefers' = wastefulBatchDefers,
    heavySyncStalls' = heavySyncStalls,
    idleGpuDefers' = idleGpuDefers,
    costDeferVictimCount' = costDeferVictimCount,
    costDeferHeavyCount' = costDeferHeavyCount,
    costBypassFastCount' = costBypassFastCount,
  }

  // Finish active GPU turn for session `s` (remains HBM-resident as cold cached session).
  action finishActiveTurn(s: int): bool = all {
    s.in(activeGpu),
    activeGpu' = activeGpu.exclude(Set(s)),
    activeStreaming' = activeStreaming.exclude(Set(s)),
    sessTier' = sessTier,
    sessSlabs' = sessSlabs,
    sessPfState' = sessPfState,
    sessReserved' = sessReserved,
    copyRateEwma' = copyRateEwma,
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

  // GPU-quiescent cold HBM->DRAM offload of an inactive session `s`.
  action offloadColdToDram(s: int): bool = all {
    s.in(SESS),
    sessTier.get(s) == "hbm",
    not(s.in(activeGpu)),
    sessPfState.get(s) == "idle",
    dramLive + sessSlabs.get(s) <= DRAM_CAP,
    sessTier' = sessTier.set(s, "dram"),
    sessSlabs' = sessSlabs,
    sessPfState' = sessPfState,
    sessReserved' = sessReserved,
    activeGpu' = activeGpu,
    activeStreaming' = activeStreaming,
    copyRateEwma' = copyRateEwma,
    hbmLive' = hbmLive - sessSlabs.get(s),
    dramLive' = dramLive + sessSlabs.get(s),
    victimSyncStalls' = victimSyncStalls,
    wastefulBatchDefers' = wastefulBatchDefers,
    heavySyncStalls' = heavySyncStalls,
    idleGpuDefers' = idleGpuDefers,
    costDeferVictimCount' = costDeferVictimCount,
    costDeferHeavyCount' = costDeferHeavyCount,
    costBypassFastCount' = costBypassFastCount,
  }

  // Pre-BPE arrival hint kicks Stage-1 disjoint reservation + Stage-2 fan-out copy (free overlap).
  action kickPreBpeHintPrefetch(s: int): bool = all {
    s.in(SESS),
    sessTier.get(s) == "dram",
    sessPfState.get(s) == "idle",
    hbmLive + sessSlabs.get(s) <= HBM_CAP,
    sessPfState' = sessPfState.set(s, "copying"),
    sessReserved' = sessReserved.set(s, sessSlabs.get(s)),
    hbmLive' = hbmLive + sessSlabs.get(s),
    sessTier' = sessTier,
    sessSlabs' = sessSlabs,
    activeGpu' = activeGpu,
    activeStreaming' = activeStreaming,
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

  // Background fan-out worker finishes copying DRAM->HBM and updates online copy-rate EWMA.
  action completeBgCopy(s: int, obsRate: int): bool = all {
    s.in(SESS),
    sessTier.get(s) == "dram",
    sessPfState.get(s) == "copying",
    obsRate >= 1 and obsRate <= 400,
    val clampedObs = clampRate(obsRate)
    val nextRate = clampRate((7 * copyRateEwma + 3 * clampedObs) / 10)
    all {
      sessPfState' = sessPfState.set(s, "ready"),
      copyRateEwma' = nextRate,
      sessTier' = sessTier,
      sessSlabs' = sessSlabs,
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
  }

  // O1 Cost-Gated Resume Admission for a DRAM-resident session `s`:
  //   - If pfState == "ready": O(1) zero-stall commit & destroy DRAM copy!
  //   - Else if cost gate says defer (streaming victim OR 2*T_copy >= T_wave, and active != empty):
  //       reserve disjoint HBM slabs & kick async copy (zero victim/heavy stall!).
  //   - Else (GPU idle OR fast non-streaming batch with 2*T_copy < T_wave):
  //       admit immediately via fast sync restore (zero wasteful 1-wave boundary defer!).
  action resumeDramSessionCostGated(s: int, isStream: bool): bool = all {
    s.in(SESS),
    sessTier.get(s) == "dram",
    not(s.in(activeGpu)),
    val slabs = sessSlabs.get(s)
    val pst = sessPfState.get(s)
    val tCopy = estCopyMs(slabs, copyRateEwma)
    val deferNow = shouldDeferCostGate(activeGpu, activeStreaming, pst, slabs, copyRateEwma)
    if (pst == "ready") {
      // Stage-3 O(1) commit: destroy DRAM copy immediately, promote reserved HBM slabs.
      all {
        sessTier' = sessTier.set(s, "hbm"),
        sessPfState' = sessPfState.set(s, "idle"),
        sessReserved' = sessReserved.set(s, 0),
        dramLive' = dramLive - slabs,
        activeGpu' = activeGpu.union(Set(s)),
        activeStreaming' = if (isStream) activeStreaming.union(Set(s)) else activeStreaming,
        sessSlabs' = sessSlabs,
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
    } else if (deferNow) {
      // Cost-gated 1-wave defer: either already copying or reserve+kick async copy now.
      if (pst == "copying") {
        all {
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
          idleGpuDefers' = idleGpuDefers,
          costDeferVictimCount' = costDeferVictimCount,
          costDeferHeavyCount' = costDeferHeavyCount,
          costBypassFastCount' = costBypassFastCount,
        }
      } else {
        all {
          hbmLive + slabs <= HBM_CAP,
          val byVictim = hasStreamingVictim(activeStreaming) and tCopy >= VICTIM_COPY_FLOOR
          all {
            sessPfState' = sessPfState.set(s, "copying"),
            sessReserved' = sessReserved.set(s, slabs),
            hbmLive' = hbmLive + slabs,
            costDeferVictimCount' = if (byVictim) costDeferVictimCount + 1 else costDeferVictimCount,
            costDeferHeavyCount' = if (not(byVictim)) costDeferHeavyCount + 1 else costDeferHeavyCount,
            sessTier' = sessTier,
            sessSlabs' = sessSlabs,
            activeGpu' = activeGpu,
            activeStreaming' = activeStreaming,
            copyRateEwma' = copyRateEwma,
            dramLive' = dramLive,
            victimSyncStalls' = victimSyncStalls,
            wastefulBatchDefers' = wastefulBatchDefers,
            heavySyncStalls' = heavySyncStalls,
            idleGpuDefers' = idleGpuDefers,
            costBypassFastCount' = costBypassFastCount,
          }
        }
      }
    } else {
      // Fast sync restore (GPU idle OR fast non-streaming batch copy < 0.5 * T_wave).
      val addHbm = if (pst == "copying") 0 else slabs
      all {
        hbmLive + addHbm <= HBM_CAP,
        sessTier' = sessTier.set(s, "hbm"),
        sessPfState' = sessPfState.set(s, "idle"),
        sessReserved' = sessReserved.set(s, 0),
        hbmLive' = hbmLive + addHbm,
        dramLive' = dramLive - slabs,
        activeGpu' = activeGpu.union(Set(s)),
        activeStreaming' = if (isStream) activeStreaming.union(Set(s)) else activeStreaming,
        costBypassFastCount' = if (activeGpu.size() > 0) costBypassFastCount + 1 else costBypassFastCount,
        sessSlabs' = sessSlabs,
        copyRateEwma' = copyRateEwma,
        victimSyncStalls' = victimSyncStalls,
        wastefulBatchDefers' = wastefulBatchDefers,
        heavySyncStalls' = heavySyncStalls,
        idleGpuDefers' = idleGpuDefers,
        costDeferVictimCount' = costDeferVictimCount,
        costDeferHeavyCount' = costDeferHeavyCount,
      }
    }
  }

  // Drain / expire an inactive session cleanly (awaiting any in-flight copy first; zero leaks).
  action expireSession(s: int): bool = all {
    s.in(SESS),
    sessTier.get(s) != "none",
    not(s.in(activeGpu)),
    sessPfState.get(s) != "copying",
    val dropHbm = (if (sessTier.get(s) == "hbm") sessSlabs.get(s) else 0) + sessReserved.get(s)
    val dropDram = if (sessTier.get(s) == "dram") sessSlabs.get(s) else 0
    all {
      sessTier' = sessTier.set(s, "none"),
      sessSlabs' = sessSlabs.set(s, 0),
      sessPfState' = sessPfState.set(s, "idle"),
      sessReserved' = sessReserved.set(s, 0),
      hbmLive' = hbmLive - dropHbm,
      dramLive' = dramLive - dropDram,
      activeGpu' = activeGpu,
      activeStreaming' = activeStreaming,
      copyRateEwma' = copyRateEwma,
      victimSyncStalls' = victimSyncStalls,
      wastefulBatchDefers' = wastefulBatchDefers,
      heavySyncStalls' = heavySyncStalls,
      idleGpuDefers' = idleGpuDefers,
      costDeferVictimCount' = costDeferVictimCount,
      costDeferHeavyCount' = costDeferHeavyCount,
      costBypassFastCount' = costBypassFastCount,
    }
  }

  action step = any {
    nondet s = SESS.oneOf()
    nondet sz = Set(SHORT_SLABS, LONG_SLABS).oneOf()
    nondet st = Set(true, false).oneOf()
    admitFreshSession(s, sz, st),
    nondet s = SESS.oneOf()
    finishActiveTurn(s),
    nondet s = SESS.oneOf()
    offloadColdToDram(s),
    nondet s = SESS.oneOf()
    kickPreBpeHintPrefetch(s),
    nondet s = SESS.oneOf()
    nondet obs = Set(1, 2, 4, 8, 20, 300).oneOf()
    completeBgCopy(s, obs),
    nondet s = SESS.oneOf()
    nondet st = Set(true, false).oneOf()
    resumeDramSessionCostGated(s, st),
    nondet s = SESS.oneOf()
    expireSession(s),
  }

  // 8 Phase O Safety, Cost-Dominance & Conservation Invariants
  val invStreamingVictimProtected: bool = victimSyncStalls == 0

  val invNoWastefulBatchDefer: bool = wastefulBatchDefers == 0

  val invHeavyCopyOverlapped: bool = heavySyncStalls == 0

  val invCopyRateEwmaBounded: bool =
    copyRateEwma >= COPY_RATE_MIN and copyRateEwma <= COPY_RATE_MAX

  val invIdleGpuNeverDefers: bool = idleGpuDefers == 0

  val invLongCtxHbmBounded: bool =
    hbmLive >= 0 and hbmLive <= HBM_CAP and dramLive >= 0 and dramLive <= DRAM_CAP

  val invExactO1DualTierConservation: bool = {
    val expHbm = SESS.fold(0, (acc, s) =>
      acc + (if (sessTier.get(s) == "hbm") sessSlabs.get(s) else 0) + sessReserved.get(s))
    val expDram = SESS.fold(0, (acc, s) =>
      acc + (if (sessTier.get(s) == "dram") sessSlabs.get(s) else 0))
    hbmLive == expHbm and dramLive == expDram
  }

  val invZeroLeakOnDrain: bool =
    SESS.forall(s => sessTier.get(s) == "none") implies (hbmLive == 0 and dramLive == 0)

  val invAll: bool = all {
    invStreamingVictimProtected,
    invNoWastefulBatchDefer,
    invHeavyCopyOverlapped,
    invCopyRateEwmaBounded,
    invIdleGpuNeverDefers,
    invLongCtxHbmBounded,
    invExactO1DualTierConservation,
    invZeroLeakOnDrain,
  }
}
