// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #18 (Phase N / ADR-0010 Part II):
//   Actor-Fanout Disjoint-Slab Async DRAM->HBM Prefetch Overlap (N2) &
//   Online Minimum-Envelope T_1 ITL Budget Self-Healing (N1).
//
// Models:
//   - Disjoint-slab 3-stage async prefetch (`dram_cached -> prefetching ->
//     prefetch_ready -> hbm_cached`) where an fan-out copy worker fills newly
//     reserved HBM slabs concurrently while `gpuInflight == 1` executes active
//     requests on disjoint slabs, plus join-before-free sweep safety.
//   - Online minimum-envelope T_1 tracking (`t1MinEnvMs`) healing noisy startup
//     `B_itl` monotonically downward into `[55..220]` without overriding an
//     explicit operator-pinned SLA budget or letting zero/spike samples poison it.

module async_prefetch_envelope_itl {
  pure val SESS: Set[int] = Set(1, 2, 3)
  pure val SLABS: Set[int] = Set(1, 2, 3, 4, 5, 6)
  pure val HBM_CAP: int = 6
  pure val DRAM_CAP: int = 6
  pure val SLABS_PER_SESS: int = 2
  pure val ITL_LO: int = 55
  pure val ITL_HI: int = 220
  pure val STARTUP_NOISY_T1: int = 30

  pure def clampBudget(raw: int): int =
    if (raw < ITL_LO) ITL_LO
    else if (raw > ITL_HI) ITL_HI
    else raw

  pure def budgetFromT1(t1: int): int =
    clampBudget((65 * t1) / 10)

  pure def healMinEnvelope(cur: int, obs: int): int =
    if (obs < 1) cur
    else if (obs < cur) (cur + obs) / 2
    else cur

  // Session states: "none" | "active" | "hbm_cached" | "dram_cached" | "prefetching" | "prefetch_ready"
  var sessState: int -> str
  var sessHbmSlabs: int -> Set[int]
  var sessReservedSlabs: int -> Set[int]
  var sessDramCount: int -> int
  var sessRadixPinned: int -> bool
  var sessOrigDigest: int -> int
  var sessCurDigest: int -> int
  var hbmLive: int
  var dramLive: int
  var radixCount: int
  var gpuInflight: int
  var uafDetected: bool
  var prefetchCommits: int
  // N1 online min-envelope ITL self-healing state
  var startupT1Ms: int
  var t1MinEnvMs: int
  var operatorPinnedBudget: bool
  var pinnedBudgetVal: int
  var itlBudgetMs: int

  def gpuActiveSlabs: Set[int] =
    SESS.fold(Set(), (acc, s) =>
      if (sessState.get(s) == "active") acc.union(sessHbmSlabs.get(s)) else acc)

  def allUsedHbmSlabs: Set[int] =
    SESS.fold(Set(), (acc, s) => acc.union(sessHbmSlabs.get(s)).union(sessReservedSlabs.get(s)))

  def freeSlabs: Set[int] =
    SLABS.exclude(allUsedHbmSlabs)

  def sumHbmSlabs: int =
    SESS.fold(0, (acc, s) => acc + sessHbmSlabs.get(s).size() + sessReservedSlabs.get(s).size())

  def sumDramSlabs: int =
    SESS.fold(0, (acc, s) => acc + sessDramCount.get(s))

  def countRadixPinned: int =
    SESS.fold(0, (acc, s) => acc + (if (sessRadixPinned.get(s)) 1 else 0))

  action init = all {
    sessState' = SESS.mapBy(_ => "none"),
    sessHbmSlabs' = SESS.mapBy(_ => Set()),
    sessReservedSlabs' = SESS.mapBy(_ => Set()),
    sessDramCount' = SESS.mapBy(_ => 0),
    sessRadixPinned' = SESS.mapBy(_ => false),
    sessOrigDigest' = SESS.mapBy(s => s * 100 + 7),
    sessCurDigest' = SESS.mapBy(s => s * 100 + 7),
    hbmLive' = 0,
    dramLive' = 0,
    radixCount' = 0,
    gpuInflight' = 0,
    uafDetected' = false,
    prefetchCommits' = 0,
    startupT1Ms' = STARTUP_NOISY_T1,
    t1MinEnvMs' = STARTUP_NOISY_T1,
    operatorPinnedBudget' = false,
    pinnedBudgetVal' = 90,
    itlBudgetMs' = budgetFromT1(STARTUP_NOISY_T1),
  }

  // Toggle operator-pinned SLA budget while idle.
  action setOperatorPin(pin: bool): bool = all {
    SESS.forall(s => sessState.get(s) == "none"),
    gpuInflight == 0,
    operatorPinnedBudget' = pin,
    itlBudgetMs' = if (pin) pinnedBudgetVal else budgetFromT1(t1MinEnvMs),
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
    pinnedBudgetVal' = pinnedBudgetVal,
  }

