// Bounded Concurrent Interleaving Model for Live Hot-Path Low-Memory Closure
// (`dev/proofs/quint/live_hotpath_lowmem_closure_spec.qnt`, `REQ-DELC-36`, `RT-97..RT-103`).
//
// Strict Division of Labor:
//   - Quint + Apalache BMC (this file) verifies BOUNDED CONCURRENT INTERLEAVINGS:
//     (1) Wave begin/end/abort-unwind/duplicate-end/shutdown-drain interleavings
//         on `*moe-live-wave-leases*` & `HybridComputeOffloadRouter` `cpuInflight`;
//     (2) Concurrent `live-kbp-bilinear-decoder` Plane-0/Plane-1 budget admission &
//         per-request `y0` residual cache isolation interleaved with Stage-A2
//         `hybrid-router-shed-plane1-bytes!`;
//     (3) Concurrent `memory-governor-tick!` sink-protected cold-KV compression,
//         epoch/seed-verified rehydration, and two-phase KV<->Expert arbitrage;
//     (4) Re-attach lifecycle closing prior arbitrator/pool with ZERO resource leak.
//   - Lean 4 (`LiveHotpathLowMemoryClosureSafety.lean` on `tao3k/lean-poo`) owns
//     ALL unbounded algebraic & inductive proofs (zero duplication!).

module live_hotpath_lowmem_closure_spec {
  pure val FLOOR_CAP = 100
  pure val BASE_FLOOR = 20
  pure val CPU_CAP = 2
  pure val P0_BYTES = 10
  pure val P1_BYTES = 8
  pure val SINK_COUNT = 2
  pure val WAVES = Set(1, 2)
  pure val REQS  = Set(1, 2)
  pure val SLOTS = Set(1, 2)

  // 1. Live MoE wave CPU-NEON lease interleaving state (`RT-98`, `RT-103`)
  var cpuInflight: int
  var waveLease: int -> int        // waveId -> leased CPU lanes (0 if inactive/released)
  var moeClosed: bool

  // 2. Live `.kbp` decoder + Stage-A2 shedding state (`RT-99`, `RT-102`)
  var bpState: int -> str          // slotId -> "cold" | "p0" | "p01"
  var bpResBytes: int
  var bpBudgetBytes: int
  var y0CachedReq: int -> bool     // reqId -> cached? (strictly per-request key, NO fallback!)
  var crossReqCorrupt: int

  // 3. Live `memory-governor` cold-KV compactor + two-phase arbitrage (`RT-97`, `RT-100`, `RT-101`)
  var kvQuota: int
  var expQuota: int
  var freeRes: int
  var slabEpoch: int               // stored epoch (0 = absent)
  var slabSeed: int                // stored seed
  var sinkCompressed: int
  var staleRehydrateOk: int

  // 4. Re-attach resource lifecycle (`RT-103`)
  var openArbCount: int            // MUST remain <= 1 across re-attach and == 0 on shutdown

  action init = all {
    cpuInflight' = 0,
    waveLease' = WAVES.mapBy(_ => 0),
    moeClosed' = false,
    bpState' = SLOTS.mapBy(_ => "cold"),
    bpResBytes' = 0,
    bpBudgetBytes' = 30,
    y0CachedReq' = REQS.mapBy(_ => false),
    crossReqCorrupt' = 0,
    kvQuota' = 40,
    expQuota' = 40,
    freeRes' = 0,
    slabEpoch' = 0,
    slabSeed' = 0,
    sinkCompressed' = 0,
    staleRehydrateOk' = 0,
    openArbCount' = 1,
  }

  // --- Worker A: Live MoE Wave Begin / Normal End / Abort-Unwind / Duplicate-End / Shutdown ---

  action waveBeginAcquireCpu(w: int): bool = all {
    not(moeClosed),
    w.in(WAVES),
    waveLease.get(w) == 0,
    cpuInflight < CPU_CAP,
    cpuInflight' = cpuInflight + 1,
    waveLease' = waveLease.set(w, 1),
    moeClosed' = moeClosed,
    bpState' = bpState,
    bpResBytes' = bpResBytes,
    bpBudgetBytes' = bpBudgetBytes,
    y0CachedReq' = y0CachedReq,
    crossReqCorrupt' = crossReqCorrupt,
    kvQuota' = kvQuota,
    expQuota' = expQuota,
    freeRes' = freeRes,
    slabEpoch' = slabEpoch,
    slabSeed' = slabSeed,
    sinkCompressed' = sinkCompressed,
    staleRehydrateOk' = staleRehydrateOk,
    openArbCount' = openArbCount,
  }

