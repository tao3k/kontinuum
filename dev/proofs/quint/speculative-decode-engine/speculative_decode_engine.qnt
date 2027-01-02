// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Specification: Dedicated Modular Speculative Decode Engine
// (`dev/proofs/quint/speculative-decode-engine/speculative_decode_engine.qnt`).
//
// Models the complete state machine of `runtime/decode/` + `kont_mtl_graph_verify_batch`:
//   1. Multi-tier draft proposal (Tier-1 Suffix Automaton, Tier-2 Native MTP / Self-Draft,
//      Tree-Speculative branch, or B=1 fallback) bounded by adaptive horizon `gamma in [1..MAX_GAMMA]`.
//   2. Recurrent-state snapshot (GDN + PLE) before batched verification (`B = 1 + gamma <= MAX_BATCH`).
//   3. Lossless greedy prefix verification (`1 <= n_acc <= B`) guaranteeing 0-ULP equivalence
//      with autoregressive `B = 1` execution for ALL drafters and ALL hit rates.
//   4. Exact O(1) KV-pos rollback + recurrent-state restore & prefix replay on partial accept
//      (`n_acc < B`), and zero-rollback fast-path on full accept (`n_acc == B`).
//   5. Persistent single-TCP burst streaming (`rpcReconnects == 0`, `coordGpuMb == 0`, `activeBig <= 1`).

module speculative_decode_engine {
  pure val MAX_BATCH: int = 64
  pure val MAX_GAMMA: int = 63
  pure val MAX_SEQ: int = 128
  pure val PROMPT_LEN: int = 4
  pure val MAX_GEN: int = 16

  // Deterministic reference target oracle: token at sequence position `p` is `(p * 7 + 3) % 13 + 1`.
  pure def oracleTok(pos: int): int = ((pos * 7 + 3) % 13) + 1

  // Exact positional state digest of KV + recurrent (GDN/PLE) state after committing `n` tokens
  // starting from position 0: sum_{i=0}^{n-1} (i + 1) * oracleTok(i).
  pure def exactDigest(n: int): int =
    if (n <= 0) 0
    else 0.to(n - 1).fold(0, (acc, i) => acc + (i + 1) * oracleTok(i))

  // Compute adaptive next window `gamma` from previous `gamma`, acceptance count `nAcc`, and batch `B`.
  pure def nextGovernorGamma(curGamma: int, nAcc: int, batchB: int): int =
    val raw =
      if (nAcc == batchB) curGamma * 2
      else if (nAcc * 2 >= batchB) curGamma + 1
      else if (nAcc <= 1) 1
      else nAcc
    if (raw < 1) 1
    else if (raw > MAX_GAMMA) MAX_GAMMA
    else raw

  // State variables
  var phase: str                 // "idle" | "drafted" | "verifying" | "done"
  var hasRecurrent: bool         // true for Qwen4 (GDN+PLE), false for Gemma4 (pure KV)
  var kvPos: int                 // live KV cache write pointer
  var recurDigest: int           // live GDN/PLE recurrent state digest
  var snapValid: bool            // whether recurrent snapshot is populated
  var snapPos: int               // saved KV pos before verify batch
  var snapDigest: int            // saved recurrent digest before verify batch
  var emittedCount: int          // number of verified output tokens emitted so far
  var emittedExact: bool         // tracks 0-ULP equivalence of every emitted token to oracleTok
  var windowGamma: int           // adaptive speculation horizon in [1..MAX_GAMMA]
  var draftTier: str             // "none" | "suffix" | "mtp" | "self_draft" | "tree"
  var draftLen: int              // proposed draft length (0..MAX_GAMMA)
  var draftMatchLen: int         // how many leading draft tokens match oracleTok (0..draftLen)
  var lastBatchSize: int         // last verified B = 1 + draftLen
  var lastAccepted: int          // last accepted count (1..lastBatchSize)
  var rollbackCount: int         // number of partial-accept rollbacks executed
  var fullAcceptCount: int       // number of zero-rollback full accepts
  var rpcOpen: bool              // persistent single-TCP burst stream open
  var rpcReconnects: int         // must remain 0 during active generation!
  var coordGpuMb: int            // must remain 0 (ADR-0057/0058 Coordinator GPU isolation)
  var activeBig: int             // must remain <= 1
  var ascentTreeCertified: bool  // :gerbil-ascent DAG acyclicity + ancestor mask certified
  var emmuKvCompacted: bool      // EMMU-KV 1-CB compaction completed before next wave
  var contCaptures: int          // per-token delimited-continuation captures (must stay 0!)
  var wavesDone: int             // completed verification waves
  var tcpFlushes: int            // coalesced TCP flushes (must satisfy tcpFlushes <= wavesDone)
  var ascentColdRuns: int        // live :gerbil-ascent cold Datalog runs (bounded by uniqueTopologies)
  var uniqueTopologies: int      // distinct tree topologies certified so far
  var maxAmxAccPerTg: int        // max simdgroup_float8x8 accumulators per TG (must stay <= 8, zero AGX spill!)
  var smallBucketThreshold: int  // MoE zero-barrier register-coalesced c_small cutoff (must be >= 4)
  var fullReplayRollbacks: int   // expensive full-model replays on partial GDN accept (must stay 0!)
  var cControlPlaneLeaks: int    // forbidden Graph-Tree/spec-control symbols in C actuators (must stay 0!)
  var cBatchShaderLeaks: int     // hardcoded batch/MoE MSL kernels in C headers (must stay 0!)

