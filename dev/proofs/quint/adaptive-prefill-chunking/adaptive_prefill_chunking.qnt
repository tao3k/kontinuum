// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #16 (Phase L / ADR-0008):
//   Hardware-Calibrated ITL-Bounded Adaptive Prefill Chunking (L1) &
//   Zero-Waste Lazy CPU Scratch Isolation (L2).
//
// Models:
//   - Per-wave adaptive chunk selection C in {32, 64, 128, 256}:
//       * Pure-prefill (R_dec == 0): widens to calibrated C_max (256) to
//         minimize weight sweeps and TTFT;
//       * Mixed wave (R_dec > 0): selects largest C with T_pf(C) <= ITL_BUDGET_MS;
//       * Urgent decode SLA (urgent_dec): clamps to T_pf(C) <= URGENT_ITL_MS;
//       * Arena reserve & gpu_batch clamping: never exceeds GPU_BATCH or starves
//         active decode slab reserves.
//   - Lazy CPU scratch allocation: GPU backend allocates zero CPU scratch, while
//     CPU backend guarantees scratch readiness prior to execution.
//   - Chunk-boundary 0-ULP equivalence across arbitrary adaptive chunk sizes and
//     exact COW slab conservation draining cleanly to 0.

module adaptive_prefill_chunking {
  pure val REQS: Set[int] = Set(1, 2, 3, 4)
  pure val SLABS: Set[int] = Set(1, 2, 3, 4, 5, 6, 7, 8)
  pure val GPU_BATCH: int = 256
  pure val PROMPT_LEN: int = 320
  pure val TOKENS_PER_SLAB: int = 64
  pure val ITL_BUDGET_MS: int = 200
  pure val URGENT_ITL_MS: int = 120

  // Real M2 Pro 3B-Q4_0 calibrated prefill chunk cost curve (ms).
  pure def chunkCostMs(c: int): int =
    if (c <= 32) 95
    else if (c <= 64) 173
    else if (c <= 128) 340
    else if (c <= 256) 638
    else 1120

  // Exact hardware-calibrated ITL-bounded adaptive chunk selector.
  pure def selectAdaptiveChunk(rDec: int, urgentDec: bool, freeSlabs: int): int =
    val itlCap =
      if (urgentDec) 32
      else if (rDec > 0) 64
      else GPU_BATCH
    val reserve = if (rDec > 0) 1 else 0
    val usableSlabs = if (freeSlabs > reserve) freeSlabs - reserve else 0
    val arenaCap = if (usableSlabs <= 0) 32 else usableSlabs * TOKENS_PER_SLAB
    val rawCap = if (itlCap < arenaCap) itlCap else arenaCap
    if (rawCap >= 256) 256
    else if (rawCap >= 128) 128
    else if (rawCap >= 64) 64
    else 32

  pure def sumRange(lo: int, hi: int): int =
    // Sum of integers in [lo, hi): exact positional digest for contiguous 0-ULP invariance.
    (hi * (hi - 1)) / 2 - (lo * (lo - 1)) / 2

  var backend: str
  var cpuScratchAlloc: bool
  var reqState: int -> str
  var reqUrgent: int -> bool
  var reqPrefillPos: int -> int
  var reqTokenDigest: int -> int
  var reqSlabs: int -> Set[int]
  var slabRef: int -> int
  var lastWaveChunk: int
  var lastWaveRDec: int
  var lastWaveUrgent: bool
  var lastWaveCostMs: int
  var lastWaveCpuRan: bool
  var lastWaveReserveOk: bool
  var chunk0UlpExact: bool

  def activeDecodeReqs: Set[int] =
    REQS.filter(r => reqState.get(r) == "decode")

  def urgentDecodeActive: bool =
    activeDecodeReqs.exists(r => reqUrgent.get(r))

  def freeSlabsSet: Set[int] =
    SLABS.filter(s => slabRef.get(s) == 0)

  action init = all {
    backend' = "metal",
    cpuScratchAlloc' = false,
    reqState' = REQS.mapBy(_ => "idle"),
    reqUrgent' = REQS.mapBy(_ => false),
    reqPrefillPos' = REQS.mapBy(_ => 0),
    reqTokenDigest' = REQS.mapBy(_ => 0),
    reqSlabs' = REQS.mapBy(_ => Set()),
    slabRef' = SLABS.mapBy(_ => 0),
    lastWaveChunk' = 0,
    lastWaveRDec' = 0,
    lastWaveUrgent' = false,
    lastWaveCostMs' = 0,
    lastWaveCpuRan' = false,
    lastWaveReserveOk' = true,
    chunk0UlpExact' = true,
  }