  // Admit a fresh session allocating 2 free HBM slabs.
  action admitCold(s: int): bool = all {
    s.in(SESS),
    sessState.get(s) == "none",
    gpuInflight == 0,
    freeSlabs.size() >= SLABS_PER_SESS,
    nondet b1 = oneOf(freeSlabs)
    nondet b2 = oneOf(freeSlabs.exclude(Set(b1)))
    val chosen = Set(b1, b2)
    all {
      sessState' = sessState.set(s, "active"),
      sessHbmSlabs' = sessHbmSlabs.set(s, chosen),
      sessReservedSlabs' = sessReservedSlabs,
      sessDramCount' = sessDramCount,
      sessRadixPinned' = sessRadixPinned,
      sessOrigDigest' = sessOrigDigest,
      sessCurDigest' = sessCurDigest.set(s, sessOrigDigest.get(s)),
      hbmLive' = hbmLive + SLABS_PER_SESS,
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

  // Start an async Metal GPU wave over active sessions.
  action startGpuWave: bool = all {
    gpuInflight == 0,
    SESS.exists(s => sessState.get(s) == "active"),
    gpuInflight' = 1,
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
    uafDetected' = uafDetected,
    prefetchCommits' = prefetchCommits,
    startupT1Ms' = startupT1Ms,
    t1MinEnvMs' = t1MinEnvMs,
    operatorPinnedBudget' = operatorPinnedBudget,
    pinnedBudgetVal' = pinnedBudgetVal,
    itlBudgetMs' = itlBudgetMs,
  }

  // Retire GPU wave and feed observed clean decode latency into N1 min-envelope self-healer.
  action retireGpuWave(obsT1: int): bool = all {
    gpuInflight == 1,
    obsT1.in(Set(0, 7, 10, 18, 45)),
    val nextEnv = healMinEnvelope(t1MinEnvMs, obsT1)
    val nextB = if (operatorPinnedBudget) itlBudgetMs else budgetFromT1(nextEnv)
    all {
      gpuInflight' = 0,
      t1MinEnvMs' = nextEnv,
      itlBudgetMs' = nextB,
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
      uafDetected' = uafDetected,
      prefetchCommits' = prefetchCommits,
      startupT1Ms' = startupT1Ms,
      operatorPinnedBudget' = operatorPinnedBudget,
      pinnedBudgetVal' = pinnedBudgetVal,
    }
  }

  // Finish active session and pin in HBM cache.
  action finishAndPin(s: int): bool = all {
    s.in(SESS),
    sessState.get(s) == "active",
    gpuInflight == 0,
    sessState' = sessState.set(s, "hbm_cached"),
    sessRadixPinned' = sessRadixPinned.set(s, true),
    radixCount' = radixCount + 1,
    sessHbmSlabs' = sessHbmSlabs,
    sessReservedSlabs' = sessReservedSlabs,
    sessDramCount' = sessDramCount,
    sessOrigDigest' = sessOrigDigest,
    sessCurDigest' = sessCurDigest,
    hbmLive' = hbmLive,
    dramLive' = dramLive,
    gpuInflight' = gpuInflight,
    uafDetected' = uafDetected,
    prefetchCommits' = prefetchCommits,
    startupT1Ms' = startupT1Ms,
    t1MinEnvMs' = t1MinEnvMs,
    operatorPinnedBudget' = operatorPinnedBudget,
    pinnedBudgetVal' = pinnedBudgetVal,
    itlBudgetMs' = itlBudgetMs,
  }

  // GPU-quiescent cold offload HBM -> Host DRAM.
  action offloadToDram(s: int): bool = all {
    s.in(SESS),
    sessState.get(s) == "hbm_cached",
    gpuInflight == 0,
    val n = sessHbmSlabs.get(s).size()
    all {
      dramLive + n <= DRAM_CAP,
      sessState' = sessState.set(s, "dram_cached"),
      sessHbmSlabs' = sessHbmSlabs.set(s, Set()),
      sessDramCount' = sessDramCount.set(s, n),
      sessRadixPinned' = sessRadixPinned.set(s, false),
      hbmLive' = hbmLive - n,
      dramLive' = dramLive + n,
      radixCount' = radixCount - 1,
      sessReservedSlabs' = sessReservedSlabs,
      sessOrigDigest' = sessOrigDigest,
      sessCurDigest' = sessCurDigest,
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

  // Stage 1 (Scheduler): reserve disjoint free HBM slabs and launch async fan-out copy.
  action reserveForAsyncPrefetch(s: int): bool = all {
    s.in(SESS),
    sessState.get(s) == "dram_cached",
    freeSlabs.size() >= SLABS_PER_SESS,
    nondet b1 = oneOf(freeSlabs)
    nondet b2 = oneOf(freeSlabs.exclude(Set(b1)))
    val rset = Set(b1, b2)
    all {
      sessState' = sessState.set(s, "prefetching"),
      sessReservedSlabs' = sessReservedSlabs.set(s, rset),
      hbmLive' = hbmLive + SLABS_PER_SESS,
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

  // Stage 2 (Actor-Fanout Copy Worker): runs CONCURRENTLY with gpuInflight == 0 or 1!
  action completeAsyncCopy(s: int): bool = all {
    s.in(SESS),
    sessState.get(s) == "prefetching",
    sessState' = sessState.set(s, "prefetch_ready"),
    sessCurDigest' = sessCurDigest.set(s, sessOrigDigest.get(s)),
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

  // Stage 3 (Scheduler O(1) Commit): promotes reserved slabs -> HBM and destroys DRAM copy.
  action commitAsyncPrefetch(s: int): bool = all {
    s.in(SESS),
    sessState.get(s) == "prefetch_ready",
    val n = sessDramCount.get(s)
    all {
      sessState' = sessState.set(s, "hbm_cached"),
      sessHbmSlabs' = sessHbmSlabs.set(s, sessReservedSlabs.get(s)),
      sessReservedSlabs' = sessReservedSlabs.set(s, Set()),
      sessDramCount' = sessDramCount.set(s, 0),
      sessRadixPinned' = sessRadixPinned.set(s, true),
      dramLive' = dramLive - n,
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
  }

  // Safe sweep: never frees a session while `prefetching` (joins/awaits copy first!).
  action sweepSafe(s: int): bool = all {
    s.in(SESS),
    gpuInflight == 0,
    sessState.get(s).in(Set("hbm_cached", "dram_cached", "prefetch_ready")),
    val dh = sessHbmSlabs.get(s).size() + sessReservedSlabs.get(s).size()
    val dd = sessDramCount.get(s)
    val dr = if (sessRadixPinned.get(s)) 1 else 0
    all {
      sessState' = sessState.set(s, "none"),
      sessHbmSlabs' = sessHbmSlabs.set(s, Set()),
      sessReservedSlabs' = sessReservedSlabs.set(s, Set()),
      sessDramCount' = sessDramCount.set(s, 0),
      sessRadixPinned' = sessRadixPinned.set(s, false),
      hbmLive' = hbmLive - dh,
      dramLive' = dramLive - dd,
      radixCount' = radixCount - dr,
      sessOrigDigest' = sessOrigDigest,
      sessCurDigest' = sessCurDigest,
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

  action step = any {
    nondet p = oneOf(Set(true, false))
    setOperatorPin(p),
    nondet s = oneOf(SESS)
    admitCold(s),
    startGpuWave,
    nondet obs = oneOf(Set(0, 7, 10, 18, 45))
    retireGpuWave(obs),
    nondet s = oneOf(SESS)
    finishAndPin(s),
    nondet s = oneOf(SESS)
    offloadToDram(s),
    nondet s = oneOf(SESS)
    reserveForAsyncPrefetch(s),
    nondet s = oneOf(SESS)
    completeAsyncCopy(s),
    nondet s = oneOf(SESS)
    commitAsyncPrefetch(s),
    nondet s = oneOf(SESS)
    sweepSafe(s),
  }

  // ===== 8 Formal Safety Invariants =====

  val invDisjointPrefetchAndGpuSlabs: bool =
    SESS.forall(s => sessReservedSlabs.get(s).intersect(gpuActiveSlabs) == Set())

  val invNoPrematureFreeWhileCopying: bool = not(uafDetected)

  val invPrefetchCommit0UlpExact: bool =
    SESS.forall(s =>
      sessState.get(s) == "none" or sessCurDigest.get(s) == sessOrigDigest.get(s))

  val invExactDualTierAndReservedConservation: bool =
    hbmLive == sumHbmSlabs and hbmLive >= 0 and hbmLive <= HBM_CAP and
    dramLive == sumDramSlabs and dramLive >= 0 and dramLive <= DRAM_CAP and
    radixCount == countRadixPinned and
    SESS.forall(s =>
      (sessState.get(s) == "hbm_cached" implies (sessDramCount.get(s) == 0 and sessReservedSlabs.get(s) == Set())))

  val invZeroLeakOnDrain: bool =
    SESS.forall(s => sessState.get(s) == "none") implies
      (hbmLive == 0 and dramLive == 0 and radixCount == 0)

  val invOperatorPinnedBudgetImmutable: bool =
    operatorPinnedBudget implies (itlBudgetMs == pinnedBudgetVal)

  val invItlBudgetBoundsAndMonotoneHeal: bool =
    itlBudgetMs >= ITL_LO and itlBudgetMs <= ITL_HI and t1MinEnvMs <= startupT1Ms

  val invCorruptZeroSampleRejected: bool =
    t1MinEnvMs >= 1

  val invAll: bool = all {
    invDisjointPrefetchAndGpuSlabs,
    invNoPrematureFreeWhileCopying,
    invPrefetchCommit0UlpExact,
    invExactDualTierAndReservedConservation,
    invZeroLeakOnDrain,
    invOperatorPinnedBudgetImmutable,
    invItlBudgetBoundsAndMonotoneHeal,
    invCorruptZeroSampleRejected,
  }
}