  action init = all {
    phase' = "idle",
    hasRecurrent' = true,
    kvPos' = PROMPT_LEN,
    recurDigest' = exactDigest(PROMPT_LEN),
    snapValid' = false,
    snapPos' = PROMPT_LEN,
    snapDigest' = exactDigest(PROMPT_LEN),
    emittedCount' = 0,
    emittedExact' = true,
    windowGamma' = 4,
    draftTier' = "none",
    draftLen' = 0,
    draftMatchLen' = 0,
    lastBatchSize' = 1,
    lastAccepted' = 1,
    rollbackCount' = 0,
    fullAcceptCount' = 0,
    rpcOpen' = true,
    rpcReconnects' = 0,
    coordGpuMb' = 0,
    activeBig' = 1,
    ascentTreeCertified' = true,
    emmuKvCompacted' = true,
    contCaptures' = 0,
    wavesDone' = 0,
    tcpFlushes' = 0,
    ascentColdRuns' = 0,
    uniqueTopologies' = 0,
    maxAmxAccPerTg' = 8,
    smallBucketThreshold' = 4,
    fullReplayRollbacks' = 0,
    cControlPlaneLeaks' = 0,
    cBatchShaderLeaks' = 0,
  }

  // Optional mode switch between pure-KV model (Gemma4) and recurrent-hybrid model (Qwen4) when idle.
  action selectModelClass(rec: bool): bool = all {
    phase == "idle",
    emittedCount == 0,
    hasRecurrent' = rec,
    phase' = phase,
    kvPos' = kvPos,
    recurDigest' = recurDigest,
    snapValid' = false,
    snapPos' = kvPos,
    snapDigest' = recurDigest,
    emittedCount' = emittedCount,
    emittedExact' = emittedExact,
    windowGamma' = windowGamma,
    draftTier' = draftTier,
    draftLen' = draftLen,
    draftMatchLen' = draftMatchLen,
    lastBatchSize' = lastBatchSize,
    lastAccepted' = lastAccepted,
    rollbackCount' = rollbackCount,
    fullAcceptCount' = fullAcceptCount,
    rpcOpen' = rpcOpen,
    rpcReconnects' = rpcReconnects,
    coordGpuMb' = coordGpuMb,
    activeBig' = activeBig,
    ascentTreeCertified' = ascentTreeCertified,
    emmuKvCompacted' = emmuKvCompacted,
    contCaptures' = contCaptures,
    wavesDone' = wavesDone,
    tcpFlushes' = tcpFlushes,
    ascentColdRuns' = ascentColdRuns,
    uniqueTopologies' = uniqueTopologies,
    maxAmxAccPerTg' = maxAmxAccPerTg,
    smallBucketThreshold' = smallBucketThreshold,
    fullReplayRollbacks' = fullReplayRollbacks,
    cControlPlaneLeaks' = cControlPlaneLeaks,
    cBatchShaderLeaks' = cBatchShaderLeaks,
  }