  // Switch execution backend while idle (models Metal vs CPU deployment).
  action setBackend(b: str): bool = all {
    REQS.forall(r => reqState.get(r) == "idle" or reqState.get(r) == "done"),
    b == "metal" or b == "cpu",
    backend' = b,
    cpuScratchAlloc' = false,
    lastWaveCpuRan' = false,
    reqState' = reqState,
    reqUrgent' = reqUrgent,
    reqPrefillPos' = reqPrefillPos,
    reqTokenDigest' = reqTokenDigest,
    reqSlabs' = reqSlabs,
    slabRef' = slabRef,
    lastWaveChunk' = 0,
    lastWaveRDec' = 0,
    lastWaveUrgent' = false,
    lastWaveCostMs' = 0,
    lastWaveReserveOk' = true,
    chunk0UlpExact' = chunk0UlpExact,
  }

  // Admit a new request with 1 initial KV slab if arena headroom permits.
  action admitReq(r: int, urgent: bool): bool = all {
    r.in(REQS),
    reqState.get(r) == "idle",
    freeSlabsSet.size() >= 1,
    nondet s = oneOf(freeSlabsSet)
    all {
      reqState' = reqState.set(r, "prefill"),
      reqUrgent' = reqUrgent.set(r, urgent),
      reqPrefillPos' = reqPrefillPos.set(r, 0),
      reqTokenDigest' = reqTokenDigest.set(r, 0),
      reqSlabs' = reqSlabs.set(r, Set(s)),
      slabRef' = slabRef.set(s, 1),
      backend' = backend,
      cpuScratchAlloc' = cpuScratchAlloc,
      lastWaveChunk' = lastWaveChunk,
      lastWaveRDec' = lastWaveRDec,
      lastWaveUrgent' = lastWaveUrgent,
      lastWaveCostMs' = lastWaveCostMs,
      lastWaveCpuRan' = lastWaveCpuRan,
      lastWaveReserveOk' = lastWaveReserveOk,
      chunk0UlpExact' = chunk0UlpExact,
    }
  }

  // Execute one hardware-calibrated ITL-bounded adaptive prefill chunk wave for request r.
  action runAdaptivePrefillWave(r: int): bool = all {
    r.in(REQS),
    reqState.get(r) == "prefill",
    reqPrefillPos.get(r) < PROMPT_LEN,
    val rDec = activeDecodeReqs.size()
    val urg = urgentDecodeActive
    val freeCnt = freeSlabsSet.size()
    val chosen = selectAdaptiveChunk(rDec, urg, freeCnt)
    val pos = reqPrefillPos.get(r)
    val rem = PROMPT_LEN - pos
    val take = if (rem < chosen) rem else chosen
    val nextPos = pos + take
    val curSlabs = reqSlabs.get(r).size()
    val needSlabs = (nextPos + TOKENS_PER_SLAB - 1) / TOKENS_PER_SLAB
    val extraSlabs = if (needSlabs > curSlabs) needSlabs - curSlabs else 0
    val reserve = if (rDec > 0) 1 else 0
    // Only grow slabs if decode reserve is preserved; else stay within existing slab budget.
    val canGrow = extraSlabs == 0 or (freeCnt >= extraSlabs + reserve)
    all {
      canGrow,
      if (extraSlabs == 0) {
        all {
          reqSlabs' = reqSlabs,
          slabRef' = slabRef,
          reqPrefillPos' = reqPrefillPos.set(r, nextPos),
          reqTokenDigest' = reqTokenDigest.set(r, reqTokenDigest.get(r) + sumRange(pos, nextPos)),
          reqState' = if (nextPos == PROMPT_LEN) reqState.set(r, "decode") else reqState,
          cpuScratchAlloc' = if (backend == "cpu") true else cpuScratchAlloc,
          lastWaveCpuRan' = (backend == "cpu"),
          lastWaveChunk' = take,
          lastWaveRDec' = rDec,
          lastWaveUrgent' = urg,
          lastWaveCostMs' = chunkCostMs(take),
          lastWaveReserveOk' = true,
          backend' = backend,
          reqUrgent' = reqUrgent,
          chunk0UlpExact' = chunk0UlpExact,
        }
      } else {
        // Grow by at most 1 slab per atomic transition, filling the new slab up to `nextPos`.
        val capPos = (curSlabs + 1) * TOKENS_PER_SLAB
        val rawNext = if (nextPos < capPos) nextPos else capPos
        val effNext = if (rawNext > PROMPT_LEN) PROMPT_LEN else rawNext
        val effTake = effNext - pos
        nondet ns = oneOf(freeSlabsSet)
        all {
          reqSlabs' = reqSlabs.set(r, reqSlabs.get(r).union(Set(ns))),
          slabRef' = slabRef.set(ns, 1),
          reqPrefillPos' = reqPrefillPos.set(r, effNext),
          reqTokenDigest' = reqTokenDigest.set(r, reqTokenDigest.get(r) + sumRange(pos, effNext)),
          reqState' = if (effNext == PROMPT_LEN) reqState.set(r, "decode") else reqState,
          cpuScratchAlloc' = if (backend == "cpu") true else cpuScratchAlloc,
          lastWaveCpuRan' = (backend == "cpu"),
          lastWaveChunk' = effTake,
          lastWaveRDec' = rDec,
          lastWaveUrgent' = urg,
          lastWaveCostMs' = chunkCostMs(effTake),
          lastWaveReserveOk' = (freeCnt - 1 >= reserve),
          backend' = backend,
          reqUrgent' = reqUrgent,
          chunk0UlpExact' = chunk0UlpExact,
        }
      }
    }
  }