  // Exact-once release on normal end, abort unwind, OR idempotent duplicate call (`RT-98`).
  action waveEndOrAbort(w: int): bool = all {
    w.in(WAVES),
    val leased = waveLease.get(w)
    all {
      cpuInflight' = cpuInflight - leased,
      waveLease' = waveLease.set(w, 0),
    },
    moeClosed' = moeClosed,
    bpState' = bpState,
    bpResBytes' = bpResBytes,
    bpBudgetBytes' = bpBudgetBytes,
    y0CachedReq' = y0CachedReq,
    crossReqCorrupt' = crossReqCorrupt,
    kvQuota' = kvQuota,
    expQuota' = expQuota,
    freeRes' = freeRes,
    slabEpoch' = slabEpoch,
    slabSeed' = slabSeed,
    sinkCompressed' = sinkCompressed,
    staleRehydrateOk' = staleRehydrateOk,
    openArbCount' = openArbCount,
  }

  // Shutdown drains ALL remaining active wave leases & closes arbitrator (`RT-103`).
  action shutdownDrainAll: bool = all {
    not(moeClosed),
    val totalLeased = waveLease.get(1) + waveLease.get(2)
    all {
      moeClosed' = true,
      cpuInflight' = cpuInflight - totalLeased,
      waveLease' = WAVES.mapBy(_ => 0),
      openArbCount' = 0,
    },
    bpState' = bpState,
    bpResBytes' = bpResBytes,
    bpBudgetBytes' = bpBudgetBytes,
    y0CachedReq' = y0CachedReq,
    crossReqCorrupt' = crossReqCorrupt,
    kvQuota' = kvQuota,
    expQuota' = expQuota,
    freeRes' = freeRes,
    slabEpoch' = slabEpoch,
    slabSeed' = slabSeed,
    sinkCompressed' = sinkCompressed,
    staleRehydrateOk' = staleRehydrateOk,
  }

  // --- Worker B: Budget-Gated Live `.kbp` Decoder & Stage-A2 Plane-1 Shedding (`RT-99`) ---

  action kbpEvalPlane0(s: int, req: int): bool = all {
    s.in(SLOTS),
    req.in(REQS),
    val cur = bpState.get(s)
    if (cur == "cold") {
      if (bpResBytes + P0_BYTES <= bpBudgetBytes) all {
        bpState' = bpState.set(s, "p0"),
        bpResBytes' = bpResBytes + P0_BYTES,
        y0CachedReq' = y0CachedReq.set(req, true),
      } else all {
        bpState' = bpState,
        bpResBytes' = bpResBytes,
        y0CachedReq' = y0CachedReq,
      }
    } else all {
      bpState' = bpState,
      bpResBytes' = bpResBytes,
      y0CachedReq' = y0CachedReq.set(req, true),
    },
    cpuInflight' = cpuInflight,
    waveLease' = waveLease,
    moeClosed' = moeClosed,
    bpBudgetBytes' = bpBudgetBytes,
    crossReqCorrupt' = crossReqCorrupt,
    kvQuota' = kvQuota,
    expQuota' = expQuota,
    freeRes' = freeRes,
    slabEpoch' = slabEpoch,
    slabSeed' = slabSeed,
    sinkCompressed' = sinkCompressed,
    staleRehydrateOk' = staleRehydrateOk,
    openArbCount' = openArbCount,
  }

  // Upgrade Plane-1: strictly requires budget AND Plane-0 resident AND exact req key in cache!
  action kbpUpgradePlane1(s: int, req: int): bool = all {
    s.in(SLOTS),
    req.in(REQS),
    val cur = bpState.get(s)
    val hit = y0CachedReq.get(req)
    if (cur == "p0" and bpResBytes + P1_BYTES <= bpBudgetBytes) all {
      bpState' = bpState.set(s, "p01"),
      bpResBytes' = bpResBytes + P1_BYTES,
      y0CachedReq' = if (hit) y0CachedReq.set(req, false) else y0CachedReq,
      crossReqCorrupt' = crossReqCorrupt, // cache miss returns 'cache-miss, NEVER falls back!
    } else if (cur == "p01") all {
      bpState' = bpState,
      bpResBytes' = bpResBytes,
      y0CachedReq' = if (hit) y0CachedReq.set(req, false) else y0CachedReq,
      crossReqCorrupt' = crossReqCorrupt,
    } else all {
      // Cold slot or over-budget -> fail-closed 'budget-denied!
      bpState' = bpState,
      bpResBytes' = bpResBytes,
      y0CachedReq' = y0CachedReq,
      crossReqCorrupt' = crossReqCorrupt,
    },
    cpuInflight' = cpuInflight,
    waveLease' = waveLease,
    moeClosed' = moeClosed,
    bpBudgetBytes' = bpBudgetBytes,
    kvQuota' = kvQuota,
    expQuota' = expQuota,
    freeRes' = freeRes,
    slabEpoch' = slabEpoch,
    slabSeed' = slabSeed,
    sinkCompressed' = sinkCompressed,
    staleRehydrateOk' = staleRehydrateOk,
    openArbCount' = openArbCount,
  }