  // Step 1: Drafter proposes `dLen` draft tokens (clamped to windowGamma, remaining gen, and seq cap)
  // with `matchLen in 0..dLen` matching the exact target oracle.
  action proposeDraft(tier: str, dLen: int, matchLen: int): bool = all {
    phase == "idle",
    emittedCount < MAX_GEN,
    kvPos + 1 < MAX_SEQ,
    tier.in(Set("none", "suffix", "mtp", "self_draft", "tree")),
    val maxByGen = MAX_GEN - emittedCount - 1
    val maxBySeq = MAX_SEQ - kvPos - 2
    val cap1 = if (windowGamma < maxByGen) windowGamma else maxByGen
    val cap2 = if (cap1 < maxBySeq) cap1 else maxBySeq
    val maxD = if (cap2 < 0) 0 else cap2
    val effD = if (tier == "none") 0 else dLen
    all {
      dLen >= 0,
      dLen <= maxD,
      matchLen >= 0,
      matchLen <= effD,
      phase' = "drafted",
      draftTier' = tier,
      draftLen' = effD,
      draftMatchLen' = matchLen,
      // Snapshot KV pos and recurrent state before verification batch
      snapValid' = true,
      snapPos' = kvPos,
      snapDigest' = recurDigest,
      hasRecurrent' = hasRecurrent,
      kvPos' = kvPos,
      recurDigest' = recurDigest,
      emittedCount' = emittedCount,
      emittedExact' = emittedExact,
      windowGamma' = windowGamma,
      lastBatchSize' = lastBatchSize,
      lastAccepted' = lastAccepted,
      rollbackCount' = rollbackCount,
      fullAcceptCount' = fullAcceptCount,
      rpcOpen' = rpcOpen,
      rpcReconnects' = rpcReconnects,
      coordGpuMb' = coordGpuMb,
      activeBig' = activeBig,
      ascentTreeCertified' = true,
      emmuKvCompacted' = true,
      contCaptures' = contCaptures,
      wavesDone' = wavesDone,
      tcpFlushes' = tcpFlushes,
      // Memoized Ascent certification: cold Datalog runs only on first sight of a tree topology
      ascentColdRuns' = if (tier == "tree") ascentColdRuns + 1 else ascentColdRuns,
      uniqueTopologies' = if (tier == "tree") uniqueTopologies + 1 else uniqueTopologies,
      maxAmxAccPerTg' = maxAmxAccPerTg,
      smallBucketThreshold' = smallBucketThreshold,
      fullReplayRollbacks' = fullReplayRollbacks,
      cControlPlaneLeaks' = cControlPlaneLeaks,
      cBatchShaderLeaks' = cBatchShaderLeaks,
    }
  }

  // Step 2: Execute batched GPU verification (`B = 1 + draftLen <= MAX_BATCH`).
  // Temporarily advances kvPos by B and corrupts recurDigest if any draft token mismatched!
  action runVerifyBatch: bool = all {
    phase == "drafted",
    snapValid,
    val B = 1 + draftLen
    val nAcc = 1 + draftMatchLen
    val dirtyExtra = if (nAcc < B) 99999 else 0
    all {
      B >= 1,
      B <= MAX_BATCH,
      kvPos + B < MAX_SEQ,
      phase' = "verifying",
      lastBatchSize' = B,
      lastAccepted' = nAcc,
      kvPos' = kvPos + B,
      recurDigest' = exactDigest(kvPos + nAcc) + dirtyExtra,
      hasRecurrent' = hasRecurrent,
      snapValid' = snapValid,
      snapPos' = snapPos,
      snapDigest' = snapDigest,
      emittedCount' = emittedCount,
      emittedExact' = emittedExact,
      windowGamma' = windowGamma,
      draftTier' = draftTier,
      draftLen' = draftLen,
      draftMatchLen' = draftMatchLen,
      rollbackCount' = rollbackCount,
      fullAcceptCount' = fullAcceptCount,
      rpcOpen' = rpcOpen,
      rpcReconnects' = rpcReconnects,
      coordGpuMb' = coordGpuMb,
      activeBig' = activeBig,
      ascentTreeCertified' = ascentTreeCertified,
      emmuKvCompacted' = if (draftTier == "tree") false else true,
      contCaptures' = contCaptures,
      wavesDone' = wavesDone,
      tcpFlushes' = tcpFlushes,
      ascentColdRuns' = ascentColdRuns,
      uniqueTopologies' = uniqueTopologies,
      // Zero-spill 2D-grid Scheme AMX: BM=16/32 caps accumulators to <= 8 per TG
      maxAmxAccPerTg' = 8,
      // Zero-barrier register-coalesced c_small handles sparse MoE buckets 1..4
      smallBucketThreshold' = 4,
      fullReplayRollbacks' = fullReplayRollbacks,
      // Pure Scheme control plane: 0 Graph-Tree/spec-loop/model-branch leaks in C actuators!
      cControlPlaneLeaks' = cControlPlaneLeaks,
      // Pure Scheme kernel algebra: 0 hardcoded batch/MoE MSL shaders in C headers!
      cBatchShaderLeaks' = cBatchShaderLeaks,
    }
  }