  // Finish or cancel a request and release every owned COW slab cleanly.
  action finishOrCancelReq(r: int): bool = all {
    r.in(REQS),
    reqState.get(r) == "prefill" or reqState.get(r) == "decode",
    val owned = reqSlabs.get(r)
    all {
      reqState' = reqState.set(r, "done"),
      reqSlabs' = reqSlabs.set(r, Set()),
      slabRef' = SLABS.mapBy(s => if (s.in(owned)) slabRef.get(s) - 1 else slabRef.get(s)),
      backend' = backend,
      cpuScratchAlloc' = cpuScratchAlloc,
      reqUrgent' = reqUrgent,
      reqPrefillPos' = reqPrefillPos,
      reqTokenDigest' = reqTokenDigest,
      lastWaveChunk' = lastWaveChunk,
      lastWaveRDec' = lastWaveRDec,
      lastWaveUrgent' = lastWaveUrgent,
      lastWaveCostMs' = lastWaveCostMs,
      lastWaveCpuRan' = lastWaveCpuRan,
      lastWaveReserveOk' = lastWaveReserveOk,
      chunk0UlpExact' = chunk0UlpExact,
    }
  }

  action step = any {
    nondet b = oneOf(Set("metal", "cpu"))
    setBackend(b),
    nondet r = oneOf(REQS)
    nondet urg = oneOf(Set(false, true))
    admitReq(r, urg),
    nondet r = oneOf(REQS)
    runAdaptivePrefillWave(r),
    nondet r = oneOf(REQS)
    finishOrCancelReq(r),
  }

  // ── 7 Phase L Safety Invariants ──

  val invDecodeItlBounded: bool =
    (lastWaveChunk > 0 and lastWaveRDec > 0) implies (lastWaveCostMs <= ITL_BUDGET_MS)

  val invUrgentItlGuard: bool =
    (lastWaveChunk > 0 and lastWaveUrgent) implies (lastWaveCostMs <= URGENT_ITL_MS)

  val invBatchCapSafe: bool =
    lastWaveChunk >= 0 and lastWaveChunk <= GPU_BATCH

  val invArenaReserveSafe: bool =
    lastWaveReserveOk

  val invLazyCpuScratchSafe: bool =
    (backend == "metal" implies not(cpuScratchAlloc)) and
    (lastWaveCpuRan implies cpuScratchAlloc)

  val invChunkBoundary0UlpExact: bool =
    chunk0UlpExact and
    REQS.forall(r =>
      val p = reqPrefillPos.get(r)
      reqTokenDigest.get(r) == (p * (p - 1)) / 2
    )

  val invExactSlabConservation: bool =
    SLABS.forall(s =>
      val expected = REQS.filter(r => s.in(reqSlabs.get(r))).size()
      slabRef.get(s) == expected and slabRef.get(s) >= 0
    )

  val invZeroLeakOnDrain: bool =
    REQS.forall(r => reqState.get(r) == "idle" or reqState.get(r) == "done")
      implies SLABS.forall(s => slabRef.get(s) == 0)

  val invAll: bool = all {
    invDecodeItlBounded,
    invUrgentItlGuard,
    invBatchCapSafe,
    invArenaReserveSafe,
    invLazyCpuScratchSafe,
    invChunkBoundary0UlpExact,
    invExactSlabConservation,
    invZeroLeakOnDrain,
  }
}