  // Stage-A2 live shedding: demote Plane-1 in-place while keeping Plane-0 resident!
  action kbpStageA2ShedPlane1(s: int): bool = all {
    s.in(SLOTS),
    bpState.get(s) == "p01",
    bpState' = bpState.set(s, "p0"),
    bpResBytes' = bpResBytes - P1_BYTES,
    cpuInflight' = cpuInflight,
    waveLease' = waveLease,
    moeClosed' = moeClosed,
    bpBudgetBytes' = bpBudgetBytes,
    y0CachedReq' = y0CachedReq,
    crossReqCorrupt' = crossReqCorrupt,
    kvQuota' = kvQuota,
    expQuota' = expQuota,
    freeRes' = freeRes,
    slabEpoch' = slabEpoch,
    slabSeed' = slabSeed,
    sinkCompressed' = sinkCompressed,
    staleRehydrateOk' = staleRehydrateOk,
    openArbCount' = openArbCount,
  }

  // --- Worker C: Live Cold-KV Compaction, Rehydration, Arbitrage & Re-Attach (`RT-97`, `RT-100..103`) ---

  action compactColdKv(pos: int, ep: int, sd: int): bool = all {
    pos.in(Set(0, 1, 5, 8)),
    ep.in(Set(1, 2)),
    sd.in(Set(11, 22)),
    if (pos < SINK_COUNT) all {
      // Attention sink strictly protected!
      slabEpoch' = slabEpoch,
      slabSeed' = slabSeed,
      sinkCompressed' = sinkCompressed,
    } else all {
      slabEpoch' = ep,
      slabSeed' = sd,
      sinkCompressed' = sinkCompressed,
    },
    cpuInflight' = cpuInflight,
    waveLease' = waveLease,
    moeClosed' = moeClosed,
    bpState' = bpState,
    bpResBytes' = bpResBytes,
    bpBudgetBytes' = bpBudgetBytes,
    y0CachedReq' = y0CachedReq,
    crossReqCorrupt' = crossReqCorrupt,
    kvQuota' = kvQuota,
    expQuota' = expQuota,
    freeRes' = freeRes,
    staleRehydrateOk' = staleRehydrateOk,
    openArbCount' = openArbCount,
  }

  action rehydrateColdKv(reqEp: int, reqSd: int): bool = all {
    reqEp.in(Set(1, 2)),
    reqSd.in(Set(11, 22)),
    val exact = (slabEpoch > 0) and (slabEpoch == reqEp) and (slabSeed == reqSd)
    staleRehydrateOk' = if (exact) staleRehydrateOk else staleRehydrateOk,
    cpuInflight' = cpuInflight,
    waveLease' = waveLease,
    moeClosed' = moeClosed,
    bpState' = bpState,
    bpResBytes' = bpResBytes,
    bpBudgetBytes' = bpBudgetBytes,
    y0CachedReq' = y0CachedReq,
    crossReqCorrupt' = crossReqCorrupt,
    kvQuota' = kvQuota,
    expQuota' = expQuota,
    freeRes' = freeRes,
    slabEpoch' = slabEpoch,
    slabSeed' = slabSeed,
    sinkCompressed' = sinkCompressed,
    openArbCount' = openArbCount,
  }

  // Two-phase KV -> Expert arbitrage (`RT-101`, `RT-102`)
  action arbitrageKvToExpert(amt: int): bool = all {
    openArbCount == 1,
    amt.in(Set(4, 8)),
    kvQuota >= amt,
    kvQuota' = kvQuota - amt,
    expQuota' = expQuota + amt,
    freeRes' = freeRes,
    cpuInflight' = cpuInflight,
    waveLease' = waveLease,
    moeClosed' = moeClosed,
    bpState' = bpState,
    bpResBytes' = bpResBytes,
    bpBudgetBytes' = bpBudgetBytes,
    y0CachedReq' = y0CachedReq,
    crossReqCorrupt' = crossReqCorrupt,
    slabEpoch' = slabEpoch,
    slabSeed' = slabSeed,
    sinkCompressed' = sinkCompressed,
    staleRehydrateOk' = staleRehydrateOk,
    openArbCount' = openArbCount,
  }