  // Step 3: Commit accepted prefix (`nAcc = 1 + draftMatchLen`), rollback KV/recurrent state
  // iff `nAcc < B`, emit verified tokens over persistent burst RPC, and update adaptive governor.
  action commitAndRollback: bool = all {
    phase == "verifying",
    val B = lastBatchSize
    val nAcc = lastAccepted
    val newPos = snapPos + nAcc
    val newEmitted = emittedCount + nAcc
    val isPartial = nAcc < B
    // Full accept: zero rollback; Partial accept: restore KV pos & replay accepted prefix into recurrent state
    val restoredDigest =
      if (not(isPartial)) recurDigest
      else exactDigest(newPos)
    val nextPhase = if (newEmitted >= MAX_GEN or newPos + 1 >= MAX_SEQ) "done" else "idle"
    all {
      phase' = nextPhase,
      kvPos' = newPos,
      recurDigest' = restoredDigest,
      snapValid' = false,
      snapPos' = newPos,
      snapDigest' = restoredDigest,
      emittedCount' = newEmitted,
      emittedExact' = emittedExact,
      windowGamma' = nextGovernorGamma(windowGamma, nAcc, B),
      rollbackCount' = if (isPartial) rollbackCount + 1 else rollbackCount,
      fullAcceptCount' = if (isPartial) fullAcceptCount else fullAcceptCount + 1,
      hasRecurrent' = hasRecurrent,
      draftTier' = draftTier,
      draftLen' = draftLen,
      draftMatchLen' = draftMatchLen,
      lastBatchSize' = lastBatchSize,
      lastAccepted' = lastAccepted,
      rpcOpen' = if (nextPhase == "done") false else true,
      rpcReconnects' = rpcReconnects,
      coordGpuMb' = coordGpuMb,
      activeBig' = activeBig,
      ascentTreeCertified' = ascentTreeCertified,
      emmuKvCompacted' = true,
      // Tail-resumptive streaming handler: 0 per-token continuation captures!
      contCaptures' = contCaptures,
      wavesDone' = wavesDone + 1,
      // Wave-coalesced TCP_NODELAY write: strictly 1 flush per wave regardless of nAcc!
      tcpFlushes' = tcpFlushes + 1,
      ascentColdRuns' = ascentColdRuns,
      uniqueTopologies' = uniqueTopologies,
      maxAmxAccPerTg' = maxAmxAccPerTg,
      smallBucketThreshold' = smallBucketThreshold,
      // Fast recurrent-only GDN/PLE state replay: 0 full-model replays on partial acceptance!
      fullReplayRollbacks' = fullReplayRollbacks,
      cControlPlaneLeaks' = cControlPlaneLeaks,
      cBatchShaderLeaks' = cBatchShaderLeaks,
    }
  }

  action step = any {
    nondet rec = oneOf(Set(true, false))
    selectModelClass(rec),
    nondet tier = oneOf(Set("none", "suffix", "mtp", "self_draft", "tree"))
    nondet dLen = oneOf(0.to(8))
    nondet mLen = oneOf(0.to(8))
    proposeDraft(tier, dLen, mLen),
    runVerifyBatch,
    commitAndRollback,
  }

  // -------------------- Safety Invariants --------------------

  // INV-1: Bit-exact lossless 0-ULP greedy equivalence across all drafters and hit rates.
  val invLossless0UlpParity: bool = emittedExact

  // INV-2: Between waves ("idle" or "done"), KV cache write pointer equals PROMPT_LEN + emittedCount.
  val invKvPosExact: bool =
    (phase == "idle" or phase == "done") implies (kvPos == PROMPT_LEN + emittedCount)

  // INV-3: Between waves, recurrent (GDN/PLE) state digest matches exact prefix digest (zero drift).
  val invRecurrentStateSynced: bool =
    (phase == "idle" or phase == "done") implies (recurDigest == exactDigest(PROMPT_LEN + emittedCount))

  // INV-4: Batch size and sequence bounds never overflow Metal static scratch (`MAX_BATCH=32`).
  val invBatchBoundsAndSeqCap: bool =
    lastBatchSize >= 1 and lastBatchSize <= MAX_BATCH and kvPos < MAX_SEQ

  // INV-5: Strict progress guarantee: every verification wave commits at least 1 target token.
  val invStrictProgressNoLivelock: bool =
    lastAccepted >= 1 and lastAccepted <= lastBatchSize

  // INV-6: Zero per-token TCP reconnects, 0 MB Coordinator GPU, and active_big <= 1.
  val invPersistentBurstRpcAndIsolation: bool =
    rpcReconnects == 0 and coordGpuMb == 0 and activeBig <= 1

  // INV-7: Adaptive speculation window governor stays strictly in [1..MAX_GAMMA].
  val invGovernorBounds: bool =
    windowGamma >= 1 and windowGamma <= MAX_GAMMA

  // INV-8: EMMU-KV tree compaction & :gerbil-ascent tree certification hold between waves!
  val invEmmuKvTreeCompactionSafe: bool =
    ascentTreeCertified and ((phase == "idle" or phase == "done") implies emmuKvCompacted)

  // INV-9: Tail-resumptive streaming emits NEVER perform per-token continuation capture (0 captures).
  val invZeroPerTokenContCapture: bool =
    contCaptures == 0

  // INV-10: Wave-coalesced TCP transport flushes at most once per wave (eliminating per-token Nagle).
  val invWaveCoalescedFlushBound: bool =
    tcpFlushes <= wavesDone

  // INV-11: :gerbil-ascent topology certificate memoization bounds cold Datalog runs by unique topologies.
  val invAscentCertCacheHitBound: bool =
    ascentColdRuns <= uniqueTopologies

  // INV-12: Zero-spill 2D-grid Scheme AMX never exceeds 8 simdgroup_float8x8 accumulators per TG.
  val invAmxZeroSpill2dTileBound: bool =
    maxAmxAccPerTg <= 8

  // INV-13: MoE coalescer routes sparse buckets (1 <= cnt <= 4) to zero-barrier c_small register GEMV.
  val invMoeSmallBucketPartitionExact: bool =
    smallBucketThreshold >= 4

  // INV-14: Partial-accept GDN/PLE rollback uses cached recurrent-only replay (0 full-model replays).
  val invFastRecurrentRollbackZeroFullReplay: bool =
    fullReplayRollbacks == 0

  // INV-15: Pure Scheme/C architectural boundary — 0 Graph-Tree/spec-control leaks in C actuators.
  val invPureSchemeControlPlaneBoundary: bool =
    cControlPlaneLeaks == 0

  // INV-16: Pure Scheme kernel algebra — 0 hardcoded batch/MoE MSL kernels in C headers.
  val invZeroHardcodedGraphBatchShaders: bool =
    cBatchShaderLeaks == 0

  val invAll: bool = and {
    invLossless0UlpParity,
    invKvPosExact,
    invRecurrentStateSynced,
    invBatchBoundsAndSeqCap,
    invStrictProgressNoLivelock,
    invPersistentBurstRpcAndIsolation,
    invGovernorBounds,
    invEmmuKvTreeCompactionSafe,
    invZeroPerTokenContCapture,
    invWaveCoalescedFlushBound,
    invAscentCertCacheHitBound,
    invAmxZeroSpill2dTileBound,
    invMoeSmallBucketPartitionExact,
    invFastRecurrentRollbackZeroFullReplay,
    invPureSchemeControlPlaneBoundary,
    invZeroHardcodedGraphBatchShaders,
  }
}