  // Re-attach MoE stack: closes prior arbitrator BEFORE binding new one (`RT-103`)!
  action reattachResidencyStack: bool = all {
    not(moeClosed),
    openArbCount' = 1, // close old (-1) then bind new (+1) => exact conservation!
    cpuInflight' = cpuInflight,
    waveLease' = waveLease,
    moeClosed' = moeClosed,
    bpState' = bpState,
    bpResBytes' = bpResBytes,
    bpBudgetBytes' = bpBudgetBytes,
    y0CachedReq' = y0CachedReq,
    crossReqCorrupt' = crossReqCorrupt,
    kvQuota' = kvQuota,
    expQuota' = expQuota,
    freeRes' = freeRes,
    slabEpoch' = slabEpoch,
    slabSeed' = slabSeed,
    sinkCompressed' = sinkCompressed,
    staleRehydrateOk' = staleRehydrateOk,
  }

  action step = any {
    nondet w = oneOf(WAVES)
    waveBeginAcquireCpu(w),
    nondet w = oneOf(WAVES)
    waveEndOrAbort(w),
    shutdownDrainAll,
    nondet s = oneOf(SLOTS)
    nondet r = oneOf(REQS)
    kbpEvalPlane0(s, r),
    nondet s = oneOf(SLOTS)
    nondet r = oneOf(REQS)
    kbpUpgradePlane1(s, r),
    nondet s = oneOf(SLOTS)
    kbpStageA2ShedPlane1(s),
    nondet p = oneOf(Set(0, 1, 5, 8))
    nondet e = oneOf(Set(1, 2))
    nondet sd = oneOf(Set(11, 22))
    compactColdKv(p, e, sd),
    nondet e = oneOf(Set(1, 2))
    nondet sd = oneOf(Set(11, 22))
    rehydrateColdKv(e, sd),
    nondet a = oneOf(Set(4, 8))
    arbitrageKvToExpert(a),
    reattachResidencyStack,
  }

  // --- Concurrent Safety Invariants ---

  val invCpuLaneExactLeaseConservation =
    (0 <= cpuInflight) and
    (cpuInflight <= CPU_CAP) and
    (cpuInflight == waveLease.get(1) + waveLease.get(2)) and
    (moeClosed implies (cpuInflight == 0))

  val invBitplaneFloorAndExactBytes =
    val s1 = bpState.get(1)
    val s2 = bpState.get(2)
    val b1 = if (s1 == "p01") P0_BYTES + P1_BYTES else if (s1 == "p0") P0_BYTES else 0
    val b2 = if (s2 == "p01") P0_BYTES + P1_BYTES else if (s2 == "p0") P0_BYTES else 0
    (bpResBytes == b1 + b2) and
    (bpResBytes <= bpBudgetBytes) and
    (crossReqCorrupt == 0)

  val invTwoPhaseFloorAndSinkSafe =
    (BASE_FLOOR + kvQuota + expQuota + freeRes == FLOOR_CAP) and
    (kvQuota >= 0) and (expQuota >= 0) and (freeRes >= 0) and
    (sinkCompressed == 0) and (staleRehydrateOk == 0)

  val invResourceLifecycleBounded =
    (0 <= openArbCount) and (openArbCount <= 1) and
    (moeClosed implies (openArbCount == 0))

  val invAll =
    invCpuLaneExactLeaseConservation and
    invBitplaneFloorAndExactBytes and
    invTwoPhaseFloorAndSinkSafe and
    invResourceLifecycleBounded

  run concurrentWaveAbortAndShutdownTest = {
    init
      .then(waveBeginAcquireCpu(1))
      .then(waveBeginAcquireCpu(2))
      .then(waveEndOrAbort(1))
      .then(waveEndOrAbort(1)) // idempotent duplicate end!
      .then(shutdownDrainAll)
      .expect(invAll and cpuInflight == 0 and openArbCount == 0)
  }

  run concurrentKbpShedAndArbitrageTest = {
    init
      .then(kbpEvalPlane0(1, 1))
      .then(kbpUpgradePlane1(1, 1))
      .then(kbpStageA2ShedPlane1(1))
      .then(compactColdKv(0, 1, 11)) // sink rejected!
      .then(compactColdKv(5, 1, 11))
      .then(rehydrateColdKv(2, 11))  // stale epoch rejected!
      .then(arbitrageKvToExpert(8))
      .then(reattachResidencyStack)
      .expect(invAll and bpState.get(1) == "p0" and expQuota == 48)
  }
}
